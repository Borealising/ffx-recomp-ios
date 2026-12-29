// Compare the stock and iPad fragment pipelines from one real WGSL module.
// Run with python3 ios/tests/metal.py on an Apple silicon Mac.
#include <webgpu/wgpu.h>
#ifdef FFX_SPATIAL_TEST
#import "../MetalFX.hpp"
#include "gs/gpu/spatial.hpp"
#include "gs/gpu/spatial_text.hpp"
#include <atomic>
#include <chrono>
#include <thread>
#endif

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <map>
#include <string>
#include <vector>

namespace {
using u32 = std::uint32_t;
constexpr auto format = WGPUTextureFormat_BGRA8Unorm;

[[noreturn]] void fail(const char *why) {
    std::fprintf(stderr, "Metal blit test failed. %s\n", why);
    std::exit(1);
}

struct BlitSize {
    u32 width, height, outWidth, outHeight, blend = 0;
    bool fractional = false; // quarter-pixel inset on each side, like a centred 4:3 viewport
};

// The optional low bit enables edge smoothing. Nearest always samples one texel.
constexpr u32 crisp = 0, bilinear = 2, sharp = 4, nearest = 32, bicubic = 4 | 64;
constexpr u32 modes[] = {crisp, crisp | 1, bilinear, bilinear | 1, sharp, sharp | 1, nearest, bicubic, bicubic | 1};

// High contrast edges, shallow diagonals, a gradient and deterministic noise.
// Source alpha varies. Each output pixel must be fully opaque.
u32 pixel(u32 x, u32 y, BlitSize s) {
    u32 rgb = (x * 255 / s.width) | ((y * 255 / s.height) << 8) | 0x540000;
    if (x * 3 < s.width) rgb = ((x / 3) ^ (y / 2)) & 1 ? 0xe92027 : 0x148ac5;
    else if (x * 3 < 2 * s.width && (3 * x + 7 * y) % 83 < 7) rgb = 0xffffff;
    else if (y * 2 < s.height) rgb = ((x * 312127 + y * 897089) * 17526931) & 0xffffff;
    return rgb | ((x + 7 * y) << 24);
}

struct Metal {
    WGPUInstance instance = wgpuCreateInstance(nullptr);
    WGPUAdapter adapter = nullptr;
    WGPUDevice device = nullptr;
    WGPUQueue queue;
    WGPUBindGroupLayout bindings;
    WGPURenderPipeline pipelines[2];

