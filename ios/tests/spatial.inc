// Offscreen MetalFX coverage for blit.mm. Only the drawable is replaced.
// The wgpu producer, native texture sharing, scaler and final copy are real.
namespace fx = ffx::fx;
namespace spatial = ps2::gs::gpu::spatial;

constexpr spatial::Size panel(u32 scale) {
    return {512 * scale, 416 * scale, 2732, 2048, 2730, 2048};
}

void drawPattern(Metal &metal, WGPUTextureView input, spatial::Size size, unsigned phase) {
    // Rotate the quadrants between submissions so an old frame is detectable.
    constexpr u32 rgba[] = {0xff0000ff, 0xff00ff00, 0xffff0000, 0xff00ffff};
    std::vector<u32> colors;
    for (unsigned i = 0; i < 4; ++i) colors.push_back(rgba[(i + phase) % 4]);
    const u32 blit[] = {2, 2, 0, 0, 0, size.inputWidth, size.inputHeight, nearest};
    auto group = metal.makeGroup(colors, blit);
    WGPURenderPassColorAttachment color = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    color.view = input;
    color.loadOp = WGPULoadOp_Clear;
    color.storeOp = WGPUStoreOp_Store;
    WGPURenderPassDescriptor pass = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    pass.colorAttachmentCount = 1;
    pass.colorAttachments = &color;
    auto encoder = wgpuDeviceCreateCommandEncoder(metal.device, nullptr);
    auto rp = wgpuCommandEncoderBeginRenderPass(encoder, &pass);
    wgpuRenderPassEncoderSetPipeline(rp, metal.pipelines[1]);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, group, 0, nullptr);
    wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    wgpuRenderPassEncoderRelease(rp);
    auto commands = wgpuCommandEncoderFinish(encoder, nullptr);
    wgpuQueueSubmit(metal.queue, 1, &commands);
    wgpuCommandBufferRelease(commands);
    wgpuCommandEncoderRelease(encoder);
    wgpuBindGroupRelease(group);
}

