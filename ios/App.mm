#include <cstdio>
#include <charconv>
#include <cstring>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Controls.h"
#import "Session.h"
#import "Options.h"

@interface MetalScreen : UIView
@end
@implementation MetalScreen
+ (Class)layerClass { return CAMetalLayer.class; }
@end

static UIColor *sea(void) { return [UIColor colorWithRed:0.35 green:0.92 blue:0.84 alpha:1]; }
static UIColor *ink(void) { return [UIColor colorWithRed:0.025 green:0.10 blue:0.16 alpha:1]; }

@interface Welcome : UIView
@end
@implementation Welcome
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = YES;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}
- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    NSArray *colors = @[(id)ink().CGColor, (id)[UIColor colorWithRed:0.035 green:0.22 blue:0.29 alpha:1].CGColor,
                        (id)[UIColor colorWithRed:0.015 green:0.06 blue:0.13 alpha:1].CGColor];
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGGradientRef background = CGGradientCreateWithColors(rgb, (__bridge CFArrayRef)colors, nullptr);
    CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), background, CGPointMake(w * 0.1, 0), CGPointMake(w * 0.9, h),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(background);
    CGColorSpaceRelease(rgb);
    for (int i = 0; i < 18; ++i) {
        CGFloat t = i / 17.0;
        UIBezierPath *wave = UIBezierPath.bezierPath;
        [wave moveToPoint:CGPointMake(-2, h * (0.62 + 0.50 * t))];
        [wave addCurveToPoint:CGPointMake(w + 2, h * (0.56 + 0.40 * t))
                 controlPoint1:CGPointMake(w * 0.28, h * (0.97 - 0.18 * t))
                 controlPoint2:CGPointMake(w * 0.55, h * (0.32 + 1.32 * t))];
        [[sea() colorWithAlphaComponent:0.065 + 0.12 * t] setStroke];
        wave.lineWidth = 1;
        [wave stroke];
    }
}
@end

static UILabel *label(NSString *text, CGFloat pt, UIFontWeight weight, UIColor *tint) {
    UILabel *v = [UILabel new];
    v.font = [UIFont systemFontOfSize:pt weight:weight];
    v.textColor = tint;
    v.textAlignment = NSTextAlignmentCenter;
    v.numberOfLines = 0;
    v.lineBreakMode = NSLineBreakByWordWrapping;
    [v setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisVertical];
    v.text = text;
    return v;
}
static UIButton *button(NSString *text, NSString *symbol, BOOL primary) {
    UIButtonConfiguration *cfg = FFXButtonStyle(primary);
    cfg.title = text;
    cfg.image = [UIImage systemImageNamed:symbol];
    cfg.imagePadding = 10;
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    if (primary) cfg.contentInsets = NSDirectionalEdgeInsetsMake(14, 22, 14, 22);
    else cfg.contentInsets = NSDirectionalEdgeInsetsMake(12, 12, 12, 12);
    UIButton *b = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
    NSLayoutConstraint *height = [b.heightAnchor constraintGreaterThanOrEqualToConstant:48];
    height.priority = 999;
    height.active = YES;
    return b;
}

@interface FFXController : UIViewController <UIDocumentPickerDelegate>
- (void)setActive:(BOOL)active;
@end

