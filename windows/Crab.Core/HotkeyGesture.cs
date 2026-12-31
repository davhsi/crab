namespace Crab.Core;

public enum GestureAction
{
    Press,
    Release,
    QuickTap,
    HandsFreeStart,
    HandsFreeStop,
}

/// <summary>Pure timing state machine for the push-to-talk key. Kept free of UI/windowing so it can be
/// exercised headlessly (`Crab.Cli --gesture-selftest`). Same thresholds and transitions as the macOS app.
///
/// Gestures:
/// - Hold: press for at least TapThreshold, then release → Press on key-down, Release on key-up.
/// - Quick tap: released before TapThreshold → QuickTap; the speculative dictation is dropped.
/// - Double-tap: two quick taps, the second starting within DoubleTapWindow of the first release
///   → HandsFreeStart on the second press; dictation keeps listening after the key is released.
/// - While hands-free: the next press stops it (HandsFreeStop), and its release is ignored.</summary>
public sealed class HotkeyGestureRecognizer
{
    public TimeSpan TapThreshold { get; set; } = TimeSpan.FromSeconds(0.32);
    public TimeSpan DoubleTapWindow { get; set; } = TimeSpan.FromSeconds(0.65);

    private DateTime? _pressStartedAt;
    private DateTime? _lastQuickTapRelease;
    public bool HandsFreeActive { get; private set; }
    private bool _swallowUntilRelease;

    public void Reset()
    {
        _pressStartedAt = null;
        _lastQuickTapRelease = null;
        HandsFreeActive = false;
        _swallowUntilRelease = false;
    }

    /// <summary>`isDictationActive` lets a hands-free session that ended on its own (5-minute cap, error,
    /// tray Stop) be forgotten instead of swallowing the next key press.</summary>
    public GestureAction? KeyDown(DateTime now, bool isDictationActive = true)
    {
        if (HandsFreeActive && !isDictationActive)
            HandsFreeActive = false;

        if (HandsFreeActive)
        {
            HandsFreeActive = false;
            _swallowUntilRelease = true;
            _pressStartedAt = null;
            return GestureAction.HandsFreeStop;
        }

        if (_lastQuickTapRelease is { } last && now - last <= DoubleTapWindow)
        {
            _lastQuickTapRelease = null;
            _pressStartedAt = now;
            HandsFreeActive = true;
            return GestureAction.HandsFreeStart;
        }

        _lastQuickTapRelease = null;
        _pressStartedAt = now;
        return GestureAction.Press;
    }

    public GestureAction? KeyUp(DateTime now)
    {
        if (_swallowUntilRelease)
        {
            _swallowUntilRelease = false;
            _pressStartedAt = null;
            return null;
        }

        if (HandsFreeActive)
        {
            var held = _pressStartedAt is { } started ? now - started : TimeSpan.Zero;
            _pressStartedAt = null;
            if (held >= TapThreshold)
            {
                // The second press was actually held down: treat it as ordinary push-to-talk.
                HandsFreeActive = false;
                return GestureAction.Release;
            }
            return null; // quick second tap: stay listening hands-free
        }

        var heldDuration = _pressStartedAt is { } pressStart ? now - pressStart : TimeSpan.Zero;
        _pressStartedAt = null;
        if (heldDuration < TapThreshold)
        {
            _lastQuickTapRelease = now;
            return GestureAction.QuickTap;
        }
        return GestureAction.Release;
    }

    /// <summary>Called when the keyboard hook is interrupted mid-press (e.g. the hook thread is stopping).</summary>
    public GestureAction? Interrupted()
    {
        var wasActive = HandsFreeActive || _pressStartedAt != null;
        Reset();
        return wasActive ? GestureAction.Release : null;
    }
}
