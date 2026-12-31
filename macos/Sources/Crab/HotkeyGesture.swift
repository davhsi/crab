import Foundation

/// Pure timing state machine for the push-to-talk key. Kept free of AppKit/Quartz so it can be
/// exercised headlessly (`Crab --gesture-selftest`).
///
/// Gestures:
/// - Hold: press for at least `tapThreshold`, then release → `.press` on key-down, `.release` on key-up.
/// - Quick tap: released before `tapThreshold` → `.quickTap`; the speculative dictation is dropped.
/// - Double-tap: two quick taps, the second starting within `doubleTapWindow` of the first release
///   → `.handsFreeStart` on the second press; dictation keeps listening after the key is released.
/// - While hands-free: the next press stops it (`.handsFreeStop`), and its release is ignored.
struct HotkeyGestureRecognizer {
    enum Action: Equatable {
        case press
        case release
        case quickTap
        case handsFreeStart
        case handsFreeStop
    }

    var tapThreshold: TimeInterval = 0.32
    var doubleTapWindow: TimeInterval = 0.65

    private var pressStartedAt: Date?
    private var lastQuickTapRelease: Date?
    private(set) var handsFreeActive = false
    private var swallowUntilRelease = false

    mutating func reset() {
        pressStartedAt = nil
        lastQuickTapRelease = nil
        handsFreeActive = false
        swallowUntilRelease = false
    }

    /// `isDictationActive` lets a hands-free session that ended on its own (5-minute cap, error,
    /// menu Stop) be forgotten instead of swallowing the next key press.
    mutating func keyDown(at now: Date, isDictationActive: Bool) -> Action? {
        if handsFreeActive, !isDictationActive {
            handsFreeActive = false
        }
        if handsFreeActive {
            handsFreeActive = false
            swallowUntilRelease = true
            pressStartedAt = nil
            return .handsFreeStop
        }
        if let last = lastQuickTapRelease, now.timeIntervalSince(last) <= doubleTapWindow {
            lastQuickTapRelease = nil
            pressStartedAt = now
            handsFreeActive = true
            return .handsFreeStart
        }
        lastQuickTapRelease = nil
        pressStartedAt = now
        return .press
    }

    mutating func keyUp(at now: Date) -> Action? {
        if swallowUntilRelease {
            swallowUntilRelease = false
            pressStartedAt = nil
            return nil
        }
        if handsFreeActive {
            let held = pressStartedAt.map { now.timeIntervalSince($0) } ?? 0
            pressStartedAt = nil
            if held >= tapThreshold {
                // The second press was actually held down: treat it as ordinary push-to-talk.
                handsFreeActive = false
                return .release
            }
            return nil // quick second tap: stay listening hands-free
        }
        let held = pressStartedAt.map { now.timeIntervalSince($0) } ?? 0
        pressStartedAt = nil
        if held < tapThreshold {
            lastQuickTapRelease = now
            return .quickTap
        }
        return .release
    }

    /// Called when the system disables our event tap mid-press.
    mutating func interrupted() -> Action? {
        let wasActive = handsFreeActive || pressStartedAt != nil
        reset()
        return wasActive ? .release : nil
    }
}
