#!/usr/bin/env bash
# Build the third-party Python packages for the app's embedded CPython 3.15
# (scripts/fetch-python.sh) into vendor/python-packages/<sdk>/site-packages,
# one directory per SDK: iphoneos (device, arm64) and iphonesimulator
# (simulator, arm64). They are installed, unpacked packages with their
# *.dist-info, so pip in the app sees them as installed; the app's build turns
# every .so in them into a framework as it does for the standard library
# (Python.xcframework/build/utils.sh, install_python).
#
#   compiled here from the pinned sdists: lxml with libxml2 and libxslt linked
#     in statically, numpy (its own LAPACK lite: no BLAS, no Fortran), pandas;
#   PyPI's own iOS wheels: pillow;
#   pure Python: python-docx, python-pptx, openpyxl, XlsxWriter and what they
#     and pandas depend on (et_xmlfile, typing_extensions, python-dateutil,
#     tzdata: dateutil 4 requires it).
# Every download is pinned and checked against its sha256; nothing else is
# fetched (pip runs with --no-index).
#
# How: a cross virtual environment, the way cibuildwheel builds iOS wheels. A
# venv of the build machine's Python 3.15 (PYTHON, default python3.15) is told
# to answer as iOS: sys.platform, platform and sysconfig, with the target's
# sysconfig taken from the python.org Python.xcframework the app embeds
# (vendor/python/ios, untouched), retargeted from iOS 13 to the app's iOS 17.
# meson-python then writes the meson cross file itself, setuptools takes the
# compiler and flags from that sysconfig, and both use the xcframework's clang
# wrappers. cibuildwheel itself is not used: it builds against its own pinned
# iOS Python (3.15.3) and, outside CI, will not run without python.org's macOS
# Python installed system-wide (it would do that with sudo).
#
# lxml: libxml2 and libxslt are GNOME's releases with lxml's own security
# backports, the versions lxml's binary wheels ship. They must be inside the
# extension, not the system's libxml2: the app points each extension module's
# libSystem at DshRoot so files open through the engine's filesystem view, and
# the system libxml2 would open files by path itself. iconv and zlib are the
# system's (GNU libiconv is LGPL and would be linked in statically).
#
# Test suites and test-only extension modules are dropped, as fetch-python.sh
# does for the standard library; compiled code is stripped of debug symbols;
# RECORD is rewritten to match. Bytecode is compiled like the standard
# library's (timestamp .pyc, no optimised levels).
#
# Builds happen in vendor/python-packages/work (wiped on each run, kept after
# it for the logs and the wheels).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/vendor/python-packages"
downloads="$dir/downloads"
work="$dir/work"
xcframework="$root/vendor/python/ios/Python.xcframework"
python="${PYTHON:-python3.15}"
target="17.0"
jobs="$(sysctl -n hw.ncpu)"

# Build tools, installed into the build venv before it turns into iOS. numpy's
# macOS wheel is there for pandas' build, which asks numpy for its headers.
tools=(pip==26.3.1 meson-python==0.22.1 meson==1.12.1 Cython==3.3.2 ninja==1.13.2
  pyproject-metadata==0.12.1 packaging==26.4 setuptools==84.2.1 versioneer==0.30 numpy==2.5.5)