@implementation FFXController {
    FFXDisc *_disc;
    FFXSession *_session;
    MetalScreen *_screen;
    Welcome *_welcome;
    UIStackView *_menu;
    UILabel *_info, *_note, *_toast, *_stats;
    NSString *_lastPerformance, *_lastCardWarning;
    BOOL _scripted, _inputActive;
    UIButton *_action, *_import, *_pause, *_quick, *_cardBanner;
    FFXSave *_launchSave;
    UIProgressView *_progress;
    FFXControls *_controls;
    FFXPictureView *_picture;
    CADisplayLink *_poller;
    BOOL _busy, _playing, _active, _controllerSeen, _keyboardSeen, _finished;
    NSUInteger _toastIndex;
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return _playing; }
- (BOOL)canBecomeFirstResponder { return YES; }
- (NSArray<UIKeyCommand *> *)keyCommands {
    if (!_playing || !_active || self.presentedViewController) return @[];
    UIKeyCommand *pause = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(showPause)];
    pause.discoverabilityTitle = @"Pause";
    return @[pause];
}
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return _playing ? UIRectEdgeBottom : UIRectEdgeNone; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    _disc = [FFXDisc new];
    _session = [FFXSession new];
    _scripted = getenv("FFX_TEST") && getenv("FFX_TEST_INPUT");
    _screen = [[MetalScreen alloc] initWithFrame:self.view.bounds];
    _screen.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _screen.layer.opaque = YES;
    ((CAMetalLayer *)_screen.layer).device = MTLCreateSystemDefaultDevice();
    [self.view addSubview:_screen];
    _controls = [[FFXControls alloc] initWithFrame:self.view.bounds];
    _controls.autoresizingMask = _screen.autoresizingMask;
    _controls.hidden = YES;
    [self.view addSubview:_controls];

    _pause = button(@"", @"pause.fill", NO);
    _pause.accessibilityIdentifier = @"pause";
    _pause.accessibilityLabel = @"Pause and show game options";
    [_pause.widthAnchor constraintEqualToConstant:48].active = YES;
    [_pause.heightAnchor constraintEqualToConstant:48].active = YES;
    _pause.hidden = YES;
    _pause.translatesAutoresizingMaskIntoConstraints = NO;
    [_pause addTarget:self action:@selector(showPause) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_pause];

    _welcome = [[Welcome alloc] initWithFrame:self.view.bounds];
    _welcome.autoresizingMask = _screen.autoresizingMask;
    [self.view addSubview:_welcome];
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [_welcome addSubview:scroll];
    UIView *body = [UIView new];
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:body];

    UILabel *title = label(@"FFX Recomp", 46, UIFontWeightBold, UIColor.whiteColor);
    title.adjustsFontSizeToFitWidth = YES;
    title.numberOfLines = 1;
    title.minimumScaleFactor = 0.65;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    UILabel *edition = label([NSString stringWithFormat:@"%@  ·  v%@", _disc.edition, version], 16, UIFontWeightSemibold, sea());
    _picture = [[FFXPictureView alloc] initWithSession:_session];
    _info = label(@"Checking Files…", 19, UIFontWeightMedium, UIColor.whiteColor);
    _info.accessibilityIdentifier = @"status";
    _note = label(@"", 15, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.8]);
    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.progressTintColor = sea();
    _action = button(@"Play", @"play.fill", YES);
    _action.accessibilityIdentifier = @"play";
    _action.hidden = YES;
    [_action addTarget:self action:@selector(begin) forControlEvents:UIControlEventTouchUpInside];
    _quick = button(@"Load Quick Save", @"clock.arrow.circlepath", NO);
    _quick.accessibilityIdentifier = @"loadAtStart";
    _quick.hidden = YES;
    [_quick addTarget:self action:@selector(showSaves) forControlEvents:UIControlEventTouchUpInside];
    _import = button(@"Choose ISO in Files", @"folder", YES);
    _import.accessibilityIdentifier = @"import";
    _import.hidden = YES;
    [_import addTarget:self action:@selector(choose) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *mark = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"water.waves"]];
    mark.contentMode = UIViewContentModeScaleAspectFit;
    mark.tintColor = sea();
    mark.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:34 weight:UIImageSymbolWeightMedium];
    [mark.heightAnchor constraintEqualToConstant:42].active = YES;
    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[mark, title, edition, _info, _progress, _picture, _action, _quick, _import, _note]];
    _menu.axis = UILayoutConstraintAxisVertical;
    _menu.alignment = UIStackViewAlignmentFill;
    _menu.spacing = 15;
    [_menu setCustomSpacing:8 afterView:mark];
    [_menu setCustomSpacing:4 afterView:title];
    [_menu setCustomSpacing:28 afterView:edition];
    _menu.translatesAutoresizingMaskIntoConstraints = NO;
    [body addSubview:_menu];

    _stats = label(@"", 13, UIFontWeightSemibold, UIColor.whiteColor);
    _stats.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
    _stats.accessibilityIdentifier = @"liveStats";
    _stats.backgroundColor = [UIColor colorWithWhite:0.02 alpha:0.74];
    _stats.layer.cornerRadius = 12;
    _stats.clipsToBounds = YES;
    _stats.hidden = YES;
    _stats.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_stats];

    _toast = label(@"", 16, UIFontWeightSemibold, UIColor.whiteColor);
    _toast.backgroundColor = [UIColor colorWithWhite:0 alpha:0.8];
    _toast.layer.cornerRadius = 15;
    _toast.clipsToBounds = YES;
    _toast.hidden = YES;
    _toast.translatesAutoresizingMaskIntoConstraints = NO;
    _cardBanner = button(@"", @"xmark.circle.fill", NO);
    _cardBanner.accessibilityIdentifier = @"cardWarning";
    _cardBanner.accessibilityHint = @"Dismiss this message. The warning stays in the pause menu.";
    _cardBanner.hidden = YES;
    [_cardBanner addTarget:self action:@selector(dismissCardWarning) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *notices = [[UIStackView alloc] initWithArrangedSubviews:@[_cardBanner, _toast]];
    notices.axis = UILayoutConstraintAxisVertical;
    notices.alignment = UIStackViewAlignmentCenter;
    notices.spacing = 6;
    notices.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:notices];
    NSLayoutConstraint *toastHeight = [_toast.heightAnchor constraintGreaterThanOrEqualToConstant:40];
    toastHeight.priority = 999;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [_menu.widthAnchor constraintEqualToConstant:432];
    width.priority = 999;
    NSLayoutConstraint *height = [body.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor];
    height.priority = UILayoutPriorityFittingSizeLevel;
    [NSLayoutConstraint activateConstraints:@[
        [_pause.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [_pause.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_stats.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [_stats.leadingAnchor constraintGreaterThanOrEqualToAnchor:_pause.trailingAnchor constant:8],
        [_stats.centerYAnchor constraintEqualToAnchor:_pause.centerYAnchor],
        [_stats.heightAnchor constraintGreaterThanOrEqualToConstant:42],
        [notices.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [notices.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor multiplier:0.86],
        [notices.widthAnchor constraintLessThanOrEqualToConstant:620],
        [notices.topAnchor constraintEqualToAnchor:_pause.bottomAnchor constant:8], toastHeight,
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [body.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [body.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [body.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [body.heightAnchor constraintGreaterThanOrEqualToAnchor:scroll.frameLayoutGuide.heightAnchor], height,
        [_menu.centerXAnchor constraintEqualToAnchor:body.centerXAnchor],
        [_menu.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
        [_menu.widthAnchor constraintLessThanOrEqualToAnchor:body.widthAnchor constant:-40], width,
        [_menu.topAnchor constraintGreaterThanOrEqualToAnchor:body.topAnchor constant:18],
        [_menu.bottomAnchor constraintLessThanOrEqualToAnchor:body.bottomAnchor constant:-18],
    ]];
    __weak FFXController *owner = self;
    _session.message = ^(NSString *text) { [owner toast:text]; };
    _session.started = ^{ [owner firstPicture]; };
    _session.inputChanged = ^(BOOL active) { [owner inputChanged:active]; };
    _session.pictureChanged = ^(BOOL fallback) { [owner pictureChanged:fallback]; };
    _session.stopped = ^(NSString *problem) { [owner stopped:problem]; };
    [self prepare:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize pointSize = _screen.bounds.size;
    if (pointSize.width < 1 || pointSize.height < 1) return;
    // Use the current screen, including external displays and windowed iPad.
    // The GS source keeps its own resolution and 4:3 presentation geometry.
    CGFloat ratio = _screen.window.windowScene.screen.nativeScale;
    if (ratio <= 0) ratio = self.view.traitCollection.displayScale;
    CAMetalLayer *layer = (CAMetalLayer *)_screen.layer;
    layer.contentsScale = ratio;
    CGSize pixels = CGSizeMake(round(pointSize.width * ratio), round(pointSize.height * ratio));
    if (!_session.ready) layer.drawableSize = pixels;
    [_session resize:pixels];
}
- (void)prepare:(NSURL *)source {
    if (_busy || _playing || _finished) return;
    _busy = YES;
    _progress.progress = 0;
    _progress.hidden = NO;
    _action.hidden = _import.hidden = _quick.hidden = _picture.hidden = YES;
    _info.text = source ? @"Importing and verifying…" : @"Checking Files…";
    _note.text = @"";
    [_disc prepare:source progress:^(double v) {
        self->_progress.progress = (float)v;
    } completed:^(NSString *problem) {
        self->_busy = NO;
        self->_progress.hidden = YES;
        BOOL ok = !problem && self->_disc.game;
        self->_action.hidden = self->_picture.hidden = !ok;
        self->_import.hidden = ok;
        if (ok) {
            [self->_session prepareSaves:self->_disc];
            self->_quick.hidden = self->_session.quickSaves.count == 0;
        }
        self->_info.text = problem ?: (ok ? @"Disc verified" : @"Add your disc image");
        self->_note.text = ok ? [NSString stringWithFormat:@"%@ confirms. Use touch, a gamepad or a keyboard. Back up Saves in Files.",
            self->_disc.international ? @"Circle" : @"Cross"] :
            [NSString stringWithFormat:@"Select the same %@ ISO you used on your Mac, or copy it into the FFX Recomp folder with Finder.", self->_disc.sizeLabel];
        if (getenv("FFX_TEST")) {
            std::fprintf(stderr, "[ios-test] verified %d problem %d\n", (int)ok, (int)(problem != nil));
            if (!ok || getenv("FFX_TEST_UI")) return;
            if (const char *frame = getenv("FFX_TEST_FROM_FRAME")) {
                // Only select a unique checkpoint in the diagnostic picker.
                // Never accept a path or silently start at the title screen.
                unsigned number = 0;
                const char *end = frame + std::strlen(frame);
                const auto parsed = std::from_chars(frame, end, number);
                if (getenv("FFX_TEST_UPGRADE") || parsed.ec != std::errc{} || parsed.ptr != end || !number)
                    return;
                NSString *suffix = [NSString stringWithFormat:@"_f%06u.state", number];
                FFXSave *match = nil;
                for (FFXSave *save in self->_session.quickSaves) {
                    if (![save.file hasSuffix:suffix]) continue;
                    if (match) {
                        std::fprintf(stderr, "[ios-test] ambiguous checkpoint\n");
                        return;
                    }
                    match = save;
                }
                if (!match) {
                    std::fprintf(stderr, "[ios-test] missing checkpoint\n");
                    return;
                }
                self->_launchSave = match;
            }
            [self begin];
        }
    }];
}
- (void)choose {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    if (urls.count) [self prepare:urls.firstObject];
}

- (void)showSaves {
    if (_busy || _playing || _finished || self.presentedViewController) return;
    __weak FFXController *owner = self;
    UIViewController *menu = FFXQuickStartMenu(_session, ^(FFXSave *save) {
        FFXController *controller = owner;
        if (!controller) return;
        controller->_launchSave = save;
        [controller begin];
    });
    [self presentMenu:menu from:_quick];
}
- (void)begin {
    if (_busy || _playing || _finished || !_disc.game) return;
    _busy = YES;
    _action.hidden = _quick.hidden = _picture.hidden = YES;
    _info.text = _launchSave ? @"Opening quick save…" : @"Starting Metal…";
    _note.text = @"The first launch can take a little longer while graphics are prepared.";
    [self.view layoutIfNeeded];
    [_session play:_disc layer:(CAMetalLayer *)_screen.layer];
}
- (void)pictureChanged:(BOOL)fallback {
    [_picture refresh];
    if (fallback) [self toast:[NSString stringWithFormat:@"Couldn’t switch resolution. Using %ld×.", (long)_session.targetScale]];
    else if (_playing && _session.renderScale) [self toast:_session.pictureDescription];
}
- (void)firstPicture {
    _busy = NO;
    _playing = YES;
    _pause.hidden = NO;
    _controllerSeen = _controls.controllerConnected;
    _keyboardSeen = _controls.keyboardConnected;
    _controls.touchEnabled = !_controllerSeen;
    _welcome.hidden = YES;
    [self becomeFirstResponder];
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    _poller = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    _poller.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    [_poller addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    if (_launchSave) {
        [_session loadQuickSave:_launchSave];
        _launchSave = nil;
    } else if (_controllerSeen) [self toast:@"Gamepad connected"];
    else if (_controls.keyboardConnected) [self toast:@"Keyboard connected. Press Esc to pause."];
}
- (void)stopped:(NSString *)reason {
    _busy = _playing = NO;
    _finished = YES;
    if (self.presentedViewController) [self dismissViewControllerAnimated:NO completion:nil];
    [_poller invalidate];
    [_controls clear];
    _controls.hidden = _pause.hidden = _stats.hidden = _cardBanner.hidden = _toast.hidden = YES;
    _welcome.hidden = NO;
    _info.text = reason;
    _note.text = @"Close and reopen FFX Recomp to try again. Your save files are in the Saves folder.";
}
- (void)toast:(NSString *)text {
    _toast.text = [NSString stringWithFormat:@"    %@    ", text];
    _toast.hidden = NO;
    if (UIAccessibilityIsVoiceOverRunning()) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
    NSUInteger index = ++_toastIndex;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (index == self->_toastIndex) self->_toast.hidden = YES;
    });
}
- (void)dismissCardWarning { _cardBanner.hidden = YES; }
- (void)updateCardWarning {
    NSString *warning = _session.cardWarning;
    if (_lastCardWarning == warning || [_lastCardWarning isEqualToString:warning]) return;
    _lastCardWarning = warning;
    _cardBanner.hidden = !warning;
    if (!warning) return;
    UIButtonConfiguration *style = _cardBanner.configuration;
    style.title = warning;
    style.titleLineBreakMode = NSLineBreakByWordWrapping;
    style.baseForegroundColor = UIColor.systemYellowColor;
    style.imagePlacement = NSDirectionalRectEdgeTrailing;
    _cardBanner.configuration = style;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, warning);
}
- (void)inputChanged:(BOOL)active {
    _inputActive = active;
    _controls.userInteractionEnabled = active;
    if (!active) {
        [_controls clear];
        _stats.hidden = YES;
        _lastPerformance = _session.performance;
    } else if (_playing && !self.presentedViewController) {
        [self becomeFirstResponder];
    }
}
- (void)tick {
    if (!_active || !_playing) return;
    // Observe hardware changes in the pause menu as well. A choice made
    // there after connecting a controller must survive the first game tick.
    BOOL pad = _controls.controllerConnected, keyboard = _controls.keyboardConnected;
    BOOL changed = _controllerSeen != pad || _keyboardSeen != keyboard;
    _keyboardSeen = keyboard;
    if (_controllerSeen != pad) {
        _controllerSeen = pad;
        _controls.touchEnabled = !_controllerSeen;
        if (_inputActive) [self toast:_controllerSeen ? @"Gamepad connected" : @"Using touch controls"];
    } else if (!pad && !_controls.touchEnabled && !keyboard) {
        _controls.touchEnabled = YES;
        if (_inputActive) [self toast:@"Using touch controls"];
    }
    if (changed && _controls.devicesChanged) _controls.devicesChanged();
    if (!_inputActive) return;
    if (!_scripted) [_controls pollAtTick:_session.tick];
    [_session checkStatus];
    [self updateCardWarning];
    NSString *sample = _session.performance;
    if (_inputActive && _session.showStats && sample && _lastPerformance != sample) {
        _lastPerformance = sample;
        _stats.text = [NSString stringWithFormat:@"  %@  \n%@", _session.pictureDescription, sample];
        _stats.hidden = NO;
    }
}
- (void)showPause {
    if (!_playing || self.presentedViewController) return;
    _session.paused = YES;
    [self presentMenu:FFXPauseMenu(_session, _controls) from:_pause];
}
- (void)presentMenu:(UIViewController *)menu from:(UIButton *)origin {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        __weak UIButton *source = origin;
        if (!UIAccessibilityIsReduceMotionEnabled())
            menu.preferredTransition = [UIViewControllerTransition zoomWithOptions:nil
                sourceViewProvider:^UIView *(UIZoomTransitionSourceViewProviderContext *) { return source; }];
    }
#endif
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)setActive:(BOOL)active {
    _active = active;
    _session.inactive = !active;
    if (active && !_busy && !_playing && !_finished && !self.presentedViewController) [self prepare:nil];
}
@end

@interface FFXScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation FFXScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    (void)session; (void)options;
    // UIKit can disconnect and later recreate the sole scene without
    // restarting the process. The native runtime supports one game only.
    static FFXController *controller;
    if (!controller) controller = [FFXController new];
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
}
- (void)sceneDidDisconnect:(UIScene *)scene {
    (void)scene;
    [(FFXController *)self.window.rootViewController setActive:NO];
    self.window.rootViewController = nil;
    self.window = nil;
}
- (void)sceneWillResignActive:(UIScene *)scene {
    (void)scene;
    [(FFXController *)self.window.rootViewController setActive:NO];
}
- (void)sceneDidBecomeActive:(UIScene *)scene {
    (void)scene;
    [(FFXController *)self.window.rootViewController setActive:YES];
}
@end
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
