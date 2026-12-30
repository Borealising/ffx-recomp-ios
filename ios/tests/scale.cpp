// Exercise the AOT renderer's live resolution changes without a window or game data.
#include "gs/gs.hpp"
#include "gs/gpu/gpu.hpp"
#include "ps2/video.hpp"
#include <webgpu/wgpu.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string_view>
#include <thread>
#include <vector>

namespace ps2::gs::gpu {
bool letters_loaded();
bool hardware_counts(std::uint64_t &shapes, std::uint64_t &drawn, std::uint64_t &fallbacks);
}

namespace {
using namespace ps2::gs;
using namespace std::chrono_literals;
using Pixels = std::vector<std::uint32_t>;
constexpr std::uint32_t width = 256, height = 128;
constexpr gpu::DisplaySource source{0, width / 64, PSMCT32, 0, 0, width, height, false, {}};

void check(bool ok, const char *message) {
    if (!ok) {
        std::fprintf(stderr, "Metal scale test failed: %s (requested %ux, active %ux)\n",
                     message, ps2::video_scale(), gpu::scale());
        std::exit(1);
    }
}

// Query the actual Metal limits before the optional larger allocations.
int buffer_limit() {
    WGPUInstance instance = wgpuCreateInstance(nullptr);
    if (!instance) return 1;
    WGPUInstanceEnumerateAdapterOptions options{nullptr, WGPUInstanceBackend_Metal};
    std::vector<WGPUAdapter> adapters(wgpuInstanceEnumerateAdapters(instance, &options, nullptr));
    if (!adapters.empty()) adapters.resize(wgpuInstanceEnumerateAdapters(instance, &options, adapters.data()));
    std::uint64_t limit = UINT64_MAX;
    for (auto adapter : adapters) {
        WGPULimits caps = WGPU_LIMITS_INIT;
        if (wgpuAdapterGetLimits(adapter, &caps) != WGPUStatus_Success) limit = 0;
        limit = std::min({limit, caps.maxBufferSize, caps.maxStorageBufferBindingSize});
        wgpuAdapterRelease(adapter);
    }
    wgpuInstanceRelease(instance);
    if (adapters.empty() || !limit) return 1;
    std::printf("%llu\n", static_cast<unsigned long long>(limit));
    return 0;
}

// Flat red on black, with a diagonal along x + 2y = 256.
void triangle(std::uint8_t red, bool depth24 = false) {
    gpu::write_state(Pixels(kMemorySize / 4), 1, Pixels(512));
    State state{};
    state.prim = 3;
    state.prmodecont = 1;
    auto &ctx = state.ctx[0];
    ctx.frame = std::uint64_t{width / 64} << 16;
    ctx.zbuf = 0x100ull | (1ull << 32);  // no depth writes
    if (depth24) ctx.zbuf |= (1ull << 24);
    ctx.test = 3ull << 16;               // depth always passes
    ctx.scissor = ((width - 1ull) << 16) | ((height - 1ull) << 48);
    auto point = [red](unsigned x, unsigned y) {
        Vertex v{};
        v.x = x * 16;
        v.y = y * 16;
        v.z = 0x100;
        v.r = red;
        v.a = 0x80;
        v.q = 1;
        return v;
    };
    const Vertex vertices[] = {point(32, 16), point(224, 16), point(32, 112)};
    ++g_setup_generation;
    gpu::draw(state, vertices, 3);
}

Pixels display() {
    Pixels rgba;
    std::uint32_t w = 0, h = 0;
    check(gpu::display(source, rgba, w, h), "display failed");
    const auto size = ps2::video_frame_size();
    check(size.scale >= 1 && size.scale <= 5, "invalid active scale");
    check(size.scale == gpu::scale() && size.width == w && size.height == h, "frame metadata disagrees with display");
    check(w == width * size.scale && h == height * size.scale && rgba.size() == w * h, "wrong frame dimensions");
    return rgba;
}

// On this slope each row of a freshly rasterized triangle ends at a
// different column. A stretched copy repeats the same step for several rows.
unsigned edge_steps(const Pixels &pixels, unsigned scale) {
    unsigned previous = 0, steps = 0;
    for (unsigned y = 20 * scale; y < 108 * scale; ++y) {
        unsigned x = 34 * scale;
        while (x < 225 * scale && (pixels[y * width * scale + x] & 0xff)) ++x;
        check(x > 34 * scale && x < 225 * scale, "missing diagonal");
        if (x != previous) ++steps;
        previous = x;
    }
    return steps;
}

Pixels change(const Pixels &before, unsigned requested, unsigned expected, bool warmup) {
    const auto old = gpu::scale();
    ps2::set_video_scale(requested);
    check(ps2::video_scale() == requested && gpu::scale() == old, "request changed the active scale before display");
    const auto deadline = std::chrono::steady_clock::now() + 90s;
    bool pending = false;
    for (;;) {
        auto pixels = display();
        if (gpu::scale() == expected && ps2::video_scale() == expected) {
            check(!warmup || pending, "shader warmup did not defer the change");
            return pixels;
        }
        check(warmup && gpu::scale() == old && ps2::video_scale() == requested, "unexpected scale during switch");
        check(pixels == before, "frame changed during shader warmup");
        check(std::chrono::steady_clock::now() < deadline, "shader warmup timed out");
        pending = true;
        std::this_thread::sleep_for(16ms);
    }
}
}  // namespace

