#pragma once

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <mutex>

namespace ffx::performance {

inline double now() {
    using Clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(Clock::now().time_since_epoch()).count();
}

struct Cadence {
    double p95MS = -1, maxMS = -1;
};

// The normal renderer submits a present on its drawing thread. MetalFX
// reports successful presents from its completion handler instead. Record
// both at the source, before polling or the UI thread can coalesce them.
// This measures renderer cadence. It cannot measure physical scanout.
class PresentTimes {
    static constexpr unsigned capacity = 1536;
    std::mutex lock;
    std::array<double, capacity> events{};
    unsigned next{}, count{};
public:
    void mark(double time) {
        std::lock_guard guard(lock);
        // Frames from different queues may finish on different threads.
        if (count && time <= events[(next + capacity - 1) % capacity]) return;
        events[next] = time;
        next = (next + 1) % capacity;
        count = std::min(capacity, count + 1);
    }

    Cadence gaps(double begin, double end) {
        std::array<double, capacity> gaps;
        unsigned n = 0;
        {
            std::lock_guard guard(lock);
            double last = 0;
            bool found = false;
            for (unsigned i = 0; i < count; ++i) {
                const double t = events[(next + capacity - 1 - i) % capacity];
                if (t > end) continue;
                if (t < begin) break;
                if (found) gaps[n++] = (last - t) * 1000;
                last = t;
                found = true;
            }
        }
        if (!n) return {};
        const unsigned rank = (95 * n + 99) / 100 - 1;
        std::nth_element(gaps.begin(), gaps.begin() + rank, gaps.begin() + n);
        return {gaps[rank], *std::max_element(gaps.begin() + rank, gaps.begin() + n)};
    }
};

// Monotonic counters only. Samples contain no file, account or device data.
struct Counters {
    double time{};
    std::uint64_t consoleNS{}, presents{}, audioRequested{}, audioMissing{};
    std::uint64_t fxFrames{}, fxGPUUS{}, fxWaitUS{};
};

struct Sample {
    double seconds{}, speed{}, hz{};
    double metalFXMS = -1, waitMS = -1, gapMS = -1;
    Cadence cadence;
};

// Called with the same roughly one-second observations as the Auto policy.
// Never feed ten-second averages back into the game or audio clocks.
class Window {
    static constexpr unsigned capacity = 11;
    std::array<Counters, capacity> history{};
    unsigned next{}, count{};
public:
    void reset() { next = count = 0; }
    Sample observe(Counters end, PresentTimes &times) {
        if (count) {
            const auto &last = history[(next + capacity - 1) % capacity];
            if (end.time <= last.time || end.consoleNS < last.consoleNS || end.presents < last.presents ||
                end.audioRequested < last.audioRequested || end.audioMissing < last.audioMissing ||
                end.fxFrames < last.fxFrames || end.fxGPUUS < last.fxGPUUS || end.fxWaitUS < last.fxWaitUS) reset();
        }
        history[next] = end;
        next = (next + 1) % capacity;
        count = std::min(count + 1, capacity);
        if (count < 2) return {};
        const Counters &start = history[(next + capacity - count) % capacity];
        Sample s;
        s.seconds = end.time - start.time;
        s.speed = (end.consoleNS - start.consoleNS) / 1e7 / s.seconds;
        s.hz = (end.presents - start.presents) / s.seconds;
        s.cadence = times.gaps(start.time, end.time);
        if (end.audioRequested > start.audioRequested)
            s.gapMS = (end.audioMissing - start.audioMissing) / 48.0; // 48 kHz source node
        const auto fx = end.fxFrames - start.fxFrames;
        if (fx) {
            if (end.fxGPUUS > start.fxGPUUS) s.metalFXMS = (end.fxGPUUS - start.fxGPUUS) / (1000.0 * fx);
            s.waitMS = (end.fxWaitUS - start.fxWaitUS) / (1000.0 * fx);
        }
        return s;
    }
};
} // namespace ffx::performance
