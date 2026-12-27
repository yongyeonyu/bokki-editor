#!/usr/bin/env bash
# Builds the relinking materials LGPL 2.1 section 6 asks for, for one release, and proves they work.
#
# Static linking means a user must be able to relink BOKKI against a modified FFmpeg. The minimum that makes
# that real is (a) BOKKI's own object files, (b) the exact link command, and (c) the SDK/toolchain it expects.
# This script collects (a) and (b) from one clean Release build, then *runs the collected command* and compares
# the result with the binary that build produced. If the two differ, the package is not shipped.
#
# Usage:
#   prepare_relink_materials.sh --marketing-version 1.0 --build-version 75 \
#       [--output FILE] [--derived-data DIR] [--skip-build]
#
# The output name is fixed by the offer URL:
#   https://bokkiyaw.com/products/editor/opensource/BOKKIEditor-<version>-<build>-RelinkMaterials.tar.xz
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"

MARKETING_VERSION=""
BUILD_VERSION=""
OUTPUT_PATH=""
DERIVED=""
SKIP_BUILD=0

usage() {
  cat >&2 <<EOF
Usage: $0 --marketing-version VERSION --build-version BUILD [--output FILE] [--derived-data DIR] [--skip-build]

  --derived-data  clean build destination (default: build/relink-dd), or existing build with --skip-build
  --skip-build    do not rebuild; use --derived-data as it is (its log must still hold the link command)
EOF
  exit 64
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --marketing-version) MARKETING_VERSION="${2:-}"; shift 2 ;;
    --build-version)     BUILD_VERSION="${2:-}";     shift 2 ;;
    --output)            OUTPUT_PATH="${2:-}";       shift 2 ;;
    --derived-data)      DERIVED="${2:-}";           shift 2 ;;
    --skip-build)        SKIP_BUILD=1;               shift ;;
    *) usage ;;
  esac
done

[[ "$MARKETING_VERSION" =~ ^[0-9]+(\.[0-9]+)*$ && "$BUILD_VERSION" =~ ^[0-9]+$ ]] || usage

STAGE_NAME="BOKKIEditor-${MARKETING_VERSION}-${BUILD_VERSION}-RelinkMaterials"
[[ -n "$OUTPUT_PATH" ]] || OUTPUT_PATH="$ROOT_DIR/build/opensource/${STAGE_NAME}.tar.xz"
[[ ! -e "$OUTPUT_PATH" && ! -L "$OUTPUT_PATH" ]] || {
  echo "preserving existing release materials: $OUTPUT_PATH (choose a new --output)" >&2
  exit 1
}
if [[ -z "$DERIVED" ]]; then
  DERIVED="$ROOT_DIR/build/relink-dd"
  if [[ "$SKIP_BUILD" -eq 0 ]]; then mkdir -p "$ROOT_DIR/build"; fi
fi
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  # Never delete caller-supplied data. Reserve the requested path on a first
  # build, and use a fresh sibling if an earlier build is still there.
  if [[ -d "$DERIVED" ]]; then
    DERIVED="$(mktemp -d "${DERIVED%/}.XXXXXX")"
  else
    mkdir "$DERIVED"
  fi
fi
DERIVED="$(cd "$DERIVED" && pwd -P)"

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bokki-relink.XXXXXX")"
PACKAGE_TEMP=""
trap 'rm -rf "$TEMP_DIR"; if [[ -n "$PACKAGE_TEMP" ]]; then rm -f "$PACKAGE_TEMP"; fi' EXIT

# ---------------------------------------------------------------- 1. one clean Release build

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "building Release into $DERIVED" >&2
  if ! xcodebuild build \
      -project "$ROOT_DIR/App/BOKKI.xcodeproj" \
      -scheme BOKKI \
      -configuration Release \
      -destination 'generic/platform=iOS' \
      -derivedDataPath "$DERIVED" \
      CODE_SIGNING_ALLOWED=NO \
      OTHER_SWIFT_FLAGS="-disable-sandbox" >"$TEMP_DIR/build.log" 2>&1; then
    tail -40 "$TEMP_DIR/build.log" >&2
    echo "the Release build failed — nothing was packaged" >&2
    exit 1
  fi
  grep -q '\*\* BUILD SUCCEEDED \*\*' "$TEMP_DIR/build.log" || {
    echo "no BUILD SUCCEEDED in the log — nothing was packaged" >&2
    exit 1
  }
fi

