#!/bin/bash
# Run inside the allocated Mac build lock. No network, device, or simulator launch.
set -euo pipefail
initial=$PWD
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
volume=/Volumes/EditorReviewESEuLT
test "$(df -k "$volume" | awk 'END{print $NF}')" = "$volume"
test "$(df -k "$volume" | awk 'END{print $4}')" -gt 524288
export PATH="$HOME/.local/blood:$PATH"
blood --version | rg '^blood 0\.0\.29 '
work="$volume/blood-editor-0101"
mkdir -p "$work"
out=$(mktemp -d "$work/run.XXXXXX")
echo "Artifacts $out"
export BLOOD_JOBS=1 BLOOD_DB="$out/db" TMPDIR="$out/" XDG_CACHE_HOME="$work/cache"
export CLANG_MODULE_CACHE_PATH="$work/modules"
mkdir "$out/src"
cp "$here"/*.blood "$out/src/"
cd "$out/src"
blood check
blood lint
blood test
blood build --dev -o "$out/editorqa"
status=0
"$out/editorqa" <"$here/dial.txt" || status=$?
test "$status" = 2
status=0
echo 'REVIEW5 pass' | "$out/editorqa" || status=$?
test "$status" = 1
for report in "$@"; do
    [[ "$report" = /* ]] || report="$initial/$report"
    status=0
    "$out/editorqa" <"$report" || status=$?
    echo "$report status=$status"
    test "$status" = 0 || test "$status" = 2
done
swift=(xcrun swiftc -j 1 -module-cache-path "$work/modules" "$root/App/Sources/Editor/EditorSignal.swift" "$here/BridgeCheck.swift")
"${swift[@]}" -o "$out/fallback"
"$out/fallback"
for target in host ios-arm64 ios-sim-arm64; do
    dir="$out/$target"
    mkdir "$dir"
    args=()
    if [[ "$target" != host ]]; then args=(--target "$target"); fi
    blood build editorqa --emit staticlib --emit-header "$dir/editorqa.h" -o "$dir/libeditorqa.a" ${args[@]+"${args[@]}"}
    echo 'module BokkiEditorBlood { header "editorqa.h" export * }' >"$dir/module.modulemap"
    if [[ "$target" = host ]]; then
        "${swift[@]}" -D EDITOR_BLOOD_REQUIRED -I "$dir" "$dir/libeditorqa.a" -o "$out/native"
        "$out/native"
    else
        sdk=iphoneos
        triple=arm64-apple-ios18.0
        if [[ "$target" = ios-sim-arm64 ]]; then sdk=iphonesimulator; triple="$triple-simulator"; fi
        sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
        SDKROOT="$sysroot" "${swift[@]}" -sdk "$sysroot" -target "$triple" -D EDITOR_BLOOD_REQUIRED -I "$dir" "$dir/libeditorqa.a" -o "$dir/link-check"
    fi
done
