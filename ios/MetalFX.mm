#import "MetalFX.hpp"
#import <TargetConditionals.h>
#if TARGET_OS_SIMULATOR
// The simulator SDK does not include the MetalFX framework.
namespace ffx::fx {
bool available(id<MTLDevice>) { return false; }
Metrics metrics() { return {}; }
void setInactive(bool) {}
void install(CAMetalLayer *, bool) {}
bool poll() { return false; }
void shutdown() {}
}
#else
#import <MetalFX/MetalFX.h>
#if TARGET_OS_IOS
#include <os/proc.h>
#endif
#include "gs/gpu/spatial.hpp"
#include "NativeText.hpp"
#include <webgpu/wgpu.h>
#include <atomic>
#include <chrono>
#include <memory>

namespace ffx::fx {
namespace {
namespace spatial = ps2::gs::gpu::spatial;
using Clock = std::chrono::steady_clock;
std::atomic<State> state{State::idle};
std::atomic<uint64_t> frames{}, gpuUS{}, waitUS{}, failures{};
std::atomic<uint64_t> textFrames{}, glyphs{}, textFallbacks{};
std::atomic<bool> inactive{};
std::atomic<unsigned> epoch{};

// wgpu-native 29 exposes borrowed Metal textures but not its Metal queue.
// The drawing thread polls for GPU completion while the game continues.
// A two-slot ring bounds latency and prevents wgpu from overwriting an
// input between MetalFX encoding and actual consumption by the GPU.
using Signal = std::shared_ptr<std::atomic<int>>;
struct Slot {
    WGPUTexture texture{};
    WGPUTextureView view{};
    id<MTLTexture> input;
    id<MTLCommandBuffer> consumer;
    Signal ready;
    spatial::Completion complete{};
    unsigned epoch{};
    NativeText text;
    unsigned letters{};
};
constexpr unsigned count = 2;
Slot slots[count];
unsigned head{}, pending{};
CAMetalLayer *surface;
WGPUDevice device{};
WGPUTextureFormat format{};
spatial::Size size{};
id<MTLCommandQueue> queue;
id<MTLRenderPipelineState> pipeline;
id<MTLRenderPipelineState> textProgram;
id<MTLFXSpatialScaler> scaler;
id<MTLTexture> output;
#ifdef FFX_SPATIAL_TEST
id<MTLTexture> testScreen;
#endif

// The drawable is framebuffer-only. Draw one unfiltered pixel for each
// scaled pixel, leaving the rest of the screen opaque black. In particular
// we must not sharpen text again or stretch a 4:3 picture into a wide view.
id<MTLRenderPipelineState> copyPipeline(id<MTLDevice> metal) {
    static const char *src = R"metal(
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 triangle(uint i [[vertex_id]]) {
            return float4(i == 1 ? 3.f : -1.f, i == 2 ? 3.f : -1.f, 0.f, 1.f);
        }
        fragment half4 display(float4 pos [[position]],
                               texture2d<half, access::read> image [[texture(0)]],
                               constant uint2 &offset [[buffer(0)]]) {
            return half4(image.read(uint2(pos.xy) - offset).rgb, 1.h);
        }
    )metal";
    id<MTLLibrary> lib = [metal newLibraryWithSource:[NSString stringWithUTF8String:src] options:nil error:nil];
    if (!lib) return nil;
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [lib newFunctionWithName:@"triangle"];
    desc.fragmentFunction = [lib newFunctionWithName:@"display"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    return [metal newRenderPipelineStateWithDescriptor:desc error:nil];
}

void fail() {
    ++failures;
    state = State::failed;
}

// Called only after wgpu's queue completion for this input. No CPU copy
// or framebuffer readback. Output is reused in order on one Metal queue.
void encode(Slot &slot) {
    const auto complete = slot.complete;
    if (slot.epoch != epoch || inactive || state == State::failed) {
        complete(false);
        return;
    }
    id<CAMetalDrawable> drawable = [surface nextDrawable];
    id<MTLTexture> target = drawable.texture;
#ifdef FFX_SPATIAL_TEST
    if (testScreen) target = testScreen;
#endif
    if (!target || target.width != size.screenWidth || target.height != size.screenHeight) {
        // A resize or a suspended app can invalidate a drawable. The engine
        // will acquire the next one even if the scene hasn't changed.
        complete(false);
        return;
    }
    if (target.pixelFormat != MTLPixelFormatBGRA8Unorm || target.device != queue.device) {
        fail();
        complete(false);
        return;
    }
    id<MTLCommandBuffer> cmd = [queue commandBuffer];
    scaler.colorTexture = slot.input;
    [scaler encodeToCommandBuffer:cmd];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLRenderCommandEncoder> render = [cmd renderCommandEncoderWithDescriptor:pass];
    if (!render) {
        fail();
        complete(false);
        return;
    }
    const unsigned offset[] = {(size.screenWidth - size.width) / 2, (size.screenHeight - size.height) / 2};
    [render setRenderPipelineState:pipeline];
    [render setViewport:MTLViewport{double(offset[0]), double(offset[1]), double(size.width), double(size.height), 0, 1}];
    [render setFragmentTexture:output atIndex:0];
    [render setFragmentBytes:offset length:sizeof offset atIndex:0];
    [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    const unsigned letters = slot.letters;
    if (letters) slot.text.draw(render);
    [render endEncoding];
    if (inactive || slot.epoch != epoch) {
        complete(false);
        return;
    }
    if (drawable) [cmd presentDrawable:drawable];
    [cmd addCompletedHandler:^(id<MTLCommandBuffer> finished) {
        const bool shown = finished.status == MTLCommandBufferStatusCompleted;
        if (shown) {
            if (letters) {
                ++textFrames;
                glyphs += letters;
            }
            ++frames;
            if (finished.GPUEndTime > finished.GPUStartTime)
                gpuUS += uint64_t((finished.GPUEndTime - finished.GPUStartTime) * 1e6);
        } else if (!inactive) fail();
        complete(shown);
    }];
    slot.consumer = cmd;
    [cmd commit];
}

void consume(bool wait) {
    if (!pending) return;
    wgpuDevicePoll(device, wait, nullptr);
    // Preserve submission order even when different threads deliver the
    // completion callbacks. A late callback only owns a signal, never a slot.
    while (pending) {
        Slot &slot = slots[head];
        const int status = slot.ready->load();
        if (!status && !wait) break;
        if (status == 1) encode(slot);
        else {
            fail();
            slot.complete(false);
        }
        slot.ready.reset();
        head = (head + 1) % count;
        --pending;
    }
}
void drain() {
    consume(true);
    for (auto &slot : slots) {
        [slot.consumer waitUntilCompleted];
        slot.consumer = nil;
    }
}
void releaseImages() {
    drain();
    scaler = nil;
    output = nil;
    for (auto &slot : slots) {
        slot.input = nil;
        if (slot.view) wgpuTextureViewRelease(slot.view);
        if (slot.texture) wgpuTextureRelease(slot.texture);
        slot = {};
    }
    head = 0;
}
void reset() {
    releaseImages();
    size = {};
    format = WGPUTextureFormat_Undefined;
    state = State::idle;
}

State prepare(spatial::Allocate allocate) {
    if (!size.inputWidth || !size.inputHeight || size.inputWidth > size.width || size.inputHeight > size.height ||
        size.width > size.screenWidth || size.height > size.screenHeight ||
        (size.inputWidth == size.width && size.inputHeight == size.height)) return State::size;
    if (format != WGPUTextureFormat_BGRA8Unorm && format != WGPUTextureFormat_RGBA8Unorm) return State::unavailable;
    id<MTLDevice> metal = (__bridge id<MTLDevice>)wgpuDeviceGetNativeMetalDevice(device);
    if (!available(metal) || (surface && (surface.device != metal || surface.pixelFormat != MTLPixelFormatBGRA8Unorm)))
        return State::unavailable;
#if TARGET_OS_IOS
    const uint64_t pixels = uint64_t(size.width) * size.height + count * uint64_t(size.inputWidth) * size.inputHeight;
    if (os_proc_available_memory() < (192ull << 20) + 4 * pixels) return State::memory;
#endif
    if (!queue) queue = [metal newCommandQueue];
    if (!pipeline) pipeline = copyPipeline(metal);
    if (!queue || !pipeline) return State::unavailable;
    MTLFXSpatialScalerDescriptor *desc = [MTLFXSpatialScalerDescriptor new];
    desc.inputWidth = size.inputWidth;
    desc.inputHeight = size.inputHeight;
    desc.outputWidth = size.width;
    desc.outputHeight = size.height;
    desc.colorTextureFormat = format == WGPUTextureFormat_BGRA8Unorm ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatRGBA8Unorm;
    desc.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
    desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
    scaler = [desc newSpatialScalerWithDevice:metal];
    if (!scaler) return State::unavailable;
    auto td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:desc.outputTextureFormat
                                                               width:size.width height:size.height mipmapped:NO];
    td.storageMode = MTLStorageModePrivate;
    td.usage = scaler.outputTextureUsage | MTLTextureUsageShaderRead;
    output = [metal newTextureWithDescriptor:td];
    if (!output) return State::memory;
    scaler.inputContentWidth = size.inputWidth;
    scaler.inputContentHeight = size.inputHeight;
    scaler.outputTexture = output;
    WGPUTextureDescriptor input = WGPU_TEXTURE_DESCRIPTOR_INIT;
    input.size = {size.inputWidth, size.inputHeight, 1};
    input.dimension = WGPUTextureDimension_2D;
    input.format = format;
    input.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding;
    for (auto &slot : slots) {
        if (!allocate(input, slot.texture, slot.view)) return State::memory;
        slot.input = (__bridge id<MTLTexture>)wgpuTextureGetNativeMetalTexture(slot.texture);
        if (!slot.input || slot.input.device != metal || (slot.input.usage & scaler.colorTextureUsage) != scaler.colorTextureUsage)
            return State::unavailable;
    }
    return State::running;
}

WGPUTextureView begin(WGPUDevice dev, WGPUTextureFormat fmt, spatial::Size requested, spatial::Allocate allocate) {
    if (dev != device || size != requested || fmt != format) {
        releaseImages();
        if (dev != device) {
            queue = nil;
            pipeline = nil;
        }
        device = dev;
        format = fmt;
        size = requested;
        state = prepare(allocate);
        // Keep the reason until the configuration changes. Don't allocate
        // again on every frame if the user is low on memory.
        if (state != State::running) releaseImages();
    }
    if (state != State::running) {
        if (scaler) releaseImages();
        return nullptr;
    }
    auto start = Clock::now();
    // Poll the oldest picture before waiting on the producer. In a busy
    // scene it can already be ready while the next picture is still drawing.
    consume(false);
    if (pending == count) consume(true);
    Slot &slot = slots[(head + pending) % count];
    [slot.consumer waitUntilCompleted];
    slot.consumer = nil;
    waitUS += std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
    if (state != State::running) {
        releaseImages();
        return nullptr;
    }
    slot.epoch = epoch;
    slot.text.clear();
    slot.letters = 0;
    return slot.view;
}

bool prepareText(const spatial::Text &text) {
    Slot &slot = slots[(head + pending) % count];
#if TARGET_OS_IOS
    if (os_proc_available_memory() < (192u << 20)) {
        ++textFallbacks;
        return false;
    }
#endif
    if (slot.epoch != epoch || !slot.text.prepare(queue.device, text, textProgram)) {
        ++textFallbacks;
        return false;
    }
    slot.letters = unsigned(text.glyphs.size());
    return slot.letters > 0;
}

bool present(WGPUQueue producer, spatial::Completion complete, bool redraw) {
    Slot &slot = slots[(head + pending) % count];
    slot.complete = complete;
    slot.ready = std::make_shared<std::atomic<int>>(0);
    ++pending;
    WGPUQueueWorkDoneCallbackInfo cb = WGPU_QUEUE_WORK_DONE_CALLBACK_INFO_INIT;
    cb.mode = WGPUCallbackMode_AllowSpontaneous;
    cb.userdata1 = new Signal(slot.ready);
    cb.callback = [](WGPUQueueWorkDoneStatus status, WGPUStringView, void *data, void *) {
        std::unique_ptr<Signal> signal(static_cast<Signal *>(data));
        (*signal)->store(status == WGPUQueueWorkDoneStatus_Success ? 1 : -1);
    };
    wgpuQueueOnSubmittedWorkDone(producer, cb);
    consume(redraw);
    if (!redraw) return true;
    [slot.consumer waitUntilCompleted];
    return slot.consumer.status == MTLCommandBufferStatusCompleted;
}
} // namespace

bool available(id<MTLDevice> metal) {
    return metal && [MTLFXSpatialScalerDescriptor supportsDevice:metal];
}
Metrics metrics() {
    return {state, frames, gpuUS, waitUS, failures, textFrames, glyphs, textFallbacks};
}
void setInactive(bool value) {
    inactive = value;
    if (value) ++epoch;
}
void install(CAMetalLayer *layer, bool precompileText) {
    surface = layer;
    textProgram = precompileText ? NativeText::precompile(layer.device) : nil;
    spatial::presenter = {begin, present, reset, prepareText};
}
bool poll() {
    consume(false);
    return pending != 0;
}
void shutdown() {
    reset();
    spatial::presenter = {};
    device = nullptr;
    surface = nil;
    pipeline = nil;
    textProgram = nil;
    queue = nil;
#ifdef FFX_SPATIAL_TEST
    testScreen = nil;
#endif
}
#ifdef FFX_SPATIAL_TEST
void testTarget(id<MTLTexture> target) { testScreen = target; }
#endif
} // namespace ffx::fx
#endif
