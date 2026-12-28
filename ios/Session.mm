#include <cstdio>
#import "Session.h"
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>

#include "AudioPipe.hpp"
#include "big_stack_thread.hpp"
#include "ps2/disc.hpp"
#include "ps2/system.hpp"
#include "ps2/video.hpp"

#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

void register_generated_code();
void register_generated_vu();
void register_generated_effects();

namespace {
using Clock = std::chrono::steady_clock;

// The upstream runtime owns process-global EE, VU and graphics state. Only a
// single game scene can run. Keep its audio ring alive for the audio callback.
ffx::AudioPipe audio;
std::atomic<uint64_t> dimensions{};
std::mutex gate;
std::condition_variable changed;
bool paused = false, inactive = false;
std::atomic<bool> gameReady{false};
std::atomic<uint64_t> presented{0};
std::atomic<uint64_t> delivered{0};
std::atomic<uint64_t> ticks{0};

// Only a diagnostic launch from simctl or devicectl sets FFX_TEST. A small,
// short-lived report in Caches needs no console connection, image or audio.
bool testing() {
    static const bool enabled = getenv("FFX_TEST") != nullptr;
    return enabled;
}
void report(NSString *stage) {
    if (!testing()) return;
    static auto start = Clock::now();
    double elapsed = std::chrono::duration<double>(Clock::now() - start).count();
    if (elapsed > 180) return;
    NSDictionary *status = @{@"stage":stage, @"seconds":@(elapsed), @"ticks":@(ticks.load()),
        @"presented":@(presented.load()), @"audio":@(delivered.load()), @"queued":@(audio.queued())};
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSData *json = [NSJSONSerialization dataWithJSONObject:status options:NSJSONWritingSortedKeys error:nil];
    [json writeToURL:[cache URLByAppendingPathComponent:@"ffx-test.json"] atomically:YES];
    std::fprintf(stderr, "[ios-test] %.*s\n", (int)json.length, (const char *)json.bytes);
}

void pace() {
    static auto next = Clock::now();
    auto now = Clock::now();
    std::unique_lock lock(gate);
    if (paused || inactive) {
        lock.unlock();
        ps2::flush_memory_card();
        lock.lock();
        changed.wait(lock, [] { return !paused && !inactive; });
        next = now = Clock::now();
    }
    lock.unlock();
    ticks.fetch_add(1, std::memory_order_relaxed);
    ps2::post_present();
    // Match the console clock. Small queue corrections prevent slow device
    // clock drift without letting an interrupted audio route freeze the game.
    double rate = ps2::refresh_rate();
    double adjustment = audio.frame();
    auto period = std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>((1 + adjustment) / rate));
    if (now - next > period * 3) next = now;
    next += period;
    std::this_thread::sleep_until(next);
}

void rule(const char *key, NSString *name) {
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"txt"];
    if (url) setenv(key, url.fileSystemRepresentation, 1);
}

void configure(FFXDisc *disc) {
    ps2::Options &opts = ps2::g_options;
    opts.disc_path = disc.game.fileSystemRepresentation;
    opts.disc_program = true;
    opts.program_path = [disc.documents URLByAppendingPathComponent:disc.serial].fileSystemRepresentation;
    opts.game_dir = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject.fileSystemRepresentation;
    opts.memcard_path = [disc.saves URLByAppendingPathComponent:@"ffx.ps2"].fileSystemRepresentation;
    opts.quick_dir = disc.saves.fileSystemRepresentation;
#if TARGET_OS_SIMULATOR
    if (testing() && (getenv("FFX_TEST_QUICK") || getenv("FFX_TEST_UI")))
        opts.quick_dir = opts.game_dir + "/FFX-Quick-Test";
#endif
    opts.pal = !disc.international;
    opts.rate_forced = true;
    opts.on_vblank = pace;
    if (disc.international) {
        setenv("PS2_HOST_FLAG3", "1", 1);
        setenv("PS2_DISC_HZ", "60", 1);
        setenv("PS2_CONFIRM", "circle", 1);
        rule("PS2_FIXES_FILE", @"fixes");
    }
    rule("PS2_FILM_FILE", @"film");
    rule("PS2_SAVE_NAMES", @"saves");
    rule("PS2_WIDE_RULES", @"rules");
    setenv("PS2_WIDE_HUD_TBP", "3200-3FFF", 1);
    setenv("PS2_FRAME_LATENCY", "2", 1);
    ps2::set_video_scale(1);
    ps2::set_video_options(0);
    ps2::set_audio_sink([](const int16_t *data, size_t n) { audio.push(data, n); });
}

