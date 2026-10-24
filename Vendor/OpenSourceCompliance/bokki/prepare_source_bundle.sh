#!/usr/bin/env bash
# Builds the "corresponding source" archive that LGPL 2.1 section 6 asks for, for one release.
#
# What goes in: the verbatim FFmpeg source tarball (same bytes the bridge was built from, checked against the
# SHA-256 pinned in the build script), the bridge's own C source, the recipe that builds it, the exact configure
# flags, and the licence texts that ship inside the app. Nothing is compiled here — the archive is the source.
#
# Usage:
#   prepare_source_bundle.sh --marketing-version 1.0 --build-version 75 [--output FILE] [--ffmpeg-archive PATH]
#
# The output name is fixed by the offer URL in the app and on bokkiyaw.com:
#   https://bokkiyaw.com/products/editor/opensource/BOKKIEditor-<version>-<build>-Source.tar.xz
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
BRIDGE_DIR="$ROOT_DIR/Vendor/FFmpegLGPLDecodeBridge"
NOTICE_DIR="$ROOT_DIR/App/Sources/OpenSource"

FFMPEG_VERSION="8.1.1"
FFMPEG_SHA256="b6863adde98898f42602017462871b5f6333e65aec803fdd7a6308639c52edf3"
FFMPEG_URL="https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"

MARKETING_VERSION=""
BUILD_VERSION=""
OUTPUT_PATH=""
FFMPEG_ARCHIVE=""

usage() {
  cat >&2 <<EOF
Usage: $0 --marketing-version VERSION --build-version BUILD [--output FILE] [--ffmpeg-archive PATH]

  --ffmpeg-archive  the ffmpeg-${FFMPEG_VERSION}.tar.xz that was built (default:
                    build/ffmpeg-lgpl-decode-bridge/downloads/ffmpeg-${FFMPEG_VERSION}.tar.xz;
                    downloaded from $FFMPEG_URL when it is not there)
EOF
  exit 64
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --marketing-version) MARKETING_VERSION="${2:-}"; shift 2 ;;
    --build-version)     BUILD_VERSION="${2:-}";     shift 2 ;;
    --output)            OUTPUT_PATH="${2:-}";       shift 2 ;;
    --ffmpeg-archive)    FFMPEG_ARCHIVE="${2:-}";    shift 2 ;;
    *) usage ;;
  esac
done

[[ -n "$MARKETING_VERSION" && -n "$BUILD_VERSION" ]] || usage

STAGE_NAME="BOKKIEditor-${MARKETING_VERSION}-${BUILD_VERSION}-Source"
[[ -n "$OUTPUT_PATH" ]] || OUTPUT_PATH="$ROOT_DIR/build/opensource/${STAGE_NAME}.tar.xz"
[[ -n "$FFMPEG_ARCHIVE" ]] || FFMPEG_ARCHIVE="$ROOT_DIR/build/ffmpeg-lgpl-decode-bridge/downloads/ffmpeg-${FFMPEG_VERSION}.tar.xz"

require() { [[ -e "$1" ]] || { echo "missing: $1" >&2; exit 1; }; }
require "$BRIDGE_DIR/Sources/TaptionFFmpegDecodeBridge.c"
require "$BRIDGE_DIR/Sources/TaptionFFmpegDecodeBridge.h"
require "$BRIDGE_DIR/Sources/module.modulemap"
require "$BRIDGE_DIR/build_ffmpeg_lgpl_decode_bridge.sh"
require "$BRIDGE_DIR/FFMPEG_LGPL_DECODE_BRIDGE_BUILD.txt"
require "$NOTICE_DIR/LGPL-2.1.txt"
require "$NOTICE_DIR/LGPL-3.0.txt"
require "$NOTICE_DIR/FFmpeg-LGPL-Decode-Bridge.txt"

mkdir -p "$(dirname "$FFMPEG_ARCHIVE")"
if [[ ! -f "$FFMPEG_ARCHIVE" ]]; then
  echo "downloading $FFMPEG_URL" >&2
  curl -fL -o "$FFMPEG_ARCHIVE" "$FFMPEG_URL"
fi

actual_sha="$(shasum -a 256 "$FFMPEG_ARCHIVE" | awk '{print $1}')"
if [[ "$actual_sha" != "$FFMPEG_SHA256" ]]; then
  echo "FFmpeg archive does not match the pinned SHA-256 — this is not the source the app was built from." >&2
  echo "  expected: $FFMPEG_SHA256" >&2
  echo "  actual:   $actual_sha" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUTPUT_PATH")"
OUTPUT_PATH="$(cd "$(dirname "$OUTPUT_PATH")" && pwd -P)/$(basename "$OUTPUT_PATH")"

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bokki-source-bundle.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT
STAGE_DIR="$TEMP_DIR/$STAGE_NAME"
mkdir -p "$STAGE_DIR/bridge/Sources" "$STAGE_DIR/licenses"