pypi="https://files.pythonhosted.org/packages"
# path under downloads/  sha256  url
files=(
  "sources/lxml-6.2.1.tar.gz 6cb01e7459e7a99d0e446ef323ec4e2c50549407d606756d1ed5f3e0dc82b8c6 $pypi/7c/b6/bf9f4746ced527642368ca56a9afe7f8c640fbf672c0f3d64d90f3d4a11f/lxml-6.2.1.tar.gz"
  "sources/numpy-2.5.5.tar.gz 5cddc243c75114ba845f01b1f87aca1572dbf7b6c2d88636ed3e1d2bccd7f1bf $pypi/4e/3a/8770c288c47f0b5c2a786d3c20e79f66fd245f2d42cd232d7cd5e00e83e5/numpy-2.5.5.tar.gz"
  "sources/pandas-3.1.2.tar.gz 66c6613dbc2b5e47c1e716d8b74e78849e19ec8ef61b60d4752e725bf61e758b $pypi/8e/1c/c72c50f6da0283a55096f004c67ecf8f4523eae4dc97fe2b124332ba58f6/pandas-3.1.2.tar.gz"
  "sources/libxml2-2.14.6.tar.xz 7ce458a0affeb83f0b55f1f4f9e0e55735dbfc1a9de124ee86fb4a66b597203a https://download.gnome.org/sources/libxml2/2.14/libxml2-2.14.6.tar.xz"
  "sources/libxslt-1.1.43.tar.xz 5a3d6b383ca5afc235b171118e90f5ff6aa27e9fea3303065231a6d403f0183a https://download.gnome.org/sources/libxslt/1.1/libxslt-1.1.43.tar.xz"
  "sources/libxml2-2.14.6-backport1.patch b26c6dbd7eae62b62e701a4ed47ed17d5f5aebe56035126bed4fbcc347caa484 https://raw.githubusercontent.com/lxml/lxml/lxml-6.2.1/libxml2-2.14.6-backport1.patch"
  "sources/libxslt-1.1.43-backport1.patch b09476968c53fb378d03b2fce2057d239008f016bc28bedf38d7abe5a683a04a https://raw.githubusercontent.com/lxml/lxml/lxml-6.2.1/libxslt-1.1.43-backport1.patch"
  "ios/pillow-13.0.0-cp315-cp315-ios_13_0_arm64_iphoneos.whl 7d5e097eabd5d4915c27ac9f6e9325bb1e01a7c94d7348b5c4451d3fc30e8521 $pypi/6e/eb/e86a41962a3a31ad495a3d6a912d9002b01bba4a6fa71c28703abdca7f69/pillow-13.0.0-cp315-cp315-ios_13_0_arm64_iphoneos.whl"
  "ios/pillow-13.0.0-cp315-cp315-ios_13_0_arm64_iphonesimulator.whl 51ebb529fc5e8abdd55302f6c3f8943037348ec2384329a3e55677f69ae2fdfc $pypi/dd/04/7e7445e706afec84ef06dc25b2c77f9cecff242c23730c62928ad1089d4a/pillow-13.0.0-cp315-cp315-ios_13_0_arm64_iphonesimulator.whl"
  "pure/python_docx-1.2.0-py3-none-any.whl 3fd478f3250fbbbfd3b94fe1e985955737c145627498896a8a6bf81f4baf66c7 $pypi/d0/00/1e03a4989fa5795da308cd774f05b704ace555a70f9bf9d3be057b680bcf/python_docx-1.2.0-py3-none-any.whl"
  "pure/python_pptx-1.0.2-py3-none-any.whl 160838e0b8565a8b1f67947675886e9fea18aa5e795db7ae531606d68e785cba $pypi/d9/4f/00be2196329ebbff56ce564aa94efb0fbc828d00de250b1980de1a34ab49/python_pptx-1.0.2-py3-none-any.whl"
  "pure/openpyxl-3.1.5-py2.py3-none-any.whl 5282c12b107bffeef825f4617dc029afaf41d0ea60823bbb665ef3079dc79de2 $pypi/c0/da/977ded879c29cbd04de313843e76868e6e13408a94ed6b987245dc7c8506/openpyxl-3.1.5-py2.py3-none-any.whl"
  "pure/xlsxwriter-3.3.6-py3-none-any.whl 685797489e0a88470efa96c433ff463e0991edd136ca85f99811f549947efe0b $pypi/37/50/eb5f73b3291f1ef6a66b670e2f2dc3f091e419585ba3c0be7520c9ee50fc/xlsxwriter-3.3.6-py3-none-any.whl"
  "pure/et_xmlfile-2.0.0-py3-none-any.whl 7a91720bc756843502c3b7504c77b8fe44217c85c537d85037f0f536151b2caa $pypi/c1/8b/5fe2cc11fee489817272089c4203e679c63b570a5aaeb18d852ae3cbba6a/et_xmlfile-2.0.0-py3-none-any.whl"
  "pure/typing_extensions-4.16.0-py3-none-any.whl 481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8 $pypi/49/d3/b8441a820a491ddfc024b0b0cf0393375b75ea13866d9c66727e54c2fc80/typing_extensions-4.16.0-py3-none-any.whl"
  "pure/python_dateutil-4.0.0-py3-none-any.whl a5e246f79eb80475e691bf93862cead98decd8a498cf53ba0516fcdc0f50dc1c $pypi/2f/a9/52b89563d154433d79b51ed1eb4842bf7334cb2696891a7fe135618853d7/python_dateutil-4.0.0-py3-none-any.whl"
  "pure/tzdata-2026.6-py2.py3-none-any.whl 0a10eec6e13ef16b627fabed9a5f2ba61a62b1c67f327305f4e7e412a70b4aec $pypi/0a/66/9a06c2227fedfd4919f0eaaa8b94377d9730882a7e4f95823c9a331ab5e1/tzdata-2026.6-py2.py3-none-any.whl"
  "tools/pip-26.3.1-py3-none-any.whl 5a08f47025d7d2502ca1434017098ba9ad26ab253cbfde8065aa4accc0d22afb $pypi/81/58/267b69da183283de67d6f1567dca30b7725f556a5a96451a096e426097e4/pip-26.3.1-py3-none-any.whl"
  "tools/meson_python-0.22.1-py3-none-any.whl 258fde948cf45aab5df23fcc9e17a9050ee73d4e1002fe6cf86519f61c414778 $pypi/96/62/0c1cf20fe158b0e623e78acbf5fb6de5f1410a408f65f727e4090497627b/meson_python-0.22.1-py3-none-any.whl"
  "tools/meson-1.12.1-py3-none-any.whl 930bc7542cbd9f57009e182fd014eba48cf1a0180a7b9006d2d32d8f168d8b02 $pypi/57/99/36cd25f9598eef70db97577440a70a360af505f6f01c2338a18d1556079c/meson-1.12.1-py3-none-any.whl"
  "tools/cython-3.3.2-cp315-cp315-macosx_11_0_arm64.whl bdf74fa39f5949de6004704684d721185535f754be6d18a7e5921c9bf04b1b86 $pypi/3b/50/6c725a7c179052a66815e90757eb75a730d95905d63df2cbcb180f9a9c18/cython-3.3.2-cp315-cp315-macosx_11_0_arm64.whl"
  "tools/ninja-1.13.2-py3-none-macosx_10_9_universal2.whl fd82e26c0706ad4ab88e5fdd26f3fab0a987a90f810160f6c322e752c6af298b $pypi/b5/b8/90a9518f2264637084d6199bc20c2f3fb97fefc4c474d277720150c3bd6d/ninja-1.13.2-py3-none-macosx_10_9_universal2.whl"
  "tools/pyproject_metadata-0.12.1-py3-none-any.whl f7162d580a96386a8eb096da06215f981f547d1490f03055ef99e323bc2da427 $pypi/b9/8e/d883718e872abc214ba053f60f7e6edc2abd5ffbd1544beb01a9c92ddd3c/pyproject_metadata-0.12.1-py3-none-any.whl"
  "tools/packaging-26.4-py3-none-any.whl 81383611a09c1bc0b08b76e0fd5829d7c6824c65b27a6aee339da133f4233ea2 $pypi/ba/7b/5504f91c9c2733f693d7759e50ede5d27119d4da7e5836c46d3b5ff81d56/packaging-26.4-py3-none-any.whl"
  "tools/setuptools-84.2.1-py3-none-any.whl ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2 $pypi/ef/55/6dc6d6bb953bdfc52519a0059592c52b6e3b8ad51cf8256dffceb55b0610/setuptools-84.2.1-py3-none-any.whl"
  "tools/versioneer-0.30-py3-none-any.whl 9397182f741c16a96a769a92ff2b814cb08398f9612c3d1ff652df223b7bd9e5 $pypi/be/37/7563b065fc1d092fa3bd9e0adc86c35f8430262289878f5864b1889dd8e9/versioneer-0.30-py3-none-any.whl"
  "tools/numpy-2.5.5-cp315-cp315-macosx_14_0_arm64.whl d0c7c0dfabdcb7cde080b7c9ef301c7533e90110198b39965141a903c7dddcf8 $pypi/84/b7/de9e6d1ffbc33cc7bcf452c7924a7953daaf06bde559b73ebef93b7f85c6/numpy-2.5.5-cp315-cp315-macosx_14_0_arm64.whl"
)