LINK_FILE_LIST="$(find "$DERIVED" -path '*BOKKI.build/Release-iphoneos/BOKKI.build/Objects-normal/arm64/BOKKI.LinkFileList' -print -quit)"
[[ -n "$LINK_FILE_LIST" && -f "$LINK_FILE_LIST" ]] || {
  echo "no BOKKI.LinkFileList under $DERIVED — is this a Release build for generic/platform=iOS?" >&2
  exit 1
}
OBJECT_DIR="$(dirname "$LINK_FILE_LIST")"
BUILT_BINARY="$DERIVED/Build/Products/Release-iphoneos/BOKKI.app/BOKKI"
[[ -f "$BUILT_BINARY" ]] || { echo "no built binary at $BUILT_BINARY" >&2; exit 1; }

# ---------------------------------------------------------------- 2. the link command, out of the build log

ACTIVITY_LOG="$(ls -t "$DERIVED"/Logs/Build/*.xcactivitylog 2>/dev/null | head -1 || true)"
[[ -n "$ACTIVITY_LOG" ]] || { echo "no build log under $DERIVED/Logs/Build" >&2; exit 1; }

if gzip -t "$ACTIVITY_LOG" 2>/dev/null; then
  gzip -dc "$ACTIVITY_LOG" >"$TEMP_DIR/activity.raw"
else
  cp "$ACTIVITY_LOG" "$TEMP_DIR/activity.raw"
fi

python3 - "$TEMP_DIR/activity.raw" "$TEMP_DIR/link-command.txt" <<'PY'
import sys

raw = open(sys.argv[1], "rb").read().decode("utf-8", "replace")
needle = "/BOKKI.app/BOKKI"
found = []
start = 0
while True:
    i = raw.find(needle, start)
    if i < 0:
        break
    start = i + 1
    j = raw.rfind("clang", 0, i)
    if j < 0:
        continue
    line = raw[j:i + len(needle)]
    # a compile step has no newline either, but only the link step names the app binary and a filelist
    if "\r" in line or "\n" in line:
        continue
    if "-filelist" not in line or "-lTaptionFFmpegDecodeBridge" not in line:
        continue
    found.append(line)

if not found:
    sys.exit("the build log holds no link command — the build was incremental; rebuild from a clean derived data")

command = max(found, key=len)
open(sys.argv[2], "w").write(command + "\n")
PY

# ---------------------------------------------------------------- 3. normalise it, drop what a relinker must not need

python3 - "$TEMP_DIR/link-command.txt" "$TEMP_DIR/LINK_COMMAND.sh" "$OBJECT_DIR" "$BUILT_BINARY" <<'PY'
import os, shlex, sys

raw, out_path, object_dir, built_binary = sys.argv[1:5]
command = open(raw).read().strip()
tokens = shlex.split(command)

derived = object_dir
for marker in ("/Build/Intermediates.noindex/", "/Build/Products/"):
    if marker in derived:
        derived = derived.split(marker)[0]
        break

result, skip = [], 0

SUFFIXES = (
    ("/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos", "EAGER_LINKING_TBDS_DIR"),
    ("/Build/Products/Release-iphoneos/PackageFrameworks", "PACKAGE_FRAMEWORKS_DIR"),
    ("/Build/Products/Release-iphoneos", "BUILD_PRODUCTS_DIR"),
)


def map_path(token):
    """A build directory behind a -L/-F prefix, or nothing. The prefix stays; the directory becomes a variable."""
    for suffix, var in SUFFIXES:
        marker = derived + suffix
        if token.endswith(marker):
            return token[:-len(marker)] + '"${' + var + '}"'
    return None


for index, token in enumerate(tokens):
    if skip:
        skip -= 1
        continue
    # -add_ast_path stays: it is part of what the shipped binary contains, and the module is shipped with it
    if token.endswith("/BOKKI.swiftmodule"):
        result.append('"${RELINK_ROOT}/BOKKI.swiftmodule"')
    elif index == 0 and token == "clang":
        result.append('"${TOOLCHAIN_CLANG}"')
    elif token == "-isysroot" and index + 1 < len(tokens):
        result += ["-isysroot", '"${SDKROOT}"']
        skip = 1
    elif token == "-filelist" and index + 1 < len(tokens):
        result += ["-filelist", '"${RELINK_ROOT}/BOKKI.LinkFileList"']
        skip = 1
    elif token == "-o" and index + 1 < len(tokens):
        result += ["-o", '"${OUTPUT_EXECUTABLE}"']
        skip = 1
    elif token.endswith("/BOKKI_lto.o"):
        result.append('"${RELINK_WORK_DIR}/BOKKI_lto.o"')
    elif token.endswith("/BOKKI_dependency_info.dat"):
        result.append('"${RELINK_WORK_DIR}/BOKKI_dependency_info.dat"')
    elif map_path(token) is not None:
        # -L and -F keep their prefix; only the directory behind it becomes a variable
        result.append(map_path(token))
    elif token.startswith(derived + "/"):
        sys.exit(f"unhandled build path in the link command: {token}")
    elif token.startswith("/Users/"):
        sys.exit(f"user-specific path in the link command: {token}")
    else:
        result.append(shlex.quote(token))

