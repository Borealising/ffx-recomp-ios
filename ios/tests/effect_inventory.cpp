// Synthetic index and effects only. No disc or translated libraries needed.
#include "effect_inventory.hpp"
#include "effects.hpp"

#include <cstdio>

namespace {
using namespace inventory;
using ps2::ee::live::effect_delay_slot;

void check(bool ok) {
    if (!ok) throw std::logic_error("unexpected result");
}

void rejects(auto operation) {
    try {
        operation();
    } catch (const std::runtime_error &) {
        return;
    }
    throw std::runtime_error("invalid input accepted");
}

void put(Buffer &bytes, std::size_t pos, Word value) {
    std::memcpy(bytes.data() + pos, &value, sizeof value);
}

void testPacking() {
    for (Byte kind : {1, 2}) {
        // A literal, four overlapping copies and both repeat lengths.
        const Byte copy = kind == 1 ? 0x88 : 0x90;
        Buffer packed{kind, 64, 0, 0, 0, 1, 'A', copy, 0, 126, 5, 'B', 127, 50, 0, 'C', 0};
        auto data = decode(packed);
        check(data.size() == 64);
        for (unsigned i = 0; i < data.size(); ++i) check(data[i] == (i < 5 ? 'A' : i < 14 ? 'B' : 'C'));
        for (std::size_t n = 0; n < packed.size(); ++n) rejects([&] { decode(View(packed).first(n)); });
        packed[13] = 51;
        rejects([&] { decode(packed); });
        put(packed, 1, capacity + 1);
        rejects([&] { decode(packed); });
    }
    const Buffer zeros{1, 64, 0, 0, 0, 0x80, 0, 126, 57, 0, 0};
    check(decode(zeros) == Buffer(64)); // history before the first output byte
    rejects([] { decode(Buffer{1, 64, 0, 0, 0, 126, 58, 0, 0x80, 0, 0}); });
}

void testPrefix() {
    Buffer image(72);
    put(image, 0, base + 64);
    put(image, 0x1c, 1); // script data, not a callback
    put(image, 64, 0x03E00008u);
    check(callbacks(image) == std::vector<Word>{base + 64});
    check(effect_delay_slot(image, 68));
    for (std::size_t n : {0, 1, 64, 67, 69, 72, 76}) check(!effect_delay_slot(image, n));
    check(!effect_delay_slot(View(image).first(71), 68));
    put(image, 68, 1);
    check(!effect_delay_slot(image, 68));
    put(image, 68, 0);
    put(image, 64, 1);
    check(!effect_delay_slot(image, 68));
    for (Word pc : {0u, base, base + 65, base + 72, 0xFFFFFFFCu}) {
        put(image, 0, pc);
        rejects([&] { callbacks(image); });
    }
}

void testDisc() {
    check(reference("cdrom0:/slps_250.88;1").populated == 581);
    check(reference("cdrom0:\\SCES_504.90").populated == 584);
    check(!reference("cdrom0:\\SCES_504.94;1").populated);
    rejects([] { reference("cdrom0:\\OTHER"); });
    rejects([] { reference("cdrom0:\\SCES_504.911"); });
    constexpr Word sector = ps2::disc::kSector;
    Buffer disc(284 * sector);
    const Word header[] = {1, 2, 279, 48, 280, 1024, 281, 64};
    std::memcpy(disc.data() + 279 * sector, header, sizeof header);
    disc[281 * sector + 2 * 0x11] = 3;
    disc[281 * sector + 2 * 0x12] = 1; // next group ID points backwards
    disc[281 * sector + 2 * 4] = 6;
    constexpr Word table = 280 * sector + 3 * 4;
    constexpr Word flags = (246u << 24) | 0x400000u; // 80 bytes in each sector
    const Word files[] = {282 | flags, 283 | 0x800000u, 283 | flags, 284};
    std::memcpy(disc.data() + table, files, sizeof files);
    for (Word i : {282, 283}) {
        const auto pos = i * sector;
        disc[pos] = i == 282 ? 1 : 2;
        put(disc, pos + 1, 72);
        disc[pos + 5] = 72;
        put(disc, pos + 6, base + 64);
        put(disc, pos + 10, base + 64);
        put(disc, pos + 70, 0x03E00008u);
    }
    auto read = [&](Word first, Word count, void *out) {
        if (first + count > disc.size() / sector) return false;
        std::memcpy(out, disc.data() + first * sector, count * sector);
        return true;
    };
    auto run = [&](Reference expected = {3, 2}) {
        std::size_t slots = 0;
        each(expected, disc.size() / sector, read, [&](const auto &data, const auto &entries) {
            check(effect_delay_slot(data, 68) && entries.size() == 2 && entries[0] == entries[1]);
            ++slots;
        });
        return slots;
    };
    check(run() == 2 && run({}) == 2);
    rejects([&] { run({2, 2}); });
    rejects([&] { run({3, 3}); });
    auto corrupt = [&](Word pos, Word value) {
        const Word original = get(disc, pos);
        put(disc, pos, value);
        rejects([&] { run(); });
        put(disc, pos, original);
    };
    corrupt(279 * sector + 20, 0xFFFFFFFFu);
    corrupt(281 * sector + 2 * 0x11, 0xFFFFu);
    corrupt(281 * sector + 2 * 4, 0); // no higher group index
    corrupt(table, 282); // missing packed flag
    corrupt(table, 282 | flags | (255u << 24)); // file size truncates the literal
    corrupt(table + 4, 282 | 0x800000u);
    corrupt(table + 12, 285);
}
}

int main() {
    testPacking();
    testPrefix();
    testDisc();
    std::puts("Battle effect index, packing, callback and delay-slot checks passed");
}
