using System.Diagnostics;
using System.Text;
using System.Threading;
using Crab.Core;
using Microsoft.Win32;

namespace Crab.App;

/// <summary>The controller behind Crab: tray icon, menu, push-to-talk / double-tap gesture handling,
/// microphone capture, streaming preview, second-pass transcription, on-device cleanup and insertion.</summary>
internal sealed class TrayAppContext : ApplicationContext
{
    private readonly Control _dispatcher;
    private readonly AsrEngine _asr = new();
    private readonly MicrophoneCapture _audio = new();
    private readonly KeyboardHook _hook = new();
    private readonly NotifyIcon _tray;
    private readonly ContextMenuStrip _menu;
    private readonly ToolStripMenuItem _dictateItem;
    private readonly HotkeyGestureRecognizer _gesture = new();
    private readonly bool _background;
    private readonly Icon _appIcon;

    private OverlayForm? _overlay;
    private MainForm? _mainForm;
    private CrabSettings _settings;
    private ModelPaths? _modelPaths;
    private bool _modelLoaded;
    private bool _modelStatusOk;
    private string _modelStatusText = "Speech model: not loaded";

    private bool _listening;
    private bool _finishing;
    private bool _handsFree;
    private bool _disposed;
    private bool _trayHintShown;
    private int _sessionId;
    private System.Threading.Timer? _capTimer;

    public Icon AppIcon => _appIcon;

    public TrayAppContext(bool background)
    {
        _background = background;
        _settings = SettingsStore.Load();

        _dispatcher = new Control();
        _ = _dispatcher.Handle; // create the handle now so background threads can BeginInvoke onto this thread

        _appIcon = LoadAppIcon();
        _overlay = new OverlayForm();

        _modelPaths = ModelLocator.Locate();

        _asr.PreviewChanged += text => Post(() =>
        {
            if (_listening) _overlay?.SetPreview(text);
        });
        _audio.Samples += OnAudioSamples;
        _audio.Error += message => Post(() => OnAudioError(message));

        _hook.Hotkey = _settings.Hotkey;
        _hook.OnKeyDown += at => Post(() => HandleKeyDown(at));
        _hook.OnKeyUp += at => Post(() => HandleKeyUp(at));

        _menu = new ContextMenuStrip();
        _menu.Items.Add("Open Crab", null, (_, _) => ShowMainWindow());
        _dictateItem = new ToolStripMenuItem("Start hands-free dictation", null, (_, _) => ToggleDictationFromTray());
        _menu.Items.Add(_dictateItem);
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("Copy diagnostics", null, (_, _) => CopyDiagnostics());
        _menu.Items.Add("Open log folder", null, (_, _) => OpenLogFolder());
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("Quit Crab", null, (_, _) => ExitApplication());
        _menu.Opening += (_, _) => { _dictateItem.Text = _listening ? "Stop dictation" : "Start hands-free dictation"; };

        _tray = new NotifyIcon
        {
            Icon = _appIcon,
            Text = "Crab — hold Right Ctrl to dictate",
            ContextMenuStrip = _menu,
            Visible = true,
        };
        _tray.DoubleClick += (_, _) => ShowMainWindow();

        AppPaths.Log("tray app starting");
        ApplySettingsToSystem();

        if (!_hook.Start())
        {
            AppPaths.Log($"keyboard hook failed: {_hook.LastError} {_hook.LastErrorText}");
            ShowBalloon($"Could not install the global keyboard hook ({_hook.LastErrorText}). Try restarting Crab.", ToolTipIcon.Error);
        }
        else
        {
            AppPaths.Log($"hotkey hook running for {_settings.Hotkey.Label()}");
        }

        if (_modelPaths == null)
        {
            _modelStatusOk = false;
            _modelStatusText = "Speech model not found — run scripts\\fetch-models.ps1 (or set CRAB_MODELS_DIR).";
            AppPaths.Log("models not found");
        }
        else
        {
            var paths = _modelPaths;
            _asr.Preload(paths, (ok, message) => Post(() =>
            {
                _modelLoaded = ok;
                _modelStatusOk = ok;
                _modelStatusText = ok ? message : "Speech model failed to load: " + message;
                AppPaths.Log(ok ? "preload ok: " + message : "preload failed: " + message);
                _mainForm?.SetModelStatus(_modelStatusText, ok);
                _mainForm?.SetRuntimeStatus(RuntimeStatusLine(), !ok && _modelLoaded == false);
            }));
        }

        var firstRun = !File.Exists(AppPaths.SettingsFile);
        if (!_background || firstRun) ShowMainWindow();
    }

