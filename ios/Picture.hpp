#pragma once

#include <cstdint>

namespace ffx::picture {
constexpr std::uint64_t MiB = 1ull << 20;
constexpr unsigned highestScale = 5;

// VRAM, the two display fields plus scratch copy, and readback. A switch
// allocates a complete replacement while the previous set is still valid.
constexpr std::uint64_t renderBytes(unsigned scale) { return 16 * MiB * scale * scale; }
constexpr std::uint64_t bindingBytes(unsigned scale) { return renderBytes(scale) / 2; }

// Budget for caches, temporary state copies and the live render buffers.
// The Metal working set is a recommendation. The runtime still checks each
// allocation and device limit, including the actual wgpu binding limit.
constexpr std::uint64_t room(unsigned scale, bool launching) {
    return (launching ? 512 : 256) * MiB + 2 * renderBytes(scale);
}
// The experimental renderer owns a separate pool of render targets and
// staging buffers. Reserve that headroom before opting in for this launch.
constexpr bool canTryHardware(unsigned selection, int textStyle, std::uint64_t freeBytes) {
    return selection >= 1 && selection <= 4 && textStyle == 0 &&
           freeBytes >= room(selection, true) + 320 * MiB;
}
constexpr unsigned ceiling(std::uint64_t bindingLimit, std::uint64_t workingSet) {
    unsigned result = 1;
    for (unsigned scale = 2; scale <= highestScale; ++scale) {
        if (bindingLimit < bindingBytes(scale)) break;
        if (scale > 2 && workingSet < room(scale, true)) break;
        result = scale;
    }
    return result;
}

// The numeric values are stored on disk. Preserve the 0.0.2 preference
// until the player explicitly chooses a different upscaler.
enum class Upscaler { crisp, nearest, bilinear, bicubic, sharp, metalFX };
constexpr Upscaler restore(std::int64_t saved, bool oldSharp, bool supportsMetalFX) {
    if (saved < 0 || saved > int(Upscaler::metalFX)) return oldSharp ? Upscaler::sharp : Upscaler::crisp;
    if (saved == int(Upscaler::metalFX) && !supportsMetalFX) return Upscaler::bilinear;
    return Upscaler(saved);
}
constexpr bool smoothEdges(Upscaler mode, bool preferred) {
    return mode == Upscaler::metalFX || (mode != Upscaler::nearest && preferred);
}
constexpr unsigned filterMask(Upscaler mode, bool smooth) {
    const unsigned aa = smoothEdges(mode, smooth) ? 1u : 0u;
    switch (mode) {
        case Upscaler::nearest: return 32u;
        case Upscaler::bilinear: return 2u | aa;
        case Upscaler::bicubic: return 64u | 4u | aa;
        case Upscaler::sharp: return 4u | aa;
        // Bilinear + AA also works as a complete fallback if the host
        // cannot enlarge this particular frame with MetalFX.
        case Upscaler::metalFX: return 128u | 2u | aa;
        case Upscaler::crisp: return aa;
    }
    return aa;
}

// Auto starts conservatively. The extra two levels remain manual choices.
constexpr unsigned autoLimit(unsigned supported, bool tablet) {
    return tablet && supported >= 5 ? 3 : supported >= 2 ? 2 : 1;
}

// One observation per second of active play. Ignore isolated loads, shader
// preparation and scene transitions. Allow one trial back up to each level
// after a minute at full speed, then stop retrying it for this session.
struct AdaptiveScale {
    enum class Heat { cool, warm, serious, critical };
    unsigned settling = 5, slow = 0, severe = 0, healthy = 0, tried = 0;
    constexpr void resetWindow() {
        settling = 5;
        slow = severe = healthy = 0;
    }
    constexpr unsigned next(unsigned current, unsigned limit, double speed, Heat heat) {
        if (heat == Heat::critical) {
            resetWindow();
            return 1;
        }
        if (settling) {
            --settling;
            return current;
        }
        const bool hot = heat == Heat::serious;
        slow = hot || speed < 94 ? slow + 1 : 0;
        // A sustained fall below 85% is audible even with time stretching.
        // Respond sooner, while still ignoring a single loading hitch.
        severe = speed < 85 ? severe + 1 : 0;
        healthy = heat == Heat::cool && speed >= 98 ? healthy + 1 : 0;
        if ((severe >= 2 || slow >= 4) && current > 1) {
            resetWindow();
            return current - 1;
        }
        if (healthy >= 60 && current < limit && !(tried & (1u << current))) {
            tried |= 1u << current;
            resetWindow();
            return current + 1;
        }
        return current;
    }
};

// Sample on the UI thread. Pauses reset the clock so the next reading
// includes only active play. Keep the last complete value for the menu.
struct Meter {
    double start{}, speed{}, hz{};
    std::uint64_t elapsed{}, frames{};
    bool ready{};

    constexpr bool sample(double now, std::uint64_t ns, std::uint64_t count) {
        const double seconds = now - start;
        const bool valid = ready && seconds >= 0 && ns >= elapsed && count >= frames;
        if (valid && seconds < 1.0) return false;
        if (valid) {
            speed = double(ns - elapsed) / 1e7 / seconds;
            hz = double(count - frames) / seconds;
        }
        start = now;
        elapsed = ns;
        frames = count;
        ready = true;
        return valid;
    }
};
} // namespace ffx::picture
