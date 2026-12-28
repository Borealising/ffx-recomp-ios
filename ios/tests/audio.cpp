#include "../AudioPipe.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>

// Feed isolated synthetic stereo data into the same converter as Core Audio.
int main() {
    ffx::AudioPipe pipe;
    std::array<std::int16_t, 2 * 800> in{};
    std::array<float, 2049> l{}, r{};
    for (int i = 0; i < 800; ++i) {
        in[2 * i] = -16384;
        in[2 * i + 1] = 8192;
    }
    pipe.push(in.data(), 800, 0);
    assert(pipe.pull(l.data(), r.data(), 480, 0) == 0);
    assert(pipe.queued() == 0);
    pipe.setMuted(false);
    for (int i = 0; i < 6; ++i) pipe.push(in.data(), 800, i / 60.0);
    assert(pipe.pull(l.data(), r.data(), l.size(), 0.1) == l.size());
    for (unsigned i = 0; i < l.size(); ++i) assert(l[i] == -0.5f && r[i] == 0.25f);
    pipe.setMuted(true);
    assert(!pipe.pull(l.data(), r.data(), l.size(), 0.15));
    for (unsigned i = 0; i < l.size(); ++i) assert(!l[i] && !r[i]);
    pipe.setMuted(false);
    assert(!pipe.pull(l.data(), r.data(), 480, 0.16));
    assert(!pipe.queued());

    // The device asks every 10 ms. Play at 60 Hz, then run the producer
    // at half speed, then recover. No sound file or device is required.
    unsigned slow = 0, normal = 0;
    double next = 0.17;
    for (int i = 17; i < 1600; ++i) {
        const double t = i * 0.01;
        if (next <= t) {
            pipe.push(in.data(), 800, t);
            assert(std::abs(pipe.frame(t)) <= 0.01);
            next += (t >= 4 && t < 10) ? 1.0 / 30 : 1.0 / 60;
        }
        const auto n = pipe.pull(l.data(), r.data(), 480, t);
        for (int k = 0; k < 480; ++k) {
            assert(std::isfinite(l[k]) && std::isfinite(r[k]));
            assert(std::abs(l[k]) <= 1 && std::abs(r[k]) <= 1);
        }
        if (i >= 600 && i < 1000) slow += n;
        if (i >= 1200) normal += n;
    }
    std::printf("Audio frames delivered over 4 seconds at half rate and normal rate: %u, %u\n", slow, normal);
    assert(slow >= 190000 && normal >= 190000);
}
