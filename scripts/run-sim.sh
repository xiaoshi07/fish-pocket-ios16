#!/usr/bin/env bash
# Build the engine tree and the app, install on the booted simulator, and
# stream the engine's console for a while (default 90 s): run-sim.sh [seconds]
# SIM_DEVICE picks the simulator by name or UDID (default "iPhone 17 Pro"); it is
# booted if needed. A name means the newest iOS that has one: older ones by UDID.
# FISH_POCKET_API_URL, from the environment or `.env.local` (scripts/local-env.sh),
# turns on the Fish Pocket account.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/local-env.sh"
local_env_load "$root"
device="${SIM_DEVICE:-iPhone 17 Pro}"
xcrun simctl boot "$device" 2>/dev/null || true
[ -d "$root/vendor/nodejs-mobile/rooted" ] || "$root/scripts/fetch-nodejs-mobile.sh"
[ -d "$root/vendor/python/rooted" ] || "$root/scripts/fetch-python.sh"
[ -d "$root/vendor/python-packages/iphonesimulator" ] || "$root/scripts/fetch-python-packages.sh"
[ -d "$root/vendor/libgit2/Libgit2.xcframework" ] || "$root/scripts/build-libgit2.sh"
[ -d "$root/vendor/ffmpeg/FFmpeg.xcframework" ] || "$root/scripts/fetch-ffmpeg.sh"
"$root/scripts/build-engine.sh"
cd "$root/app"
xcodegen generate --quiet
fish=()
if [ -n "${FISH_POCKET_API_URL:-}" ]; then
  fish=(FISH_POCKET_API_URL="$FISH_POCKET_API_URL")
fi
if [ -n "${FISH_POCKET_CONTENT_PRODUCER:-}" ]; then
  fish+=(FISH_POCKET_CONTENT_PRODUCER="$FISH_POCKET_CONTENT_PRODUCER")
fi
if [ -n "${FISH_POCKET_STATS_URL:-}" ]; then
  fish+=(FISH_POCKET_STATS_URL="$FISH_POCKET_STATS_URL")
fi
if [ -n "${FISH_POCKET_STATS_WEBSITE:-}" ]; then
  fish+=(FISH_POCKET_STATS_WEBSITE="$FISH_POCKET_STATS_WEBSITE")
fi
if [[ "$device" =~ ^[0-9A-Fa-f-]{36}$ ]]; then destination="id=$device"; else destination="name=$device"; fi
xcodebuild -project DshIOS.xcodeproj -scheme DshIOS -destination "platform=iOS Simulator,$destination" \
  -derivedDataPath build/DerivedData -skipPackagePluginValidation ${fish[@]+"${fish[@]}"} build -quiet
app="build/DerivedData/Build/Products/Debug-iphonesimulator/DshIOS.app"
xcrun simctl install "$device" "$app"
timeout "${1:-90}" xcrun simctl launch --console-pty --terminate-running-process "$device" com.wsw.dsh-ios || true
