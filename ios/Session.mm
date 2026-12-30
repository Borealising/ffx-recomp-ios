#include <cstdio>
#import "Session.h"
#import "QuickPreview.h"
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#include <mach/mach.h>
#include <os/proc.h>

#include "AudioPipe.hpp"
#include "Camera.hpp"
#include "MetalFX.hpp"
#include "Performance.hpp"
#include "Picture.hpp"
#include "big_stack_thread.hpp"
#include "gs/gpu/overlay.hpp"
#include "gs/gpu/spatial.hpp"
#include "ps2/aspect.hpp"
#include "ps2/disc.hpp"
#include "ps2/memory.hpp"
#include "ps2/system.hpp"
#include "ps2/video.hpp"

#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

// Same counters as the native desktop host. They live on the Metal backend.
namespace ps2::gs::gpu {
void note_emulation_wait(double ms);
void waits_ms(double (&out)[6]);
bool hardware_counts(std::uint64_t &shapes, std::uint64_t &drawn, std::uint64_t &fallbacks);
std::uint64_t surface_presents();
void set_letters(int pick);
bool letters_loaded();
}

void register_generated_code();
void register_generated_vu();
void register_generated_effects();

NSString *FFXAspectName(FFXAspect aspect) {
    switch (aspect) {
        case FFXAspectWide10: return @"16:10";
        case FFXAspectWide9: return @"16:9";
        case FFXAspectOriginal: return @"4:3";
    }
    return @"4:3";
}

using ffx::picture::Upscaler;
static_assert(int(Upscaler::crisp) == FFXUpscalerCrisp && int(Upscaler::nearest) == FFXUpscalerNearest &&
              int(Upscaler::bilinear) == FFXUpscalerBilinear && int(Upscaler::bicubic) == FFXUpscalerBicubic &&
              int(Upscaler::sharp) == FFXUpscalerSharp && int(Upscaler::metalFX) == FFXUpscalerMetalFX);
NSString *FFXUpscalerName(FFXUpscaler mode) {
    switch (mode) {
        case FFXUpscalerCrisp: return @"Crisp";
        case FFXUpscalerNearest: return @"Nearest";
        case FFXUpscalerBilinear: return @"Bilinear";
        case FFXUpscalerBicubic: return @"Bicubic";
        case FFXUpscalerSharp: return @"Bicubic + Sharpen";
        case FFXUpscalerMetalFX: return @"MetalFX Spatial";
    }
    return @"Crisp";
}

namespace {
using Clock = std::chrono::steady_clock;

// The upstream runtime owns process-global EE, VU and graphics state. Only a
// single game scene can run. Keep its audio ring alive for the audio callback.
ffx::AudioPipe audio;
std::atomic<uint64_t> dimensions{}, drawable{};
std::mutex gate;
std::condition_variable changed;
bool paused = false, inactive = false, foregroundRefresh = false;
std::atomic<bool> gameReady{false};
std::atomic<uint64_t> presented{0};
std::atomic<uint64_t> delivered{0};
std::atomic<uint64_t> ticks{0}, consoleNanoseconds{0};
std::atomic<uint64_t> requestedAudio{0};
std::atomic<uint64_t> missingAudio{0};
std::atomic<uint64_t> playSegment{0};
ffx::performance::PresentTimes presentTimes;
std::atomic<uint64_t> renderedSize{0};
std::atomic<unsigned> actualScale{1}, requestedScale{0};
std::atomic<int> cardResult{0};
std::atomic<unsigned> selectedScale{0}, selectedText{0}, hwEnabled{0}, hwActive{0};
std::atomic<uint64_t> hwShapes{0}, hwDrawn{0}, hwFallbacks{0};
std::atomic<unsigned> saved{0}, loaded{0}, errors{0}, fallbacks{0}, scaleChanges{0};
std::atomic<uint64_t> surfacePresents{0}, gpuMicroseconds{0};
NSString *const scaleKey = @"InternalResolution";
NSString *const aspectKey = @"CameraAspect";
NSString *const expandKey = @"ExpandView";
NSString *const sharpKey = @"SharpPicture";
NSString *const upscalerKey = @"Upscaler";
NSString *const textKey = @"TextStyle";
NSString *const nativeTextKey = @"NativeText";
NSString *const edgeKey = @"SmoothEdges";
NSString *const statsKey = @"ShowStats";
NSString *const preparingKey = @"StartingEnhancedPicture";

ffx::picture::AdaptiveScale::Heat heatLevel() {
    using Heat = ffx::picture::AdaptiveScale::Heat;
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return Heat::cool;
        case NSProcessInfoThermalStateSerious: return Heat::serious;
        case NSProcessInfoThermalStateCritical: return Heat::critical;
        default: return Heat::warm;
    }
}

