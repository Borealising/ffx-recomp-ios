#pragma once

#include "eerecomp_gen.hpp"

#include <functional>

namespace ps2::ee::live {
using EffectVisitor = std::function<void(const recomp::LiveRequest &, const std::vector<std::uint32_t> &)>;
std::size_t scan_effects(const EffectVisitor &visit);
}
