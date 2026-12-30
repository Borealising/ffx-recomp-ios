// Render into the GS at 3x or 4x, then sample the result in a second framebuffer.
// Run once with PS2_GPU_ZOOM=0 (reference), then with it enabled (compare).
// This uses the compute renderer on either Metal or Vulkan, without a game.
#include "gs/gs.hpp"
#include "gs/gpu/gpu.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <iterator>
#include <string_view>
#include <vector>

namespace ps2::gs::gpu {
std::uint64_t zoom_dispatches();
}

namespace {
using namespace ps2::gs;
using Pixels = std::vector<std::uint32_t>;
constexpr unsigned width = 128, height = 64;
constexpr unsigned source = 0x800, stride = 3;  // nonzero base, one page of padding per row
constexpr gpu::DisplaySource screen{0, 2, PSMCT32, 0, 0, width, height, false, {}};

struct Case {
    const char *name;
    unsigned format;
    bool linear, fst, eligible;
    float du, dv, q = 1;
    bool clip = false, edge = false, reversed = false;
};

// Every sprite covers 104 x 52 pixels. Try both a rising and a falling
// texture step, including the upper limit of the shared row cache.
constexpr Case cases[] = {
    {"point 1:1 STQ", PSMCT32, false, false, true, 104, 52},
    {"point clipped STQ", PSMCT24, false, false, true, 108, 54.25f, 0.5f, true},
    {"tent STQ", PSMCT32, true, false, true, 100, 50},
    {"tent clipped STQ", PSMCT24, true, false, true, 102, 54.5f, 2, true},
    {"tent FST", PSMCT32, true, true, true, 107, 50},
    {"tent at texture boundary", PSMCT24, true, true, true, 100, 51, 1, false, true},
    {"point reverse", PSMCT32, false, false, true, 106.5f, 54, 1.5f, true, false, true},
    {"tent reverse", PSMCT24, true, false, true, 99, 53.75f, 1.5f, false, false, true},
    {"mirrored UV fallback", PSMCT32, true, false, false, -101, 50},
    {"point small step fallback", PSMCT24, false, false, false, 103, 51},
    {"point FST fallback", PSMCT32, false, true, false, 104, 52},
    {"point large step fallback", PSMCT24, false, false, false, 110, 52},
    {"linear exact fallback", PSMCT32, true, false, false, 104, 52},
    {"linear small step fallback", PSMCT24, true, false, false, 98, 49},
};

void check(bool ok, const char *why, const char *name = "setup") {
    if (ok) return;
    std::fprintf(stderr, "Zoom test failed (%s): %s\n", name, why);
    std::exit(1);
}

State state(unsigned bp, unsigned bw, unsigned format) {
    State s{};
    s.prmodecont = s.colclamp = 1;
    auto &ctx = s.ctx[0];
    ctx.frame = (bp >> 5) | (std::uint64_t{bw} << 16) | (std::uint64_t{format} << 24);
    ctx.zbuf = 0x100ull | (1ull << 32);
    ctx.test = 3ull << 16;  // always pass, no depth write
    ctx.scissor = ((width - 1ull) << 16) | ((height - 1ull) << 48);
    return s;
}

// Smooth gradients and a hard diagonal exercise both subpixel filtering and
// the actual sample index within each source pixel.
void gradient(unsigned format) {
    auto s = state(source, stride, format);
    s.prim = 3 | 8;  // Gouraud triangles
    const auto corner = [](unsigned x, unsigned y, unsigned blue) {
        Vertex v{};
        v.x = x * 16;
        v.y = y * 16;
        v.r = x ? 248 : 20;
        v.g = y ? 224 : 12;
        v.b = blue;
        v.a = 128;
        v.q = 1;
        return v;
    };
    const Vertex a[]{corner(0, 0, 24), corner(width, 0, 24), corner(0, height, 24)};
    const Vertex b[]{corner(width, 0, 232), corner(width, height, 232), corner(0, height, 232)};
    ++g_setup_generation;
    gpu::draw(s, a, 3);
    gpu::draw(s, b, 3);
    gpu::flush();
}

Pixels render(const Case &c, unsigned scale, bool compare) {
    gpu::write_state(Pixels(kMemorySize / 4), 1, Pixels(512));
    gradient(c.format);
    auto s = state(0, 2, PSMCT32);
    s.prim = 6 | 0x10 | (c.fst ? 0x100 : 0);  // textured sprite
    auto &ctx = s.ctx[0];
    if (c.format == PSMCT24) {
        // Make the synthesized texture alpha observable in RGB too.
        s.prim |= 0x40;
        s.texa = 64;
        ctx.alpha = 0x44;  // (source - destination) * alpha / 128 + destination
    }
    ctx.tex0 = source | (std::uint64_t{stride} << 14) | (std::uint64_t{c.format} << 20) |
               (7ull << 26) | (6ull << 30) | (1ull << 34) | (1ull << 35);  // 128 x 64 RGBA decal
    ctx.tex1 = c.linear ? (3ull << 5) : 0;
    ctx.clamp = 5;  // clamp both axes
    if (c.clip) ctx.scissor = 17ull | (106ull << 16) | (9ull << 32) | (51ull << 48);
    const auto vertex = [&](float x, float y, float u, float v) {
        Vertex p{};
        p.x = static_cast<unsigned>(x * 16);
        p.y = static_cast<unsigned>(y * 16);
        p.z = 256;
        p.r = p.g = p.b = p.a = 128;
        p.q = c.q;
        p.s = u * p.q / width;
        p.t = v * p.q / height;
        p.u = static_cast<unsigned>(u * 16);
        p.v = static_cast<unsigned>(v * 16);
        return p;
    };
    const float u = c.edge ? 0 : 8.5f - std::min(0.0f, c.du), v = c.edge ? 0 : 6.25f;
    Vertex sprite[]{vertex(9.25f, 5.5f, u, v), vertex(113.25f, 57.5f, u + c.du, v + c.dv)};
    if (c.reversed) std::swap(sprite[0], sprite[1]);
    const auto before = gpu::zoom_dispatches();
    ++g_setup_generation;
    gpu::draw(s, sprite, 2);
    Pixels pixels;
    std::uint32_t w = 0, h = 0;
    check(gpu::display(screen, pixels, w, h) && w == width * scale && h == height * scale &&
          pixels.size() == w * h, "incorrect display size", c.name);
    check(gpu::zoom_dispatches() - before == (compare && c.eligible ? 1u : 0u), "wrong shader path", c.name);
    const auto at = [&](unsigned x, unsigned y) { return pixels[(y * w + x) * scale] & 0xffffffu; };
    check(at(30, 18) && at(93, 43) && at(30, 18) != at(93, 43), "missing gradient", c.name);
    check(!at(3, 3) && !at(120, 60) && (at(12, 7) == 0) == c.clip, "padding or scissor changed", c.name);
    if (c.format == PSMCT24) {
        const auto red = at(93, 43) & 255u;
        check(red > 60 && red < 125, "texture alpha did not halve the red gradient", c.name);
    }
    bool subpixel = false;
    for (unsigned x = 26 * scale; x < 92 * scale; x += scale) {
        const auto i = 30 * scale * w + x;
        if ((pixels[i] ^ pixels[i + scale - 1]) & 0xffffffu) subpixel = true;
    }
    check(subpixel, "copy lost the source subpixels", c.name);
    return pixels;
}
}  // namespace