cp "$FFMPEG_ARCHIVE" "$STAGE_DIR/ffmpeg-${FFMPEG_VERSION}.tar.xz"
cp "$BRIDGE_DIR/Sources/TaptionFFmpegDecodeBridge.c" "$STAGE_DIR/bridge/Sources/"
cp "$BRIDGE_DIR/Sources/TaptionFFmpegDecodeBridge.h" "$STAGE_DIR/bridge/Sources/"
cp "$BRIDGE_DIR/Sources/module.modulemap" "$STAGE_DIR/bridge/Sources/"
cp "$BRIDGE_DIR/build_ffmpeg_lgpl_decode_bridge.sh" "$STAGE_DIR/bridge/"
cp "$BRIDGE_DIR/FFMPEG_LGPL_DECODE_BRIDGE_BUILD.txt" "$STAGE_DIR/bridge/"
cp "$NOTICE_DIR/LGPL-2.1.txt" "$NOTICE_DIR/LGPL-3.0.txt" "$NOTICE_DIR/FFmpeg-LGPL-Decode-Bridge.txt" \
  "$STAGE_DIR/licenses/"

# The flags are pulled out of the build script rather than written twice, so the record cannot drift from the recipe.
{
  echo "FFmpeg ${FFMPEG_VERSION} — configure flags used for this release"
  echo "source: $FFMPEG_URL"
  echo "sha256: $FFMPEG_SHA256"
  echo
  sed -n '/^COMMON_CONFIGURE_FLAGS=(/,/^)/p' "$BRIDGE_DIR/build_ffmpeg_lgpl_decode_bridge.sh"
} >"$STAGE_DIR/CONFIGURE_FLAGS.txt"

xcode_version="$(xcodebuild -version 2>/dev/null | paste -sd ' ' - || echo 'not recorded')"
{
  echo "BOKKI Editor ${MARKETING_VERSION} (build ${BUILD_VERSION}) — corresponding source"
  echo
  echo "This archive is the source that produced the FFmpeg code inside that build of BOKKI Editor."
  echo "It is published to satisfy LGPL 2.1 section 6 for a statically linked library. It is offered to"
  echo "anyone who has the app, for as long as the app is distributed, at:"
  echo
  echo "  https://bokkiyaw.com/products/editor/opensource/${STAGE_NAME}.tar.xz"
  echo
  echo "Contents"
  echo "  ffmpeg-${FFMPEG_VERSION}.tar.xz   unmodified upstream release (SHA-256 ${FFMPEG_SHA256})"
  echo "  bridge/Sources/                   the C bridge BOKKI adds around FFmpeg (decode only)"
  echo "  bridge/build_ffmpeg_lgpl_decode_bridge.sh   the recipe that builds the bridge xcframework"
  echo "  bridge/FFMPEG_LGPL_DECODE_BRIDGE_BUILD.txt  policy: no GPL, no nonfree, no external libraries"
  echo "  CONFIGURE_FLAGS.txt               the configure flags for this release"
  echo "  licenses/                         LGPL 2.1 and 3.0, plus the notice the app shows"
  echo "  MANIFEST.txt, SHA256SUMS          what is here and what it hashes to"
  echo
  echo "How to rebuild the library"
  echo "  1. tar -xf ffmpeg-${FFMPEG_VERSION}.tar.xz"
  echo "  2. Run bridge/build_ffmpeg_lgpl_decode_bridge.sh from the repository root layout it expects"
  echo "     (it reads Vendor/FFmpegLGPLDecodeBridge and writes the xcframework back there)."
  echo "  3. Replace the library inside the app with the one you built; see the relink materials for the"
  echo "     object files and the link command of this release:"
  echo "     https://bokkiyaw.com/products/editor/opensource/BOKKIEditor-${MARKETING_VERSION}-${BUILD_VERSION}-RelinkMaterials.tar.xz"
  echo
  echo "FFmpeg is LGPL 2.1 or later. BOKKI does not modify FFmpeg; the bridge is BOKKI's own file and is"
  echo "included here for completeness. Recorded with ${xcode_version}."
} >"$STAGE_DIR/README.txt"

{
  echo "release: BOKKI Editor ${MARKETING_VERSION} (${BUILD_VERSION})"
  echo "bundle: com.bokki.editor"
  echo "component: FFmpeg ${FFMPEG_VERSION} (LGPL-2.1-or-later), statically linked, decode only"
  echo "ffmpeg-source-url: $FFMPEG_URL"
  echo "ffmpeg-source-sha256: $FFMPEG_SHA256"
  echo "ffmpeg-modified: no"
  echo "bridge-source: bridge/Sources (BOKKI original, included)"
  echo "relink-materials: BOKKIEditor-${MARKETING_VERSION}-${BUILD_VERSION}-RelinkMaterials.tar.xz"
  echo "offer-url: https://bokkiyaw.com/products/editor/opensource/"
  echo "xcode: $xcode_version"
} >"$STAGE_DIR/MANIFEST.txt"

(
  cd "$STAGE_DIR"
  find . -type f ! -name SHA256SUMS -print | LC_ALL=C sort | while read -r path; do
    shasum -a 256 "$path"
  done >SHA256SUMS
)

find "$STAGE_DIR" -exec touch -h -t 202610240000 {} +
rm -f "$OUTPUT_PATH"
(
  cd "$TEMP_DIR"
  COPYFILE_DISABLE=1 tar -cJf "$OUTPUT_PATH" "$STAGE_NAME"
)

echo "files=$(find "$STAGE_DIR" -type f | wc -l | tr -d ' ')"
echo "bytes=$(stat -f%z "$OUTPUT_PATH")"
shasum -a 256 "$OUTPUT_PATH"
