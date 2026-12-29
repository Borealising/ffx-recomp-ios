#include "gs/gpu/spatial_glyphs.hpp"

#include <array>
#include <cassert>
#include <limits>

using namespace ps2::gs::gpu::spatial;

int main() {
    using Word = std::uint32_t;
    constexpr unsigned stride = 28, state = 40;
    std::array<Word, stride * 5> prims{};
    std::array<Word, state * 3> setups{};
    auto *ink = setups.data() + state, *edge = ink + state;
    const auto pair = [](unsigned lo, unsigned hi) { return lo | (hi << 16); };
    const auto bits = [](float x) { return std::bit_cast<Word>(x); };
    setups[24] = ~0u;
    ink[0] = 0x685A;
    ink[7] = 0x05044007;
    ink[9] = 128;
    ink[10] = pair(0, 31);
    ink[11] = pair(0, 23);
    ink[15] = 4 | (4 << 8);
    ink[24] = 0x10000010u;
    std::copy_n(ink, state, edge);
    edge[24] = 0x20000020u;

    // A backdrop, a pair of overlapping text layers, an unrelated draw
    // between them, and a zero-size border copy removed by place_letters.
    auto *first = prims.data() + stride, *other = first + stride, *last = other + stride;
    prims[3] = pair(31, 23);
    first[0] = 1;
    first[1] = 0x101;
    first[2] = pair(3, 4);
    first[3] = pair(10, 9);
    first[4] = bits(2.5f);
    first[5] = bits(3.5f);
    first[6] = bits(8);
    first[7] = bits(6);
    first[13] = 0x80808080u;
    first[15] = bits(2 * 16);
    first[16] = bits(1 * 16);
    first[18] = bits(10 * 16);
    first[19] = bits(7 * 16);
    other[2] = pair(11, 0);
    other[3] = pair(20, 11);
    std::copy_n(first, stride, last);
    last[0] = 2;
    last[13] = 0x408090A0u;
    std::copy_n(first, stride, last + stride);
    last[stride + 6] = 0;

    // The decoded sheet is shorter than its power-of-two GS texture.
    auto atlas = std::make_shared<Atlas>(Atlas{64, 49, std::vector<Word>(64 * 49)});
    auto lookup = [&](Word packed) -> Sheet {
        return packed == 0x10000010u || packed == 0x20000020u ? atlas : nullptr;
    };
    Text text;
    std::vector<unsigned> selected;
    const auto run = [&](unsigned count = 5, unsigned width = 32) {
        return selectGlyphs(prims.data(), count, stride, setups.data(), 3, state, width, 24, lookup, text, selected);
    };
    assert(run());
    assert(text.width == 32 && text.height == 24 && text.glyphs.size() == 2);
    assert((selected == std::vector<unsigned>{1, 3}));
    for (const auto &g : text.glyphs) {
        assert(g.sheet == atlas && g.x0 == 3 && g.x1 == 11 && g.y0 == 4 && g.y1 == 10);
        assert(g.u0 == 8 && g.u1 == 40 && g.v0 == 4 && g.v1 == 28);
    }
    assert(text.glyphs[1].rgba == 0x408090A0u);

    // Moving a later object one pixel into the earlier ink invalidates
    // the entire selection. Nothing from a prior frame may survive.
    other[2] = pair(10, 0);
    assert(!run());
    assert(text.glyphs.empty() && selected.empty() && !text.width && !text.height);
    // The intersection falls beyond the visible edge of this display.
    // Reordering it would still change pixels in the console framebuffer.
    assert(!run(3, 7));
    other[2] = pair(11, 0);
    assert(run(3, 7));
    ink[10] = pair(5, 8);
    ink[11] = pair(6, 7);
    assert(run(2, 7));
    const auto clipped = text.glyphs.front();
    assert(clipped.x0 == 5 && clipped.x1 == 7 && clipped.y0 == 6 && clipped.y1 == 8);
    assert(clipped.u0 == 16 && clipped.u1 == 24 && clipped.v0 == 12 && clipped.v1 == 20);
    ink[10] = edge[10];
    ink[11] = edge[11];
    first[4] = bits(2);
    first[2] = pair(2, 4);
    assert(run(2) && text.glyphs.front().u0 == 6 && text.glyphs.front().u1 == 38);

    // A missing or stale sheet, unsupported setup or bad coordinate must
    // not separate a partially validated text run from the world.
    const auto invalid = [&](Word &field, Word value) {
        const Word original = field;
        field = value;
        assert(!run() && text.glyphs.empty() && selected.empty());
        field = original;
    };
    invalid(last[0], 3);
    // Widescreen uses fractional, already-squeezed coverage. The integer
    // scissor clips the left/top and the UV sample offset scales only in X.
    last[1] = 0x901;
    assert(run());
    const auto wide = text.glyphs.back();
    assert(wide.x0 == 3 && wide.y0 == 4 && wide.x1 == 10.5f && wide.y1 == 9.5f);
    assert(wide.u0 == 8.5f && wide.u1 == 38.5f && wide.v0 == 4 && wide.v1 == 26);
    last[1] = 0x4901;
    assert(run());
    const auto ten = text.glyphs.back();
    assert(ten.x0 == wide.x0 && ten.x1 == wide.x1 && ten.v0 == wide.v0 && ten.v1 == wide.v1);
    assert(std::abs(ten.u0 - 25.0f / 3) < 1e-5f && std::abs(ten.u1 - 115.0f / 3) < 1e-5f);
    // Quantized 16:10 glyph widths can slightly overhang the left edge
    // of the atlas. Retain that endpoint so sampling stays aligned.
    last[4] = bits(3);
    last[15] = bits(8);
    last[18] = bits(166);
    assert(run() && text.glyphs.back().u0 < 0 && text.glyphs.back().u0 >= Glyph::leftLimit);
    invalid(last[18], bits(168));
    last[4] = bits(2.5f);
    last[15] = bits(2 * 16);
    last[18] = bits(10 * 16);
    last[1] = 0x101;
    invalid(last[1], 0x4101);  // kTen without kFine
    invalid(last[1], 0x1901);  // kOpen
    invalid(last[1], 0x2901);  // kLow
    invalid(last[1], 0x8901);  // kPage
    invalid(last[4], bits(std::numeric_limits<float>::quiet_NaN()));
    invalid(last[18], bits(4096));
    invalid(last[19], bits(16 * 16));
    // Battle letters can carry the inactive IIP and ZTST fields together.
    edge[0] |= 1u;
    edge[7] |= 0x100u;
    assert(run() && selected.size() == 2);
    invalid(edge[0], edge[0] | 128u);
    invalid(edge[7], edge[7] ^ 0x200u);
    invalid(edge[7], edge[7] ^ 0x10000000u);
    invalid(edge[0], edge[0] | 512u);
    invalid(edge[4], 0xFF);
    invalid(edge[7], edge[7] ^ 0x1000);
    invalid(edge[8], 1);
    invalid(edge[15], 31);
    invalid(edge[24], 0x20000021u);
    invalid(edge[24], 0x30000020u);
    assert(!run(1) && !run(0) && !run(5, 0));
    assert(!selectGlyphs(nullptr, 1, stride, setups.data(), 3, state, 32, 24, lookup, text, selected));
    atlas->pixels.pop_back();
    assert(!run());
}
