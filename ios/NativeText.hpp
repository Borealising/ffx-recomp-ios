#pragma once
#import <Metal/Metal.h>
#include "gs/gpu/spatial_text.hpp"

#include <algorithm>
#include <array>
#include <memory>
#include <new>
#include <vector>

namespace ffx::fx {

// One instance per output slot. Prepare and draw on the renderer thread.
// Reuse the instance buffer only after the slot's last Metal command completes.
struct NativeText {
private:
    using Atlas = ps2::gs::gpu::spatial::Atlas;
    using Sheet = ps2::gs::gpu::spatial::Sheet;
    using Text = ps2::gs::gpu::spatial::Text;
    static constexpr unsigned maxSheets = 16, maxGlyphs = 4096;
    static constexpr size_t maxTexels = 16u << 20;  // 64 MiB of cached RGBA data

    struct Quad {
        float x0, y0, x1, y1, u0, v0, u1, v1;
        std::uint32_t rgba;
    };
    static_assert(sizeof(Quad) == 36);
    struct Run {
        id<MTLTexture> image;
        unsigned first, count;
    };
    std::vector<Run> runs;
    id<MTLBuffer> instances{};

    static id<MTLRenderPipelineState> makePipeline(id<MTLDevice> device) {
        // Integer atlas reads and a color attachment fetch keep the GS's
        // byte-space math, including signed rounding and alpha above 128.
        static const char *source = R"metal(
            #include <metal_stdlib>
            using namespace metal;
            struct Quad {
                float x0, y0, x1, y1, u0, v0, u1, v1;
                uint rgba;
            };
            struct Varyings {
                float4 position [[position]];
                float2 uv;
                uint rgba [[flat]];
            };
            vertex Varyings textVertex(uint vertexID [[vertex_id]], uint glyph [[instance_id]],
                                       const device Quad *quads [[buffer(0)]]) {
                Quad q = quads[glyph];
                bool right = vertexID & 1u, bottom = vertexID & 2u;
                return {float4(right ? q.x1 : q.x0, bottom ? q.y1 : q.y0, 0, 1),
                        float2(right ? q.u1 : q.u0, bottom ? q.v1 : q.v0), q.rgba};
            }
            fragment float4 textPixel(Varyings v [[stage_in]], float4 under [[color(0)]],
                                      texture2d<uint, access::read> sheet [[texture(0)]]) {
                float2 edge = v.uv - 0.5f;
                float2 f = fract(edge);
                int2 p = int2(floor(edge));
                int2 limit = int2(sheet.get_width(), sheet.get_height()) - 1;
                uint2 a = uint2(clamp(p, int2(0), limit));
                uint2 b = uint2(clamp(p + 1, int2(0), limit));
                float4 top = mix(float4(sheet.read(a)), float4(sheet.read(uint2(b.x, a.y))), f.x);
                float4 bottom = mix(float4(sheet.read(uint2(a.x, b.y))), float4(sheet.read(b)), f.x);
                uint4 texel = uint4(mix(top, bottom, f.y) + 0.5f);
                uint4 tint = (uint4(v.rgba) >> uint4(0, 8, 16, 24)) & 255u;
                uint4 src = min((texel * tint) >> 7u, uint4(255));
                if (!src.a) discard_fragment();
                int3 dst = int3(under.rgb * 255.0f + 0.5f);
                int3 rgb = dst + (((int3(src.rgb) - dst) * int(src.a)) >> 7);
                return float4(float3(clamp(rgb, int3(0), int3(255))) / 255.0f, 1);
            }
        )metal";
        NSError *error = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:[NSString stringWithUTF8String:source] options:nil error:&error];
        if (!lib) {
#if DEBUG
            NSLog(@"Native text shader: %@", error.localizedDescription);
#endif
            return nil;
        }
        MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
        desc.vertexFunction = [lib newFunctionWithName:@"textVertex"];
        desc.fragmentFunction = [lib newFunctionWithName:@"textPixel"];
        if (!desc.vertexFunction || !desc.fragmentFunction) return nil;
        desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        return [device newRenderPipelineStateWithDescriptor:desc error:nil];
    }

    // The slots share immutable textures. The weak key prevents a newly
    // generated sheet reusing the same address from inheriting old pixels.
    struct Cache {
        struct Entry {
            std::weak_ptr<const Atlas> source;
            id<MTLTexture> image;
        };
        id<MTLRenderPipelineState> pipeline{};
        std::vector<Entry> recent;
        size_t texels{};

        id<MTLTexture> image(const Sheet &sheet) {
            for (auto it = recent.begin(); it != recent.end(); ++it) {
                if (it->source.lock() == sheet) {
                    std::rotate(it, it + 1, recent.end());
                    return recent.back().image;
                }
            }
            while (recent.size() >= maxSheets || texels + sheet->pixels.size() > maxTexels) {
                id<MTLTexture> old = recent.front().image;
                texels -= old.width * old.height;
                recent.erase(recent.begin());
            }
            auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Uint
                                                                          width:sheet->width height:sheet->height mipmapped:NO];
            desc.storageMode = MTLStorageModeShared;
            desc.usage = MTLTextureUsageShaderRead;
            id<MTLTexture> texture = [pipeline.device newTextureWithDescriptor:desc];
            if (!texture) return nil;
            [texture replaceRegion:MTLRegionMake2D(0, 0, sheet->width, sheet->height) mipmapLevel:0
                         withBytes:sheet->pixels.data() bytesPerRow:sheet->width * 4];
            recent.push_back({sheet, texture});
            texels += sheet->pixels.size();
            return texture;
        }
    };
    std::shared_ptr<Cache> cache;

    static bool valid(const Text &text) {
        if (!text.width || !text.height || text.width > 8192 || text.height > 8192 ||
            text.glyphs.empty() || text.glyphs.size() > maxGlyphs) return false;
        std::array<const Atlas *, maxSheets> seen{};
        unsigned count = 0;
        size_t texels = 0;
        for (const auto &g : text.glyphs) {
            const Atlas *s = g.sheet.get();
            if (!s || !s->width || !s->height || s->width > 8192 || s->height > 8192 ||
                size_t(s->width) * s->height != s->pixels.size()) return false;
            if (!(0 <= g.x0 && g.x0 < g.x1 && g.x1 <= text.width &&
                  0 <= g.y0 && g.y0 < g.y1 && g.y1 <= text.height &&
                  ps2::gs::gpu::spatial::Glyph::leftLimit <= g.u0 && g.u1 > 0 && g.u0 < g.u1 && g.u1 <= s->width &&
                  0 <= g.v0 && g.v0 < g.v1 && g.v1 <= s->height)) return false;
            if (std::find(seen.begin(), seen.begin() + count, s) == seen.begin() + count) {
                if (count == maxSheets || (texels += s->pixels.size()) > maxTexels) return false;
                seen[count++] = s;
            }
        }
        return true;
    }

