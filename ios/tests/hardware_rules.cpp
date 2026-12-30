#include "gs/gpu/hwdraw_check.hpp"

#include <algorithm>
#include <array>
#include <cassert>

using namespace ps2::gs::gpu::hw::check;

int main() {
    constexpr std::size_t words = 1u << 20;
    static_assert(state_layout(words, 1) && state_layout(words * 16, 16) && state_layout(words * 64, 64));
    static_assert(!state_layout(0, 0) && !state_layout(words * 2, 2) && !state_layout(words * 81, 81));
    static_assert(!state_layout(words * 16 - 1, 16) && !state_layout(words * 16 + 1, 16));
    std::array<std::uint32_t, 2048 * 16> page{};
    page.fill(0x40000000);
    page.back() = 0xf1000000;   // a nonzero subsample in the very last word
    page[42] = 0x11ffffff;
    const auto bounds = alpha_bounds(page.data(), page.size());
    assert(bounds.lo == 17 && bounds.hi == 241);

    constexpr unsigned textured = 2u | 8192u;
    constexpr unsigned tested = 64u;
    constexpr unsigned soft = 8u | tested | 512u, source_over = 0x44u << 12;
    static_assert(soft_depth(soft, source_over | 6, 16));
    static_assert(soft_depth(soft, source_over | 7, 0));
    static_assert(!soft_depth(soft | 32, source_over | 6, 16));  // depth masked
    static_assert(!soft_depth(soft, source_over | 6, 17));
    static_assert(!soft_depth(soft, source_over | 5, 0));
    static_assert(!soft_depth(soft, (0x48u << 12) | 7, 0));
    constexpr unsigned decal = 1u << 20;
    static_assert(format_alpha_max(0x01, 0, 0xff40) == 64);
    static_assert(format_alpha_max(0x32, 0, 0x8040) == 128);
    static_assert(format_alpha_max(0x13, 2, 0x4080) == 128);
    static_assert(format_alpha_max(0x24, 10, 0x8040) == 128);
    static_assert(format_alpha_max(0x14, 0, 0x8040) < 0);
    static_assert(format_alpha_max(0x00, 2, 0x8040) < 0);
    // A texture whose alpha is ignored leaves the vertex factor intact.
    static_assert(alpha_limit(0, 0, 0, 255) == 128);
    static_assert(alpha_limit(2, decal, 0, 255) == 128);
    // Only alpha-test failures that skip the colour write restrict the factor.
    static_assert(alpha_limit(tested, 2, 129, 255) == 255);
    static_assert(alpha_limit(tested, 2, 130, 255) == 128);
    static_assert(alpha_limit(tested, 3, 128, 255) == 255);
    static_assert(alpha_limit(tested, 4, 128, 255) == 255);
    static_assert(alpha_limit(tested, 3 | (1 << 4), 128, 255) == 128);
    static_assert(alpha_limit(tested, 3 | (3 << 4), 128, 255) == 128);
    static_assert(alpha_limit(tested, 6, 0, 255) == 128);

    // Verify every 8-bit endpoint against the four integer GS texture functions.
    for (int t = 0; t <= 255; ++t) {
        for (int v = 0; v <= 255; ++v) {
            const int at[] = {std::min(255, (t * v) >> 7), t, std::min(255, t + v), t};
            for (unsigned mode = 0; mode < 4; ++mode)
                assert((v <= alpha_limit(textured, mode << 20, 0, t)) == (at[mode] <= 128));
        }
    }
    std::array<std::uint32_t, 28> prim{};
    prim[12] = prim[13] = prim[14] = 128u << 24;
    assert(alpha_safe(prim.data(), 128));
    prim[12] = 127u << 24;
    assert(!alpha_safe(prim.data(), 128));  // interpolation margin on a varying triangle
    prim[1] = 1;
    assert(alpha_safe(prim.data(), 128));   // a sprite uses the second vertex
    prim[13] = 129u << 24;
    assert(!alpha_safe(prim.data(), 128));
    prim[13] = 0;
    assert(!alpha_safe(prim.data(), alpha_limit(textured, decal, 0, 255)));
}