void updateAudio(AVAudioEngine *engine) {
    if (!engine || !gameReady.load()) return;
    bool enabled;
    {
        std::lock_guard lock(gate);
        enabled = !paused && !inactive;
    }
    audio.setMuted(!enabled);
    if (!enabled || engine.running) return;
    NSError *error;
    if (![AVAudioSession.sharedInstance setActive:YES error:&error] || ![engine startAndReturnError:&error]) {
        audio.setMuted(true);
        NSLog(@"Audio output unavailable (%ld)", (long)error.code);
    }
}
}

@implementation FFXSession {
    AVAudioEngine *_engine;
    BOOL _paused, _inactive, _interrupted;
}
@synthesize paused = _paused, inactive = _inactive;

- (BOOL)ready { return gameReady.load(); }
- (uint64_t)tick { return ticks.load(std::memory_order_relaxed); }

- (void)resize:(CGSize)size {
    auto w = static_cast<uint32_t>(std::max(1.0, round(size.width)));
    auto h = static_cast<uint32_t>(std::max(1.0, round(size.height)));
    dimensions.store((uint64_t{w} << 32) | h);
}

- (void)refresh {
    {
        std::lock_guard lock(gate);
        paused = _paused || _interrupted;
        inactive = _inactive;
    }
    changed.notify_all();
    if (_inactive || _interrupted || _paused) [_engine pause];
    updateAudio(_engine);
    UIApplication.sharedApplication.idleTimerDisabled = self.ready && !_paused && !_inactive && !_interrupted;
}
- (void)setPaused:(BOOL)value { _paused = value; [self refresh]; }
- (void)setInactive:(BOOL)value { _inactive = value; [self refresh]; }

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
            return noErr;
        }];
    [_engine attachNode:source];
    [_engine connect:source to:_engine.mainMixerNode format:format];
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
        [self prepareAudio];
        [self refresh];
    });
}

- (void)finish:(NSString *)reason {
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

- (void)run:(FFXDisc *)disc layer:(CAMetalLayer *)layer {
    report(@"disc");
    configure(disc);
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

    while (!done.load()) {
        @autoreleasepool {
            std::unique_lock lock(gate);
            changed.wait(lock, [&] { return !inactive || done.load(); });
            lock.unlock();
            uint64_t newSize = dimensions.load();
            if (size != newSize) {
                size = newSize;
                ps2::resize_window(uint32_t(size >> 32), uint32_t(size));
            }
            auto status = ps2::render_pending(true, {}, {}, 8);
            if (status == ps2::Rendered::idle) ps2::wait_render_work(12);
            if (status == ps2::Rendered::presented && presented.fetch_add(1) == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{ self.started(); });
            }
        }
    }
    game.join();
    [self finish:[NSString stringWithUTF8String:reason.c_str()] ?: @"The game stopped."];
}

- (void)play:(FFXDisc *)disc layer:(CAMetalLayer *)layer {
    report(@"audio");
    [self prepareAudio];
    NSThread *render = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            try { [self run:disc layer:layer]; }
            catch (const std::exception &error) { [self finish:[NSString stringWithUTF8String:error.what()]]; }
        }
    }];
    render.stackSize = 16u << 20;
    render.qualityOfService = NSQualityOfServiceUserInitiated;
    [render start];
}

- (void)quickSave { if (self.ready) ps2::quick_request(ps2::QuickKey::save); }
- (void)quickLoad { if (self.ready) ps2::quick_request(ps2::QuickKey::load); }

- (void)checkStatus {
    if (!self.ready) return;
    ps2::quick_watchdog();
    ps2::QuickNotice message;
    if (ps2::quick_notice(message)) {
        if (message.kind == 2) audio.flush();
        NSString *text = [NSString stringWithUTF8String:message.text.c_str()];
        for (NSString *key in @[@" (F5)", @" (F8)"]) text = [text stringByReplacingOccurrencesOfString:key withString:@""];
        if ([text hasPrefix:@"No quick save"]) text = @"No quick save yet";
        if (testing()) report([text hasPrefix:@"Saved"] ? @"saved" : [text hasPrefix:@"Loaded"] ? @"loaded" : @"notice");
        self.message(text);
    }
    if (testing()) {
        static auto last = Clock::now();
        if (Clock::now() - last > std::chrono::seconds(2)) {
            last = Clock::now();
            report(@"playing");
        }
#if TARGET_OS_SIMULATOR
        if (getenv("FFX_TEST_QUICK")) {
            static int step = 0;
            if (step == 0 && ticks.load() >= 300) {
                step++;
                self.paused = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 800 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    [self quickSave];
                    self.paused = NO;
                });
            } else if (step == 1 && ticks.load() >= 570) {
                step++;
                [self quickLoad];
            }
        }
#endif
    }
}
@end