    explicit Metal(const std::string &code) {
        if (!instance) fail("Could not initialize WebGPU");
        WGPURequestAdapterOptions options = WGPU_REQUEST_ADAPTER_OPTIONS_INIT;
        options.backendType = WGPUBackendType_Metal;
        WGPURequestAdapterCallbackInfo request = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
        request.mode = WGPUCallbackMode_AllowSpontaneous;
        request.userdata1 = this;
        request.callback = [](auto status, WGPUAdapter a, WGPUStringView, void *context, void *) {
            if (status == WGPURequestAdapterStatus_Success) static_cast<Metal *>(context)->adapter = a;
        };
        wgpuInstanceRequestAdapter(instance, &options, request);
        WGPUAdapterInfo info = WGPU_ADAPTER_INFO_INIT;
        if (!adapter || wgpuAdapterGetInfo(adapter, &info) != WGPUStatus_Success ||
            info.backendType != WGPUBackendType_Metal) fail("No Metal adapter");
        wgpuAdapterInfoFreeMembers(info);

        WGPUDeviceDescriptor desc = WGPU_DEVICE_DESCRIPTOR_INIT;
        desc.uncapturedErrorCallbackInfo.callback = [](auto, auto, WGPUStringView message, void *, void *) {
            if (!message.data) fail("WebGPU error");
            const auto length = message.length == WGPU_STRLEN ? std::strlen(message.data) : message.length;
            fail(std::string(message.data, length).c_str());
        };
        WGPURequestDeviceCallbackInfo callback = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
        callback.mode = WGPUCallbackMode_AllowSpontaneous;
        callback.userdata1 = this;
        callback.callback = [](auto status, WGPUDevice d, WGPUStringView, void *context, void *) {
            if (status == WGPURequestDeviceStatus_Success) static_cast<Metal *>(context)->device = d;
        };
        wgpuAdapterRequestDevice(adapter, &desc, callback);
        if (!device) fail("No Metal device");
        queue = wgpuDeviceGetQueue(device);

        // Match the present pass in gpu.cpp, including the unused SMAA binding.
        WGPUBindGroupLayoutEntry entries[3]{};
        for (u32 i = 0; i < 3; ++i) {
            entries[i].binding = i;
            entries[i].visibility = WGPUShaderStage_Fragment;
            entries[i].buffer.type = i == 1 ? WGPUBufferBindingType_Uniform : WGPUBufferBindingType_ReadOnlyStorage;
        }
        WGPUBindGroupLayoutDescriptor group = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        group.entryCount = 3;
        group.entries = entries;
        bindings = wgpuDeviceCreateBindGroupLayout(device, &group);
        WGPUPipelineLayoutDescriptor layout = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
        layout.bindGroupLayoutCount = 1;
        layout.bindGroupLayouts = &bindings;
        WGPUShaderSourceWGSL source = WGPU_SHADER_SOURCE_WGSL_INIT;
        source.code = {code.data(), code.size()};
        WGPUShaderModuleDescriptor shader = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
        shader.nextInChain = &source.chain;
        auto module = wgpuDeviceCreateShaderModule(device, &shader);
        WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
        target.format = format;
        WGPUFragmentState fragment = WGPU_FRAGMENT_STATE_INIT;
        fragment.module = module;
        fragment.entryPoint = {"fs", 2};
        fragment.targetCount = 1;
        fragment.targets = &target;
        WGPURenderPipelineDescriptor render = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
        render.layout = wgpuDeviceCreatePipelineLayout(device, &layout);
        render.vertex.module = module;
        render.vertex.entryPoint = {"vs", 2};
        render.fragment = &fragment;
        pipelines[0] = wgpuDeviceCreateRenderPipeline(device, &render);
        WGPUConstantEntry extended = WGPU_CONSTANT_ENTRY_INIT;
        extended.key = {"EXTENDED_FILTERS", WGPU_STRLEN};
        extended.value = 0;
        fragment.constantCount = 1;
        fragment.constants = &extended;
        pipelines[1] = wgpuDeviceCreateRenderPipeline(device, &render);
        wgpuPipelineLayoutRelease(render.layout);
        wgpuShaderModuleRelease(module);
    }

    ~Metal() {
        for (auto pipe : pipelines) wgpuRenderPipelineRelease(pipe);
        wgpuBindGroupLayoutRelease(bindings);
        wgpuQueueRelease(queue);
        wgpuDeviceRelease(device);
        wgpuAdapterRelease(adapter);
        wgpuInstanceRelease(instance);
    }

    WGPUBuffer buffer(size_t size, WGPUBufferUsage usage, const void *data = nullptr) {
        WGPUBufferDescriptor desc = WGPU_BUFFER_DESCRIPTOR_INIT;
        desc.size = size;
        desc.usage = usage | WGPUBufferUsage_CopyDst;
        auto result = wgpuDeviceCreateBuffer(device, &desc);
        if (data) wgpuQueueWriteBuffer(queue, result, 0, data, size);
        return result;
    }

    WGPUBindGroup makeGroup(const std::vector<u32> &pixels, const u32 (&blit)[8]) {
        WGPUBuffer inputs[] = {
            buffer(pixels.size() * 4, WGPUBufferUsage_Storage, pixels.data()),
            buffer(sizeof blit, WGPUBufferUsage_Uniform, blit),
            buffer(blit[7] == 16 ? pixels.size() * 4 : 4, WGPUBufferUsage_Storage),
        };
        WGPUBindGroupEntry entries[3]{};
        for (u32 i = 0; i < 3; ++i) {
            entries[i].binding = i;
            entries[i].buffer = inputs[i];
            entries[i].size = wgpuBufferGetSize(inputs[i]);
        }
        WGPUBindGroupDescriptor bind = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bind.layout = bindings;
        bind.entryCount = 3;
        bind.entries = entries;
        auto group = wgpuDeviceCreateBindGroup(device, &bind);
        for (auto input : inputs) wgpuBufferRelease(input);
        return group;
    }

