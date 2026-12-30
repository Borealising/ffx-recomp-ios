#include "../Picture.hpp"

using namespace ffx::picture;

static_assert(!canTryHardware(0, 0, 2048 * MiB));
static_assert(!canTryHardware(5, 0, 2048 * MiB));
static_assert(!canTryHardware(3, 1, 2048 * MiB));
static_assert(!canTryHardware(4, 2, 2048 * MiB));
static_assert(!canTryHardware(4, 0, room(4, true) + 320 * MiB - 1));
static_assert(canTryHardware(4, 0, room(4, true) + 320 * MiB));
static_assert(canTryHardware(1, 0, 2048 * MiB));
static_assert(renderBytes(1) == 16 * MiB);
static_assert(renderBytes(2) == 64 * MiB);
static_assert(renderBytes(3) == 144 * MiB);
static_assert(renderBytes(4) == 256 * MiB);
static_assert(renderBytes(5) == 400 * MiB);
static_assert(ceiling(16 * MiB, 4096 * MiB) == 1);
static_assert(ceiling(128 * MiB, 0) == 2);
static_assert(ceiling(128 * MiB, room(3, true)) == 3);
static_assert(ceiling(128 * MiB, 4096 * MiB) == 4);
static_assert(ceiling(200 * MiB, room(5, true) - 1) == 4);
static_assert(ceiling(200 * MiB, room(5, true)) == 5);
static_assert(ceiling(4096 * MiB, 8192 * MiB) == 5);
static_assert(restore(-1, false, true) == Upscaler::crisp);
static_assert(restore(-1, true, true) == Upscaler::sharp);
static_assert(restore(INT64_MAX, false, true) == Upscaler::crisp);
static_assert(restore(0, true, true) == Upscaler::crisp);
static_assert(restore(5, true, false) == Upscaler::bilinear);
static_assert(restore(5, false, true) == Upscaler::metalFX);
constexpr bool filters() {
    constexpr unsigned masks[][2] = {{0,1}, {32,32}, {2,3}, {68,69}, {4,5}, {131,131}};
    for (int i = 0; i < 6; ++i) {
        const auto mode = restore(i, true, true);
        if (mode != Upscaler(i)) return false;
        for (int smooth = 0; smooth < 2; ++smooth) {
            if (filterMask(mode, smooth) != masks[i][smooth]) return false;
            if (smoothEdges(mode, smooth) != bool(masks[i][smooth] & 1)) return false;
        }
    }
    return true;
}
static_assert(filters());
static_assert(autoLimit(1, true) == 1 && autoLimit(3, true) == 2);
static_assert(autoLimit(5, true) == 3 && autoLimit(5, false) == 2);

constexpr bool adapts() {
    AdaptiveScale autoScale;
    using Heat = AdaptiveScale::Heat;
    unsigned scale = 3;
    auto run = [&](int n, double speed, Heat heat = Heat::cool) {
        while (n-- > 0) scale = autoScale.next(scale, 3, speed, heat);
        return scale;
    };
    if (run(6, 50) != 3 || run(1, 100) != 3 || run(3, 85) != 3) return false;
    if (run(1, 85) != 2 || run(90, 100, Heat::warm) != 2) return false;
    if (run(59, 100) != 2 || run(1, 100) != 3) return false;
    if (run(9, 80) != 2 || run(120, 100) != 2) return false; // no cycling
    if (run(4, 100, Heat::serious) != 1 || run(90, 50) != 1) return false;
    if (run(60, 100) != 2 || run(1, 100, Heat::critical) != 1) return false;
    if (run(90, 100) != 1) return false;
    autoScale = {};
    scale = 3;
    if (run(6, 65) != 3 || run(1, 84.9) != 2) return false;
    if (run(6, 70) != 2 || run(1, 100) != 2 || run(1, 70) != 2) return false;
    autoScale.resetWindow();
    if (run(6, 70) != 2 || run(1, 70) != 1) return false;
    autoScale = {};
    return run(65, 100) == 2 && run(65, 100) == 3 && run(90, 100) == 3;
}
static_assert(adapts());

constexpr bool samples() {
    Meter m;
    if (m.sample(0, 0, 0) || m.sample(0.9, 900000000, 27)) return false;
    if (!m.sample(1, 1000000000, 30) || m.speed != 100 || m.hz != 30) return false;
    if (!m.sample(3, 2500000000, 90) || m.speed != 75 || m.hz != 30) return false;
    m = {}; // paused
    if (m.sample(60, 2500000000, 90)) return false;
    if (!m.sample(61, 3500000000, 140) || m.speed != 100 || m.hz != 50) return false;
    return !m.sample(62, 4500000000, 1) && !m.sample(63, 0, 1);
}
static_assert(samples());
