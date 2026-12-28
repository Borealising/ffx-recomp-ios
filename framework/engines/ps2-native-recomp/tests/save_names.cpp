// No game data: checks that a memory card shared by a game's discs of several regions (runtime/src/iop/save_names.hpp) goes to the game with
// the other discs' saves under this disc's name, and back to its file exactly as it was. The card is made here, laid out as mcman does
// it: the superblock, the file table, the folder of the card and in it four saves of made-up discs. Build: ninja ps2savenamestest, run
// build/.../ps2savenamestest [work folder] (prints "save names test: all N checks passed", or the ones that failed).
#include "iop/save_names.hpp"
#include "iop/sio2.hpp"

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace {
using Bytes = std::vector<std::uint8_t>;
namespace saves = ps2::iop::saves;

int failed = 0, checks = 0;
void check(bool ok, const std::string &message) {
    ++checks;
    if (!ok) ++failed, std::fprintf(stderr, "FAIL: %s\n", message.c_str());
}

constexpr std::uint32_t kFirst = 41, kFolder = 0x8427, kFile = 0x8497, kLast = 0xFFFFFFFFu;

class Card {
public:
    Bytes data = Bytes(16384 * 528, 0xFF);
    Card() {
        std::uint8_t *super = page(0);
        std::memset(super, 0, 512);
        std::memcpy(super, "Sony PS2 Memory Card Format 1.2.0.0", 35);
        put(super + 40, 2u << 16 | 512u), put(super + 44, 0xFF00u << 16 | 16u), put(super + 48, 8192), put(super + 52, kFirst), put(super + 56, 8135), put(super + 60, 0);
        put(super + 80, 8);  // the list of the file table's clusters is in cluster 8, the table from 9 on
        for (std::uint32_t i = 0; i < 32; ++i) word(8, i, 9 + i);
        for (std::uint32_t c = 0; c < 8094; ++c) word(9 + c / 256, c % 256, 0x7FFFFFFFu);  // free
        root_ = take(nullptr, 1);
        entry(root_, 0, kFolder, 2, 0, "."), entry(root_, 1, 0xA426, 0, 0, "..");
    }
    void save(const std::string &folder, const std::string &icon, int slot, std::uint8_t made, bool bit = false) {
        const std::uint32_t inside = take(nullptr, 5);
        entry(inside, 0, kFolder, 0, 0, "."), entry(inside, 1, kFolder, 0, 0, "..");
        Bytes about(964, 0), game(3000, 0x5A), picture(2048, 0x33);
        std::memcpy(about.data(), "PS2D", 4);
        for (const std::size_t at : {260u, 324u, 388u}) std::memcpy(about.data() + at, icon.data(), icon.size());
        game[4] = static_cast<std::uint8_t>(slot), game[1500] = static_cast<std::uint8_t>(bit ? 0x5B : 0x5A), checked(game);
        entry(inside, 2, kFile, 2048, take(&picture, 0), icon, made), entry(inside, 3, kFile, 964, take(&about, 0), "icon.sys", made), entry(inside, 4, kFile, 3000, take(&game, 0), folder, made);
        entry(root_, count_, kFolder, 5, inside, folder, made);
        put(page((kFirst + root_) * 2) + 4, ++count_), whole((kFirst + root_) * 2);
    }
    // a save's check as the game makes it: 2004 bytes from 64 on, the check in the last 4
    static std::uint32_t crc(const std::uint8_t *p, std::size_t n) {
        std::uint16_t table[256] = {};   // (the last word is left 0, as in the game)
        for (unsigned i = 0; i < 255; ++i) {
            unsigned v = i << 8;
            for (int k = 0; k < 8; ++k) v = v & 0x8000u ? (v << 1) ^ 0x1021u : v << 1;
            table[i] = static_cast<std::uint16_t>(v);
        }
        unsigned c = 0xFFFF;
        for (std::size_t i = 0; i < n; ++i) c = ((c << 8) & 0xFFFFu) ^ table[(c >> 8) ^ p[i]];
        return c ^ 0xFFFFu;
    }
    static void checked(Bytes &game) {
        put(game.data() + 2064, 0);
        const std::uint32_t c = crc(game.data() + 64, 2004);
        put(game.data() + 2064, c), game[26] = static_cast<std::uint8_t>(c), game[27] = static_cast<std::uint8_t>(c >> 8);
    }
    Bytes read(const std::string &folder, std::size_t size) {   // what is in the file named as its folder (in one piece here)
        const std::uint8_t *start = file(folder, folder);
        Bytes out;
        for (std::size_t i = 0; start && i < size; i += 512, start += 528) out.insert(out.end(), start, start + std::min<std::size_t>(512, size - i));
        return out;
    }
    bool fits(const std::string &folder) {   // whether the check of a save is right, in both its places
        const Bytes was = read(folder, 3000);
        Bytes g = was;
        return !g.empty() && (checked(g), g == was);
    }
    std::uint8_t *page(std::uint32_t n) { return data.data() + static_cast<std::size_t>(n) * 528; }
    void whole(std::uint32_t n) { ps2::iop::sio2::page_ecc(page(n), page(n) + 512); }
    // the names in a folder ("" the card's own), in order
    std::vector<std::string> names(const std::string &folder) {
        std::vector<std::string> out;
        std::uint32_t cluster = 0, count = 0;
        find(folder, cluster, count);
        for (std::uint32_t i = 2; i < count; ++i) out.emplace_back(reinterpret_cast<const char *>(at(cluster, i)) + 64);
        return out;
    }
    std::uint8_t *file(const std::string &folder, const std::string &name) {  // its first page
        std::uint32_t cluster = 0, count = 0;
        find(folder, cluster, count);
        for (std::uint32_t i = 2; i < count; ++i)
            if (name == reinterpret_cast<const char *>(at(cluster, i)) + 64) return page((kFirst + saves::u32(at(cluster, i) + 16)) * 2);
        return nullptr;
    }
    std::uint8_t *folder(const std::string &name) {
        for (std::uint32_t i = 2; i < count_; ++i)
            if (name == reinterpret_cast<const char *>(at(root_, i)) + 64) return at(root_, i);
        return nullptr;
    }

private:
    std::uint32_t root_ = 0, count_ = 2, free_ = 0;
    static void put(std::uint8_t *p, std::uint32_t v) {
        for (int i = 0; i < 4; ++i) p[i] = static_cast<std::uint8_t>(v >> i * 8);
    }
    void word(std::uint32_t cluster, std::uint32_t index, std::uint32_t v) { put(page(cluster * 2 + index / 128) + index % 128 * 4, v), whole(cluster * 2 + index / 128); }
    std::uint32_t take(const Bytes *what, std::uint32_t entries) {  // clusters one after the other, with what goes in them
        const std::uint32_t start = free_, n = what ? static_cast<std::uint32_t>((what->size() + 1023) / 1024) : entries == 1 ? 6 : (entries + 1) / 2;
        for (std::uint32_t i = 0; i < n; ++i, ++free_) {
            word(9 + free_ / 256, free_ % 256, i + 1 < n ? 0x80000000u | (free_ + 1) : kLast);
            for (std::uint32_t half = 0; half < 2; ++half) {
                std::uint8_t *p = page((kFirst + free_) * 2 + half);
                std::memset(p, 0, 512);
                if (const std::size_t from = i * 1024 + half * 512; what && from < what->size()) std::memcpy(p, what->data() + from, std::min<std::size_t>(512, what->size() - from));
                whole((kFirst + free_) * 2 + half);
            }
        }
        return start;
    }
    std::uint8_t *at(std::uint32_t cluster, std::uint32_t i) { return page((kFirst + cluster + i / 2) * 2 + i % 2); }  // (the folders here are in one piece)
    void entry(std::uint32_t cluster, std::uint32_t i, std::uint32_t mode, std::uint32_t length, std::uint32_t start, const std::string &name, std::uint8_t made = 1) {
        std::uint8_t *p = at(cluster, i);
        std::memset(p, 0, 512);
        put(p, mode), put(p + 4, length), put(p + 16, start), p[9] = p[25] = made, std::memcpy(p + 64, name.data(), name.size());
        whole(static_cast<std::uint32_t>((p - data.data()) / 528));
    }
    void find(const std::string &folder, std::uint32_t &cluster, std::uint32_t &count) {
        cluster = root_, count = count_;
        if (folder.empty()) return;
        for (std::uint32_t i = 2; i < count_; ++i)
            if (folder == reinterpret_cast<const char *>(at(root_, i)) + 64) { cluster = saves::u32(at(root_, i) + 16), count = saves::u32(at(root_, i) + 4); return; }
        count = 0;
    }
};

std::string g_list;
std::string list(const std::string &text, const char *program) {
    std::ofstream(g_list, std::ios::binary) << text;
    return saves::read_list(g_list, program);
}
bool whole(const Bytes &card) { return ps2::iop::sio2::card_problem(card.data(), card.size()).empty(); }

}

