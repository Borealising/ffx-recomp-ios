#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace ffx {
inline double clampControlOpacity(double opacity) {
    return std::isfinite(opacity) ? std::clamp(opacity, 0.25, 1.0) : 1.0;
}

// Only consider a newly arriving finger. A second finger on the same
// button, a pointer click and a stick double-tap should all stay silent.
inline bool newButtonTap(std::uint16_t held, std::uint16_t contact, bool direct, bool stick) {
    return direct && !stick && (contact & ~held) != 0;
}

// A short tap has to survive until the emulation thread samples the pad.
// Keep its edges with the finger until UIKit reports a lift or cancellation.
struct ButtonLatch {
    std::uint16_t held = 0, pending = 0, visible = 0;

    void update(std::uint16_t buttons) {
        pending |= buttons & ~held;
        held = buttons;
    }

    void finish(const ButtonLatch &finger, bool cancelled) {
        if (cancelled) return;
        pending |= finger.pending;
        visible |= finger.visible;
    }

    void poll(bool nextTick) {
        if (nextTick) visible = 0;
        visible |= pending;
        pending = 0;
    }
};

// All fingers go to the same pad in one write. A sample can occur between
// the start of UIKit's poll and that write, especially after a frame wait.
// Only a new edge starts a hold. Repeated polls cannot prolong one.
struct ButtonPoll {
    std::uint64_t sentAt = 0;
    bool newEdge = false;

    void read(ButtonLatch &keys, std::uint64_t samples) {
        newEdge |= keys.pending != 0;
        keys.poll(samples != sentAt);
    }

    void sent(std::uint64_t samples) {
        if (newEdge) sentAt = samples;
        newEdge = false;
    }
};

// Choose one complete stick vector. Picking the stronger axis independently
// can turn a rightward touch and upward controller input into a diagonal.
inline void mergeStick(std::array<float, 4> &axes, int i, float x, float y) {
    constexpr float deadZone = 0.12f;
    const float touch = axes[i] * axes[i] + axes[i + 1] * axes[i + 1];
    if (x * x + y * y > std::max(deadZone * deadZone, touch)) {
        axes[i] = x;
        axes[i + 1] = y;
    }
}

// Releasing Command before the other key must not turn a shortcut into a
// fresh button press. Only keep the suppression flag, never a key history.
struct KeyboardGate {
    bool shortcut = false;

    bool accept(bool anyPressed, bool command) {
        shortcut = anyPressed && (command || shortcut);
        return anyPressed && !shortcut;
    }
};

struct KeyDirections {
    int x, y;
    KeyDirections(bool up, bool left, bool down, bool right) : x(right - left), y(down - up) {}

    void merge(std::array<float, 4> &axes, int stick) const {
        // A diagonal has the same reach as a cardinal direction.
        const float scale = x && y ? 0.70710678f : 1.f;
        mergeStick(axes, stick, x * scale, y * scale);
    }
};
} // namespace ffx
