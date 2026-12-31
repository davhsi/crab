# Third-party notices

Crab's own source code is licensed under the Apache License 2.0 (`LICENSE`). It builds on and
redistributes the following third-party components:

## TinyASR

- Project: <https://github.com/dkaraush/tinyasr> (by dkaraush / Telegram)
- License: Apache License 2.0
- How it is used: fetched as a sparse clone into `vendor/tinyasr/` at build time and compiled into
  the static library `libtinyasr.a` linked into Crab.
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

"Wispr Flow" is a trademark of its owner. Crab is not affiliated with or endorsed by Wispr Flow.