void checkScreen(id<MTLTexture> screen, unsigned phase) {
    constexpr u32 bgra[] = {0xffff0000, 0xff00ff00, 0xff0000ff, 0xffffff00};
    const auto w = screen.width, h = screen.height;
    std::vector<u32> pixels(w * h);
    [screen getBytes:pixels.data() bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    for (size_t y = 0; y < h; ++y) {
        const auto row = &pixels[y * w];
        if (row[0] != 0xff000000 || row[w - 1] != 0xff000000) fail("MetalFX side bars changed");
        // Avoid the transitions sharpened by MetalFX. Check both edges of
        // the active viewport and both interior quadrants on each side.
        if (y % 128 != 64) continue;
        for (size_t x : {size_t(1), w / 4, w * 3 / 4, w - 2}) {
            const u32 expected = bgra[(phase + (x >= w / 2) + 2 * (y >= h / 2)) % 4];
            if ((row[x] >> 24) != 255) fail("MetalFX alpha changed");
            for (int shift : {0, 8, 16}) {
                if (std::abs(int((row[x] >> shift) & 255) - int((expected >> shift) & 255)) > 4) {
                    std::fprintf(stderr, "MetalFX pixel (%zu,%zu) expected %08x got %08x\n", x, y, expected, row[x]);
                    fail("Incorrect MetalFX frame, color or alignment");
                }
            }
        }
    }
}

void checkSpatial(Metal &metal) {
    using namespace std::chrono_literals;
    static WGPUDevice device;
    static unsigned allocations, reject;
    static std::atomic<unsigned> shown{}, dropped{};
    device = metal.device;
    auto native = (__bridge id<MTLDevice>)wgpuDeviceGetNativeMetalDevice(device);
    if (!fx::available(native)) fail("MetalFX Spatial is unavailable");
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                   width:panel(2).screenWidth
                                                                  height:panel(2).screenHeight mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageRenderTarget;
    auto screen = [native newTextureWithDescriptor:desc];
    if (!screen) fail("No MetalFX test target");
    fx::install(nil);
    fx::testTarget(screen);
    auto &host = spatial::presenter;
    const auto start = fx::metrics();
    const auto begin = [](u32 scale) {
        return spatial::presenter.begin(device, format, panel(scale), [](
                const WGPUTextureDescriptor &td, WGPUTexture &texture, WGPUTextureView &view) {
            if (++allocations == reject) return false;
            texture = wgpuDeviceCreateTexture(device, &td);
            if (texture) view = wgpuTextureCreateView(texture, nullptr);
            return view != nullptr;
        });
    };
    // At 5x the source is taller than the panel. Fall back without allocating.
    if (begin(5) || fx::metrics().state != fx::State::size || allocations) fail("MetalFX accepted downscaling");
    const auto fallback = [&](u32 scale) {
        const auto s = panel(scale);
        metal.compare({s.inputWidth, s.inputHeight, s.width, s.height}, spatial::option | bilinear | 1);
    };
    @autoreleasepool { fallback(5); }
    reject = 2; // fail partway through ring allocation
    if (begin(2) || fx::metrics().state != fx::State::memory || allocations != reject) fail("Missing allocation fallback");
    if (begin(2) || allocations != reject) fail("MetalFX retried an unchanged low-memory configuration");
    @autoreleasepool { fallback(2); }
    host.reset();

    unsigned submitted = 0;
    auto frame = [&](u32 scale, bool redraw, bool stale = false, const spatial::Text *text = nullptr) {
        auto input = begin(scale);
        if (!input || fx::metrics().state != fx::State::running) fail("MetalFX failed to begin");
        drawPattern(metal, input, panel(scale), ++submitted);
        if (text && (!host.text || !host.text(*text))) fail("MetalFX rejected native text");
        if (stale) {
            fx::setInactive(true);
            fx::setInactive(false);
        }
        const bool accepted = host.present(metal.queue, [](bool visible) {
            if (visible) ++shown;
            else ++dropped;
        }, redraw);
        if (accepted == stale) fail("Incorrect MetalFX submission result");
    };
    auto drained = [&](unsigned skipped = 0) {
        const auto stats = fx::metrics();
        if (fx::poll() || dropped != skipped || shown + skipped != submitted ||
            stats.frames != start.frames + shown || stats.failures != start.failures)
            fail("MetalFX did not complete each submission exactly once");
    };
    for (u32 scale : {2, 3, 4}) @autoreleasepool {
        frame(scale, true); // a paused redraw must complete before returning
        drained();
        checkScreen(screen, submitted);
        const auto before = fx::metrics();
        constexpr unsigned batch = 13; // final colors must differ from the paused redraw
        for (unsigned i = 0; i < batch; ++i) frame(scale, false);
        const auto deadline = std::chrono::steady_clock::now() + 10s;
        while (fx::poll() || shown != submitted) {
            if (std::chrono::steady_clock::now() >= deadline) fail("MetalFX async timeout");
            std::this_thread::sleep_for(1ms);
        }
        drained();
        checkScreen(screen, submitted);
        const auto after = fx::metrics();
        std::printf("MetalFX %ux to 2730x2048, %u frames, mean GPU %.3f ms, mean slot wait %.3f ms\n", scale, batch,
                    double(after.gpuUS - before.gpuUS) / (1000 * batch), double(after.waitUS - before.waitUS) / (1000 * batch));
    }

    // One physical pixel wide at every source scale. Sampling this stroke
    // before the scaler would soften it or paint one of its neighbours.
    auto sheet = std::make_shared<spatial::Atlas>();
    sheet->width = sheet->height = 2;
    sheet->pixels.assign(4, 0x80aa22de);
    constexpr float unit = 512.f / 2730.f;
    const spatial::Text text{512, 416, {{sheet, 128 * unit, 16, 129 * unit, 32, 0, 0, 2, 2, 0x80808080}}};
    for (u32 scale : {2, 3, 4}) @autoreleasepool {
        const auto before = fx::metrics();
        for (int i = 0; i < 4; ++i) {
            frame(scale, true, false, i < 2 ? &text : nullptr);
            drained();
            checkScreen(screen, submitted);
            u32 line[3]{};
            [screen getBytes:line bytesPerRow:sizeof line fromRegion:MTLRegionMake2D(128, 96, 3, 1) mipmapLevel:0];
            if (line[0] != line[2] || (i < 2 ? line[1] != 0xffde22aa : line[1] != line[0]))
                fail("Native text alignment or slot reuse");
        }
        const auto after = fx::metrics();
        if (after.textFrames != before.textFrames + 2 || after.glyphs != before.glyphs + 2 ||
            after.textFallbacks != before.textFallbacks) fail("Incorrect native text metrics");
    }
    std::printf("Native text retained a one-pixel stroke at 2x, 3x and 4x without leaking into reused slots.\n");
    // Reset and reconfiguration drain previously queued work. Backgrounding
    // between begin and present must reject the old frame on return.
    for (u32 scale : {2, 4, 2, 3, 2}) frame(scale, false);
    host.reset();
    drained();
    if (fx::metrics().state != fx::State::idle) fail("MetalFX reset did not clear state");
    checkScreen(screen, submitted);
    frame(2, true, true, &text);
    drained(1);
    checkScreen(screen, submitted - 1);
    frame(2, false);
    fx::shutdown();
    drained(1);
    checkScreen(screen, submitted);
    if (host.begin || host.present || host.reset || host.text) fail("MetalFX presenter still installed");
    device = nullptr;
    std::printf("MetalFX passed. %u displayed, %u stale frame rejected.\n", shown.load(), dropped.load());
}