    private static Icon LoadAppIcon()
    {
        try
        {
            using var stream = typeof(TrayAppContext).Assembly.GetManifestResourceStream("Crab.App.crab.ico");
            if (stream != null) return new Icon(stream);
        }
        catch (Exception ex)
        {
            AppPaths.Log("icon load failed: " + ex.Message);
        }
        return SystemIcons.Application;
    }

    private void Post(Action action)
    {
        if (_disposed) return;
        try
        {
            if (_dispatcher.InvokeRequired) _dispatcher.BeginInvoke(action);
            else action();
        }
        catch (ObjectDisposedException)
        {
        }
        catch (InvalidOperationException)
        {
        }
    }

    private void ShowBalloon(string text, ToolTipIcon icon = ToolTipIcon.Info)
    {
        try { _tray.ShowBalloonTip(3500, "Crab", text, icon); } catch { }
    }

    // MARK: Hotkey gestures

    private bool IsDictationActive => _listening || _finishing;

    private void HandleKeyDown(DateTime at)
    {
        var action = _gesture.KeyDown(at, IsDictationActive);
        switch (action)
        {
            case GestureAction.Press:
                StartDictation(handsFree: false);
                break;
            case GestureAction.HandsFreeStart:
                BeginHandsFree();
                break;
            case GestureAction.HandsFreeStop:
                StopDictation();
                break;
        }
    }

    private void HandleKeyUp(DateTime at)
    {
        var action = _gesture.KeyUp(at);
        switch (action)
        {
            case GestureAction.Release:
                StopDictation();
                break;
            case GestureAction.QuickTap:
                CancelSpeculative();
                break;
        }
    }

    // MARK: Dictation lifecycle

    private void BeginHandsFree()
    {
        if (_listening)
        {
            _handsFree = true;
            AppPaths.Log("hands-free listening toggle");
            if (_settings.ShowOverlay) _overlay?.UpdateHandsFree(true, _settings.Hotkey.Label());
            UpdateMainStatus();
            return;
        }
        if (_finishing) return;
        StartDictation(handsFree: true);
    }

    private void StartDictation(bool handsFree)
    {
        if (_disposed) return;
        if (_modelPaths == null)
        {
            _modelPaths = ModelLocator.Locate();
            if (_modelPaths == null)
            {
                AppPaths.Log("dictation requested without model files");
                if (_settings.ShowOverlay) _overlay?.ShowResult(false, "", "Speech model missing — open Crab to see setup.");
                ShowBalloon("Speech model files are missing. Open Crab for setup instructions.", ToolTipIcon.Warning);
                return;
            }
        }
        if (_listening)
        {
            if (handsFree && !_handsFree)
            {
                _handsFree = true;
                if (_settings.ShowOverlay) _overlay?.UpdateHandsFree(true, _settings.Hotkey.Label());
                UpdateMainStatus();
            }
            return;
        }
        if (_finishing) return;

        _sessionId++;
        var sid = _sessionId;
        _listening = true;
        _handsFree = handsFree;

        AppPaths.Log($"dictation start handsFree={handsFree} lang={_settings.Language}");
        if (_settings.ShowOverlay)
        {
            _overlay ??= new OverlayForm();
            _overlay.ShowListening(handsFree, _settings.Hotkey.Label());
            _overlay.SetPreview("");
        }

        var paths = _modelPaths;
        _asr.BeginSession(paths, _settings.Language, _settings.VocabularyList, sid, (ok, error) => Post(() =>
        {
            if (sid != _sessionId) return;
            if (!ok)
            {
                AppPaths.Log("session start failed: " + error);
                AbortDictation("Could not start transcription: " + error);
            }
        }));

        try
        {
            _audio.Start();
        }
        catch (Exception ex)
        {
            AppPaths.Log("microphone start failed: " + ex.Message);
            AbortDictation(ex.Message);
            return;
        }

        _capTimer?.Dispose();
        _capTimer = new System.Threading.Timer(_ => Post(() =>
        {
            if (!_listening) return;
            AppPaths.Log("hands-free five-minute cap reached");
            StopDictation();
        }), null, TimeSpan.FromMinutes(5), Timeout.InfiniteTimeSpan);

        UpdateMainStatus();
    }