header = """#!/usr/bin/env bash
# Relinks BOKKI Editor against a rebuilt FFmpeg bridge.
#
#   RELINK_ROOT           this directory (extracted RelinkMaterials)
#   BUILD_PRODUCTS_DIR    holds libTaptionFFmpegDecodeBridge.a (built from the Source bundle) and
#                         the package frameworks; defaults are derived below
#   OUTPUT_EXECUTABLE     where to write the binary (default: RELINK_WORK_DIR/BOKKI)
#
# The result is unsigned. Signing and installing need your own Apple identity and provisioning profile.
set -euo pipefail
: "${RELINK_ROOT:?set RELINK_ROOT to the extracted RelinkMaterials directory}"
: "${BUILD_PRODUCTS_DIR:?set BUILD_PRODUCTS_DIR to the directory holding libTaptionFFmpegDecodeBridge.a}"
PACKAGE_FRAMEWORKS_DIR="${PACKAGE_FRAMEWORKS_DIR:-${BUILD_PRODUCTS_DIR}/PackageFrameworks}"
EAGER_LINKING_TBDS_DIR="${EAGER_LINKING_TBDS_DIR:-${BUILD_PRODUCTS_DIR}}"
RELINK_WORK_DIR="${RELINK_WORK_DIR:-${RELINK_ROOT}/RelinkWork}"
OUTPUT_EXECUTABLE="${OUTPUT_EXECUTABLE:-${RELINK_WORK_DIR}/BOKKI}"
TOOLCHAIN_CLANG="${TOOLCHAIN_CLANG:-$(xcrun --sdk iphoneos --find clang)}"
SDKROOT="${SDKROOT:-$(xcrun --sdk iphoneos --show-sdk-path)}"
mkdir -p "${RELINK_WORK_DIR}"
cd "${RELINK_ROOT}"

"""
body = " \\\n  ".join(result)
open(out_path, "w").write(header + body + "\n")
os.chmod(out_path, 0o755)
PY

grep -Fq '/Users/' "$TEMP_DIR/LINK_COMMAND.sh" && {
  echo "the normalised link command still holds a user path — refusing to package" >&2
  exit 1
}

# ---------------------------------------------------------------- 4. objects, in link order

APP_OBJECTS="$TEMP_DIR/AppObjects"
mkdir -p "$APP_OBJECTS"
: >"$TEMP_DIR/BOKKI.LinkFileList"
object_count=0
while IFS= read -r object_path || [[ -n "$object_path" ]]; do
  [[ "$object_path" == *.o ]] || { echo "not an object in the link file list: $object_path" >&2; exit 1; }
  [[ -f "$object_path" ]] || { echo "missing object: $object_path" >&2; exit 1; }
  file "$object_path" | grep -q 'Mach-O' || { echo "not a Mach-O object: $object_path" >&2; exit 1; }
  name="$(basename "$object_path")"
  [[ ! -e "$APP_OBJECTS/$name" ]] || { echo "two objects share the name $name" >&2; exit 1; }
  cp "$object_path" "$APP_OBJECTS/$name"
  printf 'AppObjects/%s\n' "$name" >>"$TEMP_DIR/BOKKI.LinkFileList"
  object_count=$((object_count + 1))
done <"$LINK_FILE_LIST"

[[ "$object_count" -gt 0 ]] || { echo "no objects were collected" >&2; exit 1; }

# the link command embeds the Swift AST (-add_ast_path); without this file the relink is not the same binary
SWIFTMODULE="$OBJECT_DIR/BOKKI.swiftmodule"
[[ -f "$SWIFTMODULE" ]] || { echo "no BOKKI.swiftmodule next to the objects" >&2; exit 1; }
cp "$SWIFTMODULE" "$TEMP_DIR/BOKKI.swiftmodule"   # the verification run reads it from RELINK_ROOT

# ---------------------------------------------------------------- 5. prove it