int main(int argc, char **argv) {
    const std::filesystem::path work = argc > 1 ? std::filesystem::path(argv[1]) : std::filesystem::temp_directory_path();
    g_list = (work / "save-names-test.txt").string();
    const std::string good = "# three discs\nnames BETEST-00001 BETEST-00002 BITEST-00003\nfolder AB01##\nfile  pic##.ico\nbyte 4\nslots 99\n";

    // what is wrong with a list is said, and it is not used
    check(list(good, "TEST_000.02").empty() && saves::all().own == 1, "the list is read, and the disc found by its program");
    check(list(good, "TEST_000.03;1").empty() && saves::all().own == 2, "a program named with ;1, and a name of another region's letters");
    check(list(good, "TEST_000.09").empty() && saves::all().own == -1, "a disc that is not in the list");
    check(!list("names BETEST-00001\nfolder AB01##\n", "TEST_000.01").empty(), "a list with one name is refused");
    check(!list("names BETEST-00001 BETEST-00002\nfolder AB01\n", "TEST_000.01").empty(), "a folder without ## is refused");
    check(!list(good + "slots 200\n", "TEST_000.01").empty(), "200 slots are refused");
    check(!saves::read_list(g_list + ".none", "TEST_000.01").empty(), "a list that is not there");

    Card c;
    c.save("BETEST-00001AB0100", "pic00.ico", 0, 10), c.save("BETEST-00002AB0100", "pic00.ico", 0, 20), c.save("BITEST-00003AB0107", "pic07.ico", 7, 30), c.save("BEOTHER-0001SAVE", "pic00.ico", 0, 40);
    check(whole(c.data), "the card made here is whole");
    const Bytes as_file = c.data;

    // the disc 00001: its own 00 stays, the other 00 becomes 01, and 07 keeps its number
    list(good, "TEST_000.01");
    check(saves::to_game(c.data.data(), c.data.size()) == 2, "two saves of other discs");
    check(c.names("") == std::vector<std::string>{"BETEST-00001AB0100", "BETEST-00001AB0101", "BETEST-00001AB0107", "BEOTHER-0001SAVE"}, "the folders as the game sees them");
    check(c.names("BETEST-00001AB0101") == std::vector<std::string>{"pic01.ico", "icon.sys", "BETEST-00001AB0101"}, "the files of the one with another number");
    check(c.names("BETEST-00001AB0107") == std::vector<std::string>{"pic07.ico", "icon.sys", "BETEST-00001AB0107"}, "the files of the one with the same number");
    const std::uint8_t *about = c.file("BETEST-00001AB0101", "icon.sys"), *game = c.file("BETEST-00001AB0101", "BETEST-00001AB0101");
    check(about && !std::memcmp(about + 260, "pic01.ico", 9) && !std::memcmp(about + 388, "pic01.ico", 9), "icon.sys names the picture that is there");
    check(game && game[4] == 1 && game[5] == 0x5A, "the slot's number inside the save");
    check(whole(c.data), "every changed page has its error-check bytes");
    const Bytes as_game = c.data;
    saves::to_file(c.data.data(), c.data.size());
    check(c.data == as_file, "back to the file: byte for byte as it was");
    saves::back_to_game(c.data.data(), c.data.size());
    check(c.data == as_game, "and to the game again: as before");

    // the game saves over the other disc's save (as it does: into the same files), and to a new slot
    std::uint8_t *over = c.file("BETEST-00001AB0101", "BETEST-00001AB0101");
    over[100] = 0x77, ps2::iop::sio2::page_ecc(over, over + 512);
    c.save("BETEST-00001AB0102", "pic02.ico", 2, 50);
    saves::to_file(c.data.data(), c.data.size());
    check(c.names("") == std::vector<std::string>{"BETEST-00001AB0100", "BETEST-00002AB0100", "BITEST-00003AB0107", "BEOTHER-0001SAVE", "BETEST-00001AB0102"}, "each save under the name of its disc");
    over = c.file("BETEST-00002AB0100", "BETEST-00002AB0100");
    check(over && over[100] == 0x77 && over[4] == 0 && whole(c.data), "what the game saved is in the other disc's save, with its own number");

    // a folder made anew under a name the game was given for another's save is this disc's own
    list(good, "TEST_000.01");
    c.data = as_file, saves::to_game(c.data.data(), c.data.size());
    if (std::uint8_t *f = c.folder("BETEST-00001AB0101")) f[9] = 99, ps2::iop::sio2::page_ecc(f, f + 512);
    saves::to_file(c.data.data(), c.data.size());
    check(c.folder("BETEST-00001AB0101") && !c.folder("BETEST-00002AB0100") && c.folder("BITEST-00003AB0107"), "a folder made anew keeps the name the game gave it");

    // the line "bit": with the disc 00003, a save another one made comes with the bit on and its check right, and goes back as it was
    const std::string lit = good + "bit TEST-00003 1500 0x01 64 2004 26 31\n";
    check(!list(good + "bit TEST-00003 1500 0x01 64\n", "TEST_000.03").empty() && !list(good + "bit TEST-00003 20 0x01 64 2004 26\n", "TEST_000.03").empty() && !list(good + "bit TEST-00003 1500 0x01 64 2004 26 64\n", "TEST_000.03").empty() && list(good + "bit TEST-00003 1500 0x01 64 2004 26\n", "TEST_000.03").empty(), "a line \"bit\" that is not whole, or outside of what is checked, is refused; its last number may be left out");
    check(list(lit, "TEST_000.01").empty() && !saves::all().bit.mask, "the line \"bit\" of another disc is not for this one");
    c.data = as_file, saves::to_game(c.data.data(), c.data.size());
    check(c.read("BETEST-00001AB0107", 3000)[1500] == 0x5A, "and changes nothing with it");
    list(lit, "TEST_000.03");
    c.data = as_file, saves::to_game(c.data.data(), c.data.size());
    check(c.read("BITEST-00003AB0100", 3000)[1500] == 0x5B && c.read("BITEST-00003AB0101", 3000)[1500] == 0x5B, "the bit is on in the saves of the other discs");
    check((c.read("BITEST-00003AB0100", 3000)[31] & 1) && (c.read("BITEST-00003AB0101", 3000)[31] & 1) && !(c.read("BITEST-00003AB0107", 3000)[31] & 1), "and in its second place, where the list of saves looks");
    check(c.read("BITEST-00003AB0107", 3000)[1500] == 0x5A, "and as it was in the disc's own");
    check(c.fits("BITEST-00003AB0100") && c.fits("BITEST-00003AB0101") && c.fits("BITEST-00003AB0107") && whole(c.data), "the checks are right, the pages too");
    const Bytes lit_game = c.data;
    saves::to_file(c.data.data(), c.data.size());
    check(c.data == as_file, "the bit: back to the file byte for byte");
    saves::back_to_game(c.data.data(), c.data.size());
    check(c.data == lit_game, "the bit: and to the game again");
    {   // the player switches it off in the game and saves over that save: it stays off, in the game and in the file
        std::uint8_t *g = c.file("BITEST-00003AB0100", "BITEST-00003AB0100");
        Bytes now = c.read("BITEST-00003AB0100", 3000);
        now[1500] = 0x5A, now[200] = 0x11, Card::checked(now);
        for (std::size_t i = 0; i < now.size(); i += 512, g += 528) std::memcpy(g, now.data() + i, std::min<std::size_t>(512, now.size() - i)), ps2::iop::sio2::page_ecc(g, g + 512);
        saves::to_file(c.data.data(), c.data.size()), saves::back_to_game(c.data.data(), c.data.size());
        check(c.read("BITEST-00003AB0100", 3000)[1500] == 0x5A && c.read("BITEST-00003AB0100", 3000)[200] == 0x11 && c.fits("BITEST-00003AB0100"), "the player's own choice stays");
    }
    {   // a save whose check does not fit is left as it is: the game says it is damaged, as it is
        c.data = as_file;
        std::uint8_t *g = c.file("BETEST-00001AB0100", "BETEST-00001AB0100");
        g[70] ^= 1, ps2::iop::sio2::page_ecc(g, g + 512);
        const Bytes spoiled = c.data;
        saves::to_game(c.data.data(), c.data.size());
        check(c.read("BITEST-00003AB0100", 3000)[1500] == 0x5A && !c.fits("BITEST-00003AB0100"), "a save that is not whole is not touched");
        saves::to_file(c.data.data(), c.data.size());
        check(c.data == spoiled, "and goes back as it was");
    }

    // a game that knows two slots: the third save has no place, and stays as it is
    list("names BETEST-00001 BETEST-00002 BITEST-00003\nfolder AB01##\nfile pic##.ico\nslots 2\n", "TEST_000.03");
    c.data = as_file;
    check(saves::to_game(c.data.data(), c.data.size()) == 2 && c.folder("BITEST-00003AB0100") && c.folder("BITEST-00003AB0101") && c.folder("BITEST-00003AB0107"), "two slots, both given");
    saves::to_file(c.data.data(), c.data.size());
    check(c.data == as_file, "and back");

    // not a card at all, and a card with its tables spoiled: nothing breaks
    list(good, "TEST_000.01");
    Bytes nothing(16384 * 528, 0xFF);
    check(saves::to_game(nothing.data(), nothing.size()) == 0, "a card that is not formatted");
    unsigned seed = 1;
    for (int round = 0; round < 300; ++round) {
        c.data = as_file;
        for (int i = 0; i < 30; ++i) seed = seed * 1103515245u + 12345u, c.data[(seed >> 8) % (150 * 528)] = static_cast<std::uint8_t>(seed >> 24);
        saves::to_game(c.data.data(), c.data.size()), saves::to_file(c.data.data(), c.data.size()), saves::back_to_game(c.data.data(), c.data.size());
    }
    std::error_code error;
    std::filesystem::remove(g_list, error);
    if (failed) std::printf("save names test: %d of %d checks failed\n", failed, checks);
    else std::printf("save names test: all %d checks passed\n", checks);
    return failed ? 1 : 0;
}