// Only a diagnostic launch from simctl or devicectl sets FFX_TEST. No frames,
// sound, account details, filenames or device identifiers go into this report.
bool testing() {
    static const bool enabled = getenv("FFX_TEST") != nullptr;
    return enabled;
}
uint64_t footprint() {
    task_vm_info_data_t vm = {};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&vm),
                     &count) == KERN_SUCCESS ? vm.phys_footprint : 0;
}
void report(NSString *stage) {
    if (!testing()) return;
    static auto start = Clock::now();
    double elapsed = std::chrono::duration<double>(Clock::now() - start).count();
    const uint64_t size = renderedSize.load();
    const uint64_t output = drawable.load();
    const uint64_t viewport = ps2::aspect::viewport.load();
    const auto request = ps2::aspect::request.load();
    const auto selected = ps2::aspect::fitted(request);
    double waits[6] = {};
    ps2::gs::gpu::waits_ms(waits);
    const auto fx = ffx::fx::metrics();
    NSDictionary *status = @{@"stage":stage, @"seconds":@(elapsed), @"ticks":@(ticks.load()),
        @"fxState":@(int(fx.state)), @"fxFrames":@(fx.frames), @"fxGPUUS":@(fx.gpuUS),
        @"hdTextLoaded":@(ps2::gs::gpu::letters_loaded()),
        @"textFrames":@(fx.textFrames), @"glyphs":@(fx.glyphs), @"textFallbacks":@(fx.textFallbacks),
        @"fxWaitUS":@(fx.waitUS), @"fxFailures":@(fx.failures), @"consoleNS":@(consoleNanoseconds.load()),
        @"waitsMS":@[@(waits[0]),@(waits[1]),@(waits[2]),@(waits[3]),@(waits[4]),@(waits[5])],
        @"tempo":@(audio.tempo()), @"outputWidth":@(output >> 32), @"outputHeight":@(uint32_t(output)), @"gpuUS":@(gpuMicroseconds.load()),
        @"presented":@(ps2::gs::gpu::surface_presents()), @"displayRequests":@(presented.load()),
        @"saves":@(saved.load()), @"loads":@(loaded.load()), @"errors":@(errors.load()),
        @"fallbacks":@(fallbacks.load()), @"switches":@(scaleChanges.load()), @"audio":@(delivered.load()), @"queued":@(audio.queued()),
        @"audioRequested":@(requestedAudio.load()), @"audioMissing":@(missingAudio.load()),
        @"segment":@(playSegment.load()), @"scale":@(actualScale.load()),
        @"requestedScale":@(selectedScale.load()), @"textStyle":@(selectedText.load()),
        @"hwEnabled":@(hwEnabled.load()), @"hwActive":@(hwActive.load()),
        @"hwDrawn":@(hwDrawn.load()), @"hwShapes":@(hwShapes.load()), @"hwFallbacks":@(hwFallbacks.load()),
        @"selectedAspect":@(selected == ps2::aspect::Mode::wide9 ? 2 : selected == ps2::aspect::Mode::wide10 ? 1 : 0),
        @"expandedRequested":@(int(ps2::aspect::expanded(request))),
        @"expandedActive":@(int(ps2::aspect::expanding.load())),
        @"lensVerified":@(int(ps2::aspect::calibrated.load())),
        @"viewWidth":@(viewport >> 32), @"viewHeight":@(uint32_t(viewport)),
        @"width":@(size >> 32), @"height":@(uint32_t(size)), @"options":@(ps2::video_options()),
        @"thermal":@(NSProcessInfo.processInfo.thermalState), @"footprint":@(footprint())};
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSData *json = [NSJSONSerialization dataWithJSONObject:status options:NSJSONWritingSortedKeys error:nil];
    [json writeToURL:[cache URLByAppendingPathComponent:@"ffx-test.json"] atomically:YES];
    std::fprintf(stderr, "[ios-test] %.*s\n", (int)json.length, (const char *)json.bytes);
}

void pace() {
    static auto next = Clock::now();
    std::unique_lock lock(gate);
    if (paused || inactive) {
        auto held = Clock::now();
        lock.unlock();
        ps2::flush_memory_card();
        lock.lock();
        changed.wait(lock, [] { return !paused && !inactive; });
        next = Clock::now();
        audio.noteWait(std::chrono::duration<double>(next - held).count());
    }
    lock.unlock();
    ticks.fetch_add(1, std::memory_order_relaxed);
    const auto submit = Clock::now();
    ps2::post_present();
    const auto now = Clock::now();
    ps2::gs::gpu::note_emulation_wait(std::chrono::duration<double, std::milli>(now - submit).count());
    // Match the console clock. Small queue corrections prevent slow device
    // clock drift without letting an interrupted audio route freeze the game.
    double rate = ps2::refresh_rate();
    // Integrate at the actual rate. The game can switch between 50 and 60 Hz,
    // and repeated presents alone don't tell us whether it's running on time.
    consoleNanoseconds.fetch_add(uint64_t(1e9 / rate + 0.5), std::memory_order_relaxed);
    double adjustment = audio.frame();
    auto period = std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>((1 + adjustment) / rate));
    if (now - next >= period * 2) {
        next = now;
        return;
    }
    next += period;
    if (next > now) {
        std::this_thread::sleep_until(next);
        // Voluntary pacing is time the producer could have used. GPU stalls
        // and disk waits above are real lost time and must still be measured.
        audio.noteWait(std::chrono::duration<double>(Clock::now() - now).count());
    }
}

void rule(const char *key, NSString *name) {
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"txt"];
    if (url) setenv(key, url.fileSystemRepresentation, 1);
}

ps2::aspect::Mode cameraMode(FFXAspect choice, bool expand) {
    using ps2::aspect::Mode;
    if (choice == FFXAspectWide10) return expand ? Mode::expanded10 : Mode::wide10;
    if (choice == FFXAspectWide9) return expand ? Mode::expanded9 : Mode::wide9;
    return Mode::original;
}

