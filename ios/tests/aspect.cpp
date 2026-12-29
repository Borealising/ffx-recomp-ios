#include "gs/gs.hpp"
#include "ps2/aspect.hpp"
#include "../Camera.hpp"

#include <cassert>
#include <cstdlib>
#include <cstdio>

using namespace ps2;
using aspect::Mode;

static void testLensSafety() {
    unsigned reads = 0;
    auto invalid = [&](std::uint32_t) { ++reads; return 0u; };
    for (auto name : {"", "SCES_504.95", "SCES_504.900", "SLPS_250.87"})
        assert(!ffx::camera::verify(name, invalid).first);
    assert(reads == 0);
    for (auto name : {"SLPS_250.88", "SCES_504.90", "SCES_504.94"}) {
        reads = 0;
        assert(!ffx::camera::verify(name, invalid).first && reads > 0);
    }
    constexpr aspect::Lens sample{8, 12, {10, 20, 30}, {40, 50, 60}};
    struct Camera { unsigned at; unsigned is[3]; };
    std::array<Camera, 3> cameras{{{8, {10, 20, 30}}, {20, {10, 20, 30}}, {32, {10, 20, 30}}}};
    assert(sample.matches(cameras));
    assert(!aspect::Lens{}.matches(cameras));
    assert(!sample.matches(std::span(cameras).first(2)));
    ++cameras[2].at;
    assert(!sample.matches(cameras));
    --cameras[2].at;
    ++cameras[1].is[2];
    assert(!sample.matches(cameras));
    static_assert(sample.expandedPair(20, 50) && sample.expandedPair(30, 60));
    static_assert(!sample.expandedPair(10, 50) && !sample.expandedPair(30, 50));
    // A save made with a wide camera must carry a vertical scale that
    // old builds understand. Simulate two expanded records and a custom one.
    const std::array<std::uint32_t, 11> live{1, 2, 20, 50, 3, 30, 60, 4, 10, 50, 5};
    auto saved = live;
    std::span bytes{reinterpret_cast<std::uint8_t *>(saved.data()), sizeof(saved)};
    sample.resetSavedHeight(bytes.first(39));
    assert(saved == live);
    sample.resetSavedHeight(bytes);
    auto expected = live;
    expected[3] = expected[6] = 40;
    assert(saved == expected);
    sample.resetSavedHeight(bytes);
    assert(saved == expected);
}

int main() {
    testLensSafety();
    static_assert(aspect::resolve(Mode::host, false, true) == Mode::original);
    static_assert(aspect::resolve(Mode::host, true, false) == Mode::wide9);
    static_assert(aspect::resolve(Mode::host, true, true) == Mode::wide10);
    static_assert(aspect::camera(Mode::original) == 0);
    static_assert(aspect::camera(Mode::wide9) == 1);
    static_assert(aspect::camera(Mode::wide10) == 2);
    static_assert(aspect::camera(Mode::expanded9) == 1 && aspect::camera(Mode::expanded10) == 2);
    static_assert(aspect::wideHUD(Mode::wide9) && !aspect::wideHUD(Mode::expanded9));
    static_assert(aspect::wideHUD(Mode::wide10) && !aspect::wideHUD(Mode::expanded10));
    static_assert(aspect::ratio(Mode::expanded10) == aspect::ratio(Mode::original));
    static_assert(aspect::ratio(Mode::expanded9) == aspect::ratio(Mode::original));
    static_assert(aspect::forBuffer(Mode::expanded9, true, false, false, true) == Mode::original);
    static_assert(aspect::ratio(Mode::original) * 3 == 4);
    static_assert(aspect::ratio(Mode::wide9) * 9 == 16);
    static_assert(aspect::ratio(Mode::wide10) * 10 == 16);
    static_assert(aspect::forBuffer(Mode::wide9, true, false, false, true) == Mode::original);
    static_assert(aspect::forBuffer(Mode::wide9, true, false, true, true) == Mode::wide9);
    static_assert(aspect::forBuffer(Mode::wide10, true, true, false, false) == Mode::original);
    static_assert(aspect::forBuffer(Mode::host, true, true, false, true) == Mode::host);
    // Simulate an app host. The texture range is set at launch, long
    // after C++ global constructors. No game data is required.
    setenv("PS2_GS", "cpu", 1);
    setenv("PS2_WIDE_HUD_TBP", "3200-3FFF", 1);
    gs::init();
    assert(gs::wide_hud_on());
    Mode active = Mode::host;
    for (auto selected : {Mode::original, Mode::wide10, Mode::expanded10, Mode::expanded9,
                          Mode::wide9, Mode::original, Mode::host}) {
        constexpr auto content = 0xFFFFFu;
        assert(aspect::decode(aspect::encode(selected) | content) == selected);
        assert(!(aspect::encode(selected) & content));
        aspect::request.store(selected);
        aspect::latched = aspect::request.load();
        aspect::request.store(Mode::original); // a new selection mid-update
        gs::set_wide_scene(true, true, true, true, 100, true, 15);
        assert(gs::frame_aspect(0) == active);
        gs::vblank(true);
        assert(gs::frame_aspect(0) == selected);
        active = selected;
    }
    const auto draw = [](unsigned fbp) {
        gs::write(0x4c, (8u << 16) | fbp); // FRAME_1
        gs::write(0x00, 0);                // point
        gs::write(0x05, 0);                // XYZ2
    };
    const auto latch = [](Mode selected) {
        aspect::latched = selected;
        gs::set_wide_scene(false, false, false, false, -1);
        gs::vblank(true);
    };
    latch(Mode::wide10);
    draw(0);
    latch(Mode::wide9);
    draw(112);
    assert(gs::frame_aspect(0) == Mode::wide10 && gs::frame_aspect(112) == Mode::wide9);
    latch(Mode::expanded9);
    draw(112);
    assert(gs::frame_aspect(0) == Mode::wide10 && gs::frame_aspect(112) == Mode::expanded9);
    latch(Mode::original);
    draw(0);
    assert(gs::frame_aspect(0) == Mode::original && gs::frame_aspect(112) == Mode::expanded9);
    std::puts("Camera selection, lens guards, saved heights, late HUD setup and frame boundaries passed.");
}
