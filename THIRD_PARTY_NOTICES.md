# Third-party notices

Crab's own source code is licensed under the Apache License 2.0 (`LICENSE`). It builds on and
redistributes the following third-party components:

## TinyASR

- Project: <https://github.com/dkaraush/tinyasr> (by dkaraush / Telegram)
- License: Apache License 2.0
- How it is used: fetched as a sparse clone into `vendor/tinyasr/` at build time and compiled into
  the static library `libtinyasr.a` linked into the macOS app, and into `tinyasr.dll` (Rust `cdylib`)
  loaded by the Windows app via P/Invoke.
- Model files: `en-es-it-pt.tzf`, `tinypar.tpar`, `tinylid.bin` from the TinyASR project's
  `models/` directory.

## Silero VAD

- Project: <https://github.com/snakers4/silero-vad>
- License: MIT
- How it is used: `silero_vad.onnx` is bundled as the voice-activity detector.

## Apple frameworks

Crab links against Apple's system frameworks (AppKit, SwiftUI, AVFoundation, ApplicationServices,
Carbon, Accelerate, CoreFoundation) and optionally uses the on-device Foundation Models framework
on macOS 26+. These are provided by macOS under Apple's terms and are not distributed with Crab.

## NAudio (Windows build)

- Project: <https://github.com/naudio/NAudio>
- License: MIT
- How it is used: `NAudio.WinMM` / `NAudio.Core` capture the default microphone at 16 kHz mono 16-bit
  PCM through Windows' `waveIn` API. The Windows zip/installer is self-contained and bundles these
  DLLs inside the single-file executable; the .NET 8 runtime and Windows Forms are likewise bundled
  in the self-contained build under the MIT license.

## Windows frameworks

The Windows build uses Win32 APIs (user32, kernel32, winmm) and the .NET runtime / Windows Forms
provided under Microsoft's terms. The optional local-AI polish talks only to a server the user runs
on their own PC; Crab does not distribute any local LLM.

"Wispr Flow" is a trademark of its owner. Crab is not affiliated with or endorsed by Wispr Flow.
