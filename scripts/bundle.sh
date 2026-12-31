#!/usr/bin/env bash
# Builds Crab and assembles a runnable dist/Crab.app (menu-bar app, models embedded, ad-hoc signed).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
cd "$ROOT"

# 1. Rust: fetch TinyASR if needed, build the static library (C API), sync headers/library into the Swift package.
if [ ! -f vendor/tinyasr/Cargo.toml ]; then
    echo "Fetching TinyASR (sparse: src, include, web, LICENSE, Cargo.toml)…"
    git clone --depth 1 --filter=blob:none --sparse https://github.com/dkaraush/tinyasr vendor/tinyasr
    (cd vendor/tinyasr && git sparse-checkout set src include web Cargo.toml Cargo.lock LICENSE README.md)
fi
if [ ! -f vendor/tinyasr/target/release/libtinyasr.a ] || [ "${REBUILD_TINYASR:-0}" = "1" ]; then
    command -v cargo >/dev/null || { echo "Rust/cargo is required to build TinyASR. Install from https://rustup.rs"; exit 1; }
    echo "Building TinyASR static library…"
    (cd vendor/tinyasr && cargo build --release --features c-api)
fi
mkdir -p macos/Libraries macos/Sources/CTinyASR/include
cp vendor/tinyasr/target/release/libtinyasr.a macos/Libraries/libtinyasr.a
cp vendor/tinyasr/include/tinyasr.h vendor/tinyasr/include/tinylid.h macos/Sources/CTinyASR/include/

# 2. Models: download the default pack on first build.
if [ ! -s models/en-es-it-pt.tzf ] || [ ! -s models/silero_vad.onnx ]; then
    bash scripts/fetch-models.sh
fi

# 3. Swift: build the executable.
echo "Building Crab ($CONFIG)…"
(cd macos && swift build -c "$CONFIG")
BIN="$ROOT/macos/.build/$CONFIG/Crab"

# 4. Assemble the app bundle. Stop a running copy first, otherwise `open dist/Crab.app` would just
#    re-activate the old process and the freshly built binary would never run.
DIST="$ROOT/dist"
APP="$DIST/Crab.app"
OLD_CDHASH="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^CDHash=/{print $2}' || true)"
if pgrep -f "$APP/Contents/MacOS/Crab" >/dev/null 2>&1; then
    echo "Stopping the running Crab…"
    pkill -f "$APP/Contents/MacOS/Crab" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        pgrep -f "$APP/Contents/MacOS/Crab" >/dev/null 2>&1 || break
        sleep 0.2
    done
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Models"
cp "$BIN" "$APP/Contents/MacOS/Crab"
cp macos/Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f macos/Resources/AppIcon.icns ]; then
    cp macos/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
cp models/en-es-it-pt.tzf models/silero_vad.onnx models/tinypar.tpar "$APP/Contents/Resources/Models/"
if [ -s models/tinylid.bin ]; then
    cp models/tinylid.bin "$APP/Contents/Resources/Models/"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 5. Ad-hoc sign. TCC ties Accessibility/Microphone grants to the code signature, so every rebuild
#    is a "new" app to macOS and needs the permission re-granted (or reset with scripts/reset-permissions.sh).
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
NEW_CDHASH="$(codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^CDHash=/{print $2}' || true)"

echo "Built $APP"
echo "Run it with: open \"$APP\""
if [ -n "$OLD_CDHASH" ] && [ "$OLD_CDHASH" != "$NEW_CDHASH" ]; then
    echo
    echo "Heads-up: this is a new code signature, so macOS treats it as a new app for permissions."
    echo "If you had granted Accessibility before, re-enable Crab in System Settings → Privacy & Security →"
    echo "Accessibility (toggle it off and on), or run:  bash scripts/reset-permissions.sh"
fi
