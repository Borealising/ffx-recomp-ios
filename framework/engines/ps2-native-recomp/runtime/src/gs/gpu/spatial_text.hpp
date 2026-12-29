#pragma once
#include <cstdint>
#include <memory>
#include <vector>

namespace ps2::gs::gpu::spatial {
// Resolved HD text only. One packed RGBA8 word per texel, in console
// channel order. Keep each image immutable through GPU completion.
struct Atlas {
    unsigned width{}, height{};
    std::vector<std::uint32_t> pixels;
};
using Sheet = std::shared_ptr<const Atlas>;
struct Glyph {
    // Fine HUD placement may put the first interpolated U just left of
    // the atlas. Both renderers use clamp-to-edge for these letter sheets.
    static constexpr float leftLimit = -1.0f / 16;
    Sheet sheet;
    // Clipped destination in console pixels. Interpolate texel-edge
    // coordinates (in atlas pixels) across this half-open rectangle.
    float x0{}, y0{}, x1{}, y1{};
    float u0{}, v0{}, u1{}, v1{};
    std::uint32_t rgba{};
};
struct Text {
    unsigned width{}, height{};  // console dimensions before scaling
    std::vector<Glyph> glyphs;   // original painter's order
};
} // namespace ps2::gs::gpu::spatial