bool configure(FFXDisc *disc, unsigned scale, unsigned filters, int textStyle) {
    ps2::Options &opts = ps2::g_options;
    opts.disc_path = disc.game.fileSystemRepresentation;
    opts.disc_program = true;
    opts.game_dir = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject.fileSystemRepresentation;
    opts.memcard_path = [disc.saves URLByAppendingPathComponent:@"ffx.ps2"].fileSystemRepresentation;
    if (testing()) {
        // Always keep diagnostics separate from the player's live card,
        // even when testing quick saves on the physical device.
        NSURL *dir = [NSURL fileURLWithPath:[NSString stringWithUTF8String:opts.quick_dir.c_str()] isDirectory:YES];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]) return false;
        NSURL *card = [dir URLByAppendingPathComponent:@"test.ps2"];
        if (![fm fileExistsAtPath:card.path]) {
            NSURL *blank = [NSBundle.mainBundle URLForResource:@"Blank" withExtension:@"ps2"];
            if (!blank || ![fm copyItemAtURL:blank toURL:card error:nil]) return false;
        }
        opts.memcard_path = card.fileSystemRepresentation;
        if (const char *input = getenv("FFX_TEST_INPUT")) {
            // Comma-separated host --press sequences. The same input can be
            // replayed on the Mac without importing anyone's save files.
            for (NSString *item in [[NSString stringWithUTF8String:input] componentsSeparatedByString:@","]) {
                ps2::Press press{};
                if (!ps2::parse_press(item.UTF8String, press)) return false;
                opts.presses.push_back(press);
            }
            rule("PS2_ACH_EVENTS", @"events");
        }
    }
    opts.on_memcard_saved = []{ cardResult.store(1); };
    opts.on_memcard_write_failed = [](bool replaced) { cardResult.store(replaced ? -2 : -1); };
    opts.pal = !disc.international;
    opts.rate_forced = true;
    opts.on_vblank = pace;
    if (disc.international) {
        // The desktop launcher sets this before process startup. On iOS
        // system.cpp's global flag has already been initialized by now.
        // This selects English for the new-game prompts only.
        ps2::set_host_flag(3, true);
        setenv("PS2_DISC_HZ", "60", 1);
        setenv("PS2_CONFIRM", "circle", 1);
        rule("PS2_FIXES_FILE", @"fixes");
    }
    rule("PS2_FILM_FILE", @"film");
    rule("PS2_SAVE_NAMES", @"saves");
    // Use only the matching edition's font manifest. Its number sheets
    // are relative to this directory, shared between the two profiles.
    NSURL *letters = [NSBundle.mainBundle URLForResource:@"letters" withExtension:@"txt"
                                            subdirectory:disc.international ? @"international" : @"letters"];
    if (!letters || os_proc_available_memory() < ffx::picture::room(scale, true) + 160 * ffx::picture::MiB)
        textStyle = 0;
    setenv("PS2_HD_LETTERS", textStyle == 2 ? "slim" : textStyle ? "1" : "0", 1);
    if (textStyle) setenv("PS2_HD_LETTERS_FILE", letters.fileSystemRepresentation, 1);
    ps2::gs::gpu::set_letters(textStyle);
    // The trial takes ownership of render targets at one scale. Keep Auto,
    // 5x and HD lettering on the existing path during the comparison.
    const bool trial = hwEnabled.load() && selectedScale.load() == scale &&
        ffx::picture::canTryHardware(scale, textStyle, os_proc_available_memory());
    selectedText.store(textStyle);
    setenv("PS2_GPU_HW", trial ? "1" : "0", 1);
    if (trial) {
        setenv("PS2_GPU_HW_CAP_MB", "192", 1);
        setenv("PS2_GPU_HW_ASYNC", "0", 0);
        setenv("PS2_GPU_HW_SWITCH_MIN", "0", 0);
        setenv("PS2_GPU_HW_INDEP_MAX", "all", 0);
    }
    rule("PS2_WIDE_RULES", @"rules");
    setenv("PS2_WIDE_HUD_TBP", "3200-3FFF", 1);
    // Set the launch OSD once. Subsequent iOS changes travel through
    // write_host_flags and the queued GS scene, never mutable host flags.
    const auto camera = ps2::aspect::request.load();
    opts.stretch = false;
    opts.widescreen = ps2::aspect::wideHUD(camera);
    opts.wide_10 = camera == ps2::aspect::Mode::wide10;
    opts.wide_bars = true; // keep films, flat backgrounds and 2D screens intact
    setenv("PS2_FRAME_LATENCY", "2", 1);
    // Core Audio already regulates the console clock. A full refresh of
    // extra desktop buffering can hold the drawing thread off the next frame.
    setenv("PS2_PRESENT_SLACK", "4", 0);
    // Keep the console clock running, but don't run the full panel-sized
    // filter pass a second time when the game hasn't changed the image.
    setenv("PS2_PRESENT_SKIP", "1", 0);
    // iOS has no quick-restart action. Avoid retaining a boot snapshot and
    // a second copy of the initial, potentially 2x, graphics memory.
    setenv("PS2_RESTART", "0", 1);
    // The renderer initializes its buffers from PS2_SCALE. Live changes use
    // set_video_scale on the drawing thread at a frame boundary.
    setenv("PS2_SCALE", std::to_string(scale).c_str(), 1);
    ps2::set_video_scale(scale);
    ps2::set_video_options(filters);
    ps2::set_audio_sink([](const int16_t *data, size_t n) { audio.push(data, n); });
    return true;
}

void updateAudio(AVAudioEngine *engine) {
    if (!engine || !gameReady.load()) return;
    bool enabled;
    {
        std::lock_guard lock(gate);
        enabled = !paused && !inactive;
    }
    if (!enabled || engine.running) {
        audio.setMuted(!enabled);
        return;
    }
    // Also discard queued audio if a route change stopped the engine without
    // an interruption notification while the game kept producing samples.
    audio.setMuted(true);
    NSError *error;
    if (![AVAudioSession.sharedInstance setActive:YES error:&error] || ![engine startAndReturnError:&error]) {
        NSLog(@"Audio output unavailable (%ld)", (long)error.code);
    } else {
        audio.setMuted(false);
    }
}
}

@implementation FFXPerformanceSample
- (instancetype)initWithReading:(const ffx::performance::Sample &)reading {
    if ((self = [super init])) {
        _seconds = reading.seconds;
        _speed = reading.speed;
        _hz = reading.hz;
        _pacingMS = reading.cadence.p95MS;
        _metalFXMS = reading.metalFXMS;
        _metalFXWaitMS = reading.waitMS;
        _audioMS = reading.gapMS < 0 ? -1 : audio.queued() / 48.0;
        _audioGapMS = reading.gapMS;
        const auto bytes = footprint();
        _memoryMiB = bytes ? double(bytes) / ffx::picture::MiB : -1;
        _thermal = NSProcessInfo.processInfo.thermalState;
    }
    return self;
}
@end

@interface FFXSave ()
- (instancetype)initWithFile:(NSString *)file;
- (void)requestLoad;
@end

