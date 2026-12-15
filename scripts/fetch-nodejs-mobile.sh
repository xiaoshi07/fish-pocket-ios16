#!/usr/bin/env bash
# Put Node for iOS into vendor/nodejs-mobile: NodeMobile.xcframework and its
# headers (ios/), and the copy the app links (rooted/), whose libSystem
# dependency points at DshRoot (native/root). DshRoot re-exports libSystem, so
# dyld binds Node's path calls to the engine's filesystem view; that one load
# command is all that differs between the two copies.
#
# The framework is the one scripts/build-nodejs-mobile.sh makes. Compiling Node
# takes about half an hour on a fast Mac, so this downloads the copy this
# repository's GitHub release holds, checked against its sha256.
#
# The release is tied to what goes into the framework: build-nodejs-mobile.sh,
# which pins the recipe it compiles. When that file differs from what the
# pinned release was built from, the download would be stale. On a Mac this
# compiles from source instead and says so; in CI it stops, because there the
# release has to exist first.
#
# Publishing a new one (after changing that file, as a new Node version does):
#   scripts/fetch-nodejs-mobile.sh --package   builds from source, zips, prints
#                                              the release tag and the zip's sha256;
#   gh release create <tag> <zip> ...          (see CLAUDE.md), then pin both below.
set -euo pipefail
inputs="5e64b3d8"
sha256="f0d6932e6d1037c4923e3c333b00e38ec1821e32c1ff33a1353657db50771716"
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/vendor/nodejs-mobile"
version="$(sed -n 's/^version="\(.*\)"$/\1/p' "$root/scripts/build-nodejs-mobile.sh")"

# What the framework is built from.
current="$(shasum -a 256 "$root/scripts/build-nodejs-mobile.sh" | cut -c1-8)"
tag="nodejs-mobile-$version-$current"

# The copy the app links: the same framework, bound to DshRoot.
root_it() {
  rm -rf "$dir/rooted"
  mkdir -p "$dir/rooted"
  cp -R "$dir/ios/NodeMobile.xcframework" "$dir/rooted/"
  for binary in "$dir"/rooted/NodeMobile.xcframework/*/NodeMobile.framework/NodeMobile; do
    install_name_tool -change /usr/lib/libSystem.B.dylib @rpath/DshRoot.framework/DshRoot "$binary" 2>/dev/null
    codesign --force --sign - "$binary" 2>/dev/null
  done
  echo "NodeMobile.xcframework $version ready: $dir/ios, $dir/rooted"
}

if [ "${1:-}" = --package ]; then
  "$root/scripts/build-nodejs-mobile.sh"
  root_it
  zip="$dir/dist/nodejs-mobile-ios.zip"
  rm -rf "$dir/dist" && mkdir -p "$dir/dist"
  ditto -c -k --norsrc --noextattr --noqtn "$dir/ios" "$zip"
  echo "tag:    $tag"
  echo "zip:    $zip"
  echo "sha256: $(shasum -a 256 "$zip" | cut -d' ' -f1)"
  exit 0
fi

if [ "$current" != "$inputs" ]; then
  if [ -n "${CI:-}" ]; then
    echo "nodejs-mobile: build inputs changed since the published release ($inputs, now $current)." >&2
    echo "Publish the new one first: scripts/fetch-nodejs-mobile.sh --package, then see CLAUDE.md." >&2
    exit 1
  fi
  echo "nodejs-mobile: build inputs changed since the published release ($inputs, now $current): compiling from source" >&2
  "$root/scripts/build-nodejs-mobile.sh"
  root_it
  exit 0
fi

zip="$dir/$tag.zip"
mkdir -p "$dir"
if [ ! -f "$zip" ]; then
  curl -fL --retry 3 -o "$zip.part" "https://github.com/imsai-sh/fish-pocket/releases/download/$tag/nodejs-mobile-ios.zip"
  mv "$zip.part" "$zip"
fi
echo "$sha256  $zip" | shasum -a 256 -c -
rm -rf "$dir/ios"
ditto -x -k "$zip" "$dir/ios"
root_it
