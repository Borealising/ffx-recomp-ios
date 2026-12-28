#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace ps2::disc {

inline constexpr std::uint32_t kSector = 2048;

struct Entry {
    std::uint32_t sector;
    std::uint32_t size;
    bool directory;
};

using Reader = std::function<std::size_t(std::uint64_t offset, void *out, std::size_t size)>;
using Probe = std::function<bool(std::uint64_t offset, std::size_t size)>;

bool open(const std::string &path);
bool open(const std::string &name, std::uint64_t size, Reader reader, Probe probe = {});
bool is_open();
bool read(std::uint32_t sector, std::uint32_t count, void *out);
// Called as the game asks for a piece of the disc, and again when it is due. An image in a file is read by a thread of its own from the first call on (disc.cpp, ahead).
bool ready(std::uint32_t sector, std::uint32_t count);
// The piece, when that thread has it (it is waited for) and nothing else serves its sectors: copied as a program writes, so `out` may be the game's own memory. false: nothing was done, read() has it.
bool read_ahead(std::uint32_t sector, std::uint32_t count, void *out);
void report();   // (the log, at the end of a run: what was read ahead and what was waited for)
std::optional<Entry> find(const std::string &path);  // layer 0's file system first, as cdvdman's sceCdSearchFile
std::optional<Entry> find(const std::string &path, int layer);  // sceCdLayerSearchFile: layer 1's entry when it has one
std::uint32_t layer1_start();
std::uint64_t sector_count();

// Another disc beside the game's (voices.cpp: the spoken lines of another edition): an image, or a file with a part of one. The sectors from kBeside on are the other one's
// (kBeside + n: its sector n), wherever the game asks for them: a PS2 disc has 2.1 million a layer, two layers at most.
inline constexpr std::uint32_t kBeside = 0x400000;
// The sectors of this disc again, from here on (kAgain + n: its sector n), and what was read of the other disc: each goes through g_mend before the game gets it (voices.cpp: a spoken line
// without its voice; one line in two)
inline constexpr std::uint32_t kAgain = 0x800000;
extern void (*g_mend)(std::uint32_t sector, std::uint32_t count, void *data);
bool open_beside(const std::string &path);
// Every read is asked here first, when it is set: true, it was served (voices.cpp: a few files of this disc with some of their sounds from the other one)
extern bool (*g_instead)(std::uint32_t sector, std::uint32_t count, void *out);
extern void (*g_open_beside)();   // called when the other disc's sectors are asked for and it is not open yet
std::size_t read_beside(std::uint64_t offset, void *out, std::size_t size);   // the bytes read

// Read SYSTEM.CNF's BOOT2 file from the open ISO without extracting it. Returns its guest path and exact ELF bytes.
// Host allocation limits: 64 KiB for SYSTEM.CNF and 128 MiB for the ELF (including non-loadable/debug data).
// On failure outputs are cleared and why explains the problem.
bool read_boot_elf(std::string &program, std::vector<std::uint8_t> &elf, std::string &why);

}
