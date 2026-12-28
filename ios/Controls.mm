#import "Controls.h"
#import <GameController/GameController.h>

#include "ps2/system.hpp"
#include "stick_map.hpp"
#include <algorithm>
#include <array>
#include <cmath>

namespace {
enum Button { Select, L3, R3, Start, Up, Right, Down, Left, L2, R2, L1, R1, Triangle, Circle, Cross, Square };
constexpr uint16_t bit(int button) { return uint16_t(1u << button); }
struct Pad {
    uint16_t buttons = 0;
    std::array<float, 4> axes{};
    float left = 0, right = 0;
    void set(int k, bool down) { if (down) buttons |= bit(k); }
    void apply() const {
        ps2::set_pad_buttons(buttons);
        for (int i : {0, 2}) {
            uint8_t x, y;
            stick_map::to_bytes(static_cast<int>(std::lround(axes[i] * 32768)),
                                static_cast<int>(std::lround(axes[i + 1] * 32768)), x, y);
            ps2::set_pad_axis(i, x);
            ps2::set_pad_axis(i + 1, y);
        }
        ps2::set_pad_pressure(L2, uint8_t(left * 255));
        ps2::set_pad_pressure(R2, uint8_t(right * 255));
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
    if (GCController.current.extendedGamepad) return GCController.current.extendedGamepad;
    for (GCController *pad in GCController.controllers) if (pad.extendedGamepad) return pad.extendedGamepad;
    return nil;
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
    float axes[] = {p.rightThumbstick.xAxis.value, -p.rightThumbstick.yAxis.value,
                    p.leftThumbstick.xAxis.value, -p.leftThumbstick.yAxis.value};
    for (int i = 0; i < 4; ++i)
        if (std::abs(axes[i]) > std::max(0.12f, std::abs(pad.axes[i]))) pad.axes[i] = axes[i];
}
}

@interface PadElement : UIAccessibilityElement
@property(nonatomic, copy) void (^press)(void);
@end

@implementation PadElement
- (BOOL)accessibilityActivate {
    if (!self.press) return NO;
    self.press();
    return YES;
}
@end

@implementation FFXControls {
    std::array<CGPoint, 16> _centers;
    CGPoint _dpad, _left, _right;
    CGFloat _size;
    Pad _touch;
    uint16_t _latch, _sent;
    uint64_t _sentAt;
    NSMutableSet<UITouch *> *_held;
    __weak UITouch *_leftStick, *_rightStick, *_direction;
    BOOL _touchEnabled;
}
@synthesize touchEnabled = _touchEnabled;

- (instancetype)initWithFrame:(CGRect)rect {
    if ((self = [super initWithFrame:rect])) {
        self.multipleTouchEnabled = YES;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.backgroundColor = UIColor.clearColor;
        _held = NSMutableSet.set;
        _touchEnabled = YES;
    }
    return self;
}
- (BOOL)controllerConnected { return controller() != nil; }
- (void)setTouchEnabled:(BOOL)value {
    _touchEnabled = value;
    self.hidden = !value;
    [self clear];
}
- (void)clear {
    [_held removeAllObjects];
    _leftStick = _rightStick = _direction = nil;
    _touch = {};
    _latch = _sent = 0;
    _touch.apply();
    [self setNeedsDisplay];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect r = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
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
    NSArray *names = @[@"Select", @"Left stick", @"Right stick", @"Start", @"D-pad up", @"D-pad right",
                       @"D-pad down", @"D-pad left", @"L2", @"R2", @"L1", @"R1", @"Triangle", @"Circle", @"Cross", @"Square"];
    NSMutableArray *elements = NSMutableArray.array;
    __weak FFXControls *owner = self;
    for (int i : {Up, Down, Left, Right, L3, R3, Triangle, Circle, Cross, Square, L1, L2, R1, R2, Select, Start}) {
        PadElement *key = [[PadElement alloc] initWithAccessibilityContainer:self];
        key.accessibilityLabel = names[i];
        key.accessibilityTraits = UIAccessibilityTraitButton;
        key.accessibilityFrameInContainerSpace = [self shape:i];
        key.press = ^{
            FFXControls *view = owner;
            if (view) view->_latch |= bit(i);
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
    NSArray *labels = @[@"SELECT", @"L", @"R", @"START", @"▲", @"▶", @"▼", @"◀", @"L2", @"R2", @"L1", @"R1", @"△", @"○", @"×", @"□"];
    for (int i = 0; i < 16; ++i) {
        BOOL analog = i == L3 || i == R3;
        BOOL digital = i >= Up && i <= Left;
        BOOL face = i >= Triangle;
        BOOL pressed = (_touch.buttons & bit(i)) != 0;
        CGRect r = [self shape:i];
        CGFloat radius = face || analog ? r.size.width / 2 : _size * (digital ? 0.22 : 0.33);
        UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:radius];
        [(pressed ? [UIColor colorWithRed:0.17 green:0.75 blue:0.84 alpha:0.68] :
                      [UIColor colorWithWhite:0.035 alpha:0.36]) setFill];
        [outline fill];
        [[UIColor colorWithWhite:1 alpha:pressed ? 1 : 0.50] setStroke];
        outline.lineWidth = 1.35;
        [outline stroke];
        if (analog) {
            int j = i == L3 ? 2 : 0;
            r = box(offset(_centers[i], _touch.axes[j] * _size * 0.46, _touch.axes[j + 1] * _size * 0.46),
                    _size * 0.86, _size * 0.86);
            [[UIColor colorWithWhite:0.9 alpha:0.32] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:r] fill];
        }
        CGFloat pt = _size * (face ? 0.63 : digital ? 0.34 : (i == Select || i == Start) ? 0.21 : 0.30);
        NSDictionary *attributes = @{NSFontAttributeName:[UIFont systemFontOfSize:pt weight:UIFontWeightSemibold],
                                     NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:0.9]};
        NSString *label = labels[i];
        CGSize size = [label sizeWithAttributes:attributes];
        [label drawAtPoint:CGPointMake(CGRectGetMidX(r) - size.width / 2, CGRectGetMidY(r) - size.height / 2)
            withAttributes:attributes];
    }
}
- (void)readTouches {
    Pad pad;
    for (UITouch *touch in _held) {
        CGPoint p = [touch locationInView:self];
        if (touch == _leftStick || touch == _rightStick) {
            int i = touch == _leftStick ? L3 : R3;
            CGPoint c = _centers[i];
            int j = i == L3 ? 2 : 0;
            CGFloat divisor = std::max(_size * 0.62, distance(p, c));
            pad.axes[j] = (p.x - c.x) / divisor;
            pad.axes[j + 1] = (p.y - c.y) / divisor;
            pad.set(i, touch.tapCount >= 2);
            continue;
        }
        if (touch == _direction) {
            pad.buttons |= dpad((p.x - _dpad.x) / _size, (p.y - _dpad.y) / _size);
            continue;
        }
        int closest = -1;
        CGFloat nearest = CGFLOAT_MAX;
        for (int i : {Select, Start, L1, L2, R1, R2, Triangle, Circle, Cross, Square}) {
            CGRect r = [self shape:i];
            CGFloat d = distance(p, _centers[i]);
            CGFloat extra = std::max(4.0, (44.0 - r.size.height) * 0.5);
            if (d < nearest && CGRectContainsPoint(CGRectInset(r, -extra, -extra), p)) {
                closest = i;
                nearest = d;
            }
        }
        if (closest >= 0) pad.set(closest, true);
    }
    pad.left = (pad.buttons & bit(L2)) ? 1 : 0;
    pad.right = (pad.buttons & bit(R2)) ? 1 : 0;
    _latch |= pad.buttons & ~_touch.buttons;
    _touch = pad;
    [self setNeedsDisplay];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    // Capture the stick until this finger lifts. A full throw should never
    // stop movement or press an adjacent button as the thumb leaves its ring.
    for (UITouch *touch in touches) {
        CGPoint p = [touch locationInView:self];
        if (!_leftStick && distance(p, _left) <= _size * 0.98) _leftStick = touch;
        else if (!_rightStick && distance(p, _right) <= _size * 0.98) _rightStick = touch;
        else if (!_direction && distance(p, _dpad) <= _size * 1.56) _direction = touch;
    }
    [_held unionSet:touches];
    [self readTouches];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)touches; (void)event;
    [self readTouches];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        if (touch == _leftStick) _leftStick = nil;
        if (touch == _rightStick) _rightStick = nil;
        if (touch == _direction) _direction = nil;
    }
    [_held minusSet:touches];
    [self readTouches];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}
- (void)pollAtTick:(uint64_t)tick {
    // A tap shorter than the game frame must survive a faster display link.
    // The emulation thread increments its tick just after latching the pad.
    if (tick != _sentAt) _sent = 0;
    _sentAt = tick;
    _sent |= _latch;
    _latch = 0;
    Pad sample = _touch;
    sample.buttons |= _sent;
    if (sample.buttons & bit(L2)) sample.left = 1;
    if (sample.buttons & bit(R2)) sample.right = 1;
    physicalPad(controller(), sample);
    sample.apply();
}
@end
