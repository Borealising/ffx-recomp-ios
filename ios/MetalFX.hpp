#pragma once

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <cstdint>

namespace ffx::fx {
enum class State { idle, running, size, memory, unavailable, failed };
struct Metrics {
    State state;
    std::uint64_t frames, gpuUS, waitUS, failures;
    std::uint64_t textFrames{}, glyphs{}, textFallbacks{};
};
bool available(id<MTLDevice> device);
Metrics metrics();
void setInactive(bool inactive);

// The remaining functions run exclusively on the drawing thread.
void install(CAMetalLayer *layer, bool precompileText = false);
bool poll();
void shutdown();
#ifdef FFX_SPATIAL_TEST
void testTarget(id<MTLTexture> target);
#endif
} // namespace ffx::fx