    private void OnAudioSamples(float[] samples, float rms)
    {
        if (!_listening) return;
        _asr.Push(Volatile.Read(ref _sessionId), samples);
        Post(() =>
        {
            if (_listening && _settings.ShowOverlay) _overlay?.SetLevel(rms);
        });
    }

    private void OnAudioError(string message)
    {
        if (_listening)
        {
            AppPaths.Log("microphone error: " + message);
            AbortDictation("Microphone error: " + message);
        }
    }

    private void StopDictation()
    {
        if (!_listening) return;
        _listening = false;
        _finishing = true;
        var sid = _sessionId;
        var wasHandsFree = _handsFree;
        _handsFree = false;
        _capTimer?.Dispose();
        _capTimer = null;
        _audio.Stop();
        AppPaths.Log($"dictation stop handsFree={wasHandsFree}");
        if (_settings.ShowOverlay)
        {
            _overlay ??= new OverlayForm();
            _overlay.ShowFinishing();
        }
        _asr.Finish(sid, (raw, error) => Post(() => HandleTranscript(sid, raw, error)));
        UpdateMainStatus();
    }

    /// <summary>A single quick tap: drop the speculative session without logging an error or inserting anything.</summary>
    private void CancelSpeculative()
    {
        if (!_listening) return; // never disturb an insertion that is already finishing
        _sessionId++;
        _listening = false;
        _handsFree = false;
        _capTimer?.Dispose();
        _capTimer = null;
        _audio.Stop();
        _asr.Cancel();
        _overlay?.HideOverlay();
        AppPaths.Log("quick tap: speculative dictation dropped");
        UpdateMainStatus();
    }

    private void AbortDictation(string message)
    {
        _sessionId++;
        _listening = false;
        _finishing = false;
        _handsFree = false;
        _capTimer?.Dispose();
        _capTimer = null;
        _audio.Stop();
        _asr.Cancel();
        if (_settings.ShowOverlay)
        {
            _overlay ??= new OverlayForm();
            _overlay.ShowResult(false, "", message);
        }
        UpdateMainStatus();
    }

    private async void HandleTranscript(int sid, string? raw, string? error)
    {
        try
        {
            if (sid != _sessionId) return;
            if (error != null)
            {
                _finishing = false;
                _handsFree = false;
                if (_settings.ShowOverlay) _overlay?.ShowResult(false, "", "Transcription failed: " + error);
                AppPaths.Log("transcription failed: " + error);
                UpdateMainStatus();
                return;
            }

            if (string.IsNullOrWhiteSpace(raw))
            {
                _finishing = false;
                _handsFree = false;
                if (_settings.ShowOverlay) _overlay?.ShowResult(false, "", "No speech detected — hold the key and speak.");
                AppPaths.Log("empty transcript");
                UpdateMainStatus();
                return;
            }

            var appTitle = ForegroundWindowTitle();
            var result = await CleanupService.CleanAsync(raw, _settings);
            if (sid != _sessionId || _disposed) return;

            var text = result.Text;
            if (string.IsNullOrWhiteSpace(text))
            {
                _finishing = false;
                _handsFree = false;
                if (_settings.ShowOverlay) _overlay?.ShowResult(false, "", "No speech detected.");
                UpdateMainStatus();
                return;
            }

            var outcome = await TextInserter.InsertAsync(text, _settings.InsertMethod);
            if (sid != _sessionId || _disposed) return;

            _finishing = false;
            _handsFree = false;

            var inserted = text.Trim();
            switch (outcome)
            {
                case InsertOutcome.Inserted:
                    if (_settings.ShowOverlay) _overlay?.ShowResult(true, inserted);
                    AppPaths.Log($"insert=inserted ({_settings.InsertMethod.Label().ToLowerInvariant()}) cleanup={result.Engine} chars={text.Length}");
                    break;
                case InsertOutcome.CopiedToClipboard:
                    if (_settings.ShowOverlay) _overlay?.ShowResult(true, inserted, "Copied to clipboard — could not insert automatically.");
                    AppPaths.Log("insert=copied-to-clipboard");
                    break;
                default:
                    if (_settings.ShowOverlay) _overlay?.ShowResult(false, inserted, "Could not insert the text. It is saved in history.");
                    AppPaths.Log("insert=failed");
                    break;
            }

            if (result.Note != null) AppPaths.Log("cleanup note: " + result.Note);
            if (_settings.SaveHistory && outcome != InsertOutcome.Failed)
            {
                HistoryStore.Append(new HistoryEntry
                {
                    At = DateTime.Now,
                    Text = inserted,
                    Raw = raw,
                    Engine = result.Engine.ToString(),
                    Note = result.Note,
                    App = appTitle,
                });
            }
            if (outcome == InsertOutcome.Failed) ShowBalloon("Could not insert the dictated text.", ToolTipIcon.Warning);
            UpdateMainStatus();
        }
        catch (Exception ex)
        {
            AppPaths.Log("handle transcript failed: " + ex);
            _finishing = false;
            _handsFree = false;
            if (_settings.ShowOverlay) _overlay?.ShowResult(false, "", "Something went wrong: " + ex.Message);
            UpdateMainStatus();
        }
    }