[ -d "$xcframework" ] || { echo "python-packages: $xcframework is missing, run scripts/fetch-python.sh first" >&2; exit 1; }
"$python" -c 'import sys; sys.exit(sys.version_info[:2] != (3, 15))' 2>/dev/null \
  || { echo "python-packages: building needs a Python 3.15 on this Mac (set PYTHON)" >&2; exit 1; }
python="$(command -v "$python")"

for entry in "${files[@]}"; do
  read -r name sha256 url <<<"$entry"
  file="$downloads/$name"
  mkdir -p "$(dirname "$file")"
  if [ ! -f "$file" ]; then
    curl -fsSL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  echo "$sha256  $file" | shasum -a 256 -c --status - || { echo "python-packages: sha256 mismatch: $file" >&2; exit 1; }
done

rm -rf "$work"
mkdir -p "$work/tools"

# Turns a macOS venv into one that answers as iOS: sysconfig from the
# xcframework slice (prefix and -F pointing at it, minimum iOS version raised to
# the app's), and a .pth that patches sys, platform and sysconfig at start-up.
cat >"$work/tools/cross_venv.py" <<'EOF'
import ast, json, pathlib, pprint, re, sys

site, slice_dir, multiarch, target = sys.argv[1:]
site, slice_dir = pathlib.Path(site), pathlib.Path(slice_dir)
arch, sdk = multiarch.split("-")
stdlib = slice_dir / f"lib-{arch}" / "python3.15"
name = f"_sysconfigdata__ios_{multiarch}"
module = ast.parse((stdlib / f"{name}.py").read_text())
values = next(ast.literal_eval(node.value) for node in module.body
              if isinstance(node, ast.Assign) and node.targets[0].id == "build_time_vars")

