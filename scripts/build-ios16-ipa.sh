#!/usr/bin/env bash
# Build the iOS 16.1 adaptation of Fish Pocket into a TrollStore (巨魔) IPA.
# Run on macOS with Xcode 27+ (same toolchain as upstream: Xcode 27.2 recommended).
#
#   scripts/build-ios16-ipa.sh
#
# Output: build/FishPocket16-ios16.1-trollstore.ipa
# Notes:
#  - project.yml sets IPHONEOS_DEPLOYMENT_TARGET=16.1 (ActivityKit needs 16.1),
#    bundle id com.wsw.fishpocket.ios16, App Group group.com.wsw.fishpocket.ios16,
#    URL scheme fishpocket16 - it can live next to the App Store edition.
#  - FISH_POCKET_API_URL stays empty by default: the Fish Pocket account service is hidden,
#    because App Attest / Sign in with Apple cannot be verified with a pseudo signature.
#  - If ldid is found (brew install ldid), the app and its extensions are pseudo-signed with
#    their entitlements; otherwise the IPA stays unsigned and TrollStore signs it on install.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: must run on macOS (Xcode 27+ is required for this SwiftUI project)" >&2
  exit 1
fi

# 1) Engine / vendor prerequisites (same as scripts/run-device.sh)
[ -d vendor/nodejs-mobile/rooted ] || scripts/fetch-nodejs-mobile.sh
[ -d vendor/python/rooted ] || scripts/fetch-python.sh
[ -d vendor/python-packages/iphoneos ] || scripts/fetch-python-packages.sh
[ -d vendor/libgit2/Libgit2.xcframework ] || scripts/build-libgit2.sh
[ -d vendor/ffmpeg/FFmpeg.xcframework ] || scripts/fetch-ffmpeg.sh
scripts/build-engine.sh

# 2) Generate the Xcode project
command -v xcodegen >/dev/null || { echo "error: xcodegen missing (brew install xcodegen)" >&2; exit 1; }
cd app
xcodegen generate --quiet

# 3) Unsigned Release build for device.
#    FISH_POCKET_CONTENT_PRODUCER must be non-empty for Release cn builds (preBuildScripts).
xcodebuild -project DshIOS.xcodeproj -scheme DshIOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  FISH_POCKET_CONTENT_PRODUCER="${FISH_POCKET_CONTENT_PRODUCER:-FishPocket16}" \
  FISH_POCKET_API_URL="${FISH_POCKET_API_URL:-}" \
  build -quiet

app_path="build/DerivedData/Build/Products/Release-iphoneos/DshIOS.app"
[ -d "$app_path" ] || { echo "error: build product missing: $app_path" >&2; exit 1; }

# 4) Optional ldid pseudo-sign
if command -v ldid >/dev/null; then
  echo "ldid: pseudo-signing app and extensions"
  ldid -S"DshIOS/DshIOS.entitlements" "$app_path/DshIOS"
  if [ -d "$app_path/PlugIns" ]; then
    for appex in "$app_path"/PlugIns/*.appex; do
      [ -d "$appex" ] || continue
      name="$(basename "$appex" .appex)"
      case "$name" in
        DshLiveActivity) ent="LiveActivity/DshLiveActivity.entitlements" ;;
        DshShare) ent="ShareExtension/DshShare.entitlements" ;;
        *) ent="" ;;
      esac
      if [ -n "$ent" ] && [ -f "$ent" ]; then
        ldid -S"$ent" "$appex/$name"
      else
        ldid -s "$appex/$name"
      fi
    done
  fi
  # Re-sign embedded frameworks ad-hoc (NodeMobile / Python / FFmpeg / SwiftTerm / SwiftMath).
  for fw in "$app_path"/Frameworks/*.framework; do
    [ -d "$fw" ] || continue
    bin="$fw/$(basename "$fw" .framework)"
    [ -f "$bin" ] && ldid -s "$bin" || true
  done
else
  echo "ldid: not found - producing an unsigned IPA (TrollStore will pseudo-sign it on install)"
fi

# 5) Package Payload/ into an IPA
out_dir="$root/build"
rm -rf "$out_dir/ipa-stage"
mkdir -p "$out_dir/ipa-stage/Payload"
cp -R "$app_path" "$out_dir/ipa-stage/Payload/"
ipa="$out_dir/FishPocket16-ios16.1-trollstore.ipa"
rm -f "$ipa"
(cd "$out_dir/ipa-stage" && /usr/bin/zip -qry "$ipa" Payload)
echo "IPA: $ipa"
