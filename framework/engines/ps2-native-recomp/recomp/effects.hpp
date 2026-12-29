#pragma once

#include "eerecomp_gen.hpp"

#include <cstring>
#include <functional>
#include <span>

namespace ps2::ee::live {
// code_stretches stops after the last nonzero word. A final jr ra still
// needs the following instruction, even when it is a zero (NOP).
inline bool effect_delay_slot(std::span<const std::uint8_t> image, std::size_t end) {
    if ((end & 3u) || end < 4 || end > image.size() || image.size() - end < 4) return false;
    std::uint32_t words[2];
    std::memcpy(words, image.data() + end - 4, sizeof words);
    return words[0] == 0x03E00008u && words[1] == 0;
}

using EffectVisitor = std::function<void(const recomp::LiveRequest &, const std::vector<std::uint32_t> &)>;
std::size_t scan_effects(const EffectVisitor &visit);
}