prefix = values["prefix"]
def localise(value):
    if not isinstance(value, str):
        return value
    value = value.replace(prefix, str(slice_dir)).replace("-F .", f"-F {slice_dir}")
    return re.sub(r"(-mios(?:-simulator)?-version-min=)[0-9.]+", rf"\g<1>{target}", value)
values = {key: localise(value) for key, value in values.items()}
values["IPHONEOS_DEPLOYMENT_TARGET"] = target

with open(site / f"{name}.py", "w") as f:
    f.write("build_time_vars = ")
    pprint.pprint(values, stream=f, compact=True)
(site / f"_sysconfig_vars__ios_{multiarch}.json").write_text(json.dumps(values, indent=2))
(site / "_cross_ios.py").write_text(f'''\
# This venv builds for iOS ({multiarch}): scripts/build-python-packages.sh.
import platform, subprocess, sys, sysconfig

sys.cross_compiling = True
sys.platform = "ios"
sys.implementation._multiarch = {multiarch!r}
sys.base_prefix = sys.base_exec_prefix = {str(slice_dir)!r}
subprocess._can_fork_exec = True

platform.system = lambda: "iOS"
platform.uname = lambda: platform.uname_result(
    system="iOS", node="build", release={target!r}, version="", machine="arm64")
platform.ios_ver = lambda system="", release="", model="", is_simulator=False: platform.IOSVersionInfo(
    system or "iOS", release or {target!r}, model or {sdk!r}, {sdk == "iphonesimulator"})
sysconfig.get_platform = lambda: "ios-{target}-{multiarch}"
sysconfig._get_sysconfigdata_name = lambda: {name!r}
sysconfig._BASE_PREFIX = sys.base_prefix
sysconfig._BASE_EXEC_PREFIX = sys.base_exec_prefix
sysconfig._init_config_vars()
''')
(site / "_cross_ios.pth").write_text("import _cross_ios\n")
EOF

# Every requirement of every installed distribution, as markers evaluate on
# iOS (run in the cross venv), must be met by another installed distribution.
cat >"$work/tools/check_requirements.py" <<'EOF'
import sys
from importlib.metadata import distributions
from packaging.requirements import Requirement
from packaging.utils import canonicalize_name

