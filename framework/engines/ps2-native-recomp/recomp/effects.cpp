// Developer-side translation of disc effects for targets that only run
// statically linked code. The output belongs in a private build directory.
#include "effects.hpp"
#include "ps2/disc.hpp"
#include "ps2/os.hpp"

#include <algorithm>
#include <cstdio>
#include <deque>
#include <fstream>
#include <stdexcept>

int main(int argc, char **argv) try {
    if (argc != 4) {
        std::fprintf(stderr, "usage: ffx_effects <disc.iso> <output folder> <extra entries file>\n");
        return 2;
    }
    if (!ps2::disc::open(argv[1])) throw std::runtime_error("cannot open disc");
    std::vector<std::uint8_t> elf;
    std::string path, why;
    if (!ps2::disc::read_boot_elf(path, elf, why)) throw std::runtime_error(why);
    const auto segments = recomp::code_segments(elf);
    std::map<std::string, recomp::LiveRequest> requests;
    std::map<std::string, std::set<std::uint32_t>> frames;
    const auto programs = ps2::ee::live::scan_effects([&](const auto &request, const auto &starts) {
        // Two effects can have identical code with different pointer tables.
        // Union the candidates before analysis so both versions are covered.
        auto [it, inserted] = requests.try_emplace(request.name, request);
        auto &r = it->second;
        if (!inserted) {
            if (r.image != request.image) throw std::runtime_error("effect identifier collision");
            r.text_end = std::max(r.text_end, request.text_end);
            r.candidates.insert(r.candidates.end(), request.candidates.begin(), request.candidates.end());
            std::sort(r.candidates.begin(), r.candidates.end());
            r.candidates.erase(std::unique(r.candidates.begin(), r.candidates.end()), r.candidates.end());
        }
        frames[r.name].insert(starts.begin(), starts.end());
    });
    if (requests.empty()) throw std::runtime_error("no effects found on disc");
    std::deque<recomp::StaticEffect> effects;
    std::vector<recomp::Translation> translations;
    std::set<std::uint32_t> extra;
    std::size_t count = 0, uncovered = 0, no_code = 0;
    for (auto &[key, r] : requests) {
        auto &effect = effects.emplace_back();
        const auto result = recomp::generate_live(r, {}, &effect);
        if (!result.ok) {
            if (result.error != "none of the entry points is code in the captured image" || !frames[key].empty())
                throw std::runtime_error(key + " " + result.error);
            ++no_code;
            continue;
        }
        for (auto pc : frames[key]) {
            ++count;
            if (!result.accepted.contains(pc)) ++uncovered;
        }
        for (auto pc : result.calls_out)
            for (auto [base, size] : segments)
                if (pc - base < size) extra.insert(pc);
        translations.push_back(std::move(effect.translation));
    }
    recomp::CodegenOptions options;
    options.output = argv[2];
    options.static_effects = true;
    options.unit_bits = 13;
    recomp::generate(translations, options);
    std::ofstream out(ps2::os::path(argv[3]));
    out.exceptions(std::ios::badbit | std::ios::failbit);
    for (auto pc : extra) out << std::hex << pc << '\n';
    out.close();
    std::printf("%zu disc programs, %zu static modules, %zu data regions, %zu/%zu stack-frame entries, %zu calls into the main program\n",
                programs, translations.size(), no_code, count - uncovered, count, extra.size());
    return uncovered == 0 && count > 0 ? 0 : 1;
} catch (const std::exception &e) {
    std::fprintf(stderr, "ffx_effects failed: %s\n", e.what());
    return 1;
}
