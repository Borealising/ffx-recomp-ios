#include "../PadInput.hpp"

#include <cassert>
#include <cstdio>
#include <limits>

int main() {
    constexpr std::uint16_t cross = 1u << 14, circle = 1u << 13, leftTrigger = 1u << 8;
    assert(ffx::clampControlOpacity(-1) == 0.25);
    assert(ffx::clampControlOpacity(0.25) == 0.25);
    assert(ffx::clampControlOpacity(0.7) == 0.7);
    assert(ffx::clampControlOpacity(1.5) == 1);
    assert(ffx::clampControlOpacity(std::numeric_limits<double>::quiet_NaN()) == 1);

    // Initial taps, including a second independent button, receive feedback.
    assert(ffx::newButtonTap(0, cross, true, false));
    assert(ffx::newButtonTap(cross, leftTrigger, true, false));
    assert(!ffx::newButtonTap(cross, cross, true, false));
    assert(!ffx::newButtonTap(0, 0, true, false));
    assert(!ffx::newButtonTap(0, circle, false, false));
    assert(!ffx::newButtonTap(0, 1u << 1, true, true));

    ffx::ButtonLatch released, first, second;

    // A normal short tap spans one emulation tick even at a faster display rate.
    first.update(cross);
    released.finish(first, false);
    released.poll(true);
    assert(released.visible == cross);
    released.poll(false);
    assert(released.visible == cross);
    released.poll(true);
    assert(released.visible == 0);

    // Cancelling one finger drops its unsampled edges (including slides)
    // without leaking into a simultaneous hold or a completed tap.
    first = {};
    first.update(circle);
    first.update(cross);
    second.update(leftTrigger);
    released.finish(first, true);
    second.poll(true);
    released.poll(true);
    assert(released.visible == 0);
    assert(second.held == leftTrigger && second.visible == leftTrigger);
    second.update(leftTrigger);
    second.poll(true);
    assert(second.held == leftTrigger && second.visible == 0);

    // Cancellation after a poll must also remove pulses visible this tick.
    first.poll(true);
    assert(first.visible == (circle | cross));
    released.finish(first, true);
    released.poll(false);
    assert(released.visible == 0);

    // If two contacts overlap on the same key, a valid release still counts.
    first = {};
    first.update(leftTrigger);
    released.finish(first, false);
    released.finish(second, true);
    released.poll(true);
    assert(released.visible == leftTrigger);
    second = {};
    second.update(cross);
    second.poll(true);
    released.finish(second, false);
    released.poll(false);
    assert(released.visible == (leftTrigger | cross));
    released.poll(true);
    assert(released.visible == 0);

    // A frame wait or a pause can span many UI polls without a pad sample.
    // Sample 18 occurs after the first UI poll begins but before it writes.
    ffx::ButtonPoll poll;
    released = {};
    released.update(cross);
    released.update(0);
    poll.read(released, 17);
    assert(released.visible == cross);
    poll.sent(18);
    for (int i = 0; i < 10; ++i) {
        poll.read(released, 18);
        assert(released.visible == cross);
        poll.sent(18);
    }
    // Re-publishing a pulse as sample 19 happens cannot extend it.
    poll.read(released, 18);
    poll.sent(19);
    poll.read(released, 19);
    assert(released.visible == 0);
    poll.sent(19);

    // Both fingers share the sample count of the single button write.
    // Cancel one before the next sample and lift the other normally.
    first = second = {};
    first.update(circle);
    second.update(leftTrigger);
    poll.read(first, 19);
    poll.read(second, 19);
    poll.sent(20);
    released.finish(first, true);
    released.finish(second, false);
    poll.read(released, 20);
    assert(released.visible == leftTrigger);
    poll.sent(20);
    // An app interruption clears all contacts even while sampling is paused.
    released = {};
    poll = {};
    poll.read(released, 20);
    assert(released.visible == 0);
    poll.sent(20);

    // Touch and physical sticks can share the pad without mixing their axes.
    std::array<float, 4> axes{0.8f, 0.f, 0.f, -0.6f};
    ffx::mergeStick(axes, 0, 0.f, -0.4f);
    assert(axes[0] == 0.8f && axes[1] == 0.f);
    ffx::mergeStick(axes, 2, 0.9f, 0.08f);
    assert(axes[2] == 0.9f && axes[3] == 0.08f);
    ffx::mergeStick(axes, 0, 0.6f, 0.6f);
    assert(axes[0] == 0.6f && axes[1] == 0.6f);
    assert(axes[2] == 0.9f && axes[3] == 0.08f);
    axes = {};
    ffx::mergeStick(axes, 2, 0.06f, -0.08f);
    assert(axes[2] == 0.f && axes[3] == 0.f);

    // Both Command keys suppress shortcuts, including a trailing key
    // held after Command lifts. A disconnected keyboard is also neutral.
    ffx::KeyboardGate keyboard;
    assert(!keyboard.accept(false, false));
    assert(keyboard.accept(true, false));
    assert(!keyboard.accept(true, true));
    assert(!keyboard.accept(true, false));
    assert(!keyboard.accept(false, false));
    assert(keyboard.accept(true, false));

    // Opposing keys cancel, and a diagonal keeps the reach of one stick.
    ffx::KeyDirections opposing(true, true, true, true);
    assert(opposing.x == 0 && opposing.y == 0);
    axes = {0.f, 0.f, 0.5f, 0.f};
    ffx::KeyDirections(true, false, false, true).merge(axes, 2);
    assert(axes[2] > 0.70f && axes[2] == -axes[3]);
    assert(std::abs(std::hypot(axes[2], axes[3]) - 1.f) < 0.0001f);
    ffx::KeyDirections(false, true, false, false).merge(axes, 0);
    assert(axes[0] == -1.f && axes[1] == 0.f && axes[2] > 0.70f);
    opposing.merge(axes, 0);
    assert(axes[0] == -1.f && axes[1] == 0.f);
    std::puts("Touch, keyboard and stick tests passed");
}