found = {canonicalize_name(d.metadata["Name"]): d for d in distributions(path=[sys.argv[1]])}
problems = []
for name, dist in sorted(found.items()):
    for line in dist.requires or []:
        req = Requirement(line)
        if req.marker and not req.marker.evaluate({"extra": ""}):
            continue
        have = found.get(canonicalize_name(req.name))
        if have is None or not req.specifier.contains(have.version, prereleases=True):
            problems.append(f"{name} {dist.version} needs {line}, has {have.version if have else 'nothing'}")
print("\n".join(problems) or f"requirements met ({sys.platform}): " + ", ".join(
    f"{n} {d.version}" for n, d in sorted(found.items())))
sys.exit(bool(problems))
EOF

# Drops what only serves the packages' own tests, pip's console scripts (their
# #! names the build venv) and direct_url.json (the wheel's path here: pip would
# list the packages as installed from this machine's files), takes the build
# directory out of numpy's record of its build configuration, then rewrites
# each RECORD to what is there.
cat >"$work/tools/finish.py" <<'EOF'
import base64, csv, hashlib, pathlib, shutil, sys

site, work = pathlib.Path(sys.argv[1]), sys.argv[2]
config = site / "numpy" / "__config__.py"
config.write_text(config.read_text().replace(work, "/build"))
shutil.rmtree(site / "bin", ignore_errors=True)
for direct_url in site.glob("*.dist-info/direct_url.json"):
    direct_url.unlink()
for package in ("numpy", "pandas"):
    for tests in sorted((site / package).rglob("tests")):
        if tests.is_dir():
            shutil.rmtree(tests)
    (site / package / "conftest.py").unlink(missing_ok=True)
for module in ("_multiarray_tests", "_umath_tests", "_rational_tests", "_struct_ufunc_tests",
               "_operand_flag_tests", "_simd"):
    for so in (site / "numpy" / "_core").glob(f"{module}.*.so"):
        so.unlink()

for record in site.glob("*.dist-info/RECORD"):
    rows = []
    for path, *_ in csv.reader(record.read_text().splitlines()):
        file = site / path
        if file == record:
            rows.append((path, "", ""))
        elif file.is_file():
            data = file.read_bytes()
            digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
            rows.append((path, f"sha256={digest}", str(len(data))))
    with open(record, "w", newline="") as f:
        csv.writer(f, lineterminator="\n").writerows(rows)
EOF

started=$SECONDS
for sdk in iphoneos iphonesimulator; do
  case "$sdk" in
    iphoneos) slice=ios-arm64 platform=IOS clang=arm64-apple-ios ;;
    iphonesimulator) slice=ios-arm64_x86_64-simulator platform=IOSSIMULATOR clang=arm64-apple-ios-simulator ;;
  esac
  sdk_started=$SECONDS
  base="$work/$sdk"
  venv="$base/venv"
  src="$base/src"
  deps="$base/deps"
  wheels="$base/wheels"
  logs="$base/logs"
  mkdir -p "$src" "$deps" "$wheels" "$logs"
  bin="$xcframework/$slice/bin"

  # Build with a clean environment, the xcframework's clang wrappers and the
  # venv's tools first, and nothing from Homebrew that could leak macOS
  # libraries or headers into an iOS build.
  run() {
    env -i HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 \
      PATH="$bin:$venv/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
      IPHONEOS_DEPLOYMENT_TARGET="$target" \
      PIP_NO_INDEX=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_INPUT=1 \
      "$@"
  }
  failed() { tail -40 "$1" >&2; echo "python-packages ($sdk): failed, see $1" >&2; exit 1; }
  # Keep this machine's paths out of the binaries' strings and debug info.
  prefix_map="-ffile-prefix-map=$work/=/"

  echo "python-packages ($sdk): build environment"
  "$python" -m venv --without-pip "$venv"
  {
    pip_wheel="$downloads/tools/pip-26.3.1-py3-none-any.whl"
    run python "$pip_wheel/pip" install --no-index "$pip_wheel" &&
      run python -m pip install --only-binary :all: --find-links "$downloads/tools" "${tools[@]}"
  } >"$logs/venv.log" 2>&1 || failed "$logs/venv.log"
  site="$("$venv/bin/python" -I -c 'import sysconfig; print(sysconfig.get_path("purelib"))')"
  "$python" -I "$work/tools/cross_venv.py" "$site" "$xcframework/$slice" "arm64-$sdk" "$target"
  [ "$(run python -c 'import sys, sysconfig; print(sys.platform, sysconfig.get_platform())')" = "ios ios-$target-arm64-$sdk" ] \
    || { echo "python-packages ($sdk): the venv does not answer as iOS" >&2; exit 1; }
  # Merged after the cross file meson-python writes: the target's binaries do
  # not run here, and numpy cannot probe long double without running one.
  cat >"$base/cross.ini" <<EOF
