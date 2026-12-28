// Link the Mac translation archives with the host scanner and confirm that
// the actual dispatch tables serve each disc image loaded into EE memory.
#include "effects.hpp"
#include "ps2/disc.hpp"
#include <cstdio>

void register_generated_code();
void register_generated_effects();
namespace ps2 {
bool has_exact_code_all(const std::vector<std::uint32_t> &places);
bool has_exact_code(std::uint32_t pc);
}

int main(int argc, char **argv) {
    if (argc != 2 || !ps2::disc::open(argv[1])) return 2;
    register_generated_code();
    register_generated_effects();
    std::size_t all = 0, missing = 0;
    const auto programs = ps2::ee::live::scan_effects([&](const auto &, const auto &starts) {
        all += starts.size();
        if (!ps2::has_exact_code_all(starts))
            for (auto pc : starts)
                if (!ps2::has_exact_code(pc)) ++missing;
    });
    std::printf("Verified %zu disc programs and %zu entry points, %zu missing\n", programs, all, missing);
    return programs && all && !missing ? 0 : 1;
}
