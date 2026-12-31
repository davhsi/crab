using System.Runtime.InteropServices;
using System.Threading;
using Crab.Core;

namespace Crab.App;

/// <summary>Global push-to-talk key via a low-level keyboard hook (WH_KEYBOARD_LL). The hook runs on its own
/// thread with a message loop; matching key events are swallowed so the modifier is not sent to other apps.
/// Raw key-down / key-up timestamps are forwarded to the gesture recognizer on the UI thread.</summary>
internal sealed class KeyboardHook : IDisposable
{
    private Thread? _thread;
    private uint _threadId;
    private IntPtr _hook = IntPtr.Zero;
    private NativeMethods.LowLevelKeyboardProc? _proc;
    private readonly ManualResetEventSlim _ready = new(false);
    private volatile int _hotkey = (int)HotkeyChoice.RightCtrl;
    private volatile bool _isDown;
    private bool _disposed;

    public bool IsRunning { get; private set; }
    public int LastError { get; private set; }
    public string? LastErrorText { get; private set; }

    public HotkeyChoice Hotkey
    {
        get => (HotkeyChoice)_hotkey;
        set
        {
            if (_hotkey == (int)value) return;
            _hotkey = (int)value;
            _isDown = false;
        }
    }

    public event Action<DateTime>? OnKeyDown;
    public event Action<DateTime>? OnKeyUp;

    public bool Start()
    {
        if (_disposed) throw new ObjectDisposedException(nameof(KeyboardHook));
        if (_thread != null) return IsRunning;

        _ready.Reset();
        _thread = new Thread(HookThread)
        {
            IsBackground = true,
            Name = "Crab keyboard hook",
        };
        _thread.Start();
        _ready.Wait(TimeSpan.FromSeconds(3));
        return IsRunning;
    }

    private void HookThread()
    {
        _threadId = NativeMethods.GetCurrentThreadId();
        _proc = HookCallback;
        // For a low-level hook in the current process, the module handle can be the process executable.
        _hook = NativeMethods.SetWindowsHookEx(NativeMethods.WH_KEYBOARD_LL, _proc, NativeMethods.GetModuleHandle(null), 0);
        if (_hook == IntPtr.Zero)
        {
            LastError = Marshal.GetLastWin32Error();
            LastErrorText = new System.ComponentModel.Win32Exception(LastError).Message;
            IsRunning = false;
            _ready.Set();
            return;
        }
        IsRunning = true;
        _ready.Set();

        while (NativeMethods.GetMessage(out _, IntPtr.Zero, 0, 0) > 0)
        {
            // Hook callbacks are delivered while this thread pumps messages.
        }

        if (_hook != IntPtr.Zero)
        {
            NativeMethods.UnhookWindowsHookEx(_hook);
            _hook = IntPtr.Zero;
        }
        IsRunning = false;
    }

    private bool Matches(NativeMethods.KBDLLHOOKSTRUCT k)
    {
        if ((k.flags & NativeMethods.LLKHF_INJECTED) != 0) return false;
        var extended = (k.flags & NativeMethods.LLKHF_EXTENDED) != 0;
        return Hotkey switch
        {
            HotkeyChoice.RightCtrl => k.vkCode == 0xA3 || (k.vkCode == 0x11 && extended),
            HotkeyChoice.RightAlt => k.vkCode == 0xA5 || (k.vkCode == 0x12 && extended),
            HotkeyChoice.RightShift => k.vkCode == 0xA2,
            _ => false,
        };
    }

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        try
        {
            if (nCode >= 0)
            {
                var message = unchecked((int)(long)wParam);
                var isDown = message == NativeMethods.WM_KEYDOWN || message == NativeMethods.WM_SYSKEYDOWN;
                var isUp = message == NativeMethods.WM_KEYUP || message == NativeMethods.WM_SYSKEYUP;
                if (isDown || isUp)
                {
                    var info = Marshal.PtrToStructure<NativeMethods.KBDLLHOOKSTRUCT>(lParam);
                    if (Matches(info))
                    {
                        var now = DateTime.UtcNow;
                        if (isDown)
                        {
                            // Ignore auto-repeat while held, but still swallow the key.
                            if (!_isDown)
                            {
                                _isDown = true;
                                OnKeyDown?.Invoke(now);
                            }
                        }
                        else
                        {
                            _isDown = false;
                            OnKeyUp?.Invoke(now);
                        }
                        return (IntPtr)1; // swallow the hotkey
                    }
                }
            }
        }
        catch (Exception ex)
        {
            AppPaths.Log("keyboard hook error: " + ex.Message);
        }
        return NativeMethods.CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_thread != null && _thread.IsAlive)
        {
            NativeMethods.PostThreadMessage(_threadId, NativeMethods.WM_QUIT, IntPtr.Zero, IntPtr.Zero);
            _thread.Join(TimeSpan.FromMilliseconds(800));
        }
        _thread = null;
        _isDown = false;
        _ready.Dispose();
    }
}