    void compare(BlitSize s, u32 mode, std::vector<u32> *image = nullptr) {
        const u32 count = s.width * s.height;
        std::vector<u32> pixels(16 + (1 + s.blend) * count);
        for (u32 frame = 0; frame <= s.blend; ++frame)
            for (u32 y = 0; y < s.height; ++y)
                for (u32 x = 0; x < s.width; ++x)
                    pixels[16 + frame * count + y * s.width + x] = pixel(x + 2 * frame, y + frame, s);
        const u32 viewportWidth = s.fractional ? s.outWidth - 1 : s.outWidth;
        const u32 blit[] = {s.width, s.height, 16, 16 + count, s.blend, viewportWidth, s.outHeight, mode};
        const bool control = mode == 16;
        auto group = makeGroup(pixels, blit);
        WGPUTextureDescriptor texture = WGPU_TEXTURE_DESCRIPTOR_INIT;
        texture.size = {s.outWidth, s.outHeight, 1};
        texture.format = format;
        texture.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc;
        auto output = wgpuDeviceCreateTexture(device, &texture);
        WGPURenderPassColorAttachment color = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        color.view = wgpuTextureCreateView(output, nullptr);
        color.loadOp = WGPULoadOp_Clear;
        color.storeOp = WGPUStoreOp_Store;
        WGPURenderPassDescriptor pass = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        pass.colorAttachmentCount = 1;
        pass.colorAttachments = &color;

        // Store both passes in one mapping. Ignore WebGPU's row padding.
        const u32 stride = (s.outWidth + 63) & ~63u;
        const u32 words = stride * s.outHeight;
        auto readback = buffer(2 * words * 4, WGPUBufferUsage_MapRead);
        auto encoder = wgpuDeviceCreateCommandEncoder(device, nullptr);
        for (u32 i = 0; i < 2; ++i) {
            auto rp = wgpuCommandEncoderBeginRenderPass(encoder, &pass);
            if (s.fractional) wgpuRenderPassEncoderSetViewport(rp, 0.25f, 0, s.outWidth - 0.5f, s.outHeight, 0, 1);
            wgpuRenderPassEncoderSetPipeline(rp, pipelines[i]);
            wgpuRenderPassEncoderSetBindGroup(rp, 0, group, 0, nullptr);
            wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
            wgpuRenderPassEncoderEnd(rp);
            wgpuRenderPassEncoderRelease(rp);
            WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
            src.texture = output;
            WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
            dst.buffer = readback;
            dst.layout.offset = i * words * 4;
            dst.layout.bytesPerRow = stride * 4;
            wgpuCommandEncoderCopyTextureToBuffer(encoder, &src, &dst, &texture.size);
        }
        auto commands = wgpuCommandEncoderFinish(encoder, nullptr);
        wgpuQueueSubmit(queue, 1, &commands);
        WGPUBufferMapCallbackInfo map = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
        map.mode = WGPUCallbackMode_AllowSpontaneous;
        map.callback = [](auto status, WGPUStringView, void *, void *) {
            if (status != WGPUMapAsyncStatus_Success) fail("Could not map output");
        };
        wgpuBufferMapAsync(readback, WGPUMapMode_Read, 0, 2 * words * 4, map);
        wgpuDevicePoll(device, true, nullptr);
        auto data = static_cast<const u32 *>(wgpuBufferGetConstMappedRange(readback, 0, 2 * words * 4));
        if (!data) fail("No pixel data");
        bool varied = false;
        for (u32 y = 0; y < s.outHeight; ++y) {
            if (image) {
                const u32 *row = data + words + y * stride;
                image->insert(image->end(), row, row + s.outWidth);
            }
            for (u32 x = 0; x < s.outWidth; ++x) {
                const u32 i = y * stride + x;
                const u32 a = data[i], b = data[i + words];
                if ((a >> 24) != 255 || (b >> 24) != 255) fail("Uncovered or translucent pixel");
                varied |= b != data[words];
                const bool native = s.width == s.outWidth && s.height == s.outHeight;
                if (!s.blend && (mode == nearest || (native && (mode == crisp || mode == bicubic)))) {
                    // Integer centre coordinates avoid sharing the shader's interpolation math.
                    const u32 sx = s.fractional ? (4 * x + 1) * s.width / (4 * s.outWidth - 2)
                                                : (2 * x + 1) * s.width / (2 * s.outWidth);
                    const u32 sy = (2 * y + 1) * s.height / (2 * s.outHeight);
                    const u32 rgba = pixel(sx, sy, s);
                    const u32 bgra = 0xff000000 | ((rgba & 255) << 16) | (rgba & 0xff00) | ((rgba >> 16) & 255);
                    if (a != bgra) {
                        std::fprintf(stderr, "%ux%u to %ux%u mode %u at (%u,%u) expected texel (%u,%u) %08x got %08x\n",
                                     s.width, s.height, s.outWidth, s.outHeight, mode, x, y, sx, sy, bgra, a);
                        fail("Incorrect source texel");
                    }
                }
                if (control ? a != 0xff000000 : a != b) {
                    std::fprintf(stderr, "%ux%u to %ux%u mode %u at (%u,%u) default %08x iPad %08x\n",
                                 s.width, s.height, s.outWidth, s.outHeight, mode, x, y, a, b);
                    fail("Unexpected blit result");
                }
            }
        }
        if (!varied && count > 1) fail("Flat output");
        wgpuBufferUnmap(readback);
        wgpuCommandBufferRelease(commands);
        wgpuCommandEncoderRelease(encoder);
        wgpuBufferRelease(readback);
        wgpuTextureViewRelease(color.view);
        wgpuTextureRelease(output);
        wgpuBindGroupRelease(group);
    }
};

#ifdef FFX_SPATIAL_TEST
#include "spatial.inc"
#endif

void checkFilters(Metal &metal) {
    // At more than 4x magnification even crisp and bilinear must differ.
    constexpr BlitSize large{31, 23, 127, 95};
    std::map<u32, std::vector<u32>> images;
    for (auto mode : modes) {
        auto &image = images[mode];
        metal.compare(large, mode, &image);
        for (const auto &[other, previous] : images) {
            if (other != mode && image == previous) {
                std::fprintf(stderr, "Modes %u and %u produced the same image\n", mode, other);
                fail("Indistinguishable enlargement filters");
            }
        }
    }
    std::vector<u32> fallback;
    metal.compare(large, 128 | bilinear | 1, &fallback);
    if (fallback != images[bilinear | 1]) fail("MetalFX fallback changed bilinear smoothing");
    std::vector<u32> point;
    metal.compare(large, nearest | 1, &point);
    if (point != images[nearest]) fail("Edge smoothing changed nearest texels");
    metal.compare({89, 63, 103, 79, 0, true}, nearest);
    // At x=2.25 in the first row, the checkerboard step has Catmull-Rom
    // weights 51/64 and 13/64 on its two colors. The result is opaque BGRA.
    std::vector<u32> step;
    metal.compare({16, 8, 32, 8}, bicubic, &step);
    if (step[5] != 0xffa5743f) fail("Incorrect Catmull-Rom interpolation");
    for (u32 aa : {0, 1}) {
        std::vector<u32> area, cubic;
        metal.compare({127, 101, 91, 73}, bilinear | aa, &area);
        metal.compare({127, 101, 91, 73}, bicubic | aa, &cubic);
        if (area != cubic) fail("Plain bicubic sharpened a reduction");
    }
}
} // namespace

