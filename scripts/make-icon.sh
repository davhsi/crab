#!/usr/bin/env bash
# Regenerates macos/Resources/AppIcon.icns from scripts/make-icon.swift.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swift "$ROOT/scripts/make-icon.swift" "$TMP/icon_1024.png"

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$TMP/icon_1024.png" --out "$ICONSET/icon_${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$TMP/icon_1024.png" --out "$ICONSET/icon_${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$ROOT/macos/Resources/AppIcon.icns"
echo "Wrote macos/Resources/AppIcon.icns"
