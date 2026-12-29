// Check the Mac dispatch tables against two independent sources of entries.
#include "effect_inventory.hpp"
#include "../Camera.hpp"
#include "effects.hpp"
#include "ps2/system.hpp"
#include <CommonCrypto/CommonDigest.h>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <set>

void register_generated_code();
void register_generated_effects();
namespace ps2 {
bool has_exact_code_all(const std::vector<std::uint32_t> &places);
bool has_exact_code(std::uint32_t pc);
}

namespace {
// Use the same read-only check as the device. Fault each observed
// instruction in isolation, without changing RAM or saving a disc word.
void checkLens(std::string boot, inventory::View elf) {
    std::uint32_t entry = 0;
    if (!ps2::load_elf(elf, entry)) throw std::runtime_error("could not load the disc program");
    for (char &c : boot) c = std::toupper(static_cast<unsigned char>(c));
    const auto serial = boot.substr(boot.find_last_of("/\\") + 1, 11);
    std::set<std::uint32_t> seen;
    const auto lens = ffx::camera::verify(serial, [&](std::uint32_t at) {
        seen.insert(at);
        return ps2::ld32(at);
    });
    if (!lens.first) {
        std::puts("Vertical expansion unavailable for this program. Standard camera settings remain available.");
        return;
    }
    for (auto fault : seen) {
        const auto changed = ffx::camera::verify(serial, [fault](std::uint32_t at) {
            return ps2::ld32(at) ^ (at == fault ? 1u : 0u);
        });
        if (changed.first) throw std::runtime_error("camera check accepted a mismatched instruction");
    }
    std::printf("Vertical camera layout verified. All %zu altered instruction checks rejected.\n", seen.size());
}

using Digest = std::array<std::uint8_t, CC_SHA256_DIGEST_LENGTH>;
Digest digest(inventory::View bytes) {
    Digest out;
    CC_SHA256(bytes.data(), static_cast<CC_LONG>(bytes.size()), out.data());
    return out;
}

struct Checks {
    std::size_t total = 0, missing = 0;
    void verify(const std::vector<std::uint32_t> &entries) {
        total += entries.size();
        if (!ps2::has_exact_code_all(entries))
            for (auto pc : entries)
                if (!ps2::has_exact_code(pc)) ++missing;
    }
};
}

int main(int argc, char **argv) try {
    if (argc != 2) throw std::runtime_error("expected one disc image");
    // The default reader logs the player's file path. Use a fixed label
    // and disable optional disc listing and find/dump diagnostics.
    unsetenv("PS2_DISC_LIST");
    unsetenv("PS2_DISC_CHECK");
    unsetenv("PS2_PRE_FIND");
    std::ifstream iso(argv[1], std::ios::binary | std::ios::ate);
    const std::streamoff size = iso.tellg();
    if (!iso || size < 280 * ps2::disc::kSector || size % ps2::disc::kSector)
        throw std::runtime_error("cannot open a complete disc image");
    const auto read = [&](std::uint64_t at, void *out, std::size_t count) {
        iso.seekg(at);
        iso.read(static_cast<char *>(out), count);
        return std::size_t(iso.gcount());
    };
    if (!ps2::disc::open("local disc", size, read)) throw std::runtime_error("cannot read disc image");
    std::string boot, why;
    inventory::Buffer elf;
    if (!ps2::disc::read_boot_elf(boot, elf, why)) throw std::runtime_error("cannot identify disc edition");
    const auto expected = inventory::reference(boot);
    checkLens(boot, elf);
    if (!expected.populated) std::puts("Localized edition without published totals. Checking its own disc index.");
    register_generated_code();
    register_generated_effects();

    // Load each indexed file before consulting the scanner. Compare complete
    // zero-padded EE windows so multiple code stretches count only once.
    Checks vectors, frames;
    std::size_t slots = 0;
    std::set<Digest> files, windows;
    auto *ram = ps2::g_ram + inventory::base;
    const inventory::View window{ram, inventory::capacity};
    std::memset(ram, 0, window.size());
    inventory::each(expected, ps2::disc::sector_count(), ps2::disc::read, [&](const auto &image, const auto &entries) {
        ++slots;
        files.insert(digest(image));
        std::memcpy(ram, image.data(), image.size());
        windows.insert(digest(window));
        vectors.verify(entries);
        std::memset(ram, 0, image.size());
    });
    std::printf("Battle effects: %zu populated, %zu distinct, %zu duplicates, %zu callback slots, %zu missing\n",
                slots, files.size(), slots - files.size(), vectors.total, vectors.missing);
    const auto programs = ps2::ee::live::scan_effects([&](const auto &, const auto &starts) {
        windows.erase(digest(window));
        frames.verify(starts);
    });
    std::printf("Scanner: %zu programs, %zu battle images missed, %zu prologue entries, %zu missing\n",
                programs, windows.size(), frames.total, frames.missing);
    if (!programs || !frames.total || !windows.empty() || frames.missing || vectors.missing) {
        std::fputs("Incomplete effect coverage. Rebuild the Mac translations with this disc.\n", stderr);
        return 1;
    }
    return 0;
} catch (const std::exception &e) {
    std::fprintf(stderr, "Effect verification failed: %s\n", e.what());
    return 2;
}
