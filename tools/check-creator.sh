#!/bin/sh
# Run under the shared lock. Only the temporary executable and its own outputs are removed.
set -eu
cd "$(dirname "$0")/.."
base="${EDITOR_SCRATCH:-/Volumes/외장형HDD/dev-scratch/BOKKI-Editor}"
products="$base/dd-core/Build/Products/Debug"
work=$(mktemp -d "$base/creator.XXXXXX")
trap 'rm -f "$work/check" "$work/chart.mov" "$work/edit-0.mov" "$work/edit-1.mov" "$work/copy-0.mov" "$work/copy-1.mov"; rmdir "$work"' EXIT
xcrun swiftc -parse-as-library -j 1 -target arm64-apple-macos26.0 -I "$products" \
    -module-cache-path "$base/dd-core/ModuleCache.noindex" \
    "$products/BOKKICore.o" "$products/BokkiEncoderCore.o" \
    "$products/FinalierProjectFormatKit.o" "$products/FinalierPackageIO.o" \
    "../BOKKI Cam/ShotGuideCameraKit/Sources/CameraUI/BokkiCreatorLibrary.swift" \
    tools/check-creator.swift -o "$work/check"
"$work/check" "$@"
