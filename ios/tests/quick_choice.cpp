// Exercise the real request, disk and restore paths with an empty machine,
// two synthetic RAM markers and a private temporary memory card.
#include "ps2/memory.hpp"
#include "ps2/state.hpp"
#include "ps2/system.hpp"
#include "gs/gs.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <thread>
#include <unistd.h>

namespace ps2::quick {
void service(); // the frame boundary, advanced explicitly in this test
void finish();
void prune(const std::filesystem::path &published = {});
void save(const std::string &stem);
std::string unique_name(const std::filesystem::path &dir, const std::string &stem);
extern std::atomic<std::int64_t> g_asked_at;
extern std::size_t g_size_hint;
}

namespace {
namespace fs = std::filesystem;
using namespace std::chrono_literals;
constexpr auto marker = 0x20000;
const std::string older = "quick_older.state", newer = "quick_newer.state";

void check(bool ok, const char *why) {
    if (!ok) throw std::runtime_error(why);
}

struct Scratch {
    fs::path previous = fs::current_path(), dir;
    Scratch() {
        auto pattern = (fs::temp_directory_path() / "ffx-choice-XXXXXX").string();
        check(mkdtemp(pattern.data()) != nullptr, "temporary directory");
        dir = pattern;
        fs::current_path(dir);
        fs::create_directory("states");
    }
    ~Scratch() {
        ps2::quick::finish();
        std::error_code error;
        fs::current_path(previous, error);
        fs::remove_all(dir, error);
    }
};

void writeSave(const std::string &name, int value, fs::file_time_type timestamp) {
    ps2::g_ram[marker] = value;
    const auto file = "states/" + name;
    check(ps2::save_state(file), "create synthetic save");
    fs::last_write_time(file, timestamp);
    std::ofstream(file + ".thumb").put('x'); // skip the optional request for a picture
}

void expectNotice(int kind) {
    ps2::QuickNotice out;
    check(ps2::quick_notice(out) && out.kind == kind, "unexpected quick notice");
    check(out.text.find(".state") == std::string::npos && out.text.find('/') == std::string::npos,
          "private filename leaked into the notice");
}

void expectLoad(int value) {
    ps2::g_ram[marker] = 0;
    ps2::quick::service();
    expectNotice(2);
    check(ps2::g_ram[marker] == value, "restored a different state");
}

void expectFailure() {
    ps2::g_ram[marker] = 99;
    ps2::quick::service();
    expectNotice(4);
    check(ps2::g_ram[marker] == 99, "a failed choice changed the running machine");
}

void checkPickerIdentity() {
    using namespace ps2;
    const auto file = "states/" + older;
    const auto selected = quick_state_identity(older);
    check(!selected.empty(), "missing picker identity");
    quick_load_named(older, "");
    expectFailure();

    // Swap in another state of the same disc at the same name and timestamp
    // after the tap, before the emulation thread services the request.
    quick_load_named(older, selected);
    fs::copy_file("states/" + newer, "replacement");
    fs::last_write_time("replacement", fs::last_write_time(file));
    fs::rename(file, "original");
    fs::rename("replacement", file);
    expectFailure();
    const auto replacement = quick_state_identity(older);
    check(!replacement.empty() && replacement != selected, "replacement looked unchanged");
    quick_load_named(older, replacement);
    expectLoad(22);
    fs::rename("original", file);

    fs::rename("states", "held");
    fs::create_directory_symlink("held", "states");
    check(quick_state_identity(older).empty(), "picker followed a directory symlink");
    fs::remove("states");
    fs::rename("held", "states");
}

void checkFileBounds() {
    using namespace ps2;
    const std::string bad = "quick_damaged.state", file = "states/" + bad;
    fs::copy_file("states/" + older, file);
    // Keep the magic and disc serial, but lose the final byte of the state.
    fs::resize_file(file, fs::file_size(file) - 1);
    quick_load_named(bad);
    expectFailure();
    fs::resize_file(file, (512ull << 20) + 1);  // sparse, beyond even an 8x save
    quick_load_named(bad);
    expectFailure();
    fs::remove(file);

    const auto thumb = "states/" + older + ".thumb";
    const std::uint32_t image[] = {2, 1, 0xabcdef01, 0x12345678};
    std::ofstream(thumb, std::ios::binary).write("PS2THMB1", 8).write(reinterpret_cast<const char *>(image), sizeof image);
    std::vector<std::uint32_t> rgba;
    int width = 0, height = 0;
    const auto read = [&] { return quick_state_thumb(0, rgba, width, height); };
    check(read() && width == 2 && height == 1 && rgba[0] == image[2] && rgba[1] == image[3], "thumbnail changed");
    fs::resize_file(thumb, 20);
    check(!read(), "truncated thumbnail accepted");
    fs::resize_file(thumb, 16 + 1024 * 1024 * 4 + 1);
    check(!read(), "oversize thumbnail accepted");
    fs::remove(thumb);
    fs::create_directory(thumb);
    check(!read(), "thumbnail directory accepted");
    fs::remove(thumb);
    std::ofstream(thumb).put('x');
}

void checkCollectionBounds() {
    using namespace ps2;
    state::Writer bytes;
    bytes.count(2);
    std::uint8_t value = 7;
    bytes.pod(value);
    const auto rejects = [&](auto parse) {
        state::Reader input(bytes.out.data(), bytes.out.size());
        try { parse(input); }
        catch (const std::runtime_error &) { return true; }
        return false;
    };
    std::string text = "ok!";
    check(rejects([&](auto &r) { r.str(text); }) && text == "ok!", "resized a truncated string");
    bytes.pod(value); // two bytes suffice only for elements serialized as bytes
    std::vector<std::uint32_t> vec{42};
    std::deque<std::uint32_t> queue{42};
    check(rejects([&](auto &r) { r.vec(vec); }) && vec.size() == 1 && vec.front() == 42, "resized a truncated vector");
    check(rejects([&](auto &r) { r.deque(queue); }) && queue.size() == 1 && queue.front() == 42, "resized a truncated deque");
    check(rejects([&](auto &r) { r.deque(queue, [&](auto &v) { r.pod(v); }); }) && queue.size() == 1,
          "kept partial variable records");
    state::Reader valid(bytes.out.data(), bytes.out.size());
    valid.vec(vec, [&](auto &v) { std::uint8_t byte; valid.pod(byte); v = byte; });
    check(vec == std::vector<std::uint32_t>{7, 7}, "rejected compact records");
}

void replaceDisc(const fs::path &path) {
    const auto time = fs::last_write_time(path);
    {
        std::fstream file(path, std::ios::binary | std::ios::in | std::ios::out);
        std::string header(65536, '\0');
        file.read(header.data(), header.size());
        const auto serial = header.find(ps2::g_options.program_path);
        check(serial != std::string::npos, "missing synthetic disc serial");
        file.seekp(static_cast<std::streamoff>(serial));
        file.write("TEST_543.21", 11);
        check(file.good(), "replacing the synthetic disc serial failed");
    }
    fs::last_write_time(path, time);
}

void checkPruning() {
    using namespace ps2;
    const auto previous = g_options.quick_dir;
    g_options.quick_dir = "retention";
    const fs::path dir = "retention/states";
    fs::create_directories(dir);
    const auto first = dir / older, foreign = dir / "quick_other.state";
    const auto backup = dir / (older + ".ps2");
    fs::copy_file("states/" + older, first);
    std::ofstream(backup).put('x');
    // Hard links keep the synthetic fixture small while exercising 20 entries.
    const auto add = [&](int i) {
        fs::create_hard_link("states/" + newer, dir / ("quick_" + std::to_string(i) + ".state"));
    };
    for (int i = 1; i < 20; ++i) add(i);
    fs::copy_file("states/" + newer, foreign);
    fs::last_write_time(first, fs::file_time_type::clock::now() - 60s);
    check(quick_state_names().size() == 21, "prune setup");
    replaceDisc(foreign); // preserve the cached timestamp
    const auto broken = dir / "quick_broken.state";
    fs::copy_file("states/" + newer, broken);
    fs::resize_file(broken, fs::file_size(broken) - 1);
    std::ofstream(dir / "quick_incomplete.state").put('x');
    std::ofstream(dir / "quick_notes.tmp").put('x');
    std::ofstream(dir / "quick_unfinished.state.tmp").put('x');
    quick::prune();
    check(fs::exists(first) && fs::exists(backup) && quick_state_names().size() == 20, "invalid files displaced a save");
    check(fs::exists(dir / "quick_notes.tmp") && !fs::exists(dir / "quick_unfinished.state.tmp"), "wrong temporary files pruned");

    // Allow the state write but block just its card copy. Even at the
    // retention limit a partial save must not evict the previous backup.
    const auto partial = dir / "quick_partial.state", blocked = dir / "quick_partial.state.ps2.tmp";
    fs::create_directory(blocked);
    quick::save("quick_partial");
    QuickNotice result;
    const auto deadline = std::chrono::steady_clock::now() + 10s;
    while (!quick_notice(result) && std::chrono::steady_clock::now() < deadline) std::this_thread::sleep_for(5ms);
    check(result.kind == 4 && result.text.find("Quick save created") != std::string::npos &&
          result.text.find("card backup failed") != std::string::npos && result.text.find('/') == std::string::npos,
          "card copy failure was not reported clearly");
    check(!quick_state_identity("quick_partial.state").empty() && quick_state_names().size() == 21,
          "partial save lost the new state or pruned a previous save");
    check(fs::exists(first) && fs::exists(backup) && !fs::exists(dir / "quick_partial.state.ps2"),
          "partial save changed the backups");
    fs::remove(partial);
    fs::remove(blocked);

    add(20);
    fs::rename(dir, "retention/held");
    fs::create_directory_symlink("held", dir);
    quick::prune();
    check(fs::exists(first) && fs::exists(backup), "prune followed a directory symlink");
    fs::remove(dir);
    fs::rename("retention/held", dir);
    quick::prune();
    check(!fs::exists(first) && !fs::exists(backup) && quick_state_names().size() == 20, "oldest save was not pruned");
    check(fs::exists(foreign) && fs::exists(broken), "pruned a foreign or damaged file");

    // Saves imported via Files can have future timestamps. Even with 20
    // later files in this directory, the new state must survive pruning.
    const auto published = dir / "quick_clock.state";
    fs::copy_file("states/" + newer, published);
    fs::last_write_time(published, fs::file_time_type::clock::now() - 1h);
    quick::prune(fs::absolute(published));
    check(fs::is_regular_file(published) && quick_state_names().size() == 20, "clock rollback displaced the new state");

    // An interrupted import can leave only the card, thumbnail or an
    // unavailable name. Never reuse the name of any of those files.
    std::ofstream(dir / "quick_repeat.state.ps2").put('x');
    std::ofstream(dir / "quick_repeat_2.state.thumb").put('x');
    fs::create_symlink("missing", dir / "quick_repeat_3.state");
    check(quick::unique_name(dir, "quick_repeat") == "quick_repeat_4", "save would reuse an occupied name");
    for (int n = 4; n <= 100; ++n) std::ofstream(dir / ("quick_repeat_" + std::to_string(n) + ".state")).put('x');
    check(quick::unique_name(dir, "quick_repeat").empty(), "name exhaustion would overwrite a state");
    g_options.quick_dir = previous;
}

void checkGraphicsStates() {
    using namespace ps2;
    state::Writer data;
    gs::state(data);
    // The CPU state ends with the scale and two empty arrays. Supply all
    // declared bytes so a malformed size cannot pass as mere truncation.
    const auto prefix = data.out.size() - 3 * sizeof(std::uint32_t);
    const auto accepts = [&](std::uint32_t scale, std::uint32_t words, std::uint32_t colors) {
        data.out.resize(prefix);
        data.pod(scale);
        for (auto n : {words, colors}) {
            data.pod(n);
            data.out.resize(data.out.size() + n * sizeof(std::uint32_t));
        }
        state::Reader in(data.out.data(), data.out.size());
        try { gs::state(in); }
        catch (const std::runtime_error &) { return false; }
        return true;
    };
    constexpr auto words = gs::kMemorySize / 4;
    check(accepts(1, 0, 0) && accepts(1, words, 512) && accepts(2, 4 * words, 512), "valid state rejected");
    check(!accepts(0, 1, 512) && !accepts(2, words, 512), "inconsistent graphics memory accepted");
    check(!accepts(1, words, 1), "incomplete palette accepted");
}
} // namespace

