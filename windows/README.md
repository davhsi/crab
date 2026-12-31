# Crab for Windows

**Hold a key. Speak. Let go. Your words appear where your cursor is — entirely on your PC.**

This is the native Windows edition of [Crab](../README.md), built on the same TinyASR engine and the same
"local only" rules as the macOS app. No account, no API key, no subscription, no telemetry. Audio never leaves the
machine; the speech model is ~35 MB and runs on the CPU, offline.

> **Status: early preview.** The shared core (TinyASR interop, cleanup, guards, push-to-talk / double-tap state
> machine) is exercised headlessly and the app is compiled in CI on `windows-latest`. The live Windows tray,
> microphone capture, overlay and paste path still need a pass on real Windows hardware — see
> [What still needs a real PC](#what-still-needs-a-real-pc).

```
┌──────────────────────────────────────────────────────────────┐
│  ● LISTENING                                          0:04  Right Ctrl │
│  ▁▃▅█▇▅▃▂▁▃▅▇█▆▄▂▁  So I think we should ship the new feature…  │
└──────────────────────────────────────────────────────────────┘
```

## What it does

- **Push-to-talk from anywhere.** Hold **Right Ctrl** (default), Right Alt, or Right Shift in any app and release
  to insert. Prefer not to hold the key? **Double-tap** it to start hands-free dictation, speak as long as you like,
  then tap once to stop and insert. A single quick tap does nothing, so an accidental tap never records or errors.
- **Why not Fn?** On most Windows laptops the Fn key is handled by keyboard firmware and never reaches Windows, so
  it cannot be captured by an app. Right Ctrl is the equivalent default; Right Alt and Right Shift are selectable.
- **Live transcript overlay.** A borderless, topmost, click-through pill at the bottom of the active screen shows a
  waveform, timer and words as they are recognized. It never steals focus.
- **Accurate second pass.** While you speak, 100 ms chunks give an instant preview. On release the whole utterance is
  re-decoded with the paragraph model (`tinypar`) for punctuation and sentence breaks.
- **On-device cleanup.** Rule-based cleanup is always available: fillers ("um", "uh"), stutters, punctuation spacing,
  capitalization, your vocabulary and `heard => written` corrections. Optionally, a **local LLM on this PC** (Ollama,
  llama.cpp server or LM Studio) adds the *Clean up*, *Professional* and *Casual* styles. The macOS Apple Foundation
  Models backend is replaced by this opt-in loopback-only backend — Windows has no Apple Intelligence.
- **It edits, it never answers.** Dictation that is a question, request or command ("can you tell me a joke?",
  "write me an email…", "what's the capital of France?") is never sent to the rewrite model. For everything else the
  AI output goes through the same faithfulness check as on macOS: if it does not keep most of the transcript's content
  words or balloons in length, it is thrown away and the rule-cleaned transcript is inserted instead.
- **Your vocabulary and corrections.** Names and jargon are passed to TinyASR as context bias and to the AI prompt;
  hard replacements like `open ai => OpenAI` run in every cleanup mode.
- **Local history.** Last 300 transcripts in `%APPDATA%\Crab\history.json`, with a toggle to turn it off. Audio is
  never written to disk.
- **Tray app.** Closing the settings window hides it to the notification area; Crab keeps listening for the hotkey.
  The tray menu can open settings, start/stop hands-free dictation, copy diagnostics, open the log folder or quit.

## Install

### Option A — installer (recommended for normal use)

Download `Crab-0.2.0-win-x64-Setup.exe` from the [Releases](../../releases) page (or the GitHub Actions artifact
once a build has run), run it, and launch Crab from the Start menu. It installs per-user (no administrator prompt),
adds Start-menu and optional desktop shortcuts, and needs no separate .NET install.

### Option B — portable zip

Download `Crab-0.2.0-win-x64.zip`, extract it anywhere (for example `C:\Users\<you>\Apps\Crab`), and run `Crab.exe`.
Keep `tinyasr.dll` and the `models\` folder next to `Crab.exe`. The zip includes:

```
Crab.exe            self-contained app (no .NET runtime needed)
tinyasr.dll         TinyASR native library
models\             en-es-it-pt.tzf, silero_vad.onnx, tinypar.tpar
```

> These builds are **not code-signed yet**, so Windows SmartScreen may show "Windows protected your PC" the first
> time. Choose **More info → Run anyway**. Signing with a code-signing certificate (Azure Trusted Signing or an
> OV/EV certificate) is the Windows equivalent of Apple notarization and removes that prompt.

### Option C — build from source

Requirements: Windows 10/11 x64, [.NET 8 SDK](https://dotnet.microsoft.com/download), [Rust](https://rustup.rs)
with the MSVC toolchain (Visual Studio Build Tools "Desktop development with C++" or the VS C++ workload), Git, and
optionally [Inno Setup 6](https://jrsoftware.org/isinfo.php) for the installer. Run from the repository root in
PowerShell:

```powershell
# 1. TinyASR native library -> windows\native\win-x64\tinyasr.dll
powershell -ExecutionPolicy Bypass -File windows\scripts\build-native.ps1

# 2. Model pack -> models\ (shared with the macOS build)
powershell -ExecutionPolicy Bypass -File windows\scripts\fetch-models.ps1

# 3. Build and run the app (development)
dotnet run --project windows\Crab.App\Crab.App.csproj -c Release

# 4. Package a self-contained zip -> dist\Crab-0.2.0-win-x64.zip
powershell -ExecutionPolicy Bypass -File windows\scripts\publish.ps1

# 5. Optional: installer -> dist\Crab-0.2.0-win-x64-Setup.exe
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" windows\installer\crab.iss
```

`publish.ps1` accepts `-Rid win-arm64` for Windows on Arm (build the native DLL on an Arm64 machine or with the
`aarch64-pc-windows-msvc` Rust target and the ARM64 MSVC linker).

## Using Crab

1. Launch Crab. On first run the settings window opens; the tray icon appears.
2. Hold **Right Ctrl** in any app, speak, release. The text is inserted at the cursor (pasted with Ctrl+V, then the
   clipboard is restored; or use *Type keystrokes* in settings if an app blocks paste).
3. Double-tap **Right Ctrl** to start hands-free dictation; tap once to stop and insert. The session stops itself
   after five minutes as a safety net.
4. Right-click the tray icon for **Open Crab**, **Start/Stop hands-free dictation**, **Copy diagnostics**,
   **Open log folder**, **Quit Crab**.

Settings are saved to `%APPDATA%\Crab\settings.json`; diagnostics go to `%APPDATA%\Crab\crab.log`.

### Optional: local AI polish

1. Install [Ollama](https://ollama.com) and pull a small instruct model, e.g. `ollama pull qwen2.5:3b-instruct`.
2. In Crab → Cleanup, tick **Polish with a local AI model on this PC (optional)**.
3. Endpoint `http://127.0.0.1:11434/v1`, model `qwen2.5:3b-instruct` (defaults). For llama.cpp server use
   `http://127.0.0.1:8080/v1`; for LM Studio use its local server URL.

The endpoint **must be loopback** (`localhost`, `127.0.0.1`, `::1`); Crab refuses anything else, so a transcript can
never be sent to another machine even by a settings mistake. If the server is not running, times out or returns
something unfaithful, cleanup falls back to the built-in rules automatically. Leave the checkbox off for a
zero-download, zero-latency, pure-rules experience.

## Privacy

- Audio is captured from the default microphone, streamed to TinyASR in memory, and discarded. It is never written
  to disk and never sent anywhere.
- Settings, history and logs live under `%APPDATA%\Crab\`.
- The only network code in the Windows app is the optional cleanup client, which is hard-limited to loopback URLs.
- No telemetry, no accounts, no auto-updater, no crash reporting.

## Headless CLI

The same core ships with a small CLI (`Crab.Cli`), useful for testing and scripting:

```powershell
dotnet run --project windows\Crab.Cli -c Release -- --version
dotnet run --project windows\Crab.Cli -c Release -- --gesture-selftest
dotnet run --project windows\Crab.Cli -c Release -- --clean-text "um so i think the the plan is ready"
dotnet run --project windows\Crab.Cli -c Release -- --clean-text "open ai makes tiny asr" --replace "open ai => OpenAI\n tiny asr => TinyASR"
dotnet run --project windows\Crab.Cli -c Release -- --transcribe sample.wav --models models --language en
dotnet run --project windows\Crab.Cli -c Release -- --transcribe sample.wav --models models --stream   # app's streaming API
dotnet run --project windows\Crab.Cli -c Release -- --clean-text "the the release is ready" --ai --endpoint http://127.0.0.1:11434/v1
```

`--transcribe` accepts any PCM/float WAV (8/16/24/32-bit, any rate/channels); it is converted to 16 kHz mono float
for TinyASR. Model files are located via `--models`, `CRAB_MODELS_DIR`, `models\` next to the executable, or
`%APPDATA%\Crab\models`.

## How it is put together

| Project | What it is |
|---|---|
| `Crab.Core` (`net8.0`) | Portable core: settings, model locator, TinyASR P/Invoke + streaming transcript builder, WAV reader, rule cleaner, cleanup service with AI guards, local-AI client, hotkey gesture recognizer, history store. No Windows-only dependencies. |
| `Crab.Cli` (`net8.0`) | Cross-platform headless CLI: `--version`, `--transcribe`, `--clean-text`, `--gesture-selftest`. Runs on Windows, macOS and Linux (given the matching TinyASR shared library). |
| `Crab.App` (`net8.0-windows`, WinForms) | The tray app: keyboard hook, microphone capture (NAudio / winmm), ASR worker, overlay, text insertion, settings window. |
| `native/<rid>/tinyasr.dll` | Built from `vendor/tinyasr` with Rust's `cdylib` crate type. |
| `scripts/` | PowerShell 7 / Windows PowerShell 5.1 scripts: build the native library, fetch models, run checks, publish + zip. |
| `installer/crab.iss` | Inno Setup script for a per-user installer. |
| `.github/workflows/windows.yml` | CI: build native library → fetch models → build CLI → run checks (including live transcription of a synthesized WAV) → publish app → best-effort installer → upload artifacts. |

Data flow for one dictation:

```
Right Ctrl (low-level keyboard hook, swallowed)
  → HotkeyGestureRecognizer (hold / quick tap / double tap / hands-free stop)
  → MicrophoneCapture (WaveInEvent, 16 kHz mono 16-bit → float, 100 ms buffers)
  → AsrEngine worker thread → TinyASR session.push (live preview events)
  → release / second tap → session.finish (full-context second pass + tinypar paragraphs)
  → CleanupService: RuleCleaner → request gate → [optional loopback LLM + faithfulness check]
  → TextInserter: clipboard-preserving Ctrl+V or Unicode typing
  → overlay result + local history
```

### macOS → Windows mapping

| Concern | macOS | Windows |
|---|---|---|
| Hotkey | CGEventTap on Fn, Right Option/Command/Control | `WH_KEYBOARD_LL` low-level hook on Right Ctrl/Alt/Shift (Fn is firmware-only) |
| Audio | AVAudioEngine → AVAudioConverter 16 kHz | NAudio `WaveInEvent` (winmm) at 16 kHz mono 16-bit |
| Overlay | Non-activating `NSPanel` + SwiftUI | Borderless `Form` with `WS_EX_NOACTIVATE + WS_EX_TRANSPARENT + WS_EX_TOOLWINDOW`, click-through |
| Insert | Accessibility paste / CGEvent typing | Clipboard-preserving Ctrl+V / `SendInput` Unicode |
| Tray | `NSStatusItem` | `NotifyIcon` + `ContextMenuStrip` |
| AI polish | Apple Foundation Models (macOS 26+) | Optional OpenAI-compatible server on loopback (Ollama / llama.cpp / LM Studio); rules otherwise |
| Settings | `UserDefaults` | JSON at `%APPDATA%\Crab\settings.json` |
| Distribution | `.app` zip + Homebrew cask | self-contained zip + Inno Setup installer (code signing not yet configured) |
| Native library | static `libtinyasr.a` | `tinyasr.dll` via `cdylib`, P/Invoke from C# |

The rule cleaner, request gate, faithfulness check, gesture thresholds (0.32 s tap, 0.65 s double-tap window,
5-minute cap) and transcript builder are line-for-line ports of the macOS Swift code.

## What still needs a real PC

These need a live Windows session to verify; everything else above is covered by the CLI checks and compilation:

- [ ] Global hook + Fn-style swallow behaviour on real keyboards (Right Ctrl/Alt/Shift, no stuck modifiers).
- [ ] Microphone capture on real devices, including Bluetooth headsets and switching default devices.
- [ ] Overlay placement/click-through and DPI scaling on single- and multi-monitor setups.
- [ ] Ctrl+V insertion into Notepad, browsers, Office, Slack/Teams, VS Code and terminals; clipboard restore of
      rich clipboard contents.
- [ ] Typing fallback with emoji/surrogate pairs, newlines and tabs.
- [ ] Elevated (Administrator) windows: Windows UIPI blocks a normal-privilege app from sending input to them; run
      Crab as administrator if you need dictation there, and note the keyboard hook works at normal privilege.
- [ ] Handsfree toggle from the tray and launch-at-login registry entry.
- [ ] Optional local AI against real Ollama / llama.cpp / LM Studio responses (including timeout and fallback).

If something misbehaves, **Copy diagnostics** puts version, OS, hook/model/log details on the clipboard — paste that
into an issue (it contains recent log lines, settings summary and paths, no audio or clipboard contents).

## Known limitations

- Code signing / SmartScreen: see the note under Install.
- The TinyASR pack covers English, Spanish, Italian and Portuguese. Spoken language detection (`tinylid.bin`) is
  downloaded but not wired; pick the language in settings.
- Windows' built-in "Fn" key is not usable as a hotkey; use Right Ctrl/Alt/Shift.
- Automatic learning from corrections (suggested for macOS) is not implemented on either platform yet; manual
  vocabulary and `=>` corrections are shared.
- The overlay and settings UI are plain WinForms, so they follow Windows theme (light settings window, dark overlay)
  rather than being pixel-identical to the macOS SwiftUI design.

## Testing and releases

Local checks:

```powershell
dotnet build windows\Crab.Cli\Crab.Cli.csproj -c Release
powershell -ExecutionPolicy Bypass -File windows\scripts\test.ps1
```

CI (`.github/workflows/windows.yml`) runs the same checks on `windows-latest`, including live TinyASR
transcription of a WAV synthesized with Windows `System.Speech`, then uploads `Crab-windows-x64` artifacts (zip,
SHA-256, installer if Inno Setup compiled). Version numbers live in `Crab.Core/CrabInfo.cs`, the app/CLI `.csproj`
files and `installer/crab.iss`; the macOS Homebrew cask is independent and is not touched by Windows releases.

Nightly/dev builds can be run without any install:

```powershell
dotnet run --project windows\Crab.App\Crab.App.csproj -c Release
```
