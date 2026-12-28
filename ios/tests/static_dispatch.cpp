// A battle overlay only partially occupies its first aligned code unit. The
// game can reuse one part as data while calls into the rest must still work.
#include "ps2/ee_live.hpp"
#include "ps2/generated.hpp"
#include <array>
#include <cassert>

namespace ps2 { bool has_exact_code(std::uint32_t); }

int main() {
    constexpr std::uint32_t base = 0x100040, bytes = 1024, offset = 320;
    std::array<std::uint32_t, bytes / 2> checks{};
    std::array<std::uint16_t, 512> entries{};
    for (unsigned i = 0; i < bytes / 4; ++i) {
        checks[2 * i] = 4 * i;
        checks[2 * i + 1] = i + 12;
        std::memcpy(ps2::g_ram + base + 4 * i, &checks[2 * i + 1], 4);
    }
    for (unsigned entry : {offset - 32, offset, 640u}) entries[(entry + 64) / 4] = 1;
    const ps2::UnitInfo unit{0u - 64u, 2048, nullptr, entries.data()};
    const ps2::ModuleInfo module{"synthetic", base, bytes, checks.data(), bytes / 4, &unit, 1};
    ps2::add_modules_ranked(&module, 1, 1);
    assert(ps2::has_exact_code(base + 640));
    ps2::g_ram[base + offset] ^= 0x80;
    assert(!ps2::has_exact_code(base + 640));
    assert(ps2::ee::live::translate_missing(base + 640));
    assert(ps2::has_exact_code(base + 640));
    assert(!ps2::has_exact_code(base + offset));
    assert(!ps2::has_exact_code(base + offset - 32));
    assert(!ps2::ee::live::translate_missing(base + offset));
    assert(!ps2::ee::live::translate_missing(0xfffffffcu));
}
