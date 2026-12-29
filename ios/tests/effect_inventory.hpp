// Cross-check the offline scanner using the disc index, independently of
// sector searches, code detection and deduplication. See ios/TESTING.md.
#pragma once

#include "ps2/disc.hpp"
#include "ps2/memory.hpp"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <span>
#include <stdexcept>
#include <string_view>

namespace inventory {
using Byte = std::uint8_t;
using Word = std::uint32_t;
using Buffer = std::vector<Byte>;
using View = std::span<const Byte>;
constexpr Word base = 0x01B00000, capacity = ps2::kRamSize - base;

struct Reference {
    Word first, populated;
};

// Public counts and first indices from khasinski/final-fantasy-x-decomp
// feb2b498, config/overlay_targets/{jp-intl,pal}.json. Localized editions
// have their own indices. Check those from the disc without a reference.
inline Reference reference(std::string boot) {
    for (char &c : boot) c = c == '/' ? '\\' : std::toupper(static_cast<unsigned char>(c));
    if (boot.ends_with(";1")) boot.resize(boot.size() - 2);
    if (boot == "CDROM0:\\SLPS_250.88") return {9121, 581};
    if (boot == "CDROM0:\\SCES_504.90") return {9044, 584};
    constexpr std::string_view europe = "CDROM0:\\SCES_504.9";
    if (boot.starts_with(europe) && boot.size() == europe.size() + 1 && boot.back() >= '1' && boot.back() <= '4') return {};
    throw std::runtime_error("unsupported disc edition");
}

template<class T = Word>
T get(View data, std::size_t pos) {
    if (pos > data.size() || sizeof(T) > data.size() - pos) throw std::runtime_error("truncated index or effect");
    T word;
    std::memcpy(&word, data.data() + pos, sizeof word);
    return word;
}

// Both pack formats documented in ee_live.cpp. Consume only the file's
// declared extent, with a fixed output bound and an explicit end marker.
inline Buffer decode(View data) {
    const Word size = get(data, 1);
    if ((data[0] != 1 && data[0] != 2) || size < 64 || size > capacity)
        throw std::runtime_error("invalid packed effect header");
    Buffer out(size);
    std::size_t src = 5, dst = 0;
    const auto next = [&]() -> Word { return get<Byte>(data, src++); };
    const Word bits = data[0] == 1 ? 3 : 4;
    for (Word op = next(); op; op = next()) {
        if (op & 128) {
            const Word count = ((op & 127) >> bits) + 3;
            const Word back = ((op & ((1u << bits) - 1)) << 8) + next() + 1;
            if (count > size - dst) throw std::runtime_error("effect back-reference overrun");
            for (Word i = 0; i < count; ++i, ++dst) out[dst] = dst < back ? 0 : out[dst - back];
        } else if (op < 126) {
            if (op > size - dst || op > data.size() - src) throw std::runtime_error("effect literal overrun");
            std::copy_n(data.data() + src, op, out.data() + dst);
            src += op;
            dst += op;
        } else {
            Word count = next();
            count += op == 126 ? 4u : next() << 8;
            if (count > size - dst) throw std::runtime_error("effect repeat overrun");
            std::fill_n(out.data() + dst, count, next());
            dst += count;
        }
    }
    if (dst != size) throw std::runtime_error("incomplete effect");
    return out;
}

// The initial callback prefix is 64 bytes. The word at +0x1c is a script
// pointer. Some other entries alias one return stub, so keep every slot.
inline std::vector<Word> callbacks(View image) {
    std::vector<Word> out;
    for (Word i = 0; i < 64; i += 4) {
        const auto pc = get(image, i);
        if (!pc || i == 0x1c) continue;
        if ((pc & 3) || pc < base + 64 || pc - base + 4 > image.size())
            throw std::runtime_error("invalid effect callback");
        out.push_back(pc);
    }
    if (out.empty()) throw std::runtime_error("effect has no callbacks");
    return out;
}

// The retail profiles in assets/{international,voices}/voices.txt use
// sector 279. See runtime/src/voices.cpp for the file and group tables.
template<class Read, class Visit>
void each(Reference expected, std::uint64_t sectors, Read read, Visit visit) {
    constexpr Word sector = ps2::disc::kSector;
    const auto load = [&](Word start, Word size) {
        const Word n = (size + sector - 1) / sector;
        Buffer bytes(n * sector);
        if (std::uint64_t(start) + n > sectors || !read(start, n, bytes.data()))
            throw std::runtime_error("cannot read effect index or file");
        bytes.resize(size);
        return bytes;
    };
    const auto header = load(279, 32);
    const auto fileBytes = get(header, 20), groupBytes = get(header, 28);
    if (get(header, 0) != 1 || get(header, 4) != 2 || get(header, 8) != 279 || get(header, 12) != 48 ||
        fileBytes < 1024 || fileBytes > (1u << 20) || fileBytes % 4 ||
        groupBytes < 64 || groupBytes > 4096 || groupBytes % 2)
        throw std::runtime_error("unrecognized disc file index");
    const auto groups = load(get(header, 24), groupBytes);
    const auto files = load(get(header, 16), fileBytes);
    const int first = get<std::int16_t>(groups, 0x11 * 2);
    // Group numbers are not ordered by file position.
    int end = fileBytes / 4;
    for (Word pos = 0; pos < groupBytes; pos += 2) {
        const auto candidate = get<std::int16_t>(groups, pos);
        if (candidate > first && candidate < end) end = candidate;
    }
    if (first < 0 || end <= first || end >= int(fileBytes / 4) || end - first > 4096 ||
        (expected.populated && Word(first) != expected.first))
        throw std::runtime_error("invalid battle effect group index");
    Word populated = 0;
    for (int n = first; n < end; ++n) {
        const Word file = get(files, n * 4);
        const Word from = file & 0x3FFFFFu, to = get(files, n * 4 + 4) & 0x3FFFFFu;
        if (file & 0x800000u) {
            if (from != to) throw std::runtime_error("invalid empty effect slot");
            continue;
        }
        if (!(file & 0x400000u) || to <= from || to - from > 4096)
            throw std::runtime_error("invalid packed effect extent");
        const auto image = decode(load(from, (to - from) * sector - (file >> 24) * 8));
        visit(image, callbacks(image));
        ++populated;
    }
    if (!populated || (expected.populated && populated != expected.populated))
        throw std::runtime_error("unexpected battle effect count");
}
} // namespace inventory
