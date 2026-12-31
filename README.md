# Crab

**Hold a key. Speak. Let go. Your words appear where your cursor is — entirely on your Mac.**

Crab is an open-source, privacy-first alternative to [Wispr Flow](https://wisprflow.ai), built on Telegram's [TinyASR](https://github.com/dkaraush/tinyasr). No account, no API key, no subscription, no telemetry, no network calls. The speech model is 35 MB, runs on your CPU, and works offline on a plane.

**Install with Homebrew (recommended, Apple Silicon, macOS 14+):**

```bash
brew tap davhsi/tap
brew install --cask crab
```

`brew tap` only adds this repository's list of apps; afterward plain `crab` resolves to it. (The one-line form `brew install --cask davhsi/tap/crab` does both steps at once.) Homebrew drops `Crab.app` into Applications and clears the download-quarantine flag for you, so the ad-hoc-signed build opens without a Gatekeeper dialog. Update later with `brew upgrade --cask crab`.

**Or download the zip:** grab the latest `Crab-*.zip` from [Releases](../../releases/latest), unzip it, move `Crab.app` to Applications, and clear the quarantine flag once:

```bash
xattr -dr com.apple.quarantine /Applications/Crab.app
open /Applications/Crab.app
```

Or [build from source](#build-from-source).

**Windows (early preview):** a native Windows edition lives in [`windows/`](windows/README.md). It uses the same TinyASR engine, rules cleaner, request gate, faithfulness check, and push-to-talk / double-tap state machine, with WinForms tray UI, a click-through overlay, a self-contained zip + Inno Setup installer, and an optional loopback-only local LLM (Ollama / llama.cpp / LM Studio) in place of Apple Intelligence. Hold **Right Ctrl** instead of Fn (Windows Fn keys never reach apps). Downloadable builds are produced by the [Windows CI workflow](.github/workflows/windows.yml); see [`windows/README.md`](windows/README.md) for install, build and the list of items still needing live Windows testing.

```
┌──────────────────────────────────────────────────────────────┐
│  ● LISTENING                                          0:04  Fn │
│  ▁▃▅█▇▅▃▂▁▃▅▇█▆▄▂▁  So I think we should ship the new feature…  │
└──────────────────────────────────────────────────────────────┘
```

## Why it's different from Wispr Flow

| | Wispr Flow | Crab |
|---|---|---|
| Where audio goes | Cloud servers | Never leaves your Mac |
| Account required | Yes | No |
| Price | Subscription | Free, Apache-2.0 |
| Model download | n/a | ~35 MB (en, es, it, pt in one pack) |
| Works offline | No | Yes |
| Telemetry | Yes | None |
| Source code | Closed | Open |

What you get that feels like Wispr Flow:

- **Push-to-talk from anywhere.** Hold **Fn** (default), Right Option, Right Command, or Right Control in any app — Mail, Slack, VS Code, Notes, a terminal — and release to insert. Prefer not to hold the key? Double-tap it to start hands-free dictation, speak as long as you like, then tap it once to stop and insert. A single quick tap does nothing, so an accidental tap never records or errors.
- **Live transcript overlay.** A floating pill at the bottom of the screen shows a waveform, timer, and words as they are recognized. It never steals focus.
- **Accurate second pass.** While you speak, a 100 ms-chunk streaming decoder gives instant feedback. On release, the full utterance is re-decoded with the paragraph model (`tinypar`) for punctuation and sentence breaks.
- **On-device cleanup.** Filler words ("um", "uh", "you know"), stutters, and false starts are removed, then the text is polished. With Apple Intelligence available (macOS 26+, Foundation Models), Crab rewrites the transcript in your chosen style — *Clean up*, *Professional*, or *Casual* — using the model already on your Mac. If Foundation Models is unavailable or busy, it falls back to built-in rules automatically.
- **It edits, it never answers.** Dictation that is a question, request, or command ("can you tell me a joke?", "write me an email…", "what's the capital of France?") is never sent to the rewrite model — the built-in rules tidy it and the words stay yours. Everything else goes through a faithfulness check: if the model's output doesn't keep most of the transcript's content words or balloons in length, Crab treats it as a reply, throws it away, and inserts the rule-cleaned transcript instead.
- **Your vocabulary and corrections.** Add names/jargon that are fed to the recognizer as context, and hard replacements like `open ai => OpenAI`.
- **Local history.** Last 300 transcripts in `~/Library/Application Support/Crab/history.json`, with a toggle to turn it off. Audio is never written to disk.

## Requirements

- **Prebuilt app (macOS):** Apple Silicon Mac (arm64), macOS 14 or newer. Apple Intelligence cleanup needs macOS 26 + Apple Intelligence enabled; everything else works without it.
- **Building from source (macOS):** Swift 6 toolchain (Xcode or Command Line Tools), Rust / Cargo (install via [rustup](https://rustup.rs)), and an internet connection on first build to fetch TinyASR and the model pack.
- **Windows (preview):** Windows 10/11 x64 or Arm64, a microphone, and nothing else for the prebuilt zip/installer. Building needs the .NET 8 SDK and Rust (MSVC toolchain); see [`windows/README.md`](windows/README.md).
- A microphone.

Tested on macOS 26.7.3, Apple M5 Pro, Swift 6.3.3, rustc 1.100.1. The Windows core is checked headlessly on that machine and compiled/checked in CI on `windows-latest`; live Windows UX is still awaiting hardware testing.

## Build from source

```bash
make run        # fetches TinyASR + models if needed, builds, launches dist/Crab.app
```

Or step by step:

```bash
make models     # scripts/fetch-models.sh — downloads the en/es/it/pt pack, VAD and paragraph model
make build      # scripts/bundle.sh release — builds Rust + Swift and assembles dist/Crab.app
open dist/Crab.app
```

Crab lives in the Dock and the menu bar (waveform icon). On a crowded menu bar with a notch the status icon can be pushed out of view, so the Dock icon is always there — click it to open Settings or Setup. On first launch it opens a setup window asking for two permissions:

1. **Microphone** — used only while you hold the push-to-talk key. Audio is processed in memory and discarded.
2. **Accessibility** — lets Crab notice the push-to-talk key and insert text into the app you're using.
   System Settings → Privacy & Security → Accessibility → enable **Crab**. If the switch is already on, toggle it off and on again.
   *Note:* builds are ad-hoc signed, so each rebuild is a "new" app to macOS — re-grant Accessibility after rebuilding.

Then hold **Fn** (the Globe key at the bottom-left of the keyboard) in any text field, speak, and let go. Fn presses are swallowed while Crab runs, so the emoji picker doesn't pop up.

No Accessibility yet? Crab still works from the menu bar: **Start Dictation** → speak → **Stop Dictation**. The result is copied to the clipboard.

## Using Crab

- **Hotkey**: hold **Fn** / Right Option / Right Command / Right Control to talk, or double-tap it to start hands-free and tap again to stop. Change the key in Settings. A single quick tap is ignored. A dictation session auto-stops after 5 minutes.
- **Dock icon & menu bar**: clicking the Dock icon opens Setup (if a permission is missing) or Settings. The menu bar icon has Start/Stop Dictation, Settings…, Setup & Permissions…, History…, Copy Last Transcript, Copy Diagnostics, Reveal Log, Quit.
- **Settings**: hotkey, language, insert method (paste vs. typing), cleanup style, Apple Intelligence toggle, vocabulary, corrections, history/overlay toggles, model status.
- **Insert methods**: *Paste* (default) saves your clipboard, pastes, then restores it after 250 ms; the temporary entry is marked transient/concealed so clipboard managers skip it. *Type* sends unicode key events — slower, but works in apps that block paste.
- **Corrections**: one per line, `heard => write`. Applied on top of cleanup in every mode.

### CLI (same local pipeline, scriptable)

```bash
# Transcribe a 16 kHz mono WAV (use afconvert to convert):
afconvert -f WAVE -d LEI16@16000 -c 1 input.aiff /tmp/in.wav
macos/.build/debug/Crab --transcribe /tmp/in.wav --language en --cleanup polish

# Just clean text (no audio):
macos/.build/debug/Crab --clean-text "um so uh i think we should ship the the new feature on friday" --cleanup polish
macos/.build/debug/Crab --clean-text "um so uh i think..." --rules
macos/.build/debug/Crab --clean-text "open ai is building tiny asr" --rules --vocab "OpenAI, TinyASR" --replace "open ai => OpenAI\ntiny asr => TinyASR"

# Render the UI to PNGs without any permissions (design review / docs):
macos/.build/debug/Crab --snapshot /tmp/crab_snapshots

# Check the push-to-talk / double-tap timing state machine:
macos/.build/debug/Crab --gesture-selftest
```

`--cleanup` accepts `off`, `polish`, `professional`, `casual`. `--raw` skips cleanup. `--models <dir>` points at a custom model folder. Timing and the cleanup engine used are printed to stderr; the transcript goes to stdout.

## What was verified

Measured on the test machine (M5 Pro, 5 performance threads):

| Check | Result |
|---|---|
| English 6.36 s clip, file pass + Apple Intelligence polish | transcript exact, **0.21 s** (≈31× realtime) |
| Same clip, raw (no cleanup) | 0.19 s (≈34× realtime) |
| Streaming pass on the same clip (100 ms chunks) | ~0.6 s, intermediate words correct |
| Spanish, Italian, Portuguese clips (6–7 s each) | all transcribed correctly + polished, 0.18–0.22 s (28–40× realtime) |
| Rules-only cleanup | strips fillers/stutters, fixes "i"→"I", applies vocabulary + replacements |
| Apple Intelligence unavailable | automatically falls back to rules (engine label in overlay/CLI shows which ran) |
| Real dictation in `dist/Crab.app` | Fn press → TinyASR → cleanup → paste; 29.7 s utterance inserted correctly |
| Double-tap / hands-free timing | 7 scenarios pass in `Crab --gesture-selftest` (hold, quick-tap cancel, double-tap start, tap-to-stop, held second press, expired session, slow taps) |
| `dist/Crab.app` launch | Dock + menu-bar app, onboarding window appears on first launch |
| Windows core (C# / `Crab.Cli`, run on the Mac against the same native TinyASR library) | streaming and file transcription of the test WAV both returned "Hello from Windows Crab…" (≈17–21× realtime file, ≈6× streaming); gesture self-test 7/7; rules cleanup and corrections exact; question guard kept "Can you tell me a joke?" verbatim and never called the AI; mock loopback LLM: faithful rewrite used, unfaithful reply rejected, non-loopback endpoint refused, unreachable server fell back to rules |
| Windows app build | `dotnet build windows/Crab.sln -c Release` clean (0 warnings); `win-x64` self-contained single-file publish produced `Crab.exe` (~66 MB) |

Note: builds are ad-hoc signed, so after rebuilding from source macOS treats Crab as a new app and Accessibility must be granted again. The prebuilt release zip is also ad-hoc signed and not notarized; use the `xattr` command above (or build from source) if Gatekeeper blocks it. Windows builds are unsigned for now (SmartScreen "Run anyway"), and the Windows UI still needs live verification — see [`windows/README.md`](windows/README.md).

## Project layout

```
macos/                      Swift package
  Sources/CTinyASR/         C shim over include/tinyasr.h
  Sources/CrabCore/         model loading, streaming/file bridge, WAV reader, settings, history, cleanup
  Sources/Crab/             AppKit + SwiftUI app, overlay, hotkey gesture recognizer & event tap, audio capture, inserter, CLI
  Resources/                Info.plist, AppIcon.icns
  Libraries/libtinyasr.a    built from vendor/tinyasr (generated)
vendor/tinyasr/             sparse clone of upstream (Apache-2.0; fetched by bundle.sh, not committed)
models/                     downloaded model pack (not committed)
scripts/                    fetch-models.sh, bundle.sh, make-icon.sh, make-icon.swift, reset-permissions.sh
dist/Crab.app               built app (not committed)
tools/smoke/                C smoke test of the raw library
windows/                    Windows port (C# / .NET 8): Crab.Core, Crab.Cli, WinForms Crab.App, PowerShell build scripts, Inno Setup installer
.github/workflows/          windows.yml — builds TinyASR DLL, runs checks, packages zip + installer on windows-latest
docs/ARCHITECTURE.md        how it works and why (macOS and Windows)
THIRD_PARTY_NOTICES.md      upstream credits and licenses
```

## Privacy details

- **Audio** lives only in memory (an `AVAudioPCMBuffer` → `[Float]` ring → TinyASR session) and is discarded when dictation ends. On Windows it is a 100 ms `WaveInEvent` buffer → `[Float]` → TinyASR session, likewise discarded. The macOS app makes no outbound network connections at runtime.
- **Cleanup** runs either in-process regex rules or Apple's on-device Foundation Models framework; no prompts leave the machine. On Windows the optional AI backend is hard-limited to loopback URLs (`localhost` / `127.0.0.1` / `::1`), so "local AI" is enforced in code.
- **Settings** are stored in `UserDefaults` under `crab.settings.v1` on macOS, and in `%APPDATA%\Crab\settings.json` on Windows. **History** is plain JSON in `~/Library/Application Support/Crab/` (macOS) or `%APPDATA%\Crab\` (Windows), only when enabled; clear it from Settings or the History window.
- **Clipboard**: paste mode briefly writes the transcript to the clipboard and restores your previous contents afterwards (on Windows the full clipboard object is restored).

## Known limitations and roadmap

- **Name** "Crab" is a placeholder.
- **macOS first, Windows in early preview.** The native Windows front-end lives in [`windows/`](windows/README.md) and shares the speech engine and cleanup rules; its tray/overlay/microphone/paste path still needs a live pass on Windows hardware, and Fn cannot be used as a hotkey there (Right Ctrl is the default). Linux is not started.
- **Language must be picked manually** in Settings. The `tinylid` language-ID model ships with the library and is downloaded, but not wired yet; auto-detect and per-utterance switching are the next step.
- **One model pack at a time** (en/es/it/pt). TinyASR publishes ~20 packs (fr/de, zh, ar, hi/mr/ur, ru/uk, …); a pack manager in Settings is planned.
- **Apple Intelligence requires macOS 26** with the feature enabled; on older systems or unsupported Macs Crab uses the rule cleaner.
- **No installer/notarization**: releases are ad-hoc signed, so Gatekeeper quarantines the downloaded zip until you run the `xattr` command above. Build from source or sign with your own Developer ID for a warning-free install.
- **The app icon is drawn in code** (`scripts/make-icon.swift`, CoreGraphics): a coral squircle with seven white waveform bars — no image generator involved.
- **Ideas**: command mode ("make this shorter", "turn this into bullets") on selected text, local HTTP/WebSocket API so other editors can call Crab, streaming translation.

## Credits and license

- Speech recognition: [TinyASR](https://github.com/dkaraush/tinyasr) by Telegram / dkaraush, Apache-2.0. Models: `en-es-it-pt.tzf`, `silero_vad.onnx` (Silero VAD, MIT), `tinypar.tpar`, `tinylid.bin`.
- Windows audio capture: [NAudio](https://github.com/naudio/NAudio), MIT.
- Crab is Apache-2.0 (see `LICENSE`). "Wispr Flow" is a trademark of its owner; Crab is not affiliated with or endorsed by them. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
