#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>

// Host-side checks shared by the live hardware renderer and its CPU-only tests.
namespace ps2::gs::gpu::hw::check {

// Saved VRAM stores scale² adjacent samples per GS word, up to the desktop 8x limit.
constexpr bool state_layout(std::size_t count, std::uint32_t samples) {
    for (unsigned scale = 1; scale <= 8; ++scale)
        if (samples == scale * scale) return count == (1u << 20) * samples;
    return false;
}

struct AlphaBounds {
    std::uint8_t lo = 255, hi = 0;
};

inline AlphaBounds alpha_bounds(const std::uint32_t *data, std::size_t count) {
    AlphaBounds bounds;
    for (std::size_t i = 0; i < count; ++i) {
        const auto alpha = static_cast<std::uint8_t>(data[i] >> 24);
        bounds.lo = std::min(bounds.lo, alpha);
        bounds.hi = std::max(bounds.hi, alpha);
    }
    return bounds;
}

// These setups follow gs.wgsl SOFT_EDGE_Z. A colour write at a faint edge must not occlude the sky behind it.
constexpr bool soft_depth(std::uint32_t flags, std::uint32_t modes, std::uint32_t aref) {
    return (flags & (8u | 32u | 64u | 512u)) == (8u | 64u | 512u) && aref <= 16 &&
           (modes & 6u) == 6u && ((modes >> 12) & 255u) == 0x44u;
}

// The shader expands 16-bit colours, including indexed 16-bit palettes, with TEXA.
// AEM may force zero but cannot increase the upper bound. Other formats need a memory or CLUT proof.
constexpr int format_alpha_max(std::uint32_t psm, std::uint32_t cpsm, std::uint32_t texa) {
    switch (psm) {
    case 0x01: case 0x31: return texa & 255u;
    case 0x13: case 0x14: case 0x1B: case 0x24: case 0x2C:
        if (cpsm <= 1u) return -1;
        [[fallthrough]];
    case 0x02: case 0x0A: case 0x32: case 0x3A:
        return std::max(texa & 255u, (texa >> 8) & 255u);
    default: return -1;
    }
}

// Largest vertex alpha for which the GS factor As / 128 fits normalized blending.
// Use 255 for an unknown texture maximum. A negative result rejects even transparent vertices.
constexpr int alpha_limit(std::uint32_t flags, std::uint32_t modes, std::uint32_t aref, int texture_max) {
    // Only a failed alpha test that suppresses colour can prove the factor is bounded.
    if ((flags & 64u) && !(modes & (1u << 4))) {
        const auto test = modes & 7u;
        if (test == 0 || (test == 2 && aref <= 129) || ((test == 3 || test == 4) && aref <= 128)) return 255;
    }
    if ((flags & (2u | 8192u)) != (2u | 8192u)) return 128;
    switch ((modes >> 20) & 3u) {
    case 0: return texture_max == 0 ? 255 : std::min(255, (129 * 128 - 1) / texture_max);  // (At * Av) >> 7
    case 2: return 128 - texture_max;  // At + Av
    default: return texture_max <= 128 ? 255 : -1;  // At
    }
}

constexpr bool alpha_safe(const std::uint32_t *prim, int limit) {
    if (limit >= 255) return true;
    const int a1 = static_cast<int>(prim[13] >> 24);
    if (prim[1] & 3u) return a1 <= limit;  // both sprite triangles use the second vertex
    const int a0 = static_cast<int>(prim[12] >> 24), a2 = static_cast<int>(prim[14] >> 24);
    // As in alpha_outcome, allow one level for interpolation around the edges of a non-flat triangle.
    return std::max({a0, a1, a2}) + (a0 != a1 || a2 != a1) <= limit;
}

}  // namespace ps2::gs::gpu::hw::check