@implementation FFXSave {
    std::string _identity;
}
- (instancetype)initWithFile:(NSString *)file {
    if ((self = [super init])) {
        _file = [file copy];
        _identity = ps2::quick_state_identity(_file.UTF8String);
        if (_identity.empty()) return nil;
    }
    return self;
}
- (UIImage *)preview {
    if (_identity != ps2::quick_state_identity(_file.UTF8String)) return nil;
    return FFXQuickPreview(_file);
}
- (void)requestLoad { ps2::quick_load_named(_file.UTF8String, _identity); }
@end

@implementation FFXSession {
    AVAudioEngine *_engine;
    CAMetalLayer *_layer;
    BOOL _paused, _inactive, _interrupted, _savesReady;
    BOOL _recovered, _smoothEdges, _showStats;
    FFXUpscaler _upscaler;
    NSArray<NSNumber *> *_renderScales;
    NSInteger _renderScale, _textStyle;
    ffx::picture::Meter _meter;
    ffx::performance::Window _window;
    ffx::picture::AdaptiveScale _adaptive;
    BOOL _scalePending;
    NSString *_performance;
}
@synthesize paused = _paused, inactive = _inactive, renderScale = _renderScale, upscaler = _upscaler;
@synthesize recovered = _recovered, renderScales = _renderScales;
@synthesize smoothEdges = _smoothEdges, showStats = _showStats;
@synthesize textStyle = _textStyle;
@synthesize nativeText = _nativeText;
@synthesize hardwareRenderer = _hardwareRenderer;
@synthesize aspect = _aspect;
@synthesize expandView = _expandView;

- (instancetype)init {
    if ((self = [super init])) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        _recovered = !testing() && [defaults boolForKey:preparingKey];
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        unsigned limit = ffx::picture::ceiling(device.maxBufferLength, device.recommendedMaxWorkingSetSize);
        _automaticLimit = ffx::picture::autoLimit(limit, UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad);
        NSMutableArray<NSNumber *> *scales = [NSMutableArray array];
        if (_automaticLimit > 1) [scales addObject:@0];
        for (unsigned i = 1; i <= limit; ++i) [scales addObject:@(i)];
        _renderScales = [scales copy];
        NSInteger savedScale = [defaults integerForKey:scaleKey];
        _renderScale = !_recovered && [_renderScales containsObject:@(savedScale)] ? savedScale : 1;
        _smoothEdges = [defaults boolForKey:edgeKey];
        _wideAvailable = [NSBundle.mainBundle URLForResource:@"rules" withExtension:@"txt"] != nil;
        const NSInteger camera = [defaults integerForKey:aspectKey];
        _aspect = _wideAvailable && !_recovered && camera >= FFXAspectOriginal && camera <= FFXAspectWide9
            ? FFXAspect(camera) : FFXAspectOriginal;
        _expandView = _wideAvailable && !_recovered && [defaults boolForKey:expandKey];
        _showStats = [defaults boolForKey:statsKey];
        _metalFXAvailable = ffx::fx::available(device);
        const NSInteger saved = [defaults objectForKey:upscalerKey] ? [defaults integerForKey:upscalerKey] : -1;
        _upscaler = FFXUpscaler(ffx::picture::restore(saved, [defaults boolForKey:sharpKey], _metalFXAvailable));
        _textStyle = [defaults integerForKey:textKey];
        _nativeText = [defaults boolForKey:nativeTextKey];
        if (_textStyle < 0 || _textStyle > 2) _textStyle = 0;
        if (_recovered) {
            [defaults removeObjectForKey:aspectKey];
            [defaults removeObjectForKey:expandKey];
            _nativeText = NO;
            [defaults removeObjectForKey:nativeTextKey];
            _textStyle = 0;
            [defaults setInteger:0 forKey:textKey];
            if (_upscaler == FFXUpscalerMetalFX) {
                _upscaler = FFXUpscalerBilinear;
                [defaults setInteger:_upscaler forKey:upscalerKey];
            }
            [defaults setInteger:1 forKey:scaleKey];
            [defaults removeObjectForKey:preparingKey];
        }
        if (testing()) {
            const char *ratio = getenv("FFX_TEST_ASPECT");
            const int testAspect = ratio ? atoi(ratio) : 0;
            _aspect = _wideAvailable && testAspect >= 0 && testAspect <= FFXAspectWide9
                ? FFXAspect(testAspect) : FFXAspectOriginal;
            _expandView = _wideAvailable && getenv("FFX_TEST_EXPAND") != nullptr;
            if (const char *value = getenv("FFX_TEST_SCALE")) {
                int testScale = atoi(value);
                _renderScale = [_renderScales containsObject:@(testScale)] ? testScale : 1;
            }
            _smoothEdges = getenv("FFX_TEST_AA") != nullptr;
            _showStats = getenv("FFX_TEST_STATS") != nullptr;
            const char *value = getenv("FFX_TEST_UPSCALER");
            const char *text = getenv("FFX_TEST_TEXT");
            _textStyle = text ? std::clamp(atoi(text), 0, 2) : 0;
            _nativeText = getenv("FFX_TEST_NATIVE_TEXT") != nullptr;
            const char *hw = getenv("FFX_TEST_HW");
            _hardwareRenderer = hw && !strcmp(hw, "1") && self.canTryHardware;
            _upscaler = FFXUpscaler(ffx::picture::restore(value ? atoi(value) : -1,
                                                         getenv("FFX_TEST_SHARP") != nullptr, _metalFXAvailable));
        }
        _targetScale = _renderScale ?: _automaticLimit;
    }
    return self;
}

- (void)targetResolution:(NSInteger)value {
    _targetScale = value;
    if (self.ready) {
        _scalePending = YES;
        requestedScale.store(unsigned(value));
    }
}

- (void)setRenderScale:(NSInteger)value {
    if (![_renderScales containsObject:@(value)]) return;
    if (_renderScale == value) return;
    _renderScale = value;
    selectedScale.store(unsigned(value));
    if (!self.ready && !self.canTryHardware) _hardwareRenderer = NO;
    if (!testing()) {
        [NSUserDefaults.standardUserDefaults setInteger:value forKey:scaleKey];
        if (value == 1 && _upscaler != FFXUpscalerMetalFX)
            [NSUserDefaults.standardUserDefaults removeObjectForKey:preparingKey];
    }
    _adaptive = {};
    [self targetResolution:value ?: _automaticLimit];
}

