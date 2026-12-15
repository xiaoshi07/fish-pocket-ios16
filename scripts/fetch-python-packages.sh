#!/usr/bin/env bash
# Put the Python packages the app bundles into vendor/python-packages/<sdk>/site-packages
# (iphoneos, iphonesimulator), ready for the app's build to copy into python/site-packages:
# numpy, pandas, lxml and Pillow, compiled for iOS, and the pure-Python packages that
# work with Word, Excel and PowerPoint files on top of them (scripts/build-python-packages.sh).
#
# Their extension modules depend on DshRoot instead of libSystem, as the standard
# library's do (scripts/fetch-python.sh), so they see the engine's filesystem view:
# lxml's libxml2 opens files by path itself.
#
# Compiling numpy and pandas takes several minutes, so this downloads the copy this
# repository's GitHub release holds, checked against its sha256, when one is pinned
# below and was built from the same inputs (build-python-packages.sh). Otherwise it
# compiles from source and says so.
#
# Publishing a new one (after changing build-python-packages.sh):
#   scripts/fetch-python-packages.sh --package   builds from source, zips, prints
#                                                the release tag and the zip's sha256;
#   gh release create <tag> <zip> ...            (as for FFmpeg, see CLAUDE.md), then pin both below.
set -euo pipefail
inputs="74bd987e"
sha256="c2a60809863a22b7d47c6c896ed22a0905f2ce45823afd52b4b40c5726c04355"
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/vendor/python-packages"
current="$(shasum -a 256 "$root/scripts/build-python-packages.sh" | cut -c1-8)"
tag="python-packages-3.15-$current"

# Extension modules: libSystem -> DshRoot, as fetch-python.sh does for the standard library.
# Unsigned, as python.org ships the standard library's: the app's build signs each framework, and
# keeps an existing signature's identifier, which a device then rejects as not the framework's
# (the linker signs simulator builds on its own).
root_binaries() {
  find "$dir"/iphoneos "$dir"/iphonesimulator -name '*.so' -type f | while read -r binary; do
    install_name_tool -change /usr/lib/libSystem.B.dylib @rpath/DshRoot.framework/DshRoot "$binary" 2>/dev/null
    codesign --remove-signature "$binary" 2>/dev/null || true
  done
}

build() {
  "$root/scripts/build-python-packages.sh"
  root_binaries
}

if [ "${1:-}" = --package ]; then
  build
  zip="$dir/dist/python-packages.zip"
  rm -rf "$dir/dist" && mkdir -p "$dir/dist"
  (cd "$dir" && zip -qry "$zip" iphoneos iphonesimulator)
  echo "tag:    $tag"
  echo "zip:    $zip"
  echo "sha256: $(shasum -a 256 "$zip" | cut -d' ' -f1)"
  exit 0
fi

if [ -z "$inputs" ] || [ "$current" != "$inputs" ]; then
  echo "python packages: no release built from these inputs (${inputs:-none}, now $current): compiling from source" >&2
  build
  exit 0
fi

zip="$dir/$tag.zip"
mkdir -p "$dir"
if [ ! -f "$zip" ]; then
  curl -fL --retry 3 -o "$zip.part" "https://github.com/imsai-sh/fish-pocket/releases/download/$tag/python-packages.zip"
  mv "$zip.part" "$zip"
fi
echo "$sha256  $zip" | shasum -a 256 -c -
rm -rf "$dir/iphoneos" "$dir/iphonesimulator"
(cd "$dir" && unzip -q "$zip")
echo "python packages ready: $dir (release $tag)"
