# Crab architecture

Crab is a menu-bar macOS app (Swift/AppKit + SwiftUI) wrapped around the TinyASR speech engine (Rust, static library, C API). Everything below runs in one process on the user's machine.

```
            ┌──────────────────────────── SwiftUI / AppKit ────────────────────────────┐
 hold key → │ HotkeyMonitor (CGEventTap)  →  DictationController (state machine)        │
            │                                     │            │            │            │
            │                              AudioCapture   ASRService   OverlayController  │
            │                             (AVAudioEngine)  (serial Q)   (NSPanel+SwiftUI)  │
            │                                                  │                         │
            │                       CleanupService (rules / FoundationModels)            │
            │                                                  │                         │
            │                   TextInserter (CGEvent paste/type)  HistoryStore (JSON)   │
            └──────────────────────────────────────────────────┼─────────────────────────┘
                                                               │ C API (CTinyASR shim)
                                             ┌─────────────────▼─────────────────┐
                                             │  vendor/tinyasr → libtinyasr.a    │
                                             │  model .tzf + silero_vad + tinypar│
                                             └───────────────────────────────────┘
```

## Components

### CTinyASR (C target)
`Sources/CTinyASR/shim.c` includes `tinyasr.h` (and `tinylid.h` for later), exposing the C API to Swift. `Libraries/libtinyasr.a` is built with `cargo build --release --features c-api` from `vendor/tinyasr`.

### CrabCore (Swift library, no AppKit dependencies except where noted)
| File | Responsibility |
|---|---|
| `ModelLocator.swift` | Finds model files in `CRAB_MODELS_DIR`, `~/Library/Application Support/Crab/models`, the app bundle's `Resources/Models`, cwd `models`, `../models`. |
| `TinyASRTypes.swift` | `ASREvent` / `ASRWord` decoding plus `TranscriptBuilder`, which merges `commit`, `replace`, `partial` (`open`/`tail`), `join` and newline events into committed text and display text. |
| `TinyASRBridge.swift` | RAII wrapper `TinyASRModel` (owns the opaque model pointer), `makeSession(language:vocabulary:)`, `push`, `finish`, `freeSession`, `FileTranscriber`, thread count from `hw.perflevel0.physicalcpu`. |
| `WAVReader.swift` | Reads 16 kHz mono PCM16 WAV into `[Float]` for the CLI and tests. |
| `CrabSettings.swift` | `HotkeyChoice`, `InsertMethod`, `CleanupMode`, `CrabSettings` (Codable, saved as JSON in `UserDefaults` key `crab.settings.v1`). |
| `HistoryStore.swift` | Observable list of transcripts, capped at 300, persisted to `~/Library/Application Support/Crab/history.json`. |
| `TextCleaner.swift` | `CleanupService.clean(raw:settings:)` → `CleanupResult{text, engine, note}`. Rules pipeline plus `FoundationModelCleaner` (`@available(macOS 26.0, *)`). |

### Crab (executable)
| File | Responsibility |
|---|---|
| `main.swift` | Dispatches `--snapshot` (offscreen UI renders), CLI modes (`CLI.runIfRequested()`), else starts `NSApplication` with `AppDelegate`. |
| `AppDelegate.swift` | Status item + menu, window lifecycle (onboarding, settings, history), wires settings/permission changes to `HotkeyMonitor`, preloads the model. |
| `AppState.swift` | Shared observable state: settings, model state (`.loading/.ready/.missing/.failed`), mic + Accessibility permissions; polls TCC every second so the UI reacts when the user flips switches in System Settings. |
| `HotkeyGesture.swift` | Pure timing state machine (no AppKit/Quartz) for the push-to-talk key: hold-then-release → `.press`/`.release`; release under 0.32 s → `.quickTap` (speculative session cancelled quietly); second press within 0.65 s of a quick-tap release → `.handsFreeStart`; next press while hands-free → `.handsFreeStop`. Self-tested headlessly with `Crab --gesture-selftest`. |
| `HotkeyMonitor.swift` | `CGEventTap` at `.cgSessionEventTap` watching `flagsChanged` for the chosen modifier key (Fn keyCode 63, Right Option 61, Right Command 54, Right Control 62), feeding transitions into `HotkeyGestureRecognizer` and dispatching its actions. Fn events are swallowed so the emoji picker / system dictation do not trigger. Re-enables the tap on timeout. |
| `AudioCapture.swift` | `AVAudioEngine` input tap at hardware format → `AVAudioConverter` → 16 kHz mono Float32, computes an RMS-based level (0…1) per buffer. |
| `ASRService.swift` | Serial queue owning the model and one live session. Batches audio into 100 ms (1600-sample) chunks for the streaming decoder; `finish` flushes, runs the TinyASR finish pass (tinypar punctuation), frees the session, and returns the final builder. Events are delivered on the main thread. |
| `DictationController.swift` | The state machine: `idle → preparing → listening → finishing → done/failed → idle`. Handles the hotkey/menu (hold, quick-tap cancel, hands-free start/stop), 300 s max duration, empty-result and error messages, cleanup, insertion, history, overlay auto-hide. |
| `Overlay.swift` | Borderless, click-through, non-activating `NSPanel` hosting `OverlayView` (SwiftUI): header status, timer, hotkey cap, waveform, live text, result/error states. Positioned bottom-center on the screen with the mouse. |
| `Views.swift` | Settings, Onboarding/Permissions, History screens and shared components. |
| `TextInserter.swift` | Paste (clipboard snapshot → transient string → synthetic ⌘V → restore) or unicode typing. Falls back to copy-to-clipboard without Accessibility. |
| `SnapshotRenderer.swift` | `Crab --snapshot <dir>`: renders settings/onboarding/overlay states to PNGs offscreen for design review. |
| `CLI.swift` | `--version`, `--transcribe`, `--clean-text` for headless use and testing. |

