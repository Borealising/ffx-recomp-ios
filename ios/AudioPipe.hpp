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
    std::atomic<bool> quietStart{false};
    std::array<std::int16_t, 2048> block{};
    double callbackEnd = -1; // device thread only

    static double now() {
        return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    }

public:
    void setMuted(bool value) {
        if (!value && muted.load()) quietStart.store(true);
        if (muted.exchange(value) != value && value) flush();
    }
    void flush() { pipe.flush(); }
    void noteWait(double seconds) { pipe.note_wait(seconds); }
    double tempo() const { return pipe.tempo(); }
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
        bool resumed = frames && quietStart.exchange(false);
        // Some route changes stop callbacks without muting the session. Drop
        // an accumulated backlog at restart, before playing stale samples.
        if (frames && !resumed && callbackEnd >= 0 && when - callbackEnd > 0.25 && pipe.queued_ms() > 250) {
            pipe.flush();
            resumed = true;
        }
        if (frames) callbackEnd = when + frames / 48000.0;
        for (std::size_t offset = 0; offset < frames;) {
            const auto n = std::min(frames - offset, block.size() / 2);
            delivered += pipe.render(block.data(), n, when + offset / 48000.0);
            // An uninterrupted load fades the final sample to avoid a click.
            // After an audio interruption the output was already silent.
            if (resumed && !offset && !delivered) std::fill_n(block.data(), 2 * n, 0);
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
