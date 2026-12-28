// varre_zip.cpp <folder> <disc image>...: is there a piece of a game in what we give away? Every 32 bytes in a row of every file of the folder are looked for in the discs (at any place in the file, at every 32nd byte of
// the disc: a copied piece of 64 bytes or more is always found). Runs of a few values (zeros, ramps) do not count. Prints file, place, length and where it is on the disc. Built and run by varre_zip.py.
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>
namespace fs = std::filesystem;
constexpr std::size_t W = 32;
constexpr std::uint64_t M = 0x9E3779B97F4A7C15ull | 1;
static std::uint64_t mix(std::uint64_t h) { h ^= h >> 31; h *= 0xBF58476D1CE4E5B9ull; return h ^ (h >> 29); }
static bool plain(const unsigned char *p) {   // few different values, or steps all alike: tables of zeros, ramps, padding
    bool seen[256] = {}; int n = 0, step = 0;
    for (std::size_t i = 0; i < W; ++i) if (!seen[p[i]]) seen[p[i]] = true, ++n;
    if (n < 10) return true;
    for (std::size_t i = 2; i < W; ++i) step += static_cast<unsigned char>(p[i] - p[i - 1]) == static_cast<unsigned char>(p[i - 1] - p[i - 2]);
    return step > 20;
}
static std::vector<unsigned char> whole(const fs::path &p) {
    std::ifstream in(p, std::ios::binary | std::ios::ate); if (!in) return {};
    std::vector<unsigned char> v(static_cast<std::size_t>(in.tellg())); in.seekg(0); in.read(reinterpret_cast<char *>(v.data()), static_cast<std::streamsize>(v.size())); return v;
}
template <class F> static void windows(const std::vector<unsigned char> &v, F f) {   // the hash of every 32 bytes in a row
    if (v.size() < W) return;
    std::uint64_t top = 1, h = 0;
    for (std::size_t i = 1; i < W; ++i) top *= M;
    for (std::size_t i = 0; i < W; ++i) h = h * M + v[i] + 1;
    for (std::size_t i = 0;; ++i) { f(i, mix(h)); if (i + W >= v.size()) break; h = (h - (v[i] + 1ull) * top) * M + v[i + W] + 1; }
}
int main(int argc, char **argv) {
    if (argc < 3) return std::fprintf(stderr, "varre_zip <folder> <disc>...\n"), 2;
    std::vector<fs::path> files; std::uint64_t bytes = 0;
    for (const auto &e : fs::recursive_directory_iterator(argv[1])) if (e.is_regular_file()) files.push_back(e.path()), bytes += e.file_size();
    std::vector<std::uint64_t> bits(std::size_t{1} << 27);   // 2^33 bits
    for (const auto &p : files) { const auto v = whole(p); windows(v, [&](std::size_t, std::uint64_t h) { bits[(h >> 31) >> 6] |= 1ull << ((h >> 31) & 63); }); }
    std::printf("%zu files, %.1f MB\n", files.size(), static_cast<double>(bytes) / 1e6);
    std::unordered_map<std::uint64_t, std::pair<int, std::uint64_t>> maybe;   // hash -> disc, place
    for (int d = 2; d < argc; ++d) {
        std::FILE *f = std::fopen(argv[d], "rb"); if (!f) { std::printf("no disc: %s\n", argv[d]); return 2; }
        std::vector<unsigned char> b(16u << 20); std::uint64_t at = 0; std::size_t n;
        while ((n = std::fread(b.data(), 1, b.size(), f)) >= W) {
            for (std::size_t i = 0; i + W <= n; i += W) {
                std::uint64_t h = 0; for (std::size_t k = 0; k < W; ++k) h = h * M + b[i + k] + 1;
                h = mix(h); if (!(bits[(h >> 31) >> 6] >> ((h >> 31) & 63) & 1) || plain(&b[i])) continue;
                maybe.try_emplace(h, d - 2, at + i);
            }
            at += n;
        }
        std::fclose(f); std::printf("disc %d read: %.2f GB, %zu places to look at\n", d - 2, static_cast<double>(at) / 1e9, maybe.size());
    }
    std::size_t total = 0;
    for (const auto &p : files) {
        const auto v = whole(p); struct Run { std::size_t from, to; int disc; std::uint64_t at; }; std::vector<Run> runs;
        windows(v, [&](std::size_t i, std::uint64_t h) {
            const auto it = maybe.find(h); if (it == maybe.end()) return;
            if (!runs.empty() && i <= runs.back().to + 64) runs.back().to = i + W; else runs.push_back({i, i + W, it->second.first, it->second.second});
        });
        if (runs.empty()) continue;
        std::sort(runs.begin(), runs.end(), [](const Run &a, const Run &b) { return a.to - a.from > b.to - b.from; }); total += runs.size();
        std::printf("%s: %zu pieces\n", fs::relative(p, argv[1]).generic_string().c_str(), runs.size());
        for (std::size_t k = 0; k < runs.size() && k < 6; ++k) {
            std::printf("    at %zX, %zu bytes, disc %d at %llX: ", runs[k].from, runs[k].to - runs[k].from, runs[k].disc, static_cast<unsigned long long>(runs[k].at));
            for (std::size_t j = 0; j < 24; ++j) std::printf("%02X", v[runs[k].from + j]);
            std::printf("  "); for (std::size_t j = 0; j < 32; ++j) { const char c = static_cast<char>(v[runs[k].from + j]); std::printf("%c", c >= 32 && c < 127 ? c : '.'); } std::printf("\n");
        }
    }
    std::printf("pieces in all: %zu\n", total); return 0;
}
