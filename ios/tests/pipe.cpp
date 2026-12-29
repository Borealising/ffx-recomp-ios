#include "../AudioPipe.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>

namespace {
constexpr int rate = 48000;

// Both clocks count samples. The game generates 32-frame stereo batches
// during a tick. The device can ask for any block size on its own schedule.
struct Playback {
    ffx::AudioPipe pipe;
    int tick, block, now = 0, callback = 0;
    std::array<std::int16_t, 64> input{};
    std::array<float, 2049> left{}, right{};

    Playback(int hz, int frames) : tick(rate / hz), block(frames) {
        for (int i = 0; i < 32; ++i) {
            input[2 * i] = 16384;
            input[2 * i + 1] = -8192;
        }
        pipe.setMuted(false);
    }

    int pull() {
        left.fill(std::numeric_limits<float>::quiet_NaN());
        right.fill(std::numeric_limits<float>::quiet_NaN());
        const int got = int(pipe.pull(left.data(), right.data(), block, double(callback) / rate));
        callback += block;
        assert(got >= 0 && got <= block);
        assert(pipe.tempo() >= 0.2 && pipe.tempo() <= 1);
        for (int i = 0; i < block; ++i) {
            assert(std::abs(left[i]) <= 1.f && std::abs(right[i]) <= 1.f);
        }
        assert(std::isnan(left[block]) && std::isnan(right[block]));
        return got;
    }

    void produce(int work) {
        const double t = double(now) / rate;
        for (int i = 0; i < tick; i += 32) pipe.push(input.data(), 32, t);
        const double steer = pipe.frame(t);
        assert(std::abs(steer) <= 0.01);
        const int period = int(std::lround(tick * (1 + steer)));
        if (period > work) pipe.noteWait(double(period - work) / rate);
        now += std::max(work, period);
    }

    // Exercise the iOS clock correction, reporting voluntary sleeps only.
    // Measure the stable part separately from the startup or speed change.
    double play(int seconds, int work, bool restarting = false) {
        const int start = now;
        const int finish = now + seconds * rate;
        double tempo = 0;
        int calls = 0;
        while (now < finish) {
            produce(work);
            while (callback < now) {
                const int got = pull();
                if (restarting) {
                    // The intentional pause cannot count as a long frame.
                    // Only silence and the new signal belong after a reset.
                    assert(pipe.tempo() >= 0.95);
                    for (int i = 0; i < block; ++i) assert(left[i] <= 0 && right[i] >= 0);
                    if (callback >= start + rate / 4) assert(left[block - 1] < 0 && right[block - 1] > 0);
                }
                if (callback < finish - rate) continue;
                assert(got == block);
                tempo += pipe.tempo();
                ++calls;
            }
        }
        assert(calls && pipe.queued() < rate / 4);
        return tempo / calls;
    }

    void callbackGap() {
        // No callbacks for a second while the game keeps running. Previously
        // the player could still hear almost half a second of stale audio.
        for (int i = 0; i < rate / tick; ++i) produce(tick / 2);
        assert(pipe.queued() > rate / 4);
        callback = now;
        checkRestart(false);
    }

    void preserveQueue() {
        // Neither a gap with a small queue nor a burst of game audio with
        // callbacks still arriving should by itself discard valid samples.
        assert(pipe.queued() >= unsigned(block) && pipe.queued() < rate / 4);
        callback += rate / 2;
        assert(pull() == block && left[0] > 0);
        for (int i = 0; i < rate / 3; i += 32) pipe.push(input.data(), 32, double(callback) / rate);
        assert(pipe.queued() > rate / 4);
        assert(pull() == block && left[0] > 0);
    }

    void interruption(int pauseFrames) {
        const bool paused = pauseFrames != 0;
        if (paused) {
            pipe.setMuted(true);
            pipe.setMuted(true);
            pipe.push(input.data(), 32, double(now) / rate);
            assert(pipe.frame(double(now) / rate) == 0);
            assert(pull() == 0);
            for (int i = 0; i < block; ++i) assert(left[i] == 0 && right[i] == 0);
            now += pauseFrames;
            callback = now;
            pipe.noteWait(double(pauseFrames) / rate);
            pipe.setMuted(false);
            // An empty callback cannot consume the first real block's reset.
            assert(pipe.pull(nullptr, nullptr, 0, double(now) / rate) == 0);
        } else {
            // Loading while the sound device keeps running uses a short
            // fade. An interrupted route is already silent on resumption.
            pipe.flush();
        }
        checkRestart(!paused);
    }

    void checkRestart(bool fade) {
        assert(pull() == 0);
        assert(pipe.queued() == 0);
        if (fade) assert(left[0] > 0 && right[0] < 0);
        for (int i = fade ? 96 : 0; i < block; ++i) assert(left[i] == 0 && right[i] == 0);
        // Distinct signs expose samples surviving from the old timeline.
        for (auto &sample : input) sample = -sample;
        const double recovered = play(2, tick / 2, true);
        assert(recovered > 0.99 && pipe.queued() < rate / 8);
        for (int i = 0; i < block; ++i) assert(left[i] == -0.5f && right[i] == 0.25f);
    }
};
}

int main() {
    for (int hz : {50, 60}) {
        for (int block : {128, 256, 441, 480, 512, 960, 1024, 2048}) {
            Playback run(hz, block);
            assert(run.play(4, run.tick / 2) > 0.99);
            assert(std::abs(run.play(4, run.tick * 6 / 5) - 5.0 / 6.0) < 0.06);
            assert(std::abs(run.play(4, run.tick * 2) - 0.5) < 0.06);
            assert(run.play(4, run.tick / 2) > 0.99);
            run.callbackGap();
            Playback guard(hz, block);
            guard.play(3, guard.tick / 2);
            guard.preserveQueue();
            for (int pause : {0, rate / 8, 4 * rate}) {
                Playback restart(hz, block);
                restart.play(3, restart.tick / 2);
                restart.interruption(pause);
            }
        }
    }
    std::puts("Playback tempo, quick loads, callback gaps and interruptions passed at 50 and 60 Hz");
}