# 5a. The packaged command, run against the build's own object directory, has to reproduce the build exactly.
#     That is the check that says the command is the shipped one and these objects are its inputs.
export BUILD_PRODUCTS_DIR="$DERIVED/Build/Products/Release-iphoneos"
mkdir -p "$TEMP_DIR/verify"
RELINK_ROOT="$OBJECT_DIR" OUTPUT_EXECUTABLE="$TEMP_DIR/verify/BOKKI" \
  bash "$TEMP_DIR/LINK_COMMAND.sh" >"$TEMP_DIR/verify.log" 2>&1 || {
  tail -20 "$TEMP_DIR/verify.log" >&2
  echo "the collected link command did not run — refusing to package" >&2
  exit 1
}
[[ -f "$TEMP_DIR/verify/BOKKI" ]] || { echo "the relink produced no binary" >&2; exit 1; }

built_sha="$(shasum -a 256 "$BUILT_BINARY" | awk '{print $1}')"
relinked_sha="$(shasum -a 256 "$TEMP_DIR/verify/BOKKI" | awk '{print $1}')"

# ld derives LC_UUID from the output path, so a link into a different file always carries a different UUID and
# nothing else. Zero that one load command in both and the two binaries have to be the same bytes.
normalised_sha="$(python3 - "$BUILT_BINARY" "$TEMP_DIR/verify/BOKKI" <<'PY'
import hashlib
import struct
import sys


def without_uuid(path):
    data = bytearray(open(path, "rb").read())
    if len(data) < 32 or struct.unpack_from("<I", data, 0)[0] != 0xFEEDFACF:
        sys.exit(f"not a 64-bit little-endian Mach-O: {path}")
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        if size == 0:
            sys.exit(f"zero-sized load command in {path}")
        if cmd == 0x1B:  # LC_UUID
            data[offset + 8:offset + 24] = b"\x00" * 16
        offset += size
    return bytes(data)


a = without_uuid(sys.argv[1])
b = without_uuid(sys.argv[2])
if len(a) != len(b):
    sys.exit(f"the relinked binary has {len(b)} bytes, the build's has {len(a)}")
for index, (x, y) in enumerate(zip(a, b)):
    if x != y:
        sys.exit(f"the relinked binary differs from the build's at byte {index} (LC_UUID already zeroed)")
print(hashlib.sha256(a).hexdigest())
PY
)" || { echo "the relinked binary is not the shipped one — refusing to package" >&2; exit 1; }

if [[ "$built_sha" == "$relinked_sha" ]]; then
  match_note="byte-identical to the shipped executable (SHA-256 ${built_sha})"
else
  match_note="identical except LC_UUID, which ld derives from the output path (both zeroed: ${normalised_sha})"
fi

# 5b. And it has to work from the extracted package too, where the module is read from a different directory.
#     That path is recorded in the debug AST the link embeds, so this binary is not byte-identical — the point
#     of the run is that nothing else is missing.
mkdir -p "$TEMP_DIR/relinked"
RELINK_ROOT="$TEMP_DIR" OUTPUT_EXECUTABLE="$TEMP_DIR/relinked/BOKKI" \
  bash "$TEMP_DIR/LINK_COMMAND.sh" >"$TEMP_DIR/relinked.log" 2>&1 || {
  tail -20 "$TEMP_DIR/relinked.log" >&2
  echo "the package does not relink on its own — refusing to package" >&2
  exit 1
}
[[ -f "$TEMP_DIR/relinked/BOKKI" ]] || { echo "the package relink produced no binary" >&2; exit 1; }

# ---------------------------------------------------------------- 6. package

mkdir -p "$(dirname "$OUTPUT_PATH")"
OUTPUT_PATH="$(cd "$(dirname "$OUTPUT_PATH")" && pwd -P)/$(basename "$OUTPUT_PATH")"
STAGE_DIR="$TEMP_DIR/$STAGE_NAME"
mkdir -p "$STAGE_DIR"
mv "$APP_OBJECTS" "$STAGE_DIR/AppObjects"
mv "$TEMP_DIR/BOKKI.LinkFileList" "$TEMP_DIR/LINK_COMMAND.sh" "$STAGE_DIR/"
cp "$SWIFTMODULE" "$STAGE_DIR/BOKKI.swiftmodule"

