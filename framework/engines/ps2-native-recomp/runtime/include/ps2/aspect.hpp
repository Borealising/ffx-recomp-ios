#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <span>

namespace ps2::aspect {
// Hosts that do not request a live camera keep their existing window
// options, including the desktop's stretch and crop modes.
enum class Mode : std::uint32_t { host, original, wide10, wide9, expanded10, expanded9 };
inline std::atomic<Mode> request{Mode::host};
// Emulation thread only. The host can change its request while this
// thread updates the camera, the battle windows and the next GS scene.
inline Mode latched = Mode::host;
// Last fitted image, excluding bars. A resize can change this during pause.
inline std::atomic<std::uint64_t> viewport{};

// Optional paired projection coefficients supplied by a host that can
// verify its game's layout before boot. The original vertical values are
// fixed, so a quick load can restore them even in a different process.
struct Lens {
    std::uint32_t first{}, stride{};
    std::array<std::uint32_t, 3> horizontal{}, vertical{}; // original, 16:9, 16:10

    template<class Cameras>
    bool matches(const Cameras &cameras) const {
        if (!first || cameras.size() != 3) return false;
        for (unsigned i = 0; i < 3; ++i) {
            if (cameras[i].at != first + i * stride) return false;
            for (unsigned j = 0; j < 3; ++j)
                if (cameras[i].is[j] != horizontal[j]) return false;
        }
        return true;
    }
    constexpr bool expandedPair(std::uint32_t x, std::uint32_t y) const {
        return (x == horizontal[1] && y == vertical[1]) || (x == horizontal[2] && y == vertical[2]);
    }
    // Older hosts only know how to restore X. Keep the stock Y in the
    // persisted copy, leaving the live camera and rollback state untouched.
    void resetSavedHeight(std::span<std::uint8_t> ram) const {
        if (!first || !stride || std::uint64_t(first) + 2ull * stride + 8 > ram.size()) return;
        for (unsigned i = 0; i < 3; ++i) {
            auto *slot = ram.data() + first + i * stride;
            std::uint32_t x, y;
            std::memcpy(&x, slot, 4);
            std::memcpy(&y, slot + 4, 4);
            if (expandedPair(x, y)) std::memcpy(slot + 4, &vertical[0], 4);
        }
    }
};
inline Lens lens; // emulation thread, initialized before boot
inline std::atomic<bool> calibrated{false};
inline std::atomic<bool> expanding{false};

constexpr Mode resolve(Mode selected, bool wide, bool ten) {
    if (selected != Mode::host) return selected;
    return !wide ? Mode::original : ten ? Mode::wide10 : Mode::wide9;
}
constexpr bool wideHUD(Mode mode) {
    return mode == Mode::wide10 || mode == Mode::wide9;
}
constexpr bool expanded(Mode mode) {
    return mode == Mode::expanded10 || mode == Mode::expanded9;
}
constexpr Mode fitted(Mode mode) {
    return mode == Mode::expanded10 ? Mode::wide10 : mode == Mode::expanded9 ? Mode::wide9 : mode;
}
constexpr unsigned camera(Mode mode) {
    // Values consumed by the existing edition-specific translation.
    return fitted(mode) == Mode::wide9 ? 1u : fitted(mode) == Mode::wide10 ? 2u : 0u;
}
constexpr float ratio(Mode mode) {
    return mode == Mode::wide9 ? 16.f / 9 : mode == Mode::wide10 ? 16.f / 10 : 4.f / 3;
}
// A page explicitly positioned by the game's widescreen rules can use
// the sides even if it draws no 3D geometry. Ordinary 2D screens cannot.
constexpr Mode forBuffer(Mode selected, bool bars, bool painting, bool page, bool screen2D) {
    if (selected != Mode::host && bars && (painting || (screen2D && !page))) return Mode::original;
    return selected;
}
// Bits 0..19 of a queued scene describe its content. Carry the camera
// alongside them so a menu change cannot get ahead of the drawing queue.
constexpr std::uint32_t encode(Mode mode) { return std::uint32_t(mode) << 20; }
constexpr Mode decode(std::uint32_t scene) { return Mode((scene >> 20) & 7u); }
} // namespace ps2::aspect

namespace ps2::gs {
// Drawing thread only. FBP is the GS FRAME page, in 8192-byte units.
aspect::Mode frame_aspect(std::uint32_t fbp);
}