int main(int argc, char **argv) {
    const std::string_view mode = argc == 3 ? argv[1] : "";
    const bool compare = mode == "compare";
    check(compare || mode == "reference", "expected reference|compare and a temporary file path");
    init();
    const char *setting = std::getenv("PS2_SCALE");
    const unsigned scale = setting ? std::atoi(setting) : 0;
    check(gpu::mode() == gpu::Mode::primary && (scale == 3 || scale == 4) && gpu::scale() == scale,
          "expected the requested GPU scale (3x or 4x)");
    auto *file = std::fopen(argv[2], compare ? "rb" : "wbx");
    check(file != nullptr, "could not open temporary reference");
    unsigned maximum = 0;
    for (const auto &c : cases) {
        const auto pixels = render(c, scale, compare);
        if (!compare) {
            check(std::fwrite(pixels.data(), 4, pixels.size(), file) == pixels.size(), "reference write failed", c.name);
            continue;
        }
        Pixels expected(pixels.size());
        check(std::fread(expected.data(), 4, expected.size(), file) == expected.size(), "reference truncated", c.name);
        unsigned delta = 0;
        for (std::size_t i = 0; i < pixels.size(); ++i) {
            for (unsigned shift = 0; shift < 32; shift += 8) {
                const auto a = (expected[i] >> shift) & 255u, b = (pixels[i] >> shift) & 255u;
                delta = std::max(delta, std::max(a, b) - std::min(a, b));
            }
        }
        std::printf("%s: maximum channel difference %u\n", c.name, delta);
        check(delta <= (c.eligible && c.linear ? 1u : 0u), "pixel mismatch", c.name);
        maximum = std::max(maximum, delta);
    }
    if (compare) check(std::fgetc(file) == EOF && std::feof(file), "trailing reference bytes");
    check(std::fclose(file) == 0, "reference close failed");
    if (compare) std::printf("Zoom passed for %zu cases at %ux, maximum channel difference %u\n", std::size(cases), scale, maximum);
    return 0;
}
