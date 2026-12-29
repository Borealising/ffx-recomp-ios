#pragma once
#include "spatial_text.hpp"

#include <algorithm>
#include <bit>
#include <cmath>
#include <cstddef>
#include <utility>

namespace ps2::gs::gpu::spatial {

// Inspect the final, rewritten primitive records. Lookup verifies a live HD
// letter allocation, including the setups cloned for borders and shadows.
// The caller separately checks framebuffer, batch and snapshot eligibility.
template<class Lookup>
bool selectGlyphs(const std::uint32_t *prims, unsigned count, unsigned stride,
                  const std::uint32_t *setups, unsigned setupCount, unsigned setupStride,
                  unsigned width, unsigned height, Lookup lookup, Text &text,
                  std::vector<unsigned> &indices) {
    const auto reject = [&] {
        text.width = text.height = 0;
        text.glyphs.clear();
        indices.clear();
        return false;
    };
    reject();
    // The raster tile lists hold 16-bit primitive indices.
    if (!prims || !setups || !count || count > 65536 || !setupCount || stride < 20 || setupStride < 25 ||
        !width || !height || width > 2048 || height > 2048) return false;

    const auto number = [](std::uint32_t bits) { return std::bit_cast<float>(bits); };
    unsigned comparisons = 0;
    for (unsigned i = 0; i < count; ++i) {
        const auto *p = prims + std::size_t(i) * stride;
        if (p[0] >= setupCount) return reject();
        const auto *w = setups + std::size_t(p[0]) * setupStride;
        if ((p[1] & 255u) == 1 && (number(p[6]) == 0 || number(p[7]) == 0)) continue;  // removed border copies
        const unsigned left = p[2] & 65535, top = p[2] >> 16;
        const unsigned right = (p[3] & 65535) + 1, bottom = (p[3] >> 16) + 1;
        if (left >= right || top >= bottom) continue;

        const unsigned shift = (w[24] >> 28) & 7;
        if (w[24] == 0xFFFFFFFFu || shift == 0 || left >= width || top >= height) {
            // Moving a glyph past even one possibly overlapping later draw
            // can put it in front of a cursor or fade. Compare full GS
            // bounds since the game can also read the offscreen pixels.
            if (indices.size() > 65536u - comparisons) return reject();
            comparisons += unsigned(indices.size());
            for (unsigned j : indices) {
                const auto *earlier = prims + std::size_t(j) * stride;
                if (left <= (earlier[3] & 65535) && top <= (earlier[3] >> 16) &&
                    right > (earlier[2] & 65535) && bottom > (earlier[2] >> 16)) return reject();
            }
            continue;
        }

        // Only the observed FFX sprite state. Modulate by vertex 1 RGBA
        // divided by 128, discard zero alpha, blend (Cs-Cd)*As/128+Cd.
        // No depth or destination test, fog, scan mask or color write mask.
        // Sprite shading always reads vertex 1, so IIP is inactive.
        // With ZTE clear the observed ALWAYS and NEVER depth modes agree.
        const bool fine = p[1] == 0x901u || p[1] == 0x4901u;
        if ((shift != 1 && shift != 2) || (!fine && p[1] != 0x101u) || (w[0] & ~1u) != 0x685Au ||
            (w[7] & ~0x100u) != 0x05044007u || w[4] || w[8] || w[9] != 128 || (p[13] >> 24) > 128)
            return reject();
        Sheet sheet = lookup(w[24]);
        const unsigned tw = w[15] & 255, th = w[15] >> 8;
        if (!sheet || tw > 10 || th > 10 || sheet->width != (4u << tw) ||
            !sheet->height || sheet->height > (4u << th) + 1 ||
            sheet->pixels.size() != std::size_t(sheet->width) * sheet->height) return reject();

        // gs.wgsl shade_at uses integer console coverage except for fine
        // sprites, already repositioned for widescreen. Their fine_pixel
        // coverage is continuous and the horizontal sample offset shrinks
        // by the same 3/4 (16:9) or 5/6 (16:10) as the HUD.
        const float x = number(p[4]), y = number(p[5]), dx = number(p[6]), dy = number(p[7]);
        if (!(dx > 0 && dy > 0 && std::isfinite(x) && std::isfinite(y) &&
              std::isfinite(x + dx) && std::isfinite(y + dy))) return reject();
        const auto edge = [fine](float v) { return fine ? v : std::ceil(v); };
        const float halfX = !fine ? 0.5f : (p[1] == 0x4901u ? 5.0f / 12.0f : 0.375f);
        Glyph g;
        g.x0 = std::max({float(left), float(w[10] & 65535), edge(x)});
        g.y0 = std::max({float(top), float(w[11] & 65535), edge(y)});
        g.x1 = std::min({float(width), float(right), float((w[10] >> 16) + 1), edge(x + dx)});
        g.y1 = std::min({float(height), float(bottom), float((w[11] >> 16) + 1), edge(y + dy)});
        if (g.x1 <= g.x0 || g.y1 <= g.y0) return reject();

        // Fixed UVs are in sixteenths of a GS texel. Both packed HD
        // scales resolve to a 4x atlas for the final native pass.
        const auto uv = [](float a, float b, float t) { return (a + (b - a) * t) * 0.25f; };
        g.u0 = uv(number(p[15]), number(p[18]), (g.x0 - halfX - x) / dx);
        g.v0 = uv(number(p[16]), number(p[19]), (g.y0 - 0.5f - y) / dy);
        g.u1 = uv(number(p[15]), number(p[18]), (g.x1 - halfX - x) / dx);
        g.v1 = uv(number(p[16]), number(p[19]), (g.y1 - 0.5f - y) / dy);
        if (!(g.u0 >= (fine ? Glyph::leftLimit : 0.f) && g.u1 > 0 && g.u1 > g.u0 && g.u1 <= sheet->width &&
              g.v0 >= 0 && g.v1 > g.v0 && g.v1 <= sheet->height)) return reject();
        g.rgba = p[13];
        g.sheet = std::move(sheet);
        text.glyphs.push_back(std::move(g));
        indices.push_back(i);
    }
    if (indices.empty()) return false;
    text.width = width;
    text.height = height;
    return true;
}

} // namespace ps2::gs::gpu::spatial
