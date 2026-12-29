#pragma once
#include <cstdint>

namespace ps2 {
// Display-only options, independent of emulated GS state and save states.
// bit 0: edge antialiasing.
// bit 2: sharp enlargement (cubic plus light contrast-adaptive sharpening), can combine with bit 0.
// bit 1: soft enlargement (a smooth blend everywhere) instead of the sharp one (hard pixels, only their borders blend).
// bit 5: nearest texel at any size, without edge antialiasing.
// bit 6 with bit 2: plain Catmull-Rom interpolation without sharpening, area averaging for reductions.
// bit 7: send the filtered picture to an optional spatial upscaler supplied by the host.
void set_video_options(std::uint32_t options);
std::uint32_t video_options();
void set_video_scale(std::uint32_t scale);
std::uint32_t video_scale();
// Drawing thread only, after render_pending. The current picture may still
// be at the previous scale while the GPU prepares programs for a new one.
struct VideoFrameSize {
    std::uint32_t width = 0, height = 0, scale = 1;
    std::uint64_t surface_presents = 0;  // successful native presents, excluding skipped/failed acquisitions
};
VideoFrameSize video_frame_size();
// The button icons the game's prompts show (framework.md 4.4): 0 the game's own (PlayStation), 1 Xbox, 2 Nintendo (A confirms), 3 Nintendo (the button at the bottom confirms) (the gpu lays our icons over them).
void set_button_icons(std::uint32_t layout);   // 0 PlayStation, 1 Xbox, 2 Nintendo (A confirms), 3 Nintendo (by the places), 4 the keyboard's keys
std::uint32_t button_icons();
}