    private static string? ForegroundWindowTitle()
    {
        try
        {
            var handle = NativeMethods.GetForegroundWindow();
            if (handle == IntPtr.Zero) return null;
            var length = NativeMethods.GetWindowTextLength(handle);
            if (length <= 0) return null;
            var builder = new StringBuilder(length + 1);
            NativeMethods.GetWindowText(handle, builder, builder.Capacity);
            var title = builder.ToString();
            return title.Length > 120 ? title[..120] : title;
        }
        catch
        {
            return null;
        }
    }

    private void ToggleDictationFromTray()
    {
        if (_listening)
        {
            // Tray Stop ends the session without touching the gesture recognizer; it forgets stale hands-free state on
            // the next key-down via IsDictationActive.
            StopDictation();
            return;
        }
        if (_finishing) return;
        _gesture.Reset();
        StartDictation(handsFree: true);
    }

    // MARK: Settings, UI and diagnostics

    private string RuntimeStatusLine()
    {
        if (_listening) return _handsFree ? "Hands-free — listening…" : "Listening…";
        if (_finishing) return "Finishing up…";
        if (!_modelStatusOk && _modelPaths != null) return "Speech model unavailable — see below.";
        if (_modelLoaded) return "Ready — " + _settings.Hotkey.Hint();
        return _modelPaths == null ? "Speech model missing — see below." : "Loading speech model…";
    }

    private void UpdateMainStatus()
    {
        _mainForm?.SetRuntimeStatus(RuntimeStatusLine(), !_modelStatusOk && _modelPaths == null);
    }

    public void ShowMainWindow()
    {
        if (_disposed) return;
        if (_mainForm == null || _mainForm.IsDisposed)
            _mainForm = new MainForm(this, _settings, _modelStatusText, _modelStatusOk);
        _mainForm.RefreshFromSettings(_settings);
        _mainForm.SetModelStatus(_modelStatusText, _modelStatusOk);
        _mainForm.SetRuntimeStatus(RuntimeStatusLine(), _modelPaths == null);
        if (!_mainForm.Visible) _mainForm.Show();
        if (_mainForm.WindowState == FormWindowState.Minimized) _mainForm.WindowState = FormWindowState.Normal;
        _mainForm.Activate();
    }

    public void SaveSettings(CrabSettings settings)
    {
        _settings = settings;
        try
        {
            SettingsStore.Save(_settings);
        }
        catch (Exception ex)
        {
            AppPaths.Log("settings save failed: " + ex.Message);
        }
        ApplySettingsToSystem();
        AppPaths.Log($"settings saved hotkey={_settings.Hotkey} cleanup={_settings.CleanupMode} localAi={_settings.UseLocalAi} overlay={_settings.ShowOverlay}");
        _mainForm?.RefreshFromSettings(_settings);
        UpdateMainStatus();
    }

    private void ApplySettingsToSystem()
    {
        _hook.Hotkey = _settings.Hotkey;
        _tray.Text = Truncate($"Crab — hold {_settings.Hotkey.Label()} to dictate", 63);
        ApplyLaunchAtLogin(_settings.LaunchAtLogin);
        if (_listening && _handsFree && _settings.ShowOverlay)
            _overlay?.UpdateHandsFree(true, _settings.Hotkey.Label());
    }