- (void)setAspect:(FFXAspect)value {
    if (value < FFXAspectOriginal || value > FFXAspectWide9 || _aspect == value) return;
    if (!_wideAvailable && value != FFXAspectOriginal) return;
    _aspect = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setInteger:value forKey:aspectKey];
    if (self.ready) ps2::aspect::request.store(cameraMode(value, _expandView));
}

- (BOOL)expansionAvailable {
    return _wideAvailable && (!self.ready || ps2::aspect::calibrated.load());
}
- (BOOL)expanding { return self.ready && ps2::aspect::expanding.load(); }
- (void)setExpandView:(BOOL)value {
    if (value == _expandView || (value && (!self.expansionAvailable || _aspect == FFXAspectOriginal))) return;
    _expandView = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setBool:value forKey:expandKey];
    if (self.ready) ps2::aspect::request.store(cameraMode(_aspect, value));
}

- (NSString *)viewportDescription {
    const uint64_t size = ps2::aspect::viewport.load();
    if (!size) return nil;
    return [NSString stringWithFormat:@"%u × %u", unsigned(size >> 32), unsigned(size)];
}

- (unsigned)filters {
    unsigned value = ffx::picture::filterMask(Upscaler(_upscaler), _smoothEdges);
    if (_nativeText && _textStyle && _upscaler == FFXUpscalerMetalFX)
        value |= ps2::gs::gpu::spatial::textOption;
    return value;
}
- (BOOL)smoothEdges { return ffx::picture::smoothEdges(Upscaler(_upscaler), _smoothEdges); }
- (void)setSmoothEdges:(BOOL)value {
    if (_upscaler == FFXUpscalerNearest || _upscaler == FFXUpscalerMetalFX) return;
    _smoothEdges = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setBool:value forKey:edgeKey];
    if (self.ready) ps2::set_video_options(self.filters);
}
- (void)setShowStats:(BOOL)value {
    _showStats = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setBool:value forKey:statsKey];
}
- (NSString *)upscalerName { return FFXUpscalerName(_upscaler); }
- (BOOL)canTryHardware {
    return ffx::picture::canTryHardware(unsigned(_renderScale), int(_textStyle), os_proc_available_memory());
}
- (void)setHardwareRenderer:(BOOL)value {
    if (!self.ready) _hardwareRenderer = value && self.canTryHardware;
}
- (BOOL)hardwareActive { return hwActive.load() != 0; }
- (BOOL)hdTextLoaded { return ps2::gs::gpu::letters_loaded(); }
- (void)setTextStyle:(NSInteger)style {
    if (style < 0 || style > 2 || style == _textStyle) return;
    if (self.ready && !self.hdTextLoaded) return;
    _textStyle = style;
    selectedText.store(unsigned(style));
    if (!self.ready && style) _hardwareRenderer = NO;
    if (!testing()) [NSUserDefaults.standardUserDefaults setInteger:style forKey:textKey];
    if (self.ready) {
        ps2::gs::gpu::set_letters(int(style));
        ps2::set_video_options(self.filters);
    }
}
- (uint64_t)nativeTextFrames { return ffx::fx::metrics().textFrames; }
- (void)setNativeText:(BOOL)value {
    if (_nativeText == value) return;
    _nativeText = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setBool:value forKey:nativeTextKey];
    if (self.ready) ps2::set_video_options(self.filters);
}
- (NSString *)upscalerStatus {
    if (_upscaler != FFXUpscalerMetalFX || !self.ready) return nil;
    using ffx::fx::State;
    switch (ffx::fx::metrics().state) {
        case State::size: return @"Bilinear is active. MetalFX needs a smaller scene or a larger window.";
        case State::memory: return @"Bilinear is active to keep memory use down.";
        case State::unavailable: return @"Bilinear is active. MetalFX is unavailable on this display.";
        case State::failed: return @"Bilinear is active. MetalFX couldn’t finish a frame.";
        default: return nil;
    }
}
- (void)setUpscaler:(FFXUpscaler)value {
    if (value < FFXUpscalerCrisp || value > FFXUpscalerMetalFX || value == _upscaler) return;
    if (value == FFXUpscalerMetalFX && !_metalFXAvailable) return;
    _upscaler = value;
    if (!testing()) [NSUserDefaults.standardUserDefaults setInteger:value forKey:upscalerKey];
    if (self.ready) ps2::set_video_options(self.filters);
}

- (NSString *)outputDescription {
    CGSize pixels = _layer.drawableSize;
    return [NSString stringWithFormat:@"%.0f × %.0f", pixels.width, pixels.height];
}
- (NSString *)performance { return _performance; }
- (NSString *)pictureDescription {
    const uint64_t size = renderedSize.load();
    if (!size) return @"Preparing picture…";
    return [NSString stringWithFormat:@"%u×  ·  %u × %u", actualScale.load(), uint32_t(size >> 32), uint32_t(size)];
}

- (void)settledScale:(unsigned)scale requested:(unsigned)request {
    if (request != _targetScale) return;  // a newer selection is already pending
    _targetScale = scale;
    _scalePending = NO;
    _adaptive.resetWindow();
    // A failed allocation should stay at the working scale, with no loop of
    // attempts. A successful automatic adjustment preserves the Auto choice.
    if (scale != request) _renderScale = scale;
    if (!testing()) {
        [NSUserDefaults.standardUserDefaults setInteger:_renderScale forKey:scaleKey];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:preparingKey];
    }
    if (testing() && scale != request) ++fallbacks;
    if (self.pictureChanged) self.pictureChanged(scale != request);
}

- (BOOL)ready { return gameReady.load(); }
- (uint64_t)tick { return ps2::pad_latch_count(); }

- (void)resize:(CGSize)size {
    auto w = static_cast<uint32_t>(std::max(1.0, round(size.width)));
    auto h = static_cast<uint32_t>(std::max(1.0, round(size.height)));
    dimensions.store((uint64_t{w} << 32) | h);
}

