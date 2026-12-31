#!/usr/bin/env bash
# Clears Crab's macOS privacy permissions (Accessibility, Input Monitoring/ListenEvent, Microphone).
# Use this when a permission switch looks enabled in System Settings but Crab isn't actually trusted
# (typical after rebuilding an ad-hoc signed app). Quit Crab first, run this, reopen Crab, and re-grant.
set -euo pipefail

BUNDLE_ID="${1:-app.crab.dictation}"

if pgrep -f "Crab.app/Contents/MacOS/Crab" >/dev/null 2>&1; then
    echo "Quitting the running Crab…"
    pkill -f "Crab.app/Contents/MacOS/Crab" 2>/dev/null || true
    sleep 1
fi

for service in Accessibility ListenEvent Microphone; do
    if tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1; then
        echo "✓ Reset $service"
    else
        echo "· Could not reset $service (macOS may not allow resetting it; toggle Crab manually in System Settings)"
    fi
done

echo
echo "Done. Reopen Crab, open Setup & Permissions, and grant both permissions again."
echo "System Settings → Privacy & Security → Accessibility / Microphone"
