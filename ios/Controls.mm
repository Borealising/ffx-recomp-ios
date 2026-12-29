#import "Controls.h"
#import <CoreHaptics/CoreHaptics.h>
#import <GameController/GameController.h>

#include "PadInput.hpp"
#include "ps2/system.hpp"
#include "stick_map.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <vector>

namespace {
NSString *const opacityKey = @"TouchControlOpacity";
NSString *const hapticsKey = @"TouchButtonHaptics";
NSUserDefaults *controlPreferences() {
    return std::getenv("FFX_TEST") ? nil : NSUserDefaults.standardUserDefaults;
}

enum Button { Select, L3, R3, Start, Up, Right, Down, Left, L2, R2, L1, R1, Triangle, Circle, Cross, Square };
constexpr uint16_t bit(int button) { return uint16_t(1u << button); }
struct Finger {
    UITouch *touch;
    ffx::ButtonLatch keys{};
};
struct Pad {
    uint16_t buttons = 0;
    std::array<float, 4> axes{};
    float left = 0, right = 0;
    void set(int k, bool down) { if (down) buttons |= bit(k); }
    uint64_t apply() const {
        const uint64_t samples = ps2::set_pad_buttons(buttons);
        for (int i : {0, 2}) {
            uint8_t x, y;
            stick_map::to_bytes(static_cast<int>(std::lround(axes[i] * 32768)),
                                static_cast<int>(std::lround(axes[i + 1] * 32768)), x, y);
            ps2::set_pad_axis(i, x);
            ps2::set_pad_axis(i + 1, y);
        }
        ps2::set_pad_pressure(L2, uint8_t(left * 255));
        ps2::set_pad_pressure(R2, uint8_t(right * 255));
        return samples;
    }
};
CGFloat distance(CGPoint p, CGPoint q) { return hypot(p.x - q.x, p.y - q.y); }
CGPoint offset(CGPoint p, CGFloat x, CGFloat y) { return CGPointMake(p.x + x, p.y + y); }
CGRect box(CGPoint c, CGFloat w, CGFloat h) { return CGRectMake(c.x - w / 2, c.y - h / 2, w, h); }
uint16_t dpad(CGFloat dx, CGFloat dy) {
    if (hypot(dx, dy) < 0.18) return 0;
    uint16_t buttons = 0;
    if (fabs(dx) >= fabs(dy) * 0.46) buttons |= bit(dx < 0 ? Left : Right);
    if (fabs(dy) >= fabs(dx) * 0.46) buttons |= bit(dy < 0 ? Up : Down);
    return buttons;
}
GCExtendedGamepad *controller() {
    GCController *current = GCController.current;
    GCExtendedGamepad *first = nil;
    for (GCController *pad in GCController.controllers) {
        if (!pad.extendedGamepad) continue;
        if (pad == current) return pad.extendedGamepad;
        if (!first) first = pad.extendedGamepad;
    }
    return first;
}
void keyboardPad(GCKeyboardInput *keys, ffx::KeyboardGate &gate, Pad &pad) {
    const auto down = [keys](GCKeyCode key) -> bool { return [keys buttonForKeyCode:key].pressed; };
    if (!gate.accept(keys.anyKeyPressed, down(GCKeyCodeLeftGUI) || down(GCKeyCodeRightGUI))) return;
    const ffx::KeyDirections arrows(down(GCKeyCodeUpArrow), down(GCKeyCodeLeftArrow),
                                    down(GCKeyCodeDownArrow), down(GCKeyCodeRightArrow));
    pad.set(Up, arrows.y < 0);
    pad.set(Down, arrows.y > 0);
    pad.set(Left, arrows.x < 0);
    pad.set(Right, arrows.x > 0);
    pad.set(Cross, down(GCKeyCodeKeyZ));
    pad.set(Circle, down(GCKeyCodeKeyX));
    pad.set(Square, down(GCKeyCodeKeyC));
    pad.set(Triangle, down(GCKeyCodeKeyV));
    pad.set(Start, down(GCKeyCodeReturnOrEnter) || down(GCKeyCodeKeypadEnter));
    pad.set(Select, down(GCKeyCodeDeleteOrBackspace));
    pad.set(L1, down(GCKeyCodeKeyQ));
    pad.set(R1, down(GCKeyCodeKeyE));
    pad.set(L2, down(GCKeyCodeOne));
    pad.set(R2, down(GCKeyCodeThree));
    ffx::KeyDirections(down(GCKeyCodeKeyW), down(GCKeyCodeKeyA), down(GCKeyCodeKeyS), down(GCKeyCodeKeyD)).merge(pad.axes, 2);
    ffx::KeyDirections(down(GCKeyCodeKeyI), down(GCKeyCodeKeyJ), down(GCKeyCodeKeyK), down(GCKeyCodeKeyL)).merge(pad.axes, 0);
}
void physicalPad(GCExtendedGamepad *p, Pad &pad) {
    if (!p) return;
    pad.set(Select, p.buttonOptions.pressed);
    pad.set(Start, p.buttonMenu.pressed);
    pad.set(L3, p.leftThumbstickButton.pressed);
    pad.set(R3, p.rightThumbstickButton.pressed);
    pad.set(Up, p.dpad.up.pressed);
    pad.set(Right, p.dpad.right.pressed);
    pad.set(Down, p.dpad.down.pressed);
    pad.set(Left, p.dpad.left.pressed);
    pad.set(L1, p.leftShoulder.pressed);
    pad.set(R1, p.rightShoulder.pressed);
    pad.set(L2, p.leftTrigger.pressed);
    pad.set(R2, p.rightTrigger.pressed);
    pad.set(Cross, p.buttonA.pressed);
    pad.set(Circle, p.buttonB.pressed);
    pad.set(Square, p.buttonX.pressed);
    pad.set(Triangle, p.buttonY.pressed);
    pad.left = std::max(pad.left, p.leftTrigger.value);
    pad.right = std::max(pad.right, p.rightTrigger.value);
    ffx::mergeStick(pad.axes, 0, p.rightThumbstick.xAxis.value, -p.rightThumbstick.yAxis.value);
    ffx::mergeStick(pad.axes, 2, p.leftThumbstick.xAxis.value, -p.leftThumbstick.yAxis.value);
}
}

