#pragma once

#include "ps2/cpu.hpp"
#include "ps2/system.hpp"

#include <cstdint>
#include <functional>
#include <vector>

namespace ps2::state {
class Stream;
}

namespace ps2::gs {

inline constexpr std::uint32_t kMemorySize = 4u << 20;

enum Psm : std::uint32_t {
    PSMCT32 = 0x00, PSMCT24 = 0x01, PSMCT16 = 0x02, PSMCT16S = 0x0A,
    PSMT8 = 0x13, PSMT4 = 0x14, PSMT8H = 0x1B, PSMT4HL = 0x24, PSMT4HH = 0x2C,
    PSMZ32 = 0x30, PSMZ24 = 0x31, PSMZ16 = 0x32, PSMZ16S = 0x3A,
};

struct Vertex {
    std::uint32_t x, y, z;
    std::uint8_t r, g, b, a;
    float q, s, t;
    std::uint32_t u, v;
    std::uint8_t f;
};

struct Context {
    std::uint64_t tex0, clamp, tex1, tex2, xyoffset, miptbp1, miptbp2, scissor, alpha, test, fba, frame, zbuf;
};

struct State {
    std::uint64_t prim, prmode, prmodecont, rgbaq, st, uv, fog, texclut, scanmsk, texa, fogcol, dimx, dthe, colclamp, pabe;
    std::uint64_t bitbltbuf, trxpos, trxreg, trxdir;
    Context ctx[2];
    float q;
    Vertex queue[3];
    int count;
    std::uint32_t clut[512];
};

extern State g_state;
// The GIF path of the packet being drawn (gif.cpp render(), drawing thread): 1 VU1 (XGKICK), 2 VIF1, 3 GIF DMA. Widescreen HUD (gs.cpp).
extern int g_draw_path;
// A screen drawn only by the EE for a few frames (no shape from VU1: Final Fantasy X's menus, sphere grid and world map) while the
// HUD is squeezed for a widescreen patch: shown whole in 4:3 with bars instead (gpu.cpp picture_aspect), nothing squeezed.
bool screen_2d();
// 16:9 in a room that is a painting (system.cpp WideRules): the picture is the console's, cut to 16:9 at the top and the bottom when it is shown
// (gpu.cpp crop_film), so the HUD is squeezed both ways to stay whole in what is left. In a menu everything the EE draws is the page, squeezed whole (spread:
// one that goes on beyond the 4:3 picture). It comes and goes over a copy of the room's last picture (painting: that one was cut).
// whole: a room that is one picture to be seen whole, in the middle, with its edges going on to the sides (percent of their light there; -1: not one).
// Set by the game's thread; they take effect with the pictures drawn from the next vblank on.
// map: the room is a menu over a map in 3D (the airship's destinations): its windows are the scene's own 2D pictures, and belong to the left side
// band: what wide_band gave for the one picture of this room (0: none)
void set_wide_scene(bool flat, bool page, bool spread, bool painting, int whole, bool map = false, int band = 0);
// A band of such a picture goes from side to side of the wide screen, drawn that much wider. In the picture's own points: its first line and the one after its last, and what
// stands into it from above and stays as it is: the first column, the one after the last, and the line it ends before
int wide_band(int top, int end, int left, int right, int low);
// The pages of a menu that are one picture which is to fill the wide screen (Final Fantasy X's Monster Arena): known by the depth their picture is drawn at. The picture goes from
// side to side, its sides as they are and its middle wider, and what lies on it goes with its own half
void wide_fill(std::uint32_t depth);
// One of those (by where its picture is in the console's video memory: TEX0's TBP0) whose things belong together, from side to side (Final Fantasy X's help): they stay in the middle as on any other page,
// and the picture is drawn out in two bands of its columns, where there is nothing to see: from[0] to to[0], and from[1] to to[1] (none: as the others' pictures)
void wide_gather(std::uint32_t picture, const int (&from)[2], const int (&to)[2]);
bool wide_hud_on();      // the game says which of its shapes are HUD (PS2_WIDE_HUD_TBP): what was made for 4:3 is known for each picture (gpu.hpp DisplaySource, flat)
// 2D that is not HUD, though it looks like it: by the path, the primitive, and textured or not (a mark the game puts over a figure)
void wide_as_is(std::uint32_t path, std::uint32_t prim, bool textured);
// Plain shapes of a menu's page in this colour (0xRRGGBB), at least this many lines high, go on to the side of the wide screen they touch
void wide_edge(std::uint32_t rgb, std::uint32_t lines);
// The small map goes to its corner of the wide screen, this many points further in, and further down (up), than on the console
void wide_corner(int in, int down);
extern std::uint32_t g_setup_generation;
std::uint8_t *memory();

void init();
void state(ps2::state::Stream &s);
void reset();
void write(std::uint32_t reg, std::uint64_t value);
void signal(std::uint32_t reg, std::uint64_t value);
// With one thread, gif.cpp sends PATH1 packets through write() between path1_drawing(true) and (false): their SIGNAL, FINISH and LABEL
// are left to gif::deliver_path1 then, as with threads.
void path1_drawing(bool on);
// IMR lets SIGNAL or FINISH interrupt the EE (an idle EE then hands PATH1's on, gif::deliver_path1)
bool path1_may_interrupt();
void raise_finish();
void note_transfer(std::uint32_t reg, std::uint64_t value);
// Emulation thread: the quadwords of the current GS-to-memory download (TRXDIR 1) the game has not read yet, by DMA channel 1 or from
// the VIF1 FIFO, counted from TRXREG and the pixel format since the last TRXDIR write; -1 when that write did not start a download or
// no rectangle was ever set (vif.cpp FQC). PS2_TRACE_DOWNLOADS=1 prints each download's size and what the game read of it.
int download_left();
void write_packed(std::uint32_t reg, const Reg128 &q);
void write_packed_run(const std::uint8_t *data, std::uint32_t count, std::uint64_t regs, std::uint32_t nreg, std::uint32_t reg);
void write_image(const std::uint8_t *data, std::uint32_t qwords);
void read_image(std::uint8_t *data, std::uint32_t qwords);
void render_read_image(std::uint8_t *data, std::uint32_t qwords);
// The depth round trip (gs.cpp). A depth download the emulation thread does not wait for leaves its bytes
// out of main memory, under a page guard, until something touches them; an upload of exactly those bytes reaches the GIF as a
// ticket instead of the bytes. trip_match (emulation side): these qwords are such a download's bytes, untouched. trip_fetch (any
// thread but the drawing one): the bytes, waiting for the drawing thread if need be. trip_restore and trip_bytes (drawing thread):
// put the saved memory back in place of the upload under way (false if it is not that upload), or give the bytes for a normal one.
struct TripTicket {
    std::uint32_t slot = 0, id = 0;
};
bool trip_match(const std::uint8_t *data, std::uint32_t qwc, TripTicket &ticket);
std::vector<std::uint8_t> trip_fetch(const TripTicket &ticket);
bool trip_restore(const TripTicket &ticket, std::uint32_t qwc);
const std::vector<std::uint8_t> &trip_bytes(const TripTicket &ticket);
void render_reset();

std::uint64_t read_privileged(std::uint32_t address);
void write_privileged(std::uint32_t address, std::uint64_t value);
void vblank(bool start);
bool interlaced_odd_field();

// Base pointer and buffer width of the texture's mip levels 0 to 6 (TEX0, TEX1 MTBA, MIPTBP1/2), the same for both renderers.
void mip_levels(const Context &c, std::uint32_t bp[7], std::uint32_t bw[7]);
std::uint32_t address32(std::uint32_t bp, std::uint32_t bw, std::uint32_t x, std::uint32_t y);
// Byte base of the page containing (x, y), and the row's byte offsets within that page.
std::uint32_t address32_page_row(std::uint32_t bp, std::uint32_t bw, std::uint32_t x, std::uint32_t y, const std::uint32_t *&offsets);
std::uint32_t read_pixel(std::uint32_t psm, std::uint32_t bp, std::uint32_t bw, std::uint32_t x, std::uint32_t y);
void write_pixel(std::uint32_t psm, std::uint32_t bp, std::uint32_t bw, std::uint32_t x, std::uint32_t y, std::uint32_t value);

// The second read circuit of the picture: when a game turns on both circuits of the display (PMODE EN1 and EN2), the picture of
// circuit 2 is the one in `DisplaySource`, and circuit 1 shows over a rectangle of it (a strip, a window) instead of it. Positions are
// in pixels of the picture, measured from its top left corner; the rectangle may stick out of the picture, which clips it.
struct DisplayOverlay {
    bool active = false;
    std::uint32_t fbp = 0, fbw = 0, psm = 0, dbx = 0, dby = 0;  // where circuit 1 reads, like the source's own
    std::int32_t x = 0, y = 0;                                  // top left corner of its rectangle in the picture
    std::uint32_t width = 0, height = 0;                        // size of its rectangle, in picture pixels
};

struct DisplayRegs {
    std::uint64_t pmode, smode2, dispfb[2], display[2];
};
DisplayRegs display_regs();

bool display(std::vector<std::uint32_t> &rgba, std::uint32_t &width, std::uint32_t &height);
bool display(const DisplayRegs &regs, std::vector<std::uint32_t> &rgba, std::uint32_t &width, std::uint32_t &height);
// Frame for hosts that draw it themselves, with interlaced fields blended like present(); may lag a frame.
bool copy_frame(std::vector<std::uint32_t> &rgba, std::uint32_t &width, std::uint32_t &height);
bool copy_frame(const DisplayRegs &regs, std::vector<std::uint32_t> &rgba, std::uint32_t &width, std::uint32_t &height);
bool attach_window(int kind, void *display, std::uint64_t window, void *surface, const char *selector, std::uint32_t width, std::uint32_t height);
void resize_window(std::uint32_t width, std::uint32_t height);
bool present();
bool present(const DisplayRegs &regs);
void start_thread();
void flush_and_wait();
void post_present();
std::uint32_t present_frame();  // the emulation frame the picture that is being presented belongs to (drawing thread)
Rendered render_pending(const std::function<void(const DisplayRegs &)> &on_present, double budget_ms);
double gpu_busy_ms();
std::uint64_t primitives_drawn();
void stats();

}
