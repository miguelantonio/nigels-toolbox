#!/usr/bin/env bash
set -euo pipefail

if ! command -v xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
  echo "❌ xcodebuild is not active. Point xcode-select to Xcode first:"
  echo "   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

SIM_LINE=$(xcrun simctl list devices available iPhone | grep -E '[0-9A-F-]{36}' | head -n 1 || true)
if [[ -z "$SIM_LINE" ]]; then
  echo "❌ No available iPhone Simulator found. Install an iOS Simulator runtime in Xcode → Settings → Components."
  exit 1
fi

SIM_ID=$(echo "$SIM_LINE" | grep -oE '[0-9A-F-]{36}')
SIM_NAME=$(echo "$SIM_LINE" | sed -E 's/^[[:space:]]*([^(]+)\(.*/\1/' | xargs)

echo "📱 Target simulator: $SIM_NAME ($SIM_ID)"
if echo "$SIM_LINE" | grep -q "(Booted)"; then
  echo "✅ Simulator is already booted."
else
  echo "⏳ Booting iOS Simulator ($SIM_NAME)... (first cold boot can take 1–2 minutes)"
  xcrun simctl boot "$SIM_ID" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$SIM_ID" -b
  echo "✅ Simulator booted!"
fi

echo "🧪 Building & running all 42 unit tests..."
xcodebuild test \
  -project NigelsToolbox.xcodeproj \
  -scheme NigelsToolbox \
  -destination "platform=iOS Simulator,id=$SIM_ID" \
  -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 60 \
  "$@"
