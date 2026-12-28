// A test of this PC that runs by itself (27/12/2026), for a tester whose machine we do not have (the first one: a Steam Deck). It only exists where a test.txt is beside FFX Recomp.exe, and
// no release has one: Play then asks once, and does the test in the place of the game. It starts a new game with a memory card of its own, by pressing the buttons that test.txt says, keeps
// a quick save of that moment, and from it goes round the places of test.txt once for each of its runs, each with its own settings. How long the pictures took goes to one log, the newest of the
// folder: the one RecompLauncher's Export Logs takes. The player's memory card, saves and settings are not read or written: the test has a folder of its own, deleted at the end.
//   title Steam Deck
//   save 12400 9800:up:4 9860-12300/60:cross:4    the start: the frame of the quick save, and the buttons (one, or one every 60 frames)
//   frames 300 170                                frames in each place, and how many of its first ones do not count (the place is loading)
//   tour 368/0/3 69/0/130/1/700                   the places: room/entrance/story, and when they are not the usual /walk/frames (engine system.cpp test_tour)
//   keys smaa=off hd_scenery=on                   lines of keys.ini for every run
//   run 2x | free | scale=2 PS2_X=1               a run: its name, its pace (free: as fast as it goes; 50 or 60 Hz: the game's own; warm: free and not counted), its own keys.ini lines and variables
#include <sstream>
namespace pc_test {
struct Place { unsigned room = 0, entrance = 0; int story = 0, walk = 2; unsigned frames = 0; };
struct Run { std::wstring name; std::string pace = "free", keys; std::vector<std::wstring> env; };
struct Plan {
    std::wstring title;
    unsigned long long save_at = 0;
    std::vector<std::wstring> presses;
    unsigned each = 300, skip = 170;
    std::vector<Place> places;
    std::string keys;
    std::vector<Run> runs;
};
struct Took { double ms = 0, worst = 0; unsigned late = 0, count = 0; };   // of a place, or of a whole run

static const wchar_t *say(const wchar_t *en, const wchar_t *pt) { return std::string(lang_code(g_lang)) == "pt" ? pt : en; }   // (a test, not the game: these two languages)
static std::wstring plan_path() { return g_dir + L"\\test.txt"; }
static std::wstring done_path() { return g_data + L"\\test_done.txt"; }
static bool by_itself() { wchar_t v[8]; return GetEnvironmentVariableW(L"FFX_TEST_AUTO", v, 8) != 0; }   // (no questions: for testing the test)
static std::string id_of(const std::string &text) {
    unsigned h = 2166136261u;
    for (unsigned char c : text) h = (h ^ c) * 16777619u;
    char b[16];
    std::snprintf(b, sizeof b, "%08x", h);
    return b;
}
static bool wanted() {
    const std::string text = read_text(plan_path());
    return !text.empty() && read_text(done_path()).compare(0, 8, id_of(text)) != 0;
}

static std::string trimmed(const std::string &s) {
    const size_t a = s.find_first_not_of(" \t\r"), b = s.find_last_not_of(" \t\r");
    return a == std::string::npos ? std::string() : s.substr(a, b - a + 1);
}
static void take_lines(const std::string &from, std::string &keys, std::vector<std::wstring> *env) {
    std::istringstream w(from);
    std::string k;
    while (w >> k) {
        const size_t eq = k.find('=');
        if (eq == std::string::npos) continue;
        if (k.compare(0, 4, "PS2_") == 0) { if (env) env->push_back(from_utf8(k)); }
        else keys += k.substr(0, eq) + " = " + k.substr(eq + 1) + "\n";
    }
}
static Plan read_plan() {
    Plan p;
    std::istringstream in(read_text(plan_path()));
    std::string line;
    while (std::getline(in, line)) {
        line = trimmed(line);
        if (line.empty() || line[0] == '#') continue;
        std::istringstream w(line);
        std::string what, b;
        w >> what;
        if (what == "title") p.title = from_utf8(trimmed(line.substr(5)));
        else if (what == "save") {
            w >> p.save_at;
            while (w >> b) {
                unsigned long long a = 0, z = 0, step = 0;
                char rest[40] = "";
                if (std::sscanf(b.c_str(), "%llu-%llu/%llu:%39s", &a, &z, &step, rest) == 4 && step)
                    for (; a <= z; a += step) p.presses.push_back(std::to_wstring(a) + L":" + from_utf8(rest));
                else p.presses.push_back(from_utf8(b));
            }
        } else if (what == "frames") w >> p.each >> p.skip;
        else if (what == "tour") {
            while (w >> b) {
                Place q;
                q.frames = p.each;
                if (std::sscanf(b.c_str(), "%u/%u/%d/%d/%u", &q.room, &q.entrance, &q.story, &q.walk, &q.frames) >= 3) p.places.push_back(q);
            }
        } else if (what == "keys") take_lines(line.substr(4), p.keys, nullptr);
        else if (what == "run") {
            const size_t a = line.find('|'), c = a == std::string::npos ? a : line.find('|', a + 1);
            if (c == std::string::npos) continue;
            Run r;
            r.name = from_utf8(trimmed(line.substr(3, a - 3))), r.pace = trimmed(line.substr(a + 1, c - a - 1));
            take_lines(line.substr(c + 1), r.keys, &r.env);
            p.runs.push_back(r);
        }
    }
    return p;
}

// one start of the game's program, with the keys.ini and the memory card of the test's folder; all it says goes to `said`. False: it did not get to frame `until`
static bool start_one(const std::wstring &tmp, const std::wstring &args, std::vector<std::wstring> env, const std::string &keys, unsigned long long until, DWORD most, std::string &said) {
    DeleteFileW((tmp + L"\\f.txt").c_str());
    write_text(tmp + L"\\keys.ini", keys);
    const std::wstring rules = g_dir + L"\\test_rules.txt";   // (what makes a fight start at the first steps)
    for (const std::wstring &e : {L"PS2_TEST_FRAMES=" + std::to_wstring(until), L"PS2_FRAME_LOG=" + tmp + L"\\f.txt", std::wstring(L"PS2_SPEED_EVERY=5"), std::wstring(L"PS2_ACH_EVENTS="), std::wstring(L"PS2_MODS="),
                                  L"PS2_CHEATS_FILE=" + (exists(rules) ? rules : std::wstring()), std::wstring(exists(rules) ? L"PS2_CHEATS=test" : L"PS2_CHEATS="), std::wstring(L"PS2_EE_LIVE_RESCAN=")}) env.push_back(e);
    said.clear();
    Proc p;
    if (!start_proc(p, game_program(), L"--disc " + q(disc_arg()) + L" --window --game-dir " + q(cache_dir()) + L" --memcard " + q(tmp + L"\\card.ps2") + L" --quick-dir " + q(tmp) + L" --no-record " + args, env, false)) return false;
    const ULONGLONG began = GetTickCount64();
    const auto take = [&](const std::string &l) { said += l, said += '\n'; };
    for (;;) {
        const bool ended = drain(p, take);
        if (WaitForSingleObject(p.process, ended ? 1000 : 30) == WAIT_OBJECT_0) break;
        if (GetTickCount64() - began > most) TerminateProcess(p.process, 9);
        MSG m;
        while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) TranslateMessage(&m), DispatchMessageW(&m);
    }
    drain(p, take);
    if (!p.text.empty()) take(p.text);
    CloseHandle(p.process);
    CloseHandle(p.out);
    return said.find("frame limit reached") != std::string::npos;
}

