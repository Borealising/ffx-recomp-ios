// Standalone offscreen Metal test. The background, atlases and draw lists
// below are synthetic. No game files, display, window or MetalFX required.
#import "../NativeText.hpp"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>

namespace {
using namespace ps2::gs::gpu::spatial;
using ffx::fx::NativeText;
using Word = std::uint32_t;
constexpr Word neutral = 0x80808080;
constexpr unsigned left = 3, top = 5, width = 64, height = 32;
constexpr unsigned screenW = width + 9, screenH = height + 12;

void expect(bool ok, const char *reason) {
    if (!ok) {
        std::fprintf(stderr, "Native text failed: %s\n", reason);
        std::exit(1);
    }
}

// Independent CPU reference. Bilinear interpolation precedes byte
// modulation. Do the signed blend before clamping to the display range.
int channel(const Atlas &atlas, float u, float v, unsigned shift) {
    const float x = u - .5f, y = v - .5f;
    const int ix = int(std::floor(x)), iy = int(std::floor(y));
    const float fx = x - ix, fy = y - iy;
    auto at = [&](int dx, int dy) {
        const auto row = std::clamp(iy + dy, 0, int(atlas.height) - 1);
        const auto col = std::clamp(ix + dx, 0, int(atlas.width) - 1);
        return int((atlas.pixels[row * atlas.width + col] >> shift) & 255);
    };
    float a = at(0, 0) * (1 - fx) + at(1, 0) * fx;
    float b = at(0, 1) * (1 - fx) + at(1, 1) * fx;
    return int(a * (1 - fy) + b * fy + .5f);
}

Word reference(unsigned x, unsigned y, const Text &text) {
    if (x < left || x >= left + width || y < top || y >= top + height) return 0xff000000;
    int rgb[] = {int(17*x + 11*y + 13) & 255, int(47*x + 3*y + 19) & 255, int(73*x + 5*y + 53) & 255};
    float cx = (x - left + .5f) * text.width / width, cy = (y - top + .5f) * text.height / height;
    for (const Glyph &g : text.glyphs) {
        if (cx < g.x0 || cx >= g.x1 || cy < g.y0 || cy >= g.y1) continue;
        float u = g.u0 + (cx - g.x0) / (g.x1 - g.x0) * (g.u1 - g.u0);
        float v = g.v0 + (cy - g.y0) / (g.y1 - g.y0) * (g.v1 - g.v0);
        auto modulated = [&](unsigned i) {
            const int value = channel(*g.sheet, u, v, 8 * i);
            const int tint = (g.rgba >> (8 * i)) & 255;
            return std::min(255, value * tint / 128);
        };
        const int a = modulated(3);
        if (!a) continue;
        for (unsigned i = 0; i < 3; ++i) {
            const int delta = (modulated(i) - rgb[i]) * a;
            rgb[i] = std::clamp(rgb[i] + int(std::floor(delta / 128.0)), 0, 255);
        }
    }
    return 0xff000000u | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
}

struct Renderer {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLRenderPipelineState> world;
    id<MTLTexture> screen;

