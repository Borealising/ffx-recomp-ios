#include "gs/queue.hpp"

#include <array>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <thread>
#include <unistd.h>

using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;
namespace queue = ps2::gs::queue;

static void idle() {
    queue::Ring ring;
    ring.start(4096);
    ring.wait_for_work(0);
    const auto start = Clock::now();
    for (int i = 0; i < 3; ++i) ring.wait_for_work(12);
    const auto elapsed = Clock::now() - start;
#if defined(__APPLE__) && defined(PS2_AOT_ONLY) && __has_include(<os/os_sync_wait_on_address.h>)
    if (__builtin_available(macOS 14.4, iOS 17.4, *)) {
        // Three idle periods should no longer return after three 1 ms polls.
        // Allow an interrupted wait.
        assert(elapsed >= 18ms);
    }
#endif

    // On shutdown the host wakes the drawing thread without a message.
    // Repeat in case the first wake precedes registration of the waiter.
    std::atomic<bool> started{false}, done{false};
    std::thread sleeper([&] {
        started.store(true);
        ring.wait_for_work(2000);
        done.store(true);
    });
    while (!started.load()) std::this_thread::yield();
    const auto deadline = Clock::now() + 1s;
    while (!done.load() && Clock::now() < deadline) {
        std::this_thread::sleep_for(2ms);
        ring.wake();
    }
    assert(done.load());
    sleeper.join();
    assert(ring.empty());
    std::printf("Three idle waits took %.2f ms, explicit wake passed\n",
                std::chrono::duration<double, std::milli>(elapsed).count());
}

static void roundTrip() {
    // As in the game, EE -> VU -> render uses two small single-producer
    // rings. The render thread acknowledges each burst via an ordinary
    // completion counter, whose indefinite waits must still be paired.
    queue::Ring vu, draw;
    vu.start(32u << 10);
    draw.start(512); // 16 lent headers before the drawing thread must return space.
    vu.lend_into(draw);
    constexpr unsigned burst = 128, count = burst * 256;
    using Payload = std::array<std::uint8_t, 256>;
    std::atomic<std::uint32_t> completed{0};
    std::thread vectorUnit([&] {
        queue::Header h;
        const std::uint8_t *data;
        for (unsigned i = 0; i < count;) {
            draw.hold();
            while (vu.peek(h, data)) {
                assert(h.type == queue::kVif1 && h.arg0 == i && h.bytes == sizeof(Payload));
                draw.post(queue::kGif, h.arg0, h.arg1, data, h.bytes);
                vu.pop(h);
                ++i;
            }
            draw.flush();
            if (i < count) vu.wait_for_work(50);
        }
    });
    std::thread render([&] {
        queue::Header h;
        const std::uint8_t *data;
        for (unsigned i = 0; i < count; ++i) {
            while (!draw.peek(h, data)) draw.wait_for_work(12);
            assert(h.type == queue::kGif && h.arg0 == i && h.arg1 == ~i && h.bytes == sizeof(Payload));
            for (unsigned j = 0; j < h.bytes; ++j) assert(data[j] == std::uint8_t(i + j));
            draw.pop(h);
            if ((i + 1) % burst == 0) {
                completed.store(i + 1);
                queue::notify(completed);
            }
        }
    });
    Payload data{};
    for (unsigned i = 0; i < count; i += burst) {
        if (i % (burst * 4) == 0) std::this_thread::sleep_for(1ms);
        vu.hold();
        for (unsigned n = i; n < i + burst; ++n) {
            for (unsigned j = 0; j < data.size(); ++j) data[j] = std::uint8_t(n + j);
            vu.post(queue::kVif1, n, ~n, data.data(), data.size());
        }
        vu.flush();
        while (completed.load() == i) queue::wait(completed, i);
    }
    vectorUnit.join();
    render.join();
    assert(vu.empty() && draw.empty() && completed.load() == count);
    std::printf("%u messages passed through both rings in order\n", count);
}

int main() {
    alarm(20); // A missing wake or blocked producer must fail the test.
    idle();
    roundTrip();
    alarm(0);
}
