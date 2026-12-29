#pragma once

#include "ps2/aspect.hpp"
#include <bit>
#include <cstdint>
#include <string_view>

namespace ffx::camera {
using ps2::aspect::Lens;
using Word = std::uint32_t;

// The upstream edition rules give us the horizontal camera slots. Check
// the user's loaded program as well before touching the adjacent field.
// Read only the lens setup and its setter, once, before the CPU starts.
template<class Read>
Lens verify(std::string_view disc, Read word) {
    const bool international = disc == "SLPS_250.88";
    const bool european = disc.size() == 11 && disc.starts_with("SCES_504.9") &&
                          disc.back() >= '0' && disc.back() <= '4';
    if (!international && !european) return {};
    const Word setup = international ? 0x1A5854 : 0x1A5974;
    const Word setter = international ? 0x1AAB90 : 0x1AACB0;
    const Word first = international ? 0x313F80 : 0x314300;
    // These settings pair the same wide X with a 4:3 output. Derive Y
    // from the original lens each time, never from an already expanded Y.
    const auto bits = [](float value) { return std::bit_cast<Word>(value); };
    const Lens lens{first, 448,
        {bits(0.8f), bits(8.f * 21 / 260), bits(8.f * 35 / 390)},
        {bits(14.f / 15), bits(7.f / 10), bits(7.f / 9)}};
    // A pair of floats materialized with LUI/ORI/MTC1 in the X and Y
    // argument registers, followed by a call to the matching setter.
    const auto loads = [&](Word at, Word reg, Word value) {
        const auto high = word(at), low = word(at + 4), move = word(at + 8);
        return (high >> 16) == ((15u << 10) | 1u) &&
               (low >> 16) == ((13u << 10) | (1u << 5) | 1u) &&
               move == ((17u << 26) | (4u << 21) | (1u << 16) | (reg << 11)) &&
               ((high << 16) | (low & 0xffffu)) == value;
    };
    if (!loads(setup, 13, lens.horizontal[0]) || !loads(setup + 16, 14, lens.vertical[0]) ||
        word(setup + 52) != ((3u << 26) | (setter >> 2))) return {};
    // Check the record stride, base address and paired SWC1 stores to
    // offsets 16 and 20 from the same record pointer.
    const auto stride = word(setter + 16), high = word(setter + 32), low = word(setter + 40);
    if ((stride >> 16) != ((9u << 10) | 2u) || (stride & 0xffffu) != lens.stride ||
        (high >> 16) != ((15u << 10) | 3u) || (low >> 16) != ((9u << 10) | (3u << 5) | 3u) ||
        (high << 16) + Word(std::int16_t(low)) + 16u != first) return {};
    const auto store = [](Word f, Word offset) {
        return (57u << 26) | (2u << 21) | (f << 16) | offset;
    };
    if (word(setter + 76) != store(13, 16) || word(setter + 84) != store(14, 20)) return {};
    return lens;
}
} // namespace ffx::camera