## Dictation data flow

1. **Hotkey down** (`HotkeyMonitor` → `DictationController.handleHotkeyDown`) is ignored when Crab itself is active, so Settings fields stay typeable. The target app's name is captured for history. A key-down starts recording immediately for low latency (`.press`); if the key is released in under 0.32 s the gesture becomes `.quickTap` and the speculative session is cancelled without an error. If the next press lands within 0.65 s of that release, `.handsFreeStart` starts a session that keeps listening after the key comes up (`handsFree = true`, overlay placeholder switches to "tap Fn again when done"); the next press emits `.handsFreeStop` and finishes/inserts as usual. A second press that is held ≥ 0.32 s behaves as ordinary push-to-talk.
2. **Prepare**: model is loaded if not already; `tinyasr_session_new(model, language, …, beam=0 (default 4), low_cpu=0)`; vocabulary words are passed via `tinyasr_set_context` for biasing.
3. **Capture**: mic audio is converted to 16 kHz Float32 and handed from the audio thread straight to `ASRService.push`, which buffers and feeds 1600-sample chunks to `tinyasr_session_push`. Returned events (`commit`/`replace`/`partial`) update `TranscriptBuilder`; `partial` events only affect `displayText` for live preview.
4. **Release**: audio stops, remaining buffered samples flush, `tinyasr_session_finish` runs the model's second pass (punctuation/paragraphs via `tinypar`). `TranscriptBuilder.text` is the raw final transcript.
5. **Cleanup** (`CleanupService`):
   - `off` → raw text.
   - Otherwise `RuleCleaner`: normalizes whitespace, capitalizes sentences, fixes English "i"→"I", removes filler words and stutter duplicates, applies vocabulary casing and `heard => write` replacements.
   - If `useAppleIntelligence` and Foundation Models is available and the mode is `polish`/`professional`/`casual`, an on-device `LanguageModelSession` rewrites the rule-cleaned text with a strict "dictation formatter, not an assistant" prompt. Two guards protect the user's words:
     - **Request gate** (`RuleCleaner.looksLikeRequest`): text containing `?`, or whose first sentence starts like a question/request/command ("can you…", "what's…", "tell me…", "write…", "explain…", "give me…"), is never sent to the model. It keeps the rule-cleaned transcript and notes "AI skipped for a question or request".
     - **Faithfulness check** (`RuleCleaner.isFaithfulEdit`): model output must stay in the same length range and keep ≥ 50 % of its content words from the input (and ≥ 25 % of the input's content words). A reply such as a joke or a poem fails this check, is discarded, and the rule-cleaned transcript is inserted ("AI reply rejected").
     Any failure, unavailability, or rejected output falls back to the rule result; the engine label records what actually ran.
6. **Insert** (`TextInserter`): paste or typing. Without Accessibility trust the text is copied to the clipboard and the overlay says so.
7. **History + overlay result**, then the overlay fades out after ~1.4 s (2.8 s for errors/clipboard).

## Cleanup prompt design

The Foundation Models prompt is deliberately constrained to a mechanical edit: remove fillers and false starts, fix punctuation and capitalization, never add facts, never answer questions, preserve the language, keep the user's vocabulary spellings. Output is trimmed to the first non-empty line block and rejected if it is suspiciously long relative to the input, which avoids runaway model output being pasted into the user's document.

## Threading model

- Main thread: AppKit/SwiftUI, `DictationController`, insertion, hotkey callbacks.
- `app.crab.asr` serial queue: every TinyASR call for the model and session (matching upstream's "one thread owns a session" guidance).
- Realtime audio thread: `AVAudioEngine` tap. It only converts audio, computes RMS, calls `ASRService.push` (which just hops to the ASR queue), and hands the level to the main actor.
- No locks are shared between TinyASR calls; cancellation frees the session on the ASR queue.

## Permissions and trust

- **Microphone** (`NSMicrophoneUsageDescription` in Info.plist): requested through `AVCaptureDevice.requestAccess`.
- **Accessibility** (`AXIsProcessTrusted`): required for the `CGEventTap` and for posting synthetic keyboard events. `AppState` polls every second so enabling it in System Settings starts the hotkey without a relaunch.
- **Input Monitoring**: on some macOS versions a `CGEventTap` for `flagsChanged` may additionally need Input Monitoring; the menu shows a hint when the tap cannot be created.
- The app is `LSUIElement` (no Dock icon) and builds as a local ad-hoc-signed bundle; TCC keys on the code signature, so rebuilding requires re-granting Accessibility.

## Headless testing hooks

- `tools/smoke/smoke.c` — minimal C program linking `libtinyasr.a`; proves the library, model and VAD/paragraph files load and decode both streaming and file modes.
- `Crab --transcribe <wav>` — exercises model loading, file pass, cleanup selection and timing without any UI.
- `Crab --clean-text "…"` — exercises the cleanup pipeline (rules or Foundation Models) deterministically.
- `Crab --snapshot <dir>` — exercises the SwiftUI views without a window server.

## Deliberate non-goals for v0.1

- No cloud sync, accounts, crash reporting, auto-update, or analytics.
- No audio recording to disk.
- No sandbox/App Store packaging (sandbox would complicate global event taps and pasteboard access).