int main(int argc, char **argv) {
    if (argc != 2) fail("Expected blit.wgsl");
    std::ifstream file(argv[1]);
    const std::string code((std::istreambuf_iterator<char>(file)), {});
    if (code.empty()) fail("Could not read blit.wgsl");
    @autoreleasepool {
        Metal metal(code);
        // Positive control. The desktop shader sees the zeroed SMAA buffer.
        // The iPad shader must still read the nonuniform synthetic image.
        metal.compare({13, 7, 13, 7}, 16);
        checkFilters(metal);
        const BlitSize sizes[] = {
            {1, 1, 7, 5}, {2, 3, 3, 5}, {13, 7, 13, 7}, {31, 23, 127, 95}, {73, 54, 137, 103},
            {29, 31, 79, 81, 1}, {97, 71, 91, 69}, {127, 101, 91, 73, 1}, {192, 144, 32, 24},
            {257, 211, 513, 415}, {512, 416, 683, 511}, {513, 417, 735, 531, 1},
            {1536, 1248, 2732, 2048}, {2048, 1664, 2732, 2048}, {2560, 2080, 2732, 2048},
        };
        size_t pixels = 0;
        for (const auto s : sizes) {
            for (u32 mode : modes) @autoreleasepool {
                metal.compare(s, mode);
                pixels += s.outWidth * s.outHeight;
            }
        }
        std::printf("Metal blit passed. %zu pixels matched across %zu filter combinations.\n", pixels, std::size(modes));
#ifdef FFX_SPATIAL_TEST
        checkSpatial(metal);
#endif
    }
}