    private static string Truncate(string text, int max) => text.Length <= max ? text : text[..max];

    private static void ApplyLaunchAtLogin(bool enabled)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", writable: true);
            if (key == null) return;
            if (enabled)
            {
                var exe = Environment.ProcessPath ?? Process.GetCurrentProcess().MainModule?.FileName;
                if (!string.IsNullOrEmpty(exe)) key.SetValue("Crab", $"\"{exe}\" --background");
            }
            else
            {
                key.DeleteValue("Crab", throwOnMissingValue: false);
            }
        }
        catch (Exception ex)
        {
            AppPaths.Log("launch-at-login update failed: " + ex.Message);
        }
    }

    public void CopyDiagnostics()
    {
        try
        {
            Clipboard.SetText(BuildDiagnostics());
            ShowBalloon("Diagnostics copied to the clipboard.");
        }
        catch (Exception ex)
        {
            AppPaths.Log("copy diagnostics failed: " + ex.Message);
            ShowBalloon("Could not copy diagnostics: " + ex.Message, ToolTipIcon.Warning);
        }
    }

    private string BuildDiagnostics()
    {
        var sb = new StringBuilder();
        sb.AppendLine($"Crab for Windows {CrabInfo.Version}");
        sb.AppendLine($"OS: {Environment.OSVersion.VersionString} ({System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture})");
        sb.AppendLine($"TinyASR library: {TinyAsrModel.LibraryVersion}");
        sb.AppendLine($"Hotkey: {_settings.Hotkey.Label()}  hookRunning={_hook.IsRunning}  hookError={_hook.LastErrorText ?? "none"}");
        sb.AppendLine($"Language: {_settings.Language}  insert={_settings.InsertMethod}  overlay={_settings.ShowOverlay}");
        sb.AppendLine($"Cleanup: {_settings.CleanupMode}  localAI={_settings.UseLocalAi}  endpoint={_settings.AiEndpoint}  model={_settings.AiModel}");
        sb.AppendLine($"Vocabulary terms: {_settings.VocabularyList.Length}  corrections: {_settings.ReplacementRules.Count}");
        sb.AppendLine($"Model: {_modelStatusText}");
        sb.AppendLine($"Model dir: {_modelPaths?.Directory ?? "(not found)"}");
        sb.AppendLine($"Data dir: {AppPaths.DataDirectory}");
        sb.AppendLine("--- crab.log (tail) ---");
        try
        {
            if (File.Exists(AppPaths.LogFile))
            {
                var lines = File.ReadAllLines(AppPaths.LogFile);
                var tail = lines.Skip(Math.Max(0, lines.Length - 60));
                sb.AppendLine(string.Join("\n", tail));
            }
        }
        catch (Exception ex)
        {
            sb.AppendLine("(log unreadable: " + ex.Message + ")");
        }
        return sb.ToString();
    }

    /// <summary>First time the window is closed, explain that Crab is still running in the tray.</summary>
    public void NotifyHiddenToTray()
    {
        if (_trayHintShown) return;
        _trayHintShown = true;
        ShowBalloon($"Crab is still running in the tray. Hold {_settings.Hotkey.Label()} in any app to dictate, or double-tap it for hands-free.");
    }

    public void OpenLogFolder()
    {
        try
        {
            AppPaths.EnsureDataDirectory();
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{AppPaths.DataDirectory}\"") { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppPaths.Log("open log folder failed: " + ex.Message);
        }
    }

    public void ExitApplication()
    {
        if (_disposed) return;
        AppPaths.Log("app exit");
        _disposed = true;
        _listening = false;
        _finishing = false;
        _capTimer?.Dispose();
        _capTimer = null;
        _audio.Dispose();
        _hook.Dispose();
        _asr.Dispose();
        _tray.Visible = false;
        _tray.Dispose();
        _menu.Dispose();
        _overlay?.Dispose();
        _overlay = null;
        if (_mainForm != null)
        {
            _mainForm.CloseForExit();
            _mainForm.Dispose();
            _mainForm = null;
        }
        _dispatcher.Dispose();
        ExitThread();
    }
}