public:
    void clear() { runs.clear(); }

    // Compile before the console clock starts when the player has already
    // opted in. Only the program survives a change in scene resolution.
    static id<MTLRenderPipelineState> precompile(id<MTLDevice> device) {
        return device ? makePipeline(device) : nil;
    }

    bool prepare(id<MTLDevice> device, const Text &text, id<MTLRenderPipelineState> program = nil) {
        clear();
        if (!device || !valid(text)) return false;
        try {
            // No persistent cache after the last slot is destroyed.
            static thread_local std::weak_ptr<Cache> shared;
            if (!cache || cache->pipeline.device != device) {
                cache = shared.lock();
                if (!cache || cache->pipeline.device != device) {
                    cache = std::make_shared<Cache>();
                    cache->pipeline = program.device == device ? program : makePipeline(device);
                    if (!cache->pipeline) return false;
                    shared = cache;
                }
            }
            const size_t bytes = sizeof(Quad) * text.glyphs.size();
            if (instances.device != device || instances.length < bytes) {
                const size_t capacity = (bytes + 4095u) & ~size_t(4095);
                instances = [device newBufferWithLength:capacity options:MTLResourceStorageModeShared];
            }
            auto *out = static_cast<Quad *>(instances.contents);
            if (!out) return false;
            const float sx = 2.f / text.width, sy = 2.f / text.height;
            const Atlas *previous = nullptr;
            for (unsigned i = 0; i < text.glyphs.size(); ++i) {
                const auto &g = text.glyphs[i];
                if (g.sheet.get() != previous) {
                    id<MTLTexture> image = cache->image(g.sheet);
                    if (!image) { clear(); return false; }
                    runs.push_back({image, i, 0});
                    previous = g.sheet.get();
                }
                ++runs.back().count;
                out[i] = {g.x0*sx - 1, 1 - g.y0*sy, g.x1*sx - 1, 1 - g.y1*sy, g.u0, g.v0, g.u1, g.v1, g.rgba};
            }
            return true;
        } catch (const std::bad_alloc &) {
            clear();
            return false;
        }
    }

    void draw(id<MTLRenderCommandEncoder> render) const {
        if (runs.empty()) return;
        [render setRenderPipelineState:cache->pipeline];
        [render setVertexBuffer:instances offset:0 atIndex:0];
        for (const auto &run : runs) {
            [render setFragmentTexture:run.image atIndex:0];
            [render drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
                     instanceCount:run.count baseInstance:run.first];
        }
    }
};
} // namespace ffx::fx