xcode_version="$(xcodebuild -version 2>/dev/null | paste -sd ' ' - || echo 'not recorded')"
sdk_version="$(xcrun --sdk iphoneos --show-sdk-platform-version 2>/dev/null || echo 'not recorded')"
target_line="$(grep -o -- '-target [a-z0-9_-]*apple-ios[0-9.]*' "$TEMP_DIR/link-command.txt" | head -1 || true)"
# the deployment target the link really used (e.g. "-target arm64-apple-ios18.0" -> 18.0), not a constant
minimum_os="${target_line##*apple-ios}"
[ -n "$minimum_os" ] && [ "$minimum_os" != "$target_line" ] || minimum_os="unknown"
git_commit="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'not recorded')"

cat >"$STAGE_DIR/RELINK_README.txt" <<EOF
BOKKI Editor ${MARKETING_VERSION} (${BUILD_VERSION}) — relinking materials

What this is
  BOKKI's own object files and the exact link command for this release, so that a modified
  FFmpeg can be relinked into the app. FFmpeg is statically linked and licensed under
  LGPL 2.1 or later; section 6 requires both the corresponding source and the ability to relink.

What is not here
  The FFmpeg library itself. Build it from the matching source bundle
  (BOKKIEditor-${MARKETING_VERSION}-${BUILD_VERSION}-Source.tar.xz), which contains the exact
  upstream tarball, the bridge source and the configure flags. Then:

    RELINK_ROOT=<this directory> \\
    BUILD_PRODUCTS_DIR=<directory holding your libTaptionFFmpegDecodeBridge.a> \\
    bash LINK_COMMAND.sh

  The result is an unsigned arm64 Mach-O executable. Signing and installing it need your own
  Apple identity and provisioning profile; nothing here bypasses code signing.

Contents
  AppObjects/            ${object_count} object files, in link order
  BOKKI.LinkFileList     the object list the linker reads
  BOKKI.swiftmodule      the Swift module the link command embeds (-add_ast_path)
  LINK_COMMAND.sh        the normalised link command (paths are variables, not one machine's)
  relink-metadata.json   what was captured and with which tools
  SHA256SUMS             every file above

Provenance and the two checks made while packaging
  Built from commit ${git_commit} with ${xcode_version}, iPhoneOS SDK ${sdk_version},
  ${target_line:-arm64}.
  1. LINK_COMMAND.sh was run against the build's own object directory, and the binary it wrote
     was compared with the shipped BOKKI executable: ${match_note}.
  2. It was then run a second time from this package's own layout, to show that nothing in the
     set depends on the machine that produced it. That binary is not byte-identical: the link
     embeds a debug AST (-add_ast_path) that records where BOKKI.swiftmodule was read from.
EOF

cat >"$STAGE_DIR/relink-metadata.json" <<EOF
{
  "schemaVersion": 1,
  "technicalStatus": "technical-relink-materials",
  "bundleIdentifier": "com.bokki.editor",
  "marketingVersion": "${MARKETING_VERSION}",
  "buildVersion": "${BUILD_VERSION}",
  "architecture": "arm64",
  "minimumOS": "${minimum_os}",
  "objectCount": ${object_count},
  "xcodeVersion": "${xcode_version}",
  "sdkPlatformVersion": "${sdk_version}",
  "gitCommit": "${git_commit}",
  "builtBinarySha256": "${built_sha}",
  "relinkedBinarySha256": "${relinked_sha}",
  "uuidNormalisedSha256": "${normalised_sha}",
  "relinkedBinaryMatchesBuild": true,
  "matchesBuild": "${match_note}"
}
EOF

(
  cd "$STAGE_DIR"
  find . -type f ! -name SHA256SUMS -print | LC_ALL=C sort | while read -r path; do
    shasum -a 256 "$path"
  done >SHA256SUMS
)

find "$STAGE_DIR" -exec touch -h -t 202610240000 {} +
PACKAGE_TEMP="$(mktemp "$(dirname "$OUTPUT_PATH")/.bokki-relink.XXXXXX")"
(
  cd "$TEMP_DIR"
  COPYFILE_DISABLE=1 tar -cJf "$PACKAGE_TEMP" "$STAGE_NAME"
)
tar -tJf "$PACKAGE_TEMP" >/dev/null
[[ ! -d "$OUTPUT_PATH" ]] || exit 1
mv -n "$PACKAGE_TEMP" "$OUTPUT_PATH"
[[ ! -e "$PACKAGE_TEMP" && -f "$OUTPUT_PATH" ]] || { echo "release path already taken" >&2; exit 1; }
PACKAGE_TEMP=""

echo "objectCount=$object_count"
echo "relinkedBinaryMatchesBuild=true (uuid-normalised $normalised_sha)"
echo "bytes=$(stat -f%z "$OUTPUT_PATH")"
shasum -a 256 "$OUTPUT_PATH"
