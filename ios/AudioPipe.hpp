#pragma once

#include "stretch.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>

namespace ffx {
// The emulation thread feeds the same time stretcher as the desktop host.
// Core Audio consumes planar float samples. Never allocate in that callback.
class AudioPipe {
    static ps2sound::PipeConfig config() {
        ps2sound::PipeConfig c;
        c.collect_stats = false;
        return c;
    }
    ps2sound::SoundPipe pipe{config()};
    std::atomic<bool> muted{true};
    std::array<std::int16_t, 2048> block{};

    static double now() {
        return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    }

public:
    void setMuted(bool value) {
        if (muted.exchange(value) != value && value) flush();
    }
    void flush() { pipe.flush(); }
    unsigned queued() const { return unsigned(std::max(0.0, pipe.queued_ms() * 48.0)); }

    void push(const std::int16_t *in, std::size_t frames, double when = now()) {
        if (!muted.load(std::memory_order_relaxed)) pipe.push(in, frames, when);
    }

    double frame(double when = now()) {
        pipe.frame(when);
        if (muted.load(std::memory_order_relaxed)) return 0;
        // As in the clock-paced desktop host, leave room for the device's
        // callback and the stretch window. Correct clock drift within 1%.
        return std::clamp((pipe.queued_ms() - 90.0) / 3000.0, -0.01, 0.01);
    }

    std::size_t pull(float *left, float *right, std::size_t frames, double when = now()) {
        if (muted.load(std::memory_order_relaxed)) {
            std::fill_n(left, frames, 0.f);
            std::fill_n(right, frames, 0.f);
            return 0;
        }
        std::size_t delivered = 0;
        for (std::size_t offset = 0; offset < frames;) {
            const auto n = std::min(frames - offset, block.size() / 2);
            delivered += pipe.render(block.data(), n, when + offset / 48000.0);
            for (std::size_t i = 0; i < n; ++i) {
                left[offset + i] = block[2 * i] / 32768.f;
                right[offset + i] = block[2 * i + 1] / 32768.f;
            }
            offset += n;
        }
        return delivered;
    }
};
} // namespace ffx
