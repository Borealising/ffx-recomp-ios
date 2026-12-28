#include <cstdio>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Controls.h"
#import "Session.h"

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
    v.text = text;
    return v;
}
static UIButton *button(NSString *text, NSString *symbol, BOOL primary) {
    UIButtonConfiguration *cfg = primary ? UIButtonConfiguration.filledButtonConfiguration : UIButtonConfiguration.tintedButtonConfiguration;
    cfg.title = text;
    cfg.image = [UIImage systemImageNamed:symbol];
    cfg.imagePadding = 10;
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    cfg.baseForegroundColor = primary ? ink() : UIColor.whiteColor;
    cfg.baseBackgroundColor = primary ? sea() : [UIColor colorWithWhite:1 alpha:0.65];
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(14, 22, 14, 22);
    UIButton *b = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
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
    UILabel *_info, *_note, *_toast;
    UIButton *_action, *_import, *_pause;
    UIProgressView *_progress;
    FFXControls *_controls;
    CADisplayLink *_poller;
    BOOL _busy, _playing, _active, _controllerSeen, _finished;
    NSUInteger _toastIndex;
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return _playing; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return _playing ? UIRectEdgeBottom : UIRectEdgeNone; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    _disc = [FFXDisc new];
    _session = [FFXSession new];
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
    _pause.backgroundColor = [UIColor colorWithWhite:0 alpha:0.44];
    _pause.layer.cornerRadius = 24;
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
    UILabel *edition = label(_disc.edition, 16, UIFontWeightSemibold, sea());
    _info = label(@"Checking Files…", 19, UIFontWeightMedium, UIColor.whiteColor);
    _info.accessibilityIdentifier = @"status";
    _note = label(@"", 15, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.8]);
    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.progressTintColor = sea();
    _action = button(@"Play", @"play.fill", YES);
    _action.accessibilityIdentifier = @"play";
    _action.hidden = YES;
    [_action addTarget:self action:@selector(begin) forControlEvents:UIControlEventTouchUpInside];
    _import = button(@"Choose ISO in Files", @"folder", YES);
    _import.accessibilityIdentifier = @"import";
    _import.hidden = YES;
    [_import addTarget:self action:@selector(choose) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *mark = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"water.waves"]];
    mark.contentMode = UIViewContentModeScaleAspectFit;
    mark.tintColor = sea();
    mark.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:34 weight:UIImageSymbolWeightMedium];
    [mark.heightAnchor constraintEqualToConstant:42].active = YES;
    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[mark, title, edition, _info, _progress, _action, _import, _note]];
    _menu.axis = UILayoutConstraintAxisVertical;
    _menu.alignment = UIStackViewAlignmentFill;
    _menu.spacing = 15;
    [_menu setCustomSpacing:8 afterView:mark];
    [_menu setCustomSpacing:4 afterView:title];
    [_menu setCustomSpacing:28 afterView:edition];
    _menu.translatesAutoresizingMaskIntoConstraints = NO;
    [body addSubview:_menu];

    _toast = label(@"", 16, UIFontWeightSemibold, UIColor.whiteColor);
    _toast.backgroundColor = [UIColor colorWithWhite:0 alpha:0.8];
    _toast.layer.cornerRadius = 15;
    _toast.clipsToBounds = YES;
    _toast.hidden = YES;
    _toast.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_toast];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [_menu.widthAnchor constraintEqualToConstant:370];
    width.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *height = [body.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor];
    height.priority = UILayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        [_pause.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [_pause.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_toast.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_toast.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor multiplier:0.86],
        [_toast.topAnchor constraintEqualToAnchor:_pause.bottomAnchor constant:8],
        [_toast.heightAnchor constraintGreaterThanOrEqualToConstant:40],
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
    _session.stopped = ^(NSString *problem) { [owner stopped:problem]; };
    [self prepare:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize pointSize = _screen.bounds.size;
    if (pointSize.width < 1 || pointSize.height < 1) return;
    CGFloat ratio = MIN(self.view.traitCollection.displayScale, 1920.0 / MAX(pointSize.width, pointSize.height));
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
    _action.hidden = _import.hidden = YES;
    _info.text = source ? @"Importing and verifying…" : @"Checking Files…";
    _note.text = @"";
    [_disc prepare:source progress:^(double v) {
        self->_progress.progress = (float)v;
    } completed:^(NSString *problem) {
        self->_busy = NO;
        self->_progress.hidden = YES;
        BOOL ok = !problem && self->_disc.game;
        self->_action.hidden = !ok;
        self->_import.hidden = ok;
        self->_info.text = problem ?: (ok ? @"Disc verified" : @"Add your disc image");
        self->_note.text = ok ? [NSString stringWithFormat:@"%@ confirms. Use the touch controls or a paired gamepad. Saves are in Files under FFX Recomp.",
            self->_disc.international ? @"Circle" : @"Cross"] :
            [NSString stringWithFormat:@"Select the same %@ ISO you used on your Mac, or copy it into the FFX Recomp folder with Finder.", self->_disc.sizeLabel];
        if (getenv("FFX_TEST")) {
            std::fprintf(stderr, "[ios-test] verified %d problem %d\n", (int)ok, (int)(problem != nil));
            if (ok && !getenv("FFX_TEST_UI")) [self begin];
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

- (void)begin {
    if (_busy || _playing || _finished || !_disc.game) return;
    _busy = YES;
    _action.hidden = YES;
    _info.text = @"Starting Metal…";
    _note.text = @"The first launch can take a little longer while graphics are prepared.";
    [self.view layoutIfNeeded];
    [_session play:_disc layer:(CAMetalLayer *)_screen.layer];
}
- (void)firstPicture {
    _busy = NO;
    _playing = YES;
    _pause.hidden = NO;
    _controllerSeen = _controls.controllerConnected;
    _controls.touchEnabled = !_controllerSeen;
    _welcome.hidden = YES;
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    _poller = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    _poller.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    [_poller addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    if (_controllerSeen) [self toast:@"Gamepad connected"];
}
- (void)stopped:(NSString *)reason {
    _busy = _playing = NO;
    _finished = YES;
    [_poller invalidate];
    [_controls clear];
    _controls.hidden = _pause.hidden = YES;
    _welcome.hidden = NO;
    _info.text = reason;
    _note.text = @"Close and reopen FFX Recomp to try again. Your save files are in the Saves folder.";
}
- (void)toast:(NSString *)text {
    _toast.text = [NSString stringWithFormat:@"    %@    ", text];
    _toast.hidden = NO;
    NSUInteger index = ++_toastIndex;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (index == self->_toastIndex) self->_toast.hidden = YES;
    });
}
- (void)tick {
    if (!_active || !_playing || _session.paused) return;
    if (_controllerSeen != _controls.controllerConnected) {
        _controllerSeen = _controls.controllerConnected;
        _controls.touchEnabled = !_controllerSeen;
        [self toast:_controllerSeen ? @"Gamepad connected" : @"Using touch controls"];
    }
    [_controls pollAtTick:_session.tick];
    [_session checkStatus];
}
- (void)showPause {
    if (!_playing || self.presentedViewController) return;
    _session.paused = YES;
    [_controls clear];
    UIAlertController *panel = [UIAlertController alertControllerWithTitle:@"Paused"
        message:@"Quick Load returns to the last quick save. Memory card saves stay separate."
        preferredStyle:UIAlertControllerStyleAlert];
    [panel addAction:[UIAlertAction actionWithTitle:@"Quick Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *) {
        [self->_session quickSave];
        self->_session.paused = NO;
    }]];
    [panel addAction:[UIAlertAction actionWithTitle:@"Quick Load" style:UIAlertActionStyleDefault handler:^(UIAlertAction *) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Load the last quick save?"
            message:@"You’ll lose progress since that save." preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Load" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *) {
            [self->_session quickLoad];
            self->_session.paused = NO;
        }]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *) {
            self->_session.paused = NO;
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }]];
    if (_controls.controllerConnected) {
        NSString *title = _controls.touchEnabled ? @"Hide Touch Controls" : @"Show Touch Controls";
        [panel addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *) {
            self->_controls.touchEnabled = !self->_controls.touchEnabled;
            self->_session.paused = NO;
        }]];
    }
    [panel addAction:[UIAlertAction actionWithTitle:@"Resume" style:UIAlertActionStyleCancel handler:^(UIAlertAction *) {
        self->_session.paused = NO;
    }]];
    [self presentViewController:panel animated:YES completion:nil];
}
- (void)setActive:(BOOL)active {
    _active = active;
    _session.inactive = !active;
    if (!active) [_controls clear];
    if (active && !_busy && !_playing && !_finished && !self.presentedViewController) [self prepare:nil];
}
@end

@interface FFXScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation FFXScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    (void)session; (void)options;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [FFXController new];
    [self.window makeKeyAndVisible];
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
