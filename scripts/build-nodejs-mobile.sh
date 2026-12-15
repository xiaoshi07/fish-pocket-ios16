#!/usr/bin/env bash
# Build Node for iOS into vendor/nodejs-mobile/ios: NodeMobile.xcframework
# (arm64 device, arm64 simulator), the headers native code compiles against
# (include/node), and Node's LICENSE.
#
# What is built is one commit of our fork of nodejs-mobile's recipe,
# github.com/imsai-sh/nodejs-mobile (branch fish-pocket). The recipe names the
# Node release, carries the patches to it and the files Node does not have (the
# framework's Xcode project, the script that compiles a slice, the WebAssembly
# stand-in), and records the hash of the source tree they make together. Its
# scripts/prepare.sh puts that tree together from nodejs/node and stops unless
# the hash matches, so `commit` below pins everything that is compiled.
#
# The branch is nodejs-mobile's patch series moved to this Node release, with
# two changes of ours: V8's builtins stay off the ARMv8.1 atomics that A10
# chips do not have, and the deployment target is iOS 17.
#
# It is nodejs-mobile's "full" build: V8 with no JIT (jitless, lite mode, no
# TurboFan or Maglev), small-icu, the inspector, node:sqlite, TypeScript
# stripping, and polywasm standing in for WebAssembly.
#
# Node is compiled twice, once per slice: about half an hour on a fast Mac.
# scripts/fetch-nodejs-mobile.sh downloads the published copy instead and runs
# this only when this file has changed.
set -euo pipefail
# The Node release the recipe is for; it names the published package.
version="24.24.0"
commit="e43edecf52e0c40c061abf2937b15d1d565b3dfc"
# Node's gyp lists it as a dependency.
setuptools="84.2.1"
setuptools_sha256="ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2"

root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/vendor/nodejs-mobile"
# A fixed place, the same on every machine: the build writes this path into the
# binary (OpenSSL's module directory, the paths of its object files), so it
# must not be under anyone's home directory.
build="/private/tmp/nodejs-mobile-build"
src="$build/node"
# Local clones or mirrors do as well: the recipe is fetched by its commit, and
# the tree made from Node's source has to hash to what the recipe records.
recipe="${NODEJS_MOBILE_RECIPE:-https://github.com/imsai-sh/nodejs-mobile.git}"
upstream="${NODEJS_MOBILE_SOURCE:-https://github.com/nodejs/node.git}"

python=""
for candidate in python3.13 python3.12; do
  if command -v "$candidate" >/dev/null; then python="$(command -v "$candidate")"; break; fi
done
[ -n "$python" ] || { echo "nodejs-mobile: Python 3.13 or 3.12 is needed to build Node (brew install python@3.13)" >&2; exit 1; }

# One build at a time on this Mac, since they all use that place.
mkdir "$build.lock" 2>/dev/null || { echo "nodejs-mobile: another build is using $build (remove $build.lock if it is not)" >&2; exit 1; }
trap 'rmdir "$build.lock"' EXIT
rm -rf "$build" && mkdir -p "$build"

# Node's build tools run under this Python and no other: Node's configure takes
# the newest python3.x on PATH, so PATH holds this one and the system's tools.
"$python" -m venv "$build/python"
"$build/python/bin/pip" install --quiet --disable-pip-version-check --no-deps --require-hashes \
  -r <(echo "setuptools==$setuptools --hash=sha256:$setuptools_sha256")
tools="$build/python/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# The recipe at the pinned commit, then the source tree it describes.
git init -q "$build/recipe"
git -C "$build/recipe" fetch -q --depth 1 "$recipe" "$commit"
git -C "$build/recipe" -c advice.detachedHead=false checkout -q "$commit"
base="$(grep -Ev '^[[:space:]]*(#|$)' "$build/recipe/upstream-base.txt" | head -n1 | tr -d '[:space:]')"
[ "$base" = "v$version" ] || { echo "nodejs-mobile: the recipe is for Node $base, not v$version (set version in $0)" >&2; exit 1; }
UPSTREAM_REPO="$upstream" "$build/recipe/scripts/prepare.sh" "$src" > "$build/prepare.log" 2>&1 \
  || { tail -n 20 "$build/prepare.log" >&2; echo "nodejs-mobile: the recipe did not make its source tree, the whole log is $build/prepare.log" >&2; exit 1; }

# One slice at a time, in the same tree; each run leaves its framework in
# out_ios_<slice> and the second starts from `make clean`.
for slice in arm64 arm64-simulator; do
  echo "nodejs-mobile: compiling $slice"
  (cd "$src" && env -i HOME="$HOME" PATH="$tools" LC_ALL=en_US.UTF-8 tools/ios_framework_prepare.sh "$slice") > "$build/$slice.log" 2>&1 \
    || { tail -n 40 "$build/$slice.log" >&2; echo "nodejs-mobile: $slice failed, the whole log is $build/$slice.log" >&2; exit 1; }
done
device="$src/out_ios_arm64/iphoneos-arm64/Release-iphoneos/NodeMobile.framework"
simulator="$src/out_ios_arm64-simulator/iphonesimulator-arm64/Release-iphonesimulator/NodeMobile.framework"

# What the app needs from it, checked on the binary itself.
for framework in "$device" "$simulator"; do
  nm -gU "$framework/NodeMobile" > "$build/exports"
  grep -q ' _node_start$' "$build/exports" || { echo "nodejs-mobile: $framework has no node_start" >&2; exit 1; }
  if strings - "$framework/NodeMobile" | grep -F "$HOME" > "$build/home-paths"; then
    echo "nodejs-mobile: $framework names $HOME (the lines are in $build/home-paths)" >&2; exit 1
  fi
done
# A10 and A10X have no ARMv8.1 atomics (LSE), and V8 would bake them into its
# builtins on an Apple Silicon Mac (the recipe's deps-v8-no-LSE-atomics-in-iOS-builtins.patch).
lse="$(otool -tv "$device/NodeMobile" | grep -cE '[[:space:]](cas|casp|swp|ldadd|ldclr|ldeor|ldset|ldsmax|ldsmin|ldumax|ldumin)(a|l|al)?[bh]?[[:space:]]' || true)"
[ "$lse" = 0 ] || { echo "nodejs-mobile: the device slice has $lse ARMv8.1 atomic instructions, which A10 devices cannot run" >&2; exit 1; }

rm -rf "$dir/ios" && mkdir -p "$dir/ios"
xcodebuild -create-xcframework -framework "$device" -framework "$simulator" -output "$dir/ios/NodeMobile.xcframework" >/dev/null
(cd "$src" && env -i PATH="$tools" tools/copy_libnode_headers.sh ios)
cp -R "$src/out_ios/libnode/include" "$dir/ios/include"
# The licences of Node and of everything compiled into it go with the binary.
cp "$src/LICENSE" "$dir/ios/LICENSE"
# The build tree is tens of gigabytes. A build that stopped on the way leaves
# it, with the logs, for a look.
rm -rf "$build"
echo "nodejs-mobile $version ready: $dir/ios"