- (void)refresh {
    {
        std::lock_guard lock(gate);
        // A short pause between two diagnostic samples must not be
        // counted as time the game spent trying to draw the scene.
        if (!paused && !inactive && (_paused || _interrupted || _inactive)) ++playSegment;
        paused = _paused || _interrupted;
        if (inactive && !_inactive) foregroundRefresh = true;
        inactive = _inactive;
    }
    changed.notify_all();
    BOOL running = self.ready && !_paused && !_inactive && !_interrupted;
    if (!running) {
        [_engine pause];
        _meter = {};
        // Keep the last immutable readout for the pause menu. The next
        // measurement starts with a new baseline after the app resumes.
        _window.reset();
        _adaptive.resetWindow();
    }
    if (self.inputChanged) self.inputChanged(running);
    updateAudio(_engine);
    UIApplication.sharedApplication.idleTimerDisabled = running;
}
// A suspended app may never receive the end of an audio interruption.
// Retry only on foreground return or an explicit Resume. An ongoing call
// can deny activation, in which case the game must remain stopped.
- (void)recoverInterruption {
    if (!_interrupted || _paused || _inactive || !_engine || !self.ready) return;
    if ([AVAudioSession.sharedInstance setActive:YES error:nil]) _interrupted = NO;
    else if (self.message) self.message(@"Audio is still in use. Tap Pause, then Resume to try again.");
}
- (void)setPaused:(BOOL)value {
    _paused = value;
    if (!value) [self recoverInterruption];
    [self refresh];
}
- (void)setInactive:(BOOL)value {
    const BOOL returned = _inactive && !value;
    ffx::fx::setInactive(value);
    _inactive = value;
    if (returned) [self recoverInterruption];
    [self refresh];
}

- (void)interruption:(NSNotification *)event {
    BOOL began = [event.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_interrupted = began;
        [self refresh];
    });
}

- (void)audioChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{ updateAudio(self->_engine); });
}

- (void)prepareAudio {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:nil];
    [session setPreferredSampleRate:48000 error:nil];
    [session setPreferredIOBufferDuration:0.010 error:nil];
    [session setActive:YES error:nil];
    _engine = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
        ^OSStatus(BOOL *silent, const AudioTimeStamp *, AVAudioFrameCount n, AudioBufferList *buffers) {
            if (buffers->mNumberBuffers != 2) return kAudio_ParamError;
            auto count = audio.pull(static_cast<float *>(buffers->mBuffers[0].mData),
                                    static_cast<float *>(buffers->mBuffers[1].mData), n);
            if (silent) *silent = NO;  // The last sample may still be fading out.
            delivered.fetch_add(count, std::memory_order_relaxed);
            requestedAudio.fetch_add(n, std::memory_order_relaxed);
            if (count < n) missingAudio.fetch_add(n - count, std::memory_order_relaxed);
            return noErr;
        }];
    [_engine attachNode:source];
    [_engine connect:source to:_engine.mainMixerNode format:format];
    if (testing()) _engine.mainMixerNode.outputVolume = 0;
    [_engine prepare];
    NSNotificationCenter *notifications = NSNotificationCenter.defaultCenter;
    [notifications addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:session];
    [notifications addObserver:self selector:@selector(audioChanged:) name:AVAudioEngineConfigurationChangeNotification object:_engine];
    [notifications addObserver:self selector:@selector(audioChanged:) name:AVAudioSessionRouteChangeNotification object:session];
    [notifications addObserver:self selector:@selector(resetAudio:) name:AVAudioSessionMediaServicesWereResetNotification object:session];
}

- (void)resetAudio:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.ready) return;
        [NSNotificationCenter.defaultCenter removeObserver:self];
        [self->_engine stop];
        audio.setMuted(true);
        // A media server reset can replace the interruption-ended notification.
        // The new engine still observes the user's pause and scene state.
        self->_interrupted = NO;
        [self prepareAudio];
        [self refresh];
    });
}

- (void)finish:(NSString *)reason {
    ffx::fx::shutdown();
    ps2::gs::gpu::spatial::onPresent.store(nullptr);
    report(@"stopped");
    gameReady.store(false);
    audio.setMuted(true);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter removeObserver:self];
        [self->_engine stop];
        [AVAudioSession.sharedInstance setActive:NO error:nil];
        UIApplication.sharedApplication.idleTimerDisabled = NO;
        self.stopped(reason);
    });
}