int main() try {
    Scratch scratch;
    using namespace ps2;
    g_options.quick_dir = ".";
    g_options.program_path = "TEST_123.45";
    g_options.memcard_path = "card.ps2";
    const std::string card(16384 * 528, static_cast<char>(0xff));
    std::ofstream("card.ps2", std::ios::binary).write(card.data(), card.size());
    boot(0x100000, {g_options.program_path});
    checkCollectionBounds();
    checkGraphicsStates();
    quick_load_named("");
    expectFailure();

    const auto now = fs::file_time_type::clock::now();
    writeSave(older, 11, now - 20s);
    writeSave(newer, 22, now - 10s);
    checkPruning();
    std::ofstream("states/" + newer + ".ps2") << "unrelated card";
    auto listed = quick_state_names();
    check(listed == std::vector<std::string>{newer, older}, "initial list");
    checkPickerIdentity();

    // reserve() rejects an impossible hint without allocating. A valid file
    // must still be refused when the rollback snapshot cannot be made.
    const auto hint = quick::g_size_hint;
    quick::g_size_hint = std::vector<std::uint8_t>().max_size() + 1;
    quick_load_named(older);
    expectFailure();
    quick::g_size_hint = hint;

    // A newly completed write can change which file occupies the first row.
    const auto selected = quick_state_identity(listed.front());
    std::thread ui([&] { quick_load_named(listed.front(), selected); });
    ui.join();
    listed.clear();
    expectNotice(0);
    fs::last_write_time("states/" + older, now - 5s);
    expectLoad(22);
    quick_load_pick(1);
    quick_request(QuickKey::load);
    expectLoad(22);
    quick_request(QuickKey::load);
    expectLoad(11);

    // Multiple loads in one frame coalesce. Whichever request won must take
    // its own selection with it, including a plain "newest" request.
    quick_load_named(newer);
    quick_request(QuickKey::load);
    expectLoad(11);
    quick_request(QuickKey::load);
    quick_load_named(newer);
    expectLoad(22);

    quick_load_named(newer);
    fs::remove("states/" + newer);
    expectFailure();
    fs::create_directory("states/quick_folder.state");
    fs::create_symlink(older, "states/quick_alias.state");
    check(quick_state_names() == std::vector<std::string>{older}, "non-file was offered as a save");
    std::ofstream("states/quick_invalid.state") << "incomplete";
    for (const auto &name : std::vector<std::string>{"", "../" + older, "states/" + older, older + '\0',
                                                   "quick_folder.state", "quick_alias.state", "quick_invalid.state"}) {
        check(quick_state_identity(name).empty(), "invalid picker identity");
        quick_load_named(name);
        expectFailure();
    }
    quick_load_named(older);
    g_options.program_path = "TEST_543.21";
    expectFailure();
    g_options.program_path = "TEST_123.45";
    fs::remove("states/quick_invalid.state");
    checkFileBounds();

    // Expire the request deterministically without sleeping for the watchdog.
    quick_watchdog();
    quick_load_named(newer);
    quick::g_asked_at.fetch_sub(60000);
    quick_watchdog();
    expectNotice(4);
    quick::service();
    QuickNotice unused;
    check(!quick_notice(unused), "expired request was still served");
    quick_request(QuickKey::load);
    expectLoad(11);

    // A save and a named load requested together run in that order. A plain
    // load after the worker finishes must find the just-written state.
    g_ram[marker] = 33;
    quick_request(QuickKey::save);
    quick_load_named(older);
    quick::service();
    expectNotice(2);
    check(g_ram[marker] == 11, "worker changed the selection");
    quick_request(QuickKey::load);
    expectLoad(33);
    check(fs::file_size("states/" + quick_state_names().front() + ".ps2") == card.size(), "missing card copy after a full save");

    // Replacing the file in Files can preserve its name and timestamp, so
    // the cached disc check for the menu can still describe the old file.
    quick_load_named(older);
    replaceDisc("states/" + older);
    expectFailure();

    flush_memory_card();
    std::ifstream current("card.ps2", std::ios::binary);
    check(std::string(std::istreambuf_iterator<char>(current), {}) == card, "memory card changed");
    std::puts("Quick save selection and card preservation passed");
    return 0;
} catch (const std::exception &e) {
    std::fprintf(stderr, "Quick save selection failed. %s\n", e.what());
    return 1;
}