[properties]
needs_exe_wrapper = true
longdouble_format = 'IEEE_DOUBLE_LE'

[built-in options]
c_args = ['$prefix_map']
cpp_args = ['$prefix_map']
EOF

  for archive in lxml-6.2.1.tar.gz numpy-2.5.5.tar.gz pandas-3.1.2.tar.gz libxml2-2.14.6.tar.xz libxslt-1.1.43.tar.xz; do
    tar xf "$downloads/sources/$archive" -C "$src"
  done
  patch -s -p1 -d "$src/libxml2-2.14.6" <"$downloads/sources/libxml2-2.14.6-backport1.patch"
  # numpy takes the iOS SDK's <endian.h> for glibc's. It is Carbon's Endian.h,
  # which brings MacTypes.h (nil, Boolean, ...) into everything that includes
  # numpy's headers, and pandas' C++ stops compiling. The macOS SDK has no such
  # header: on iOS, do as on macOS.
  sed -i '' "s/^if cc.has_header('endian.h')\$/if cc.has_header('endian.h') and host_machine.system() != 'ios'/" \
    "$src/numpy-2.5.5/numpy/_core/meson.build"
  grep -q "^if cc.has_header('endian.h') and host_machine.system() != 'ios'\$" "$src/numpy-2.5.5/numpy/_core/meson.build" \
    || { echo "python-packages: numpy's endian.h check has changed" >&2; exit 1; }
  patch -s -p1 -d "$src/libxslt-1.1.43" <"$downloads/sources/libxslt-1.1.43-backport1.patch"

  echo "python-packages ($sdk): libxml2, libxslt (static)"
  # --sysconfdir=/etc: libxml2's default XML catalog is file:///etc/xml/catalog,
  # not one in this build's prefix.
  autotools=(--build=aarch64-apple-darwin --host=aarch64-apple-ios --prefix="$deps"
    --enable-static --disable-shared --with-pic --disable-dependency-tracking --without-python)
  (
    cd "$src/libxml2-2.14.6" &&
    run env CC="$bin/$clang-clang" CFLAGS="-O2 $prefix_map" \
      ./configure "${autotools[@]}" --sysconfdir=/etc --with-iconv --with-zlib --without-lzma --without-icu &&
      run make -j "$jobs" install
  ) >"$logs/libxml2.log" 2>&1 || failed "$logs/libxml2.log"
  (
    cd "$src/libxslt-1.1.43" &&
    run env CC="$bin/$clang-clang" CFLAGS="-O2 $prefix_map" \
      ./configure "${autotools[@]}" --without-crypto --with-libxml-prefix="$deps" &&
      run make -j "$jobs" install
  ) >"$logs/libxslt.log" 2>&1 || failed "$logs/libxslt.log"
  if ls "$deps"/lib/*.dylib >/dev/null 2>&1; then echo "python-packages: shared libxml2/libxslt built" >&2; exit 1; fi

  echo "python-packages ($sdk): lxml"
  # lxml takes headers and -L from the *-config scripts; with only static
  # archives there, -lxml2 -lxslt -lexslt link them in. libxml2 needs iconv.
  run env WITH_XML2_CONFIG="$deps/bin/xml2-config" WITH_XSLT_CONFIG="$deps/bin/xslt-config" \
    CFLAGS="$prefix_map" LDFLAGS="-liconv -Wl,-dead_strip_dylibs" \
    python -m pip wheel --no-build-isolation --no-deps -w "$wheels" "$src/lxml-6.2.1" \
    >"$logs/lxml.log" 2>&1 || failed "$logs/lxml.log"

  echo "python-packages ($sdk): numpy"
  run python -m pip wheel --no-build-isolation --no-deps -w "$wheels" \
    -Cbuild-dir="$base/build/numpy" -Csetup-args=--cross-file="$base/cross.ini" \
    -Csetup-args=-Dblas=none -Csetup-args=-Dlapack=none -Csetup-args=-Dallow-noblas=true \
    "$src/numpy-2.5.5" >"$logs/numpy.log" 2>&1 || failed "$logs/numpy.log"
  # pandas finds numpy's headers by importing numpy, which in the build venv is
  # the macOS numpy of the same version: give it the iOS build's own headers,
  # so pandas compiles against the configuration it will run with.
  rm -rf "$site/numpy/_core/include"
  unzip -q "$wheels"/numpy-2.5.5-*.whl 'numpy/_core/include/*' -d "$site"

  echo "python-packages ($sdk): pandas"
  run python -m pip wheel --no-build-isolation --no-deps -w "$wheels" \
    -Cbuild-dir="$base/build/pandas" -Csetup-args=--cross-file="$base/cross.ini" \
    "$src/pandas-3.1.2" >"$logs/pandas.log" 2>&1 || failed "$logs/pandas.log"

  echo "python-packages ($sdk): site-packages"
  out="$dir/$sdk/site-packages"
  rm -rf "$dir/$sdk"
  mkdir -p "$out"
  run python -m pip install --no-deps --no-compile --target "$out" \
    "$wheels"/*.whl "$downloads/ios/pillow-13.0.0-cp315-cp315-ios_13_0_arm64_$sdk.whl" "$downloads"/pure/*.whl \
    >"$logs/install.log" 2>&1 || failed "$logs/install.log"
  # Ours only: pillow's are PyPI's as shipped.
  find "$out/lxml" "$out/numpy" "$out/pandas" -name '*.so' -exec xcrun strip -S -x {} +
  "$python" -I "$work/tools/finish.py" "$out" "$work"
  env -i PATH=/usr/bin:/bin "$python" -I -m compileall -q -j 0 -s "$out" "$out"

  run python -I "$work/tools/check_requirements.py" "$out"
  if grep -rl -e "$HOME" -e "$root" "$out" >"$logs/paths.txt"; then
    echo "python-packages ($sdk): this machine's paths left in:" >&2; cat "$logs/paths.txt" >&2; exit 1
  fi
  # Only the system's libraries and Python; built for this SDK, iOS 17 or older.
  count=0
  while IFS= read -r -d '' so; do
    count=$((count + 1))
    for lib in $(otool -l "$so" | awk '/cmd LC_(LOAD|LOAD_WEAK|REEXPORT|LAZY_LOAD)_DYLIB/ { getline; getline; print $2 }'); do
      case "$lib" in
        @rpath/Python.framework/Python | /usr/lib/libSystem.B.dylib | /usr/lib/libc++.1.dylib | /usr/lib/libz.1.dylib \
          | /usr/lib/libiconv.2.dylib | /usr/lib/libbz2.1.0.dylib) ;;
        *) echo "python-packages ($sdk): ${so#"$out/"} links $lib" >&2; exit 1 ;;
      esac
    done
    read -r built minos < <(vtool -show-build "$so" | awk '/ platform /{p=$2} / minos /{m=$2} END{print p, m}')
    if [ "$built" != "$platform" ] || [ "$(printf '%s\n%s\n' "$minos" "$target" | sort -V | tail -1)" != "$target" ]; then
      echo "python-packages ($sdk): ${so#"$out/"} is for $built $minos" >&2; exit 1
    fi
  done < <(find "$out" -name '*.so' -print0)
  echo "python-packages ($sdk): $count extension modules, $(du -sh "$out" | cut -f1) in $out ($((SECONDS - sdk_started))s)"
done
echo "python-packages: done in $((SECONDS - started))s"
