// Mac regression checks for the iPad card path. Every process opens a
// synthetic card in a private temporary directory, never a player's save.
#include "iop/sio2.hpp"
#include "ps2/os.hpp"
#include "ps2/system.hpp"

#include <chrono>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

namespace {
namespace fs = std::filesystem;
namespace card = ps2::iop::sio2;
using namespace std::chrono_literals;
using Bytes = std::vector<std::uint8_t>;
const std::string primary = "card.ps2", blank = "template.ps2";
const fs::path folder = "card.backups";
const fs::path backup = folder / "card_2025-01-01_00-00-00.ps2";
fs::path program;

void check(bool ok, const char *why) {
    if (!ok) throw std::runtime_error(why);
}

Bytes image(unsigned char marker) {
    Bytes data(16384 * 528, 0xff);
    auto *page = data.data() + 12 * 528;
    *page = marker;
    card::page_ecc(page, page + 512);
    return data;
}

void put(const fs::path &file, const Bytes &data) {
    std::ofstream out(file, std::ios::binary);
    out.write(reinterpret_cast<const char *>(data.data()), data.size());
    out.close();
    check(bool(out), "synthetic fixture write failed");
}

bool matches(const fs::path &file, const Bytes &data) {
    std::ifstream in(file, std::ios::binary | std::ios::ate);
    if (in.tellg() != std::streamoff(data.size())) return false;
    Bytes read(data.size());
    return in.seekg(0).read(reinterpret_cast<char *>(read.data()), read.size()) && read == data;
}

// The runtime owns one card per process. A child can also terminate
// immediately before the atomic rename without affecting the test driver.
int child(const char *mode) {
    const auto pid = fork();
    check(pid >= 0, "fork failed");
    if (!pid) {
        execl(program.c_str(), program.c_str(), mode, static_cast<char *>(nullptr));
        std::_Exit(127);
    }
    int status = 0;
    check(waitpid(pid, &status, 0) == pid && WIFEXITED(status), "card process failed");
    return WEXITSTATUS(status);
}

int session(const std::string &mode) {
    check(fs::current_path().parent_path().filename().string().starts_with("ffx-cards-"), "missing scratch directory");
    ps2::g_options.memcard_path = primary;
    if (mode == "cut") ps2::os::set_env("PS2_TEST_CUT_BEFORE_RENAME", "1");
    ps2::os::set_env("PS2_TEST_CARD_DIRTY", "0");
    card::reset();
    if (mode == "cut" || mode == "recover") return 0;
    bool saved = false, failed = false, replaced = false;
    ps2::g_options.on_memcard_saved = [&] { saved = true; };
    ps2::g_options.on_memcard_write_failed = [&](bool conflict) { failed = true; replaced = conflict; };
    card::flush_cards();
    if (mode == "external") {
        const auto when = fs::last_write_time(primary);
        put(primary, image(44)); // same inode and size, even the same mtime
        fs::last_write_time(primary, when);
        ps2::flush_memory_card();
        check(failed && replaced && !saved && matches(primary, image(44)), "overwrote in-place replacement");
        return 0;
    }
    if (mode == "retry") {
        fs::create_directory(primary + ".tmp");
        ps2::flush_memory_card();
        check(failed && !replaced && !saved && matches(primary, image(11)), "failed write lost last-good card");
        fs::remove(primary + ".tmp");
    }
    ps2::flush_memory_card();
    check(saved && !matches(primary, image(11)), "pending save not committed");
    return 0;
}

struct Scratch {
    fs::path previous = fs::current_path(), root;
    Scratch() {
        auto pattern = (fs::temp_directory_path() / "ffx-cards-XXXXXX").string();
        check(mkdtemp(pattern.data()) != nullptr, "temporary folder");
        root = pattern;
    }
    void start(const char *caseName) const {
        fs::create_directories(root / caseName);
        fs::current_path(root / caseName);
    }
    ~Scratch() {
        std::error_code error;
        fs::current_path(previous, error);
        fs::remove_all(root, error);
    }
};
} // namespace

int main(int argc, char **argv) try {
    if (argc == 2) return session(argv[1]);
    program = fs::absolute(argv[0]);
    Scratch scratch;
    const auto original = image(11), replacement = image(22);

    scratch.start("new");
    put(blank, original);
    check(card::prepare_card(primary, blank) && matches(primary, original), "new card not seeded");
    put(blank, replacement);
    check(card::prepare_card(primary, blank) && matches(primary, original), "upgrade replaced existing card");
    check(!ps2::os::replace_file(primary, replacement.data(), replacement.size(), nullptr, true) &&
          matches(primary, original) && !fs::exists(primary + ".tmp"), "exclusive save clobbered a file");
    check(child("retry") == 0, "failed flush retry");
#ifdef __APPLE__
    check(child("external") == 0, "external replacement");
#endif

    scratch.start("upgrade");
    fs::create_directory(folder);
    put(blank, original);
    put(backup, replacement);
    fs::last_write_time(backup, fs::file_time_type::clock::now() - 1h);
    put(folder / "card_2025-01-02_00-00-00.ps2", Bytes(original.size(), 0));
    check(card::prepare_card(primary, blank) && matches(primary, replacement), "upgrade ignored good backup");
    fs::remove(primary);
    fs::remove(backup);
    check(!card::prepare_card(primary, blank) && !fs::exists(primary), "damaged backups hidden by a new card");

    scratch.start("interrupt");
    fs::create_directory(folder);
    put(backup, original);
    const Bytes damage(100, 42);
    put(primary, damage);
    check(child("cut") == 3 && matches(primary, damage) && matches(backup, original), "interrupted repair lost a card");
    check(child("recover") == 0 && matches(primary, original), "repair did not resume");
    int preserved = 0;
    for (const auto &file : fs::directory_iterator("."))
        if (file.path().filename().string().starts_with("card.damaged-") && matches(file, damage)) ++preserved;
    check(preserved == 2, "a repeated recovery overwrote the previous damaged copy");

    scratch.start("rotation");
    fs::create_directory(folder);
    put(primary, original);
    const auto future = fs::file_time_type::clock::now() + 24h;
    for (int i = 0; i < 9; ++i) {
        const auto path = folder / ("card_2025-01-01_00-00-0" + std::to_string(i) + ".ps2");
        put(path, replacement);
        fs::last_write_time(path, future);
    }
    put(folder / "card_2025-01-02_00-00-00.ps2", Bytes(original.size(), 0));
    const auto manual = folder / "card_my_archive.ps2";
    put(manual, replacement);
    fs::last_write_time(manual, future - 48h);
    check(child("write") == 0, "rotation write");
    int retained = 0;
    for (const auto &file : fs::directory_iterator(folder))
        if (matches(file, original)) ++retained;
    check(retained == 1 && matches(manual, replacement), "clock change or damaged entry displaced a backup");

    scratch.start("redirect");
    fs::create_directory("elsewhere");
    fs::create_directory_symlink("elsewhere", folder);
    put(primary, original);
    check(child("write") == 0 && fs::is_empty("elsewhere"), "rotated backups through a redirected folder");
    std::puts("Memory card recovery and rotation passed");
    return 0;
} catch (const std::exception &e) {
    std::fprintf(stderr, "Memory card recovery failed. %s\n", e.what());
    return 1;
}