// how long the frames of [from, to) took, of the program's own list: "<frame> <ms> ..."
static Took took(const std::vector<std::pair<unsigned long long, double>> &all, unsigned long long from, unsigned long long to, double due) {
    Took t;
    for (const auto &[f, ms] : all)
        if (f >= from && f < to) {
            t.ms += ms, t.worst = std::max(t.worst, ms), ++t.count;
            if (due > 0 && ms > due * 1.4) ++t.late;
        }
    if (t.count) t.ms /= t.count;
    return t;
}

// The whole test. False: it was not done (the player said no, closed the game's window, or something is missing): the game is played as always
static bool run() {
    const std::string text = read_text(plan_path());
    const Plan plan = read_plan();
    if (!plan.save_at || plan.places.empty() || plan.runs.empty() || !effects_compiled(cache_dir())) return false;
    const std::wstring title = L"FFX Recomp: " + std::wstring(say(L"test", L"teste")) + (plan.title.empty() ? L"" : L" (" + plan.title + L")");
    unsigned long long frames = 0;
    for (const Place &q : plan.places) frames += q.frames;
    const unsigned minutes = 2 + static_cast<unsigned>(static_cast<double>(frames) / 55 * static_cast<double>(plan.runs.size()) / 60 + 0.99);
    if (!by_itself() && MessageBoxW(g_win, (say(L"This is a test version. The test runs by itself for about ", L"Esta é uma versão de teste. O teste corre sozinho durante uns ") + std::to_wstring(minutes) +
                                            say(L" minutes: the game opens and closes several times, and jumps from place to place.\n\nDon't touch anything while it runs, and keep the charger plugged in.\n\nOK: start the test.\nCancel: just play.",
                                                L" minutos: o jogo abre e fecha várias vezes e salta de sítio em sítio.\n\nNão mexas em nada enquanto corre, e deixa o carregador ligado.\n\nOK: começar o teste.\nCancelar: jogar sem teste.")).c_str(),
                                    title.c_str(), MB_OKCANCEL | MB_ICONINFORMATION | MB_SETFOREGROUND) != IDOK) return false;
    run_game(false, true);   // (the environment the game gets from the launcher, without starting it)
    if (g_win) ShowWindow(g_win, SW_HIDE);
    const std::wstring tmp = g_data + L"\\cache\\test-run";
    remove_tree(tmp);
    make_dirs(tmp);
    SYSTEMTIME now;
    GetLocalTime(&now);
    wchar_t stamp[40];
    std::swprintf(stamp, 40, L"%04d-%02d-%02d_%02d-%02d", now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute);
    std::string out = "test \"" + to_utf8(plan.title) + "\" (" + id_of(text) + "), version " + trimmed(read_text(g_dir + L"\\VERSION")) + ", " + to_utf8(stamp) + (under_wine() ? ", through Wine or Proton" : "") + "\n", full, said;
    const auto note = [&](size_t k) { return std::wstring(L"PS2_START_NOTE=") + say(L"Test ", L"Teste ") + std::to_wstring(k) + say(L" of ", L" de ") + std::to_wstring(plan.runs.size() + 1) + say(L": don't touch anything", L": não mexas em nada"); };
    std::wstring presses;
    for (const std::wstring &b : plan.presses) presses += L" --press " + b;
    const std::vector<std::wstring> fast = {L"PS2_NO_LIMIT=1", L"PS2_PRESENT_PACE=0", L"PS2_PRESENT_MODE=immediate"};
    std::vector<std::wstring> env = fast;
    env.push_back(note(1)), env.push_back(L"PS2_SAVE_TEST=" + std::to_wstring(plan.save_at));
    const std::string base = "volume = 0\nfps = off\nvram = off\nrefresh_note = off\n" + plan.keys;
    bool ok = start_one(tmp, std::wstring(ntsc_disc() ? L"--ntsc" : L"--pal") + presses, env, base + "scale = 1\nhd_scenery = off\n", plan.save_at + 60, 900000, said);
    full += "\n==== the start\n" + said;
    const std::vector<std::wstring> made = files_in(tmp + L"\\states", L"*.state");
    ok = ok && !made.empty();
    const std::wstring save = made.empty() ? std::wstring() : tmp + L"\\states\\" + made.back();
    std::wstring shown;
    std::string tour;
    unsigned long long at = plan.save_at + 100;
    for (const Place &q : plan.places) tour += std::to_string(at) + " " + std::to_string(q.room) + " " + std::to_string(q.entrance) + " " + std::to_string(q.story) + " " + std::to_string(q.walk) + "\n", at += q.frames;
    write_text(tmp + L"\\tour.txt", tour);
    if (!ok) out += "the start did not work\n";
    for (size_t k = 0; ok && k < plan.runs.size(); ++k) {
        const Run &r = plan.runs[k];
        const bool is_free = r.pace != "50" && r.pace != "60";
        const double due = r.pace == "60" ? 1000.0 / 60 : r.pace == "50" ? 20.0 : 0;
        env = is_free ? fast : std::vector<std::wstring>();
        env.push_back(note(k + 2)), env.push_back(L"PS2_TEST_TOUR=" + tmp + L"\\tour.txt");
        env.insert(env.end(), r.env.begin(), r.env.end());
        std::string keys = base;
        std::istringstream own(r.keys);
        for (std::string l; std::getline(own, l);) keys = ini_set(keys, trimmed(l.substr(0, l.find('='))), l);
        CopyFileW((save + L".ps2").c_str(), (tmp + L"\\card.ps2").c_str(), FALSE);
        const bool whole = start_one(tmp, std::wstring(r.pace == "60" || ntsc_disc() ? L"--ntsc" : L"--pal") + L" --load-state " + q(save), env, keys, at, 600000, said);
        full += "\n==== " + to_utf8(r.name) + " | " + r.pace + " | " + r.keys + said;
        std::vector<std::pair<unsigned long long, double>> all;
        std::istringstream f(read_text(tmp + L"\\f.txt"));
        for (std::string l; std::getline(f, l);) {
            unsigned long long n = 0;
            double ms = 0;
            if (std::sscanf(l.c_str(), "%llu %lf", &n, &ms) == 2) all.push_back({n, ms});
        }
        Took sum;
        std::string row;
        unsigned long long from = plan.save_at + 100;
        for (const Place &q2 : plan.places) {
            const Took t = took(all, from + std::min(plan.skip, q2.frames / 2), from + q2.frames, due);
            from += q2.frames;
            if (!t.count) continue;
            sum.ms += t.ms * t.count, sum.count += t.count, sum.late += t.late, sum.worst = std::max(sum.worst, t.worst);
            char b[120];
            std::snprintf(b, sizeof b, "  %u/%d %.1f (%.0f)", q2.room, q2.story, t.ms, t.worst);
            row += b;
        }
        if (sum.count) sum.ms /= sum.count;
        char b[300];
        std::snprintf(b, sizeof b, "%-28s %4s: %5.1f a second, %5.2f ms each, longest %3.0f ms, %u of %u late%s |%s\n", to_utf8(r.name).c_str(), r.pace.c_str(), sum.ms > 0 ? 1000 / sum.ms : 0.0, sum.ms, sum.worst, sum.late, sum.count,
                      whole ? "" : ", STOPPED BEFORE THE END", "");
        out += b;
        out += "    " + row + "\n";
        if (r.pace != "warm" && sum.count) {
            wchar_t w[200];
            if (is_free) std::swprintf(w, 200, L"%ls: %.0f\n", r.name.c_str(), 1000 / sum.ms);
            else std::swprintf(w, 200, say(L"%ls: %.1f of %d\n", L"%ls: %.1f de %d\n"), r.name.c_str(), 1000 / sum.ms, r.pace == "60" ? 60 : 50);
            shown += w;
        }
        if (!whole && said.find("frame limit reached") == std::string::npos && said.find("[crash]") == std::string::npos) { ok = false; break; }   // (the window was closed)
    }
    make_dirs(saves_dir() + L"\\logs");
    const std::wstring log = saves_dir() + L"\\logs\\test_" + stamp + L".log";
    write_text(log, out + full);
    remove_tree(tmp);
    if (ok) write_text(done_path(), id_of(text) + "\n");
    if (!by_itself())
        MessageBoxW(nullptr, ok ? (say(L"The test is done. Thank you!\n\nPictures a second:\n", L"Teste acabado. Obrigado!\n\nImagens por segundo:\n") + shown +
                                   say(L"\nNow send the result. In RecompLauncher (desktop mode): Settings > About > Export Logs. It leaves a zip on the desktop.\n\nFrom now on, Play opens the game.",
                                       L"\nFalta mandar o resultado. No RecompLauncher (no ambiente de trabalho): Definições > Acerca de > Exportar registos. Fica um zip no ambiente de trabalho.\n\nA partir de agora, Jogar abre o jogo.")).c_str()
                                : say(L"The test stopped before the end. Press Play to try again.", L"O teste parou antes do fim. Carrega em Jogar para tentar outra vez."),
                    title.c_str(), MB_OK | (ok ? MB_ICONINFORMATION : MB_ICONWARNING) | MB_SETFOREGROUND | MB_TOPMOST);
    return true;
}
}  // namespace pc_test
