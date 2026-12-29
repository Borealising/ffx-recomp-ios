// Presentation-only HD text. The console keeps its original framebuffer,
// including every glyph. Capture a second, clean background just before
// eligible letters and ask the host to paint them after spatial scaling.
// This file is included inside gpu.cpp's drawing-thread namespace.
namespace ink {
struct Picture {
    std::uint32_t fbp{}, fbw{}, psm{}, scale{}, epoch{};
    std::uint64_t seq{}, frame{};
    bool slim{};
    spatial::Text text;
    bool matched{};
};
struct Layer {
    Picture picture;
    WGPUBuffer world{};
    WGPUBindGroup blit{};
    std::uint64_t bytes{};
    void clear() {
        if (blit) wgpuBindGroupRelease(blit);
        if (world) wgpuBufferRelease(world);
        *this = {};
    }
    bool allocate(std::uint64_t length) {
        if (world && bytes == length && blit) return true;
        clear();
        if (!g_blit_layout || !g_blit_params || !smaa::dummy || length > (16u << 20)) return false;
        world = make_buffer_checked(length, WGPUBufferUsage_Storage);
        if (!world) return false;
        blit = blit_group_for(world);
        bytes = length;
        return blit != nullptr;
    }
};
struct Candidate {
    Picture picture;
    std::size_t start{}, end{}, offset{};
    std::uint32_t count{};
    std::vector<unsigned> letters;
};
Candidate pending;
Layer layers[2], *showing{}, *writing{};
WGPUBindGroup capture{};
constexpr unsigned none = ~0u;
std::uint32_t auxiliary = none;
std::uint64_t extra_rasters{};

void encoded() {
    if (capture) wgpuBindGroupRelease(capture);
    capture = nullptr;
    writing = nullptr;
    auxiliary = none;
}
void reset() {
    encoded();
    pending = {};
    showing = nullptr;
    for (auto &layer : layers) layer.clear();
    if (!retained.empty()) {
        for (auto &[key, image] : g_letter_pictures) image.native.reset();
        retained.clear();
    }
}
bool plain(const DisplaySource &s) {
    return s.width == 512 && s.height && s.height <= 512 && s.fbw == 8 &&
           s.psm == PSMCT24 && !s.dbx && !s.dby && !s.halved && !s.overlay.active && !s.flat;
}
bool unchanged(const Picture &p) {
    if (p.text.glyphs.empty() || p.epoch != g_picture_epoch || p.scale != g_scale ||
        p.slim != g_letters_slim.load(std::memory_order_relaxed) || p.seq > g_id.seq ||
        (!p.matched && g_seen_frame.load(std::memory_order_relaxed) - p.frame > 4)) return false;
    const auto range = pages(p.fbp, p.fbw, p.psm, 0, 0, int(p.text.width) - 1, int(p.text.height) - 1);
    if (range.hi <= range.lo || range.hi - range.lo > kMemorySize) return false;
    for (auto q = range.lo >> 13; q <= ((range.hi - 1) >> 13); ++q)
        if (g_id.touched[q & 511u] > p.seq) return false;
    return true;
}
spatial::Sheet lookup(std::uint32_t packed) {
    constexpr unsigned base = kCachedWords + kDecodedWords;
    const auto shift = (packed >> 28) & 7u, at = packed & 0x0FFFFFFFu;
    if (at < base || (shift != 1 && shift != 2)) return {};
    const auto found = g_override_slots.find(at - base);
    if (found == g_override_slots.end()) return {};
    const auto &slot = found->second;
    if (slot.owner != 3 || !slot.entry || !slot.cached || *slot.cached != packed) return {};
    const auto &sheet = static_cast<const LetterPicture *>(slot.entry)->native;
    if (!sheet || (sheet->width >> (2 - shift)) * (((sheet->height - 1) >> (2 - shift)) + 1) != slot.words)
        return {};
    return sheet;
}
// A battle HUD shares its final batch with world effects. The original
// snapshot, mip table and raster commands stay intact. Only the selected
// letters may move, and every later read must be independent of their writes.
bool independent(const Batch &b, std::uint32_t count, std::uint32_t snapshot, std::size_t start,
                 const std::vector<unsigned> &letters) {
    if (letters.empty() || b.minx < 0 || b.miny < 0 || b.maxx >= int(b.fbw * 64) || b.maxy >= int(g_last_src.height)) return false;
    if (snapshot && (!start || g_commands[start - 1].pipeline != kSnapshot)) return false;
    if (b.any_mip && b.mips.size() / kMipWords != b.setups.size() / kSetupWords) return false;

    // pages() returns an unwrapped byte range. Refuse wrap or overlap
    // anywhere in the source picture, including untouched rows.
    const auto span = [&](unsigned bp, unsigned format) {
        return pages(bp, b.fbw, format, 0, 0, int(g_last_src.width) - 1, int(g_last_src.height) - 1);
    };
    const Range color = span(b.fbp, b.fpsm), depth = span(b.zbp, b.zpsm);
    if (color.hi > kMemorySize || (b.zte && (depth.hi > kMemorySize || color.overlaps(depth.lo, depth.hi)))) return false;

    // group_tiles places every tile touching a heavy primitive into a
    // regular raster group. No light group may contain a deferred letter.
    const bool light = std::any_of(g_commands.begin() + start, g_commands.end(), [](const Command &c) { return c.light != 0; });
    if (light && g_prim_keys.size() < count) return false;
    std::size_t next = 0;
    for (unsigned i = letters.front(); i < count; ++i) {
        const auto *rec = b.prims.data() + std::size_t(i) * kPrimWords;
        const auto *w = b.setups.data() + std::size_t(rec[0]) * kSetupWords;
        const auto *mip = b.any_mip ? b.mips.data() + std::size_t(rec[0]) * kMipWords : nullptr;
        if (next < letters.size() && letters[next] == i) {
            // A nonzero TEX1 record can just distinguish nearest minification
            // from linear magnification. Selected HD sprites use fixed UV
            // coordinates, so the shader's mip_pick always receives q=1.
            // Require exactly one bilinear sample from the base level.
            if (mip && mip[0] && (!(mip[0] & 0x80000000u) || mip_top_of(mip) || sprite_filter(mip[0], 1.0f) != 1)) return false;
            if ((w[0] & 512u) || (light && !(g_prim_keys[i] & kHeavy))) return false;
            ++next;
            continue;
        }

        // Nonletters are already disjoint in screen space (selectGlyphs).
        // A decoded base level is immutable. A later raw texture read must
        // be wholly outside the framebuffer and any active depth buffer.
        if ((w[0] & (128u | 512u)) || ((w[7] >> 28) & 3u)) return false;
        if (!(w[0] & 2u)) continue;
        if (mip && mip_top_of(mip)) return false;
        if (w[24] != 0xFFFFFFFFu) continue;
        if (region_repeat(w)) return false;
        const int x1 = std::max((1 << (w[15] & 255u)) - 1, int(w[18] >> 16));
        const int y1 = std::max((1 << (w[15] >> 8)) - 1, int(w[19] >> 16));
        const Range t = region(w[12], w[13], w[14], 0, 0, x1, y1);
        if (t.hi > kMemorySize || t.overlaps(color.lo, color.hi) || (b.zte && t.overlaps(depth.lo, depth.hi))) return false;
    }
    return true;
}

void consider(const Batch &b, std::uint32_t count, std::uint32_t snapshot, std::size_t start) {
    // Only the final raster batch can be separated. A later draw might
    // obscure text, sample the framebuffer, or replace it with a fade.
    if (!pending.letters.empty()) pending = {};
    if (!requested() || !g_dec_on || !plain(g_last_src) || g_live || g_split || g_profile_out ||
        g_bench.capturing || hw::enabled() || hwcache::g_on || mid::g_on || g_fast ||
        b.fbw != g_last_src.fbw || b.fpsm != g_last_src.psm ||
        b.fbp == g_last_src.fbp || !count || count > 4096 || start >= g_commands.size() ||
        (g_letter_marks.empty() && g_cell_marks.empty())) return;
    Picture next{b.fbp, b.fbw, b.fpsm, g_scale, g_picture_epoch.load(), g_id.seq,
                 g_seen_frame.load(std::memory_order_relaxed), g_letters_slim_now, {}};
    if (!spatial::selectGlyphs(b.prims.data(), count, kPrimWords, b.setups.data(),
            unsigned(b.setups.size() / kSetupWords), kSetupWords, g_last_src.width, g_last_src.height,
            lookup, next.text, pending.letters) ||
        !independent(b, count, snapshot, start, pending.letters)) {
        pending.letters.clear();
        return;
    }
    pending.picture = std::move(next);
    pending.start = start;
    pending.end = g_commands.size();
    pending.offset = b.prims.begin;
    pending.count = count;
}

// Called after the asynchronous tile jobs finish, before place_shapes adjusts
// offsets. Keep the original tile lists and variant selection for both passes.
// The second pass can move a letter past unrelated shapes only when their
// bounds are disjoint. Neither pass changes the order of overlapping draws.
void split() {
    if (pending.letters.empty()) return;
    Candidate task = std::move(pending);
    pending = {};
    const auto &p = task.picture;
    if (!g_spatial_target || !requested() || !unchanged(p) || !g_shapes.empty() ||
        task.offset + std::size_t(task.count) * kPrimWords != g_shapes.begin ||
        task.end > g_commands.size() || task.start >= task.end || task.end - task.start > 32 ||
        film_showing() || crop_film() || mid::g_on || g_overlay.on) return;
    for (auto i = task.end; i < g_commands.size(); ++i)
        if (g_commands[i].pipeline != kDisplay) return;
    for (auto i = task.start; i < task.end; ++i) {
        const auto &c = g_commands[i];
        if (c.pipeline != kRaster || c.strips || c.add || c.layer ||
            c.param >= g_param_records.size() || g_param_records[c.param][1] != task.offset) return;
    }
    Layer *slot = nullptr;
    for (auto &l : layers) {
        if (&l == showing) continue;
        if (!slot || l.picture.frame < slot->picture.frame) slot = &l;
        if (l.picture.fbp == p.fbp && !l.picture.text.glyphs.empty()) { slot = &l; break; }
    }
    const unsigned w = p.text.width * p.scale, h = p.text.height * p.scale;
    if (!slot || !slot->allocate(std::uint64_t(w) * h * 4)) return;

    auto *first = g_shapes.words.data() + task.offset;
    std::vector<std::uint32_t> second(first, first + std::size_t(task.count) * kPrimWords);
    std::size_t at = 0;
    for (unsigned i = 0; i < task.count; ++i) {
        const bool glyph = at < task.letters.size() && task.letters[at] == i;
        at += glyph;
        auto *skip = (glyph ? first : second.data()) + std::size_t(i) * kPrimWords;
        skip[2] = 0x7FFF7FFFu;
        skip[3] = 0;
    }
    const auto offset = std::uint32_t(g_shapes.begin);
    g_shapes.append(second.data(), second.size());
    g_shapes.commit();
    // This kDisplay writes only to the private slot. The normal display
    // command still fills both ordinary field history and state previews.
    auxiliary = push_params({p.fbp, p.fbw, p.psm, 0, 0, p.text.width, p.text.height, 0, 0});
    std::vector<Command> extra{{kDisplay, (w + 7) / 8, (h + 7) / 8, auxiliary}};
    for (auto i = task.start; i < task.end; ++i) {
        auto c = g_commands[i];
        if (c.light) continue;  // independent() proved the group has no selected letters
        auto params = g_param_records[c.param];
        params[1] = offset;
        c.param = std::uint32_t(g_param_records.size());
        g_param_records.push_back(params);
        g_shape_params.push_back(c.param);
        extra.push_back(c);
    }
    extra_rasters += extra.size() - 1;  // exclude the auxiliary kDisplay
    g_commands.insert(g_commands.begin() + task.end, extra.begin(), extra.end());
    slot->picture = std::move(task.picture);
    writing = slot;
}
void bind() {
    if (writing) {
        capture = make_group(g_params, g_data, writing->world);
        if (!capture) writing->picture = {};
    }
}
void begin(const std::uint32_t words[16], bool redraw) {
    showing = nullptr;
    const auto &s = g_last_src;
    if (!requested()) {
        if (layers[0].world || layers[1].world || !retained.empty()) reset();
        return;
    }
    if (!plain(s) || !g_dec_on || words[15] || (words[7] & (8u | 16u)) ||
        words[0] != s.width * g_scale || words[1] != s.height * g_scale || crop_film() || film_showing()) return;
    for (auto &layer : layers) {
        const Picture &p = layer.picture;
        if (!layer.blit || p.fbp != s.fbp || p.fbw != s.fbw || p.psm != s.psm ||
            p.text.width != s.width || p.text.height != s.height || !unchanged(p)) continue;
        if (!spatial::presenter.text(p.text)) return;
        // A still menu can last indefinitely. After the initial flip,
        // rely on the page generations even when refreshes are skipped.
        layer.picture.matched = true;
        showing = &layer;
        // The separate buffer holds one progressive picture. Never change
        // g_last_raw, the saved fields, or the plain fallback parameters.
        if (redraw) {
            std::uint32_t args[8];
            std::memcpy(args, words, sizeof args);
            args[2] = args[3] = args[4] = 0;
            wgpuQueueWriteBuffer(g_queue, g_blit_params, 0, args, sizeof args);
        } else {
            post::g_blit[2] = post::g_blit[3] = post::g_blit[4] = 0;
        }
        return;
    }
}
} // namespace ink