int main(int argc, char **argv) {
    const std::string_view mode = argc >= 2 ? argv[1] : "";
    if (mode == "limit") return buffer_limit();
    const std::string_view target = argc == 3 ? argv[2] : "2";
    check(target.size() == 1 && target[0] >= '2' && target[0] <= '5', "expected scale 2 through 5");
    const unsigned scale = target[0] - '0';
    const bool warmup = mode == "warmup" || mode == "pipeline";
    if (mode == "hardware") {
        init();
        check(gpu::mode() == gpu::Mode::primary && gpu::scale() == scale, "hardware startup failed");
        std::uint64_t shapes, drawn, rejected;
        const auto active = [&] { return gpu::hardware_counts(shapes, drawn, rejected); };
        check(active() && !shapes && !drawn, "hardware path was not selected");
        triangle(0x80, true);
        const auto frame = display();
        check(active() && shapes == 1 && drawn == 1 && !rejected, "triangle bypassed hardware drawing");
        check(frame[32 * width * scale * scale + 64 * scale] == 0xff000080 && frame.back() == 0xff000000,
              "hardware colour or clear lost");
        // write_state invalidates all cached targets, even at an unchanged scale.
        triangle(0xff, true);
        const auto next = display();
        check(next != frame && active() && shapes == 2 && drawn == 2, "stale targets after loading state");
        check(edge_steps(next, scale) >= 80 * scale, "hardware picture was stretched");
        const auto restored = change(next, 1, 1, false);
        check(!active() && drawn == 2 && shapes == 2, "switch failed to retire hardware targets");
        check(restored[32 * width + 64] == 0xff0000ff && restored.back() == 0xff000000,
              "target data lost on scale change");
        triangle(0x80);
        check(display()[32 * width + 64] == 0xff000080 && !active() && drawn == 2, "compute fallback failed");
        std::printf("Metal hardware passed at %ux, restored state and switched to 1x\n", scale);
        return 0;
    }
    check(warmup || mode == "immediate" || mode == "budget" || mode == "readback" || mode == "letters", "unknown test mode");
    init();
    check(gpu::mode() == gpu::Mode::primary, "primary GPU unavailable");
    check(gpu::scale() == 1 && ps2::video_scale() == 1, "expected 1x at startup");
    triangle(0x80);
    const auto native = display();
    check(gpu::scale() == 1, "unexpected startup scale change");
    if (mode == "letters") check(!gpu::letters_loaded(), "premature HD text allocation");
    check(native[32 * width + 64] == 0xff000080 && native.back() == 0xff000000, "missing native triangle");

    if (mode == "budget" || mode == "readback") {
        check(change(native, scale, 1, false) == native, "refused scale change lost pixels");
        triangle(0xff);
        check(display()[32 * width + 64] == 0xff0000ff, "drawing stopped after refusal");
        if (mode == "budget")
            std::printf("Metal budget passed at 32 MiB, %ux launch and live requests fell back to 1x with pixels intact\n", scale);
        else
            std::printf("Metal readback passed, failed %ux switch kept the 1x picture and drawing resumed\n", scale);
        return 0;
    }

    if (mode == "pipeline") {
        check(change(native, scale, 1, true) == native, "partial shader build lost the picture");
        triangle(0x80);  // clears VRAM, then draws with the original programs
        check(display() == native, "original programs failed after refusing the switch");
    }
    // After the simulated failure the target already completed its warmup.
    const auto enlarged = change(native, scale, scale, warmup && mode != "pipeline");
    if (mode == "letters") {
        const auto expected = std::getenv("PS2_TEST_EXPECT_LETTERS");
        check(expected && gpu::letters_loaded() == (*expected == '1'), "wrong HD text fallback");
    }
    triangle(0xff);
    const auto detailed = display();
    check(gpu::scale() == scale, "unexpected scale change while redrawing");
    if (!warmup) {
        // Reproduce the 13 colour strips kept for FFX's in-game pause.
        constexpr std::uint64_t buffer = 8ull << 16;  // PSMCT32, 512 pixels per row
        constexpr std::uint64_t rectangle = 512ull | (32ull << 32);
        for (std::uint64_t y = 0; y < 416; y += 32)
            gpu::capture_download(buffer, y << 16, rectangle);
    }
    const auto restored = change(detailed, 1, 1, warmup);
    unsigned mixed = 0;
    for (unsigned y = 0; y < height; ++y) {
        for (unsigned x = 0; x < width; ++x) {
            const auto i = y * width + x;
            const auto j = scale * y * (scale * width) + scale * x;
            // The GS resolve step keeps sample zero on the way back to 1x.
            check(restored[i] == detailed[j], "return to 1x lost pixels");
            unsigned red = 0;
            for (unsigned sample = 0; sample < scale * scale; ++sample) {
                const auto k = j + (sample / scale) * (width * scale) + sample % scale;
                check(enlarged[k] == native[i], "switch to higher scale lost pixels");
                check(detailed[k] == 0xff000000 || detailed[k] == 0xff0000ff, "unexpected interpolated colour");
                red += detailed[k] == 0xff0000ff;
            }
            if (red && red < scale * scale && x > 32 && y > 16 && x + 2 * y >= 253 && x + 2 * y <= 259) ++mixed;
        }
    }
    check(mixed >= 64, "too few distinct subpixels along the slanted edge");
    const auto original = edge_steps(native, 1), steps = edge_steps(detailed, scale);
    check(edge_steps(enlarged, scale) == original && steps == original * scale, "wrong diagonal step count");
    std::printf("Metal %s passed, 256x128 -> %ux%u -> 256x128, %u mixed edge pixels, %u -> %u diagonal steps\n",
                argv[1], width * scale, height * scale, mixed, original, steps);
}
