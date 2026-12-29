#include "../Performance.hpp"
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <thread>

using namespace ffx::performance;
static bool close(double a, double b) { return std::abs(a - b) < 1e-6; }

int main() {
    PresentTimes times;
    Window window;
    Counters c{};
    assert(!window.observe(c, times).seconds);
    for (int second = 1; second <= 15; ++second) {
        const int fps = second <= 5 ? 25 : 30;
        for (int f = 1; f <= fps; ++f) times.mark(second - 1 + double(f) / fps);
        ++c.time;
        c.consoleNS += second <= 5 ? 720000000 : 1000000000;
        c.presents += fps;
        c.audioRequested += 48000;
        c.audioMissing += second <= 5 ? 480 : 0;
        if (second > 5) {
            c.fxFrames += fps;
            c.fxGPUUS += 1900 * fps;
            c.fxWaitUS += 25 * fps;
        }
        const Sample s = window.observe(c, times);
        assert(s.seconds == std::min(second, 10));
        if (second == 5) {
            assert(close(s.speed, 72) && close(s.hz, 25));
            assert(close(s.cadence.p95MS, 40) && close(s.gapMS, 50));
            assert(s.metalFXMS < 0 && s.waitMS < 0);
        } else if (second == 15) {
            assert(close(s.speed, 100) && close(s.hz, 30));
            assert(close(s.cadence.p95MS, 1000.0 / 30) && close(s.gapMS, 0));
            assert(close(s.metalFXMS, 1.9) && close(s.waitMS, .025));
        }
    }
    // Pausing for a minute and redrawing while paused cannot spoil the
    // next interval. A single hitch is distinct from the 95th percentile.
    window.reset();
    times.mark(67);
    c.time = 75;
    assert(!window.observe(c, times).seconds);
    times.mark(c.time);
    for (int i = 1; i <= 20; ++i) times.mark(c.time + .2 + i * .04);
    c.time += 1;
    c.presents += 20;
    c.consoleNS += 1000000000;
    const Sample after = window.observe(c, times);
    assert(close(after.seconds, 1) && close(after.hz, 20));
    assert(close(after.cadence.p95MS, 40) && close(after.cadence.maxMS, 240));
    assert(after.metalFXMS < 0 && after.waitMS < 0 && after.gapMS < 0);
    assert(!window.observe(c, times).seconds); // same clock value
    assert(!window.observe({}, times).seconds); // counters reset
    assert(times.gaps(76, 77).p95MS < 0);

    // A background completion queue can publish while the UI reads.
    std::atomic<bool> complete{};
    std::thread producer([&] {
        for (unsigned i = 1; i <= 4000; ++i) {
            times.mark(100 + i / 120.);
            times.mark(100 + i / 120.); // duplicate
        }
        complete = true;
    });
    do {
        const auto g = times.gaps(125, 134);
        assert(g.p95MS < 0 || close(g.p95MS, 1000.0 / 120));
    } while (!complete);
    producer.join();
    assert(close(times.gaps(125, 134).maxMS, 1000.0 / 120));
    std::puts("Rolling performance, frame gaps, pauses and concurrent presentation samples passed");
}
