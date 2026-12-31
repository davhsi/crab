#!/usr/bin/env bash
# Downloads the default TinyASR language pack (English, Spanish, Italian, Portuguese) plus VAD and paragraph model.
# Everything is fetched once, verified to be gzip, unpacked locally, and then used fully offline.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$ROOT/models}"
BASE="${TINYASR_MODEL_BASE:-https://raw.githubusercontent.com/dkaraush/tinyasr/main/models}"

mkdir -p "$DIR"
cd "$DIR"

for file in silero_vad.onnx.gz tinypar.tpar.gz tinylid.bin.gz en-es-it-pt.tzf.gz; do
    out="${file%.gz}"
    if [ -s "$out" ]; then
        echo "✓ $out already present"
        continue
    fi
    echo "↓ $file"
    curl -fsSL --retry 3 -o "$file" "$BASE/$file"
    gunzip -kf "$file"
done

echo "Models are ready in $DIR"
ls -lh silero_vad.onnx tinypar.tpar en-es-it-pt.tzf tinylid.bin 2>/dev/null || true