@interface PadElement : UIAccessibilityElement
@property(nonatomic, copy) BOOL (^press)(void);
@end

@implementation PadElement
- (BOOL)accessibilityActivate {
    return self.press && self.press();
}
@end

@implementation FFXControls {
    std::array<CGPoint, 16> _centers;
    CGPoint _dpad, _left, _right;
    CGRect _controlArea;
    CGFloat _size;
    Pad _touch;
    ffx::ButtonLatch _released;
    ffx::ButtonPoll _poll;
    ffx::KeyboardGate _keyboard;
    BOOL _polling;
    std::vector<Finger> _held;
    __weak UITouch *_leftStick, *_rightStick, *_direction;
    UIImpactFeedbackGenerator *_feedback;
    BOOL _touchEnabled;
}
@synthesize touchEnabled = _touchEnabled;

- (instancetype)initWithFrame:(CGRect)rect {
    if ((self = [super initWithFrame:rect])) {
        self.multipleTouchEnabled = YES;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.backgroundColor = UIColor.clearColor;
        _touchEnabled = YES;
        NSUserDefaults *defaults = controlPreferences();
        id opacity = [defaults objectForKey:opacityKey];
        _controlOpacity = [opacity isKindOfClass:NSNumber.class] ? ffx::clampControlOpacity([opacity doubleValue]) : 1;
        _hapticsAvailable = [CHHapticEngine capabilitiesForHardware].supportsHaptics;
        _hapticsEnabled = _hapticsAvailable && [defaults boolForKey:hapticsKey];
    }
    return self;
}
- (BOOL)controllerConnected { return controller() != nil; }
- (BOOL)keyboardConnected { return GCKeyboard.coalescedKeyboard.keyboardInput != nil; }
- (void)setControlOpacity:(CGFloat)value {
    value = ffx::clampControlOpacity(value);
    if (_controlOpacity == value) return;
    _controlOpacity = value;
    [controlPreferences() setDouble:value forKey:opacityKey];
    [self setNeedsDisplay];
}
- (void)setHapticsEnabled:(BOOL)value {
    value = value && _hapticsAvailable;
    if (_hapticsEnabled == value) return;
    _hapticsEnabled = value;
    [controlPreferences() setBool:value forKey:hapticsKey];
}
- (void)setTouchEnabled:(BOOL)value {
    _touchEnabled = value;
    self.hidden = !value;
    [self clear];
}
- (void)clearTouches {
    _held.clear();
    _leftStick = _rightStick = _direction = nil;
    _touch = {};
    _released = {};
    _poll = {};
    [self setNeedsDisplay];
}
- (void)clear {
    [self clearTouches];
    _polling = NO;
    _keyboard = {};
    _touch.apply();
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect r = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    if (!_held.empty() && !CGRectEqualToRect(_controlArea, r)) {
        // Contacts captured at the previous stick centers no longer have
        // meaningful offsets after rotation or window resizing.
        [self clearTouches];
        [self writePad];
    }
    _controlArea = r;
    CGFloat w = r.size.width, h = r.size.height;
    CGFloat minimum = std::min({34.0, w / 10.0, h / 6.4});
    _size = std::clamp(std::min(w / 13.6, h / 6.4), minimum, 66.0);
    CGFloat s = _size, x = CGRectGetMinX(r), y = CGRectGetMinY(r);
    CGFloat b = CGRectGetMaxY(r), end = CGRectGetMaxX(r), mid = CGRectGetMidX(r);
    _dpad = CGPointMake(x + 1.88 * s, b - 2.02 * s);
    CGPoint face = CGPointMake(end - 1.88 * s, _dpad.y);
    CGFloat step = s * 0.98;
    _centers[Up] = offset(_dpad, 0, -step);
    _centers[Right] = offset(_dpad, step, 0);
    _centers[Down] = offset(_dpad, 0, step);
    _centers[Left] = offset(_dpad, -step, 0);
    _centers[Triangle] = offset(face, 0, -step);
    _centers[Circle] = offset(face, step, 0);
    _centers[Cross] = offset(face, 0, step);
    _centers[Square] = offset(face, -step, 0);
    _left = CGPointMake(x + s * 4.34, b - 1.30 * s);
    _right = CGPointMake(end - s * 4.34, _left.y);
    _centers[L3] = _left;
    _centers[R3] = _right;
    CGFloat row = y + std::min(std::max(s * 0.7, h * 0.18), h - s * (w < s * 12 ? 5.9 : 4.45));
    _centers[L2] = CGPointMake(x + s, row);
    _centers[L1] = CGPointMake(x + s * 2.52, row);
    _centers[R2] = CGPointMake(end - s, row);
    _centers[R1] = CGPointMake(end - s * 2.52, row);
    // Narrow split-screen windows need a second row for the analog sticks.
    if (w < s * 12) {
        _left = _centers[L3] = CGPointMake(_dpad.x, b - s * 4.62);
        _right = _centers[R3] = CGPointMake(face.x, _left.y);
    }
    CGFloat bar = w >= s * 12 && w < s * 14 ? b - s * 3.4 : b - s * 0.68;
    _centers[Select] = CGPointMake(mid - s * 0.96, bar);
    _centers[Start] = CGPointMake(mid + s * 0.96, bar);
    NSArray *names = @[@"Select", @"Left stick button, L3", @"Right stick button, R3", @"Start", @"D-pad up", @"D-pad right",
                       @"D-pad down", @"D-pad left", @"L2", @"R2", @"L1", @"R1", @"Triangle", @"Circle", @"Cross", @"Square"];
    NSMutableArray *elements = NSMutableArray.array;
    __weak FFXControls *owner = self;
    for (int i : {Up, Down, Left, Right, L3, R3, Triangle, Circle, Cross, Square, L1, L2, R1, R2, Select, Start}) {
        PadElement *key = [[PadElement alloc] initWithAccessibilityContainer:self];
        key.accessibilityLabel = names[i];
        key.accessibilityTraits = UIAccessibilityTraitButton;
        key.accessibilityFrameInContainerSpace = [self shape:i];
        key.press = ^BOOL{
            FFXControls *view = owner;
            if (!view || view.hidden || !view.userInteractionEnabled) return NO;
            view->_released.pending |= bit(i);
            return YES;
        };
        [elements addObject:key];
    }
    self.accessibilityElements = elements;
    [self setNeedsDisplay];
}
- (CGRect)shape:(int)i {
    CGFloat s = _size;
    if (i == L3 || i == R3) return box(_centers[i], s * 1.76, s * 1.76);
    if (i == Select || i == Start) return box(_centers[i], s * 1.65, s * 0.74);
    if (i >= L2 && i <= R1) return box(_centers[i], s * 1.32, s * 0.74);
    return box(_centers[i], s, s);
}
- (void)drawRect:(CGRect)rect {
    (void)rect;
    // Keep labels readable over light areas even at minimum opacity.
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithCapacity:3];
    attributes[NSForegroundColorAttributeName] = [UIColor colorWithWhite:1 alpha:0.60 + 0.30 * _controlOpacity];
    if (_controlOpacity < 1) {
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.9 * (1 - _controlOpacity)];
        shadow.shadowOffset = CGSizeMake(0, 0.5);
        shadow.shadowBlurRadius = 1.5;
        attributes[NSShadowAttributeName] = shadow;
    }
    NSArray *labels = @[@"SELECT", @"L", @"R", @"START", @"▲", @"▶", @"▼", @"◀", @"L2", @"R2", @"L1", @"R1", @"△", @"○", @"×", @"□"];
    for (int i = 0; i < 16; ++i) {
        BOOL analog = i == L3 || i == R3;
        BOOL digital = i >= Up && i <= Left;
        BOOL face = i >= Triangle;
        BOOL pressed = (_touch.buttons & bit(i)) != 0;
        CGRect r = [self shape:i];
        CGFloat radius = face || analog ? r.size.width / 2 : _size * (digital ? 0.22 : 0.33);
        UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:radius];
        [(pressed ? [UIColor colorWithRed:0.17 green:0.75 blue:0.84 alpha:0.68 * _controlOpacity] :
                      [UIColor colorWithWhite:0.035 alpha:0.36 * _controlOpacity]) setFill];
        [outline fill];
        [[UIColor colorWithWhite:1 alpha:(pressed ? 1 : 0.50) * _controlOpacity] setStroke];
        outline.lineWidth = 1.35;
        [outline stroke];
        if (analog) {
            int j = i == L3 ? 2 : 0;
            r = box(offset(_centers[i], _touch.axes[j] * _size * 0.46, _touch.axes[j + 1] * _size * 0.46),
                    _size * 0.86, _size * 0.86);
            [[UIColor colorWithWhite:0.9 alpha:0.32 * _controlOpacity] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:r] fill];
        }
        CGFloat pt = _size * (face ? 0.63 : digital ? 0.34 : (i == Select || i == Start) ? 0.21 : 0.30);
        attributes[NSFontAttributeName] = [UIFont systemFontOfSize:pt weight:UIFontWeightSemibold];
        NSString *label = labels[i];
        CGSize size = [label sizeWithAttributes:attributes];
        [label drawAtPoint:CGPointMake(CGRectGetMidX(r) - size.width / 2, CGRectGetMidY(r) - size.height / 2)
            withAttributes:attributes];
    }
}
- (void)readTouches {
    Pad pad;
    for (Finger &finger : _held) {
        UITouch *touch = finger.touch;
        CGPoint p = [touch locationInView:self];
        uint16_t buttons = 0;
        if (touch == _leftStick || touch == _rightStick) {
            int i = touch == _leftStick ? L3 : R3;
            CGPoint c = _centers[i];
            int j = i == L3 ? 2 : 0;
            CGFloat divisor = std::max(_size * 0.62, distance(p, c));
            pad.axes[j] = (p.x - c.x) / divisor;
            pad.axes[j + 1] = (p.y - c.y) / divisor;
            if (touch.tapCount >= 2) buttons = bit(i);
        } else if (touch == _direction) {
            buttons = dpad((p.x - _dpad.x) / _size, (p.y - _dpad.y) / _size);
        } else {
            CGFloat nearest = CGFLOAT_MAX;
            for (int i : {Select, Start, L1, L2, R1, R2, Triangle, Circle, Cross, Square}) {
                CGRect r = [self shape:i];
                CGFloat d = distance(p, _centers[i]);
                CGFloat extra = std::max(4.0, (44.0 - r.size.height) * 0.5);
                if (d < nearest && CGRectContainsPoint(CGRectInset(r, -extra, -extra), p)) {
                    buttons = bit(i);
                    nearest = d;
                }
            }
        }
        finger.keys.update(buttons);
        pad.buttons |= buttons;
    }
    _touch = pad;
    [self setNeedsDisplay];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    const auto firstNew = _held.size();
    const uint16_t previous = _touch.buttons;
    // Capture the stick until this finger lifts. A full throw should never
    // stop movement or press an adjacent button as the thumb leaves its ring.
    for (UITouch *touch in touches) {
        CGPoint p = [touch locationInView:self];
        if (!_leftStick && distance(p, _left) <= _size * 0.98) _leftStick = touch;
        else if (!_rightStick && distance(p, _right) <= _size * 0.98) _rightStick = touch;
        else if (!_direction && distance(p, _dpad) <= _size * 1.56) _direction = touch;
        _held.push_back({touch});
    }
    [self readTouches];
    if (!_hapticsEnabled) return;
    // One light impact per event, even for a chord. Restrict this to the
    // arriving contacts so an existing finger sliding cannot trigger it.
    for (auto i = firstNew; i < _held.size(); ++i) {
        UITouch *touch = _held[i].touch;
        if (!ffx::newButtonTap(previous, _held[i].keys.held, touch.type == UITouchTypeDirect,
                               touch == _leftStick || touch == _rightStick)) continue;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 170500
        if (@available(iOS 17.5, *)) {
            if (!_feedback) _feedback = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleLight forView:self];
            [_feedback impactOccurredAtLocation:[touch locationInView:self]];
        } else
#endif
        {
            if (!_feedback) _feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [_feedback impactOccurred];
        }
        break;
    }
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)touches; (void)event;
    [self readTouches];
}
- (void)finishTouches:(NSSet<UITouch *> *)touches cancelled:(BOOL)cancelled {
    auto ended = [&](const Finger &finger) {
        UITouch *touch = finger.touch;
        if (![touches containsObject:touch]) return false;
        if (touch == _leftStick) _leftStick = nil;
        if (touch == _rightStick) _rightStick = nil;
        if (touch == _direction) _direction = nil;
        _released.finish(finger.keys, cancelled);
        return true;
    };
    if (!std::erase_if(_held, ended)) return;
    [self readTouches];
    if (cancelled) [self writePad];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    [self finishTouches:touches cancelled:NO];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    [self finishTouches:touches cancelled:YES];
}
- (void)pollAtTick:(uint64_t)tick {
    _polling = YES;
    _poll.read(_released, tick);
    for (Finger &finger : _held) _poll.read(finger.keys, tick);
    _poll.sent([self writePad]);
}
- (uint64_t)writePad {
    Pad sample = _touch;
    sample.buttons |= _released.visible;
    for (const Finger &finger : _held) sample.buttons |= finger.keys.visible;
    // Query the current profile only during foreground play. Each write
    // starts neutral so disconnecting cannot leave a keyboard button held.
    UIWindow *window = self.window;
    if (_polling && window.isKeyWindow && window.windowScene.activationState == UISceneActivationStateForegroundActive)
        keyboardPad(GCKeyboard.coalescedKeyboard.keyboardInput, _keyboard, sample);
    if (sample.buttons & bit(L2)) sample.left = 1;
    if (sample.buttons & bit(R2)) sample.right = 1;
    physicalPad(controller(), sample);
    return sample.apply();
}
@end
