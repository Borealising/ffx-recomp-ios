#pragma once
#include <webgpu/webgpu.h>

namespace ps2::gs::gpu::spatial {
// Optional host presentation of the finished console picture. Install on
// the drawing thread before rendering. Hosts without this hook use the
// regular window pass, including all the other selected filter bits.
constexpr unsigned option = 1u << 7;
struct Size {
    unsigned inputWidth, inputHeight, screenWidth, screenHeight, width, height;
    bool operator==(const Size &) const = default;
};
using Completion = void (*)(bool shown);
using Allocate = bool (*)(const WGPUTextureDescriptor &, WGPUTexture &, WGPUTextureView &);
struct Presenter {
    // Return a borrowed view at input resolution, or null for normal blit.
    WGPUTextureView (*begin)(WGPUDevice, WGPUTextureFormat, Size, Allocate);
    // A paused redraw must finish before returning. Complete exactly once
    // even if the native drawable was lost or the GPU rejected the frame.
    bool (*present)(WGPUQueue, Completion, bool redraw);
    // Wait for all consumers before reconfiguring or reusing the surface.
    void (*reset)();
};
inline Presenter presenter{};
} // namespace ps2::gs::gpu::spatial