    Renderer() {
        expect(queue, "Metal is required");
        static const char *shader = R"metal(
            #include <metal_stdlib>
            using namespace metal;
            vertex float4 triangle(uint i [[vertex_id]]) {
                return float4(i == 1 ? 3.f : -1.f, i == 2 ? 3.f : -1.f, 0.f, 1.f);
            }
            fragment half4 background(float4 pos [[position]]) {
                uint x = uint(pos.x), y = uint(pos.y);
                uint3 c = uint3(17*x + 11*y + 13, 47*x + 3*y + 19, 73*x + 5*y + 53) & 255u;
                return half4(half3(c) / 255.h, 1.h);
            }
        )metal";
        auto lib = [device newLibraryWithSource:[NSString stringWithUTF8String:shader] options:nil error:nil];
        expect(lib, "test background shader");
        auto pipeline = [MTLRenderPipelineDescriptor new];
        pipeline.vertexFunction = [lib newFunctionWithName:@"triangle"];
        pipeline.fragmentFunction = [lib newFunctionWithName:@"background"];
        pipeline.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        world = [device newRenderPipelineStateWithDescriptor:pipeline error:nil];
        auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                      width:screenW height:screenH mipmapped:NO];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageRenderTarget;
        screen = [device newTextureWithDescriptor:desc];
        expect(world && screen, "offscreen target");
    }

    void check(const NativeText &slot, const Text &text) {
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = screen;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        auto cmd = [queue commandBuffer];
        auto render = [cmd renderCommandEncoderWithDescriptor:pass];
        [render setViewport:MTLViewport{left, top, width, height, 0, 1}];
        [render setRenderPipelineState:world];
        [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        slot.draw(render);
        [render endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        expect(cmd.status == MTLCommandBufferStatusCompleted, "command completion");
        std::array<Word, screenW * screenH> pixels{};
        [screen getBytes:pixels.data() bytesPerRow:screenW * 4 fromRegion:MTLRegionMake2D(0, 0, screenW, screenH) mipmapLevel:0];
        for (unsigned y = 0; y < screenH; ++y) {
            for (unsigned x = 0; x < screenW; ++x) {
                const Word got = pixels[y * screenW + x], expected = reference(x, y, text);
                if (got != expected) {
                    std::fprintf(stderr, "Pixel (%u,%u) expected %08x got %08x\n", x, y, expected, got);
                    expect(false, "composite mismatch");
                }
            }
        }
    }
};

Sheet solid(Word color) {
    return std::make_shared<Atlas>(Atlas{1, 1, {color}});
}

void test(Renderer &renderer) {
    NativeText a, b;
    const auto atlas = std::make_shared<Atlas>(Atlas{4, 2, {
        0x00ff1177, 0x407923a1, 0x8087fea5, 0xff3a4dd5,
        0x801324b8, 0x01030201, 0x3f317f7d, 0x7efefefe}});
    auto white = solid(0x80ffffff);
    Text text{16, 8, {
        {atlas, 0, 0, 8, 4, 0, 0, 4, 2, neutral},
        {atlas, 8, 0, 16, 4, 0, 0, 4, 2, 0x6067bafe},
        {white, 0, 4, 8, 8, 0, 0, 1, 1, 0x4051631b},
        {white, 8, 4, 16, 8, 0, 0, 1, 1, 0x0011ffff},
        {white, 2.25f, 3.25f, 6.25f, 7.25f, 0, 0, 1, 1, 0x30155317},
        {atlas, 5, 2, 9, 6, .25f, 0, 2.25f, 2, neutral}
    }};
    expect(!NativeText::precompile(nil), "missing device for precompilation");
    auto program = NativeText::precompile(renderer.device);
    expect(program && a.prepare(renderer.device, text, program), "precompiled pipeline");
    renderer.check(a, text);
    a.clear();
    renderer.check(a, {});
    expect(b.prepare(renderer.device, text), "second slot");
    renderer.check(b, text);

    // Force different colors through every image cache entry, while a
    // prepared frame on the other slot still needs its original textures.
    Text crowded{16, 8, {}};
    for (unsigned i = 0; i < 16; ++i)
        crowded.glyphs.push_back({solid(0x8030ee00 + 9*i), float(i), 0, float(i + 1), 8, 0, 0, 1, 1, neutral});
    for (unsigned i = 0; i < 240; ++i) {
        Glyph glyph = crowded.glyphs[i % 16];
        glyph.rgba = 0x40308090 + i;
        crowded.glyphs.push_back(glyph);
    }
    expect(a.prepare(renderer.device, crowded), "atlas eviction and instance buffer growth");
    renderer.check(b, text);
    renderer.check(a, crowded);
    crowded.glyphs.push_back({solid(0x80773218), 0, 0, 1, 1, 0, 0, 1, 1, neutral});
    expect(!a.prepare(renderer.device, crowded), "too many distinct atlases");
    renderer.check(a, {});

    auto reject = [&](Text bad) {
        expect(!b.prepare(renderer.device, bad), "invalid input accepted");
    };
    auto invalid = text;
    invalid.glyphs.back().sheet.reset();
    reject(invalid);
    renderer.check(b, {});  // no stale draws, including the valid prefix
    invalid.glyphs.back().sheet = std::make_shared<Atlas>(Atlas{2, 2, {0x80ffffff}});
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().x1 = std::numeric_limits<float>::quiet_NaN();
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().x0 = -.5f;
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().u0 = Glyph::leftLimit;
    expect(b.prepare(renderer.device, invalid), "clamped left edge");
    renderer.check(b, invalid);
    invalid.glyphs.back().u1 = 0;
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().u0 = -.125f;
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().u1 = float(atlas->width) + .25f;
    reject(invalid);
    invalid = text;
    invalid.glyphs.back().y1 = invalid.glyphs.back().y0;
    reject(invalid);
    invalid = text;
    invalid.width = 0;
    reject(invalid);
    invalid = text;
    invalid.glyphs.resize(4097, text.glyphs[0]);
    reject(invalid);
    reject({});
    expect(!b.prepare(nil, text), "missing device");
    expect(b.prepare(renderer.device, text), "reuse after rejected frame");
    renderer.check(b, text);
}

void testCache(Renderer &renderer) {
    NativeText slots[2];
    std::weak_ptr<const Atlas> old;
    Text text{16, 8, {}};
    for (unsigned i = 0; i < 10; ++i) {
        auto sheet = std::make_shared<Atlas>();
        sheet->width = 512;
        sheet->height = 793;
        sheet->pixels.assign(sheet->width * sheet->height, 0x8048519a + 5*i);
        text.glyphs.push_back({sheet, float(i), 0, float(i + 1), 8, 0, 0, 512, 793, neutral});
    }
    old = text.glyphs.back().sheet;
    for (int i = 0; i < 24; ++i) @autoreleasepool {
        auto &slot = slots[i % 2];
        slot.clear();
        expect(slot.prepare(renderer.device, text), "shared atlas preparation");
        renderer.check(slot, text);
    }
    for (auto &slot : slots) slot.clear();
    text.glyphs.clear();
    expect(old.expired(), "cache kept the CPU atlas alive");
}
} // namespace

int main() {
    @autoreleasepool {
        Renderer renderer;
        @autoreleasepool { test(renderer); }
        testCache(renderer);
        std::puts("Native text: exact BGRA, blending, sampling, viewport, order, cache and rejection passed");
    }
}