- (void)run:(FFXDisc *)disc layer:(CAMetalLayer *)layer scale:(unsigned)scale filters:(unsigned)filters text:(int)textStyle {
    report(@"disc");
    const unsigned chosen = scale;
    if (scale > 2 && os_proc_available_memory() < ffx::picture::room(scale, true)) scale = 2;
    if (!configure(disc, scale, filters, textStyle)) {
        [self finish:@"Could not prepare the isolated test save folder."];
        return;
    }
    std::vector<uint8_t> elf;
    std::string program, why;
    if (!ps2::disc::open(ps2::g_options.disc_path) || !ps2::disc::read_boot_elf(program, elf, why) ||
        program.find(disc.serial.UTF8String) == std::string::npos) {
        [self finish:@"The disc could not be opened. Check the ISO in Files and relaunch."];
        return;
    }
    register_generated_code();
    register_generated_vu();
    register_generated_effects();
    report(@"metal");
    if (!testing()) [NSUserDefaults.standardUserDefaults setBool:(scale > 1 || (filters & 128u) ||
        ps2::aspect::expanded(ps2::aspect::request.load())) forKey:preparingKey];
    ps2::init_graphics();
    uint64_t size = dimensions.load();
    ps2::WindowTarget target;
    target.kind = ps2::WindowTarget::Metal;
    target.surface = (__bridge void *)layer;
    target.width = uint32_t(size >> 32);
    target.height = uint32_t(size);
    if (!ps2::attach_window(target)) {
        [self finish:@"Metal could not start on this device. Check the device log for details."];
        return;
    }
    ffx::fx::install(layer, filters & ps2::gs::gpu::spatial::textOption);
    ps2::gs::gpu::spatial::onPresent.store(+[] { presentTimes.mark(ffx::performance::now()); });
    report(@"boot");
    ps2::start_render_thread();
    ps2::start_vu_thread();
    std::thread(ps2::run_vu_thread).detach();
    std::atomic<bool> done{false};
    std::string reason;
    ps2::host::BigStackThread game([&] {
        @autoreleasepool {
            uint32_t entry = 0;
            if (ps2::load_elf(elf, entry)) {
                ps2::aspect::lens = ffx::camera::verify(disc.serial.UTF8String, [](uint32_t addr) {
                    return ps2::ld32(addr);
                });
                std::vector<uint8_t>().swap(elf);
                ps2::boot(entry, {program});
                gameReady.store(true);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self refresh];
                    if (!self->_engine.running && !self.inactive) self.message(@"Audio is unavailable");
                });
                ps2::run();
                ps2::flush_memory_card();
                reason = ps2::halt_reason();
            } else {
                reason = "The disc program could not be loaded.";
            }
            done.store(true);
            changed.notify_all();
            ps2::wake_render_thread();
        }
    });

    unsigned pending = chosen;
    unsigned pausedRedraws = 0;
    uint64_t requestAt = 0;
    while (!done.load()) {
        @autoreleasepool {
            std::unique_lock lock(gate);
            changed.wait(lock, [&] { return !inactive || done.load(); });
            const bool held = paused;
            const bool returned = foregroundRefresh;
            foregroundRefresh = false;
            lock.unlock();
            if (done.load()) break;
            uint64_t newSize = dimensions.load();
            const bool resized = size != newSize;
            if (resized) {
                size = newSize;
                ps2::resize_window(uint32_t(size >> 32), uint32_t(size));
            } else if (returned) {
                ps2::gs::gpu::invalidate_picture();
            }
            if (resized || returned) {
                // An outdated drawable is reconfigured on first acquisition.
                // While paused there won't be another game frame to retry it.
                pausedRedraws = held && surfacePresents.load() ? 3 : 0;
            }
            if (!held) pausedRedraws = 0;
            else if (pausedRedraws) {
                --pausedRedraws;
                if (ps2::gs::gpu::present_again(false)) {
                    pausedRedraws = 0;
                    surfacePresents.store(ps2::video_frame_size().surface_presents);
                    if (testing()) report(@"redraw");
                }
            }
            if (unsigned selection = held ? 0 : requestedScale.exchange(0)) {
                requestAt = surfacePresents.load();
                pending = selection;
                if (selection > 2 && os_proc_available_memory() < ffx::picture::room(selection, false)) {
                    selection = actualScale.load();
                }
                if (!testing()) [NSUserDefaults.standardUserDefaults setBool:selection > 1 forKey:preparingKey];
                ps2::set_video_scale(selection);
            }
            auto status = ps2::render_pending(true, {}, {}, 8);
            const bool needsPoll = ffx::fx::poll();
            if (status == ps2::Rendered::idle) ps2::wait_render_work(needsPoll ? 1 : 12);
            if (status == ps2::Rendered::presented) {
                const auto frame = ps2::video_frame_size();
                // A consumed display request may have skipped a duplicate
                // frame or failed to acquire a drawable. Count actual presents.
                surfacePresents.store(frame.surface_presents);
                if (testing()) {
                    gpuMicroseconds.store(uint64_t(std::max(0.0, ps2::gpu_busy_ms()) * 1000));
                }
                if (hwEnabled.load()) {
                    std::uint64_t shapes, drawn, rejected;
                    hwActive.store(ps2::gs::gpu::hardware_counts(shapes, drawn, rejected));
                    hwShapes.store(shapes);
                    hwDrawn.store(drawn);
                    hwFallbacks.store(rejected);
                }
                if (!frame.surface_presents) continue;
                if (actualScale.exchange(frame.scale) != frame.scale && renderedSize.load()) {
                    ++scaleChanges;
                    // Earlier presents could have been drawn at the old scale
                    // while shaders for the new selection were still compiling.
                    requestAt = frame.surface_presents;
                }
                renderedSize.store((uint64_t{frame.width} << 32) | frame.height);
                if (pending && frame.surface_presents > requestAt && frame.width && frame.height && frame.scale == ps2::video_scale()) {
                    const unsigned request = pending;
                    pending = 0;
                    dispatch_async(dispatch_get_main_queue(), ^{ [self settledScale:frame.scale requested:request]; });
                }
                if (presented.fetch_add(1) == 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{ self.started(); });
                }
            }
        }
    }
    game.join();
    [self finish:[NSString stringWithUTF8String:reason.c_str()] ?: @"The game stopped."];
}

- (void)play:(FFXDisc *)disc layer:(CAMetalLayer *)layer {
    [self prepareSaves:disc];
    ps2::aspect::request.store(cameraMode(_aspect, _expandView));
    _layer = layer;
    hwEnabled.store(_hardwareRenderer);
    selectedScale.store(unsigned(_renderScale));
    selectedText.store(unsigned(_textStyle));
    report(@"audio");
    if (!_renderScale && heatLevel() == ffx::picture::AdaptiveScale::Heat::critical) _targetScale = 1;
    const unsigned scale = unsigned(_targetScale);
    _scalePending = YES;
    const unsigned filters = self.filters;
    const int textStyle = int(self.textStyle);
    [self prepareAudio];
    NSThread *render = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            try { [self run:disc layer:layer scale:scale filters:filters text:textStyle]; }
            catch (const std::exception &error) { [self finish:[NSString stringWithUTF8String:error.what()]]; }
        }
    }];
    render.stackSize = 16u << 20;
    render.qualityOfService = NSQualityOfServiceUserInitiated;
    [render start];
}

