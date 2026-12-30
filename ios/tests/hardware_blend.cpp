// Exercise the actual Metal hardware shader with generated 8-bit colours, without a game.
#include "gs/gs.hpp"
#include "gs/gpu/gpu.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace ps2::gs::gpu {
bool hardware_counts(std::uint64_t &shapes, std::uint64_t &drawn, std::uint64_t &fallbacks);
}

namespace {
using namespace ps2::gs;
constexpr unsigned width = 256, stride = width / 64;
constexpr std::array sources{0, 1, 7, 63, 128, 137, 231, 254};
constexpr std::array factors{1, 17, 32, 64, 79, 95, 127, 128};
constexpr std::array modes{0x44, 0x01, 0x84, 0x81};
constexpr unsigned height = 2 * sources.size() * factors.size() * modes.size();

void check(bool ok, const char *message) {
    if (ok) return;
    std::fprintf(stderr, "Hardware blend test failed: %s\n", message);
    std::exit(1);
}

int reference(int mode, int s, int d, int factor) {
    const int delta = mode == 0x44 || mode == 0x84 ? s - d : d - s;
    const int base = mode == 0x44 ? d : mode == 0x01 ? s : 0;
    return std::clamp(base + ((delta * factor) >> 7), 0, 255);
}
}  // namespace

int main() {
    init();
    check(gpu::mode() == gpu::Mode::primary && gpu::scale() == 2, "expected 2x Metal");
    std::vector<std::uint32_t> pixels(kMemorySize / 4), palette(512);
    for (unsigned y = 0; y < height; ++y)
        for (unsigned x = 0; x < width; ++x)
            pixels[address32(0, stride, x, y) / 4] = x * 0x010101u;
    gpu::write_state(pixels, 1, palette);

    State state{};
    state.prim = 6 | 64;  // blended sprite
    state.prmodecont = state.colclamp = 1;
    auto &ctx = state.ctx[0];
    ctx.frame = std::uint64_t{stride} << 16;
    ctx.scissor = ((width - 1ull) << 16) | ((height - 1ull) << 48);
    ctx.zbuf = 0x100ull | (1ull << 24) | (1ull << 32);
    ctx.test = 3ull << 16;  // always pass, no depth write

    // Each row covers every possible destination. Exercise both source alpha and FIX.
    const auto rows = [](auto visit) {
        unsigned y = 0;
        for (bool fixed : {false, true})
            for (int mode : modes)
                for (int factor : factors)
                    for (int s : sources)
                        visit(y++, fixed, mode, factor, std::array{s, 255 - s, (s * 17 + 13) & 255});
    };
    rows([&](unsigned y, bool fixed, int mode, int factor, auto rgb) {
        ctx.alpha = mode;
        if (fixed) ctx.alpha |= 0x20ull | (static_cast<std::uint64_t>(factor) << 32);
        Vertex v[2]{};
        v[0].y = y * 16;
        v[1].x = width * 16;
        v[1].y = (y + 1) * 16;
        v[1].r = rgb[0];
        v[1].g = rgb[1];
        v[1].b = rgb[2];
        v[1].a = fixed ? 73 : factor;
        ++g_setup_generation;
        gpu::draw(state, v, 2);
    });
    std::uint32_t scale = 0;
    gpu::read_state(pixels, scale, palette);
    std::uint64_t shapes = 0, drawn = 0, fallbacks = 0;
    check(gpu::hardware_counts(shapes, drawn, fallbacks) && shapes == height && drawn == height && !fallbacks,
          "not all sprites went through the hardware shader");
    check(scale == 2 && pixels.size() == kMemorySize, "wrong scaled memory size");

    unsigned differences = 0, samples = 0;
    rows([&](unsigned y, bool fixed, int mode, int factor, auto rgb) {
        for (unsigned x = 0; x < width; ++x) {
            const auto base = address32(0, stride, x, y) / 4 * scale * scale;
            for (unsigned i = 0; i < scale * scale; ++i) {
                const auto pixel = pixels[base + i];
                check(int(pixel >> 24) == (fixed ? 73 : factor), "stored alpha changed");
                for (unsigned c = 0; c < 3; ++c) {
                    const int actual = (pixel >> (8 * c)) & 255;
                    const int error = std::abs(actual - reference(mode, rgb[c], x, factor));
                    check(error <= 1, "RGB error exceeds one level");
                    differences += error != 0;
                    ++samples;
                }
            }
        }
    });
    // The fractional correction can still miss one level where a near-black source clamps.
    // Rounding the source to a whole level before blending misses over 10% of these values.
    check(differences * 20 < samples, "source rounded before blending");
    std::printf("Metal hardware blend passed at %ux, %u of %u channels differed by one level\n",
                scale, differences, samples);
}