- (void)prepareSaves:(FFXDisc *)disc {
    if (_savesReady) return;
    // Use one path for the start screen, the picker and the running engine.
    // The worker reading previews can outlive a dismissed sheet.
    NSURL *folder = disc.saves;
    if (testing()) {
        NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        NSString *name = getenv("FFX_TEST_UPGRADE") ? @"FFX-Upgrade-Test" : @"FFX-Quick-Test";
        folder = [cache URLByAppendingPathComponent:name isDirectory:YES];
    }
    ps2::g_options.program_path = [disc.documents URLByAppendingPathComponent:disc.serial].fileSystemRepresentation;
    ps2::g_options.quick_dir = folder.fileSystemRepresentation;
    _savesReady = YES;
}
- (void)quickSave { if (self.ready) ps2::quick_request(ps2::QuickKey::save); }
- (NSArray<FFXSave *> *)quickSaves {
    if (!_savesReady) return @[];
    NSMutableArray<FFXSave *> *files = [NSMutableArray array];
    for (const auto &name : ps2::quick_state_names()) {
        NSString *file = [NSString stringWithUTF8String:name.c_str()];
        FFXSave *save = file.length ? [[FFXSave alloc] initWithFile:file] : nil;
        if (save) [files addObject:save];
    }
    return files;
}
- (void)loadQuickSave:(FFXSave *)save {
    if (self.ready && save) [save requestLoad];
}

- (void)checkStatus {
    if (!self.ready) return;
    const auto now = ffx::performance::now();
    const auto elapsed = consoleNanoseconds.load(), frames = ps2::gs::gpu::surface_presents();
    const bool baseline = !_meter.ready;
    const bool updated = _meter.sample(now, elapsed, frames);
    if (baseline || updated) {
        const auto fx = ffx::fx::metrics();
        const auto sample = _window.observe({now, elapsed, frames, requestedAudio.load(), missingAudio.load(),
                                             fx.frames, fx.gpuUS, fx.waitUS}, presentTimes);
        if (sample.seconds > 0) {
            _performanceSample = [[FFXPerformanceSample alloc] initWithReading:sample];
            if (testing()) std::fprintf(stderr,
                "[ios-perf] %.2f s %.2f%% %.2f Hz gaps p95 %.2f max %.2f ms FX %.3f wait %.3f ms audio gaps %.2f ms\n",
                sample.seconds, sample.speed, sample.hz, sample.cadence.p95MS, sample.cadence.maxMS,
                sample.metalFXMS, sample.waitMS, sample.gapMS);
        }
    }
    if (updated) {
        _performance = [NSString stringWithFormat:@"%.0f%%  ·  %.1f Hz", _meter.speed, _meter.hz];
        if (!_renderScale) {
            const auto heat = heatLevel();
            // A thermal emergency supersedes a pending automatic increase,
            // even while the old resolution is still on screen.
            if (!_scalePending || heat == ffx::picture::AdaptiveScale::Heat::critical) {
                unsigned next = _adaptive.next(unsigned(_targetScale), unsigned(_automaticLimit), _meter.speed, heat);
                if (next != _targetScale) [self targetResolution:next];
            }
        }
    }
    ps2::quick_watchdog();
    int card = cardResult.exchange(0);
    if (card > 0) {
        _cardWarning = nil;
        self.message(@"Memory card saved");
    } else if (card < 0) {
        // A quick save can succeed on the same tick. Keep the card warning
        // separate so no later toast can overwrite it.
        _cardWarning = card == -2 ? @"Card changed in Files. Use Quick Save before closing. The replacement is safe."
                                  : @"Memory card write failed. Keep the app open and check free space.";
    }
    ps2::QuickNotice message;
    if (ps2::quick_notice(message)) {
        if (testing()) {
            if (message.kind == 1) ++saved;
            if (message.kind == 2) ++loaded;
            if (message.kind == 4) ++errors;
        }
        if (message.kind == 2) audio.flush();
        if (message.kind == 1 || message.kind == 2) _adaptive.resetWindow();
        NSString *text = [NSString stringWithUTF8String:message.text.c_str()];
        for (NSString *key in @[@" (F5)", @" (F8)"]) text = [text stringByReplacingOccurrencesOfString:key withString:@""];
        if ([text hasPrefix:@"No quick save"]) text = @"No quick save yet";
        // A disk error from the desktop runtime can contain the app's full
        // sandbox path. A toast should stay safe to share with a tester.
        if (!text || [text containsString:@"/"] || [text containsString:@".state"])
            text = @"Quick save unavailable. Check your files and free space.";
        if (testing()) report([text hasPrefix:@"Saved"] ? @"saved" : [text hasPrefix:@"Loaded"] ? @"loaded" : @"notice");
        self.message(text);
    }
    if (testing()) {
        static auto last = Clock::now();
        if (Clock::now() - last > std::chrono::seconds(2)) {
            last = Clock::now();
            const CGSize pixels = _layer.drawableSize;
            drawable.store((uint64_t(pixels.width) << 32) | uint32_t(pixels.height));
            report(@"playing");
        }
        const uint64_t tick = ticks.load();
        if (getenv("FFX_TEST_SWITCH")) {
            static int step = 0;
            if ((step == 0 && tick >= 480) || (step == 1 && tick >= 1080)) {
                ++step;
                static const NSInteger original = self.renderScale;
                self.renderScale = step == 1 ? (original == 1 ? 2 : 1) : original;
            }
        }
        if (getenv("FFX_TEST_QUICK")) {
            static int step = 0;
            static FFXSave *first;
            if (step == 0 && tick >= 300) {
                ++step;
                self.paused = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 800 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    [self quickSave];
                    self.paused = NO;
                });
            } else if (step == 1 && tick >= 660 && saved.load() >= 1) {
                first = self.quickSaves.firstObject;
                ++step;
                [self quickSave];
            } else if (step == 2 && tick >= 900 && saved.load() >= 2) {
                ++step;
                [self loadQuickSave:first];
            } else if (step == 3 && tick >= 1260 && loaded.load() >= 1) {
                ++step;
                [self loadQuickSave:self.quickSaves.firstObject];
            }
        }
    }
}
@end
