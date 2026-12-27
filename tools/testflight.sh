#!/bin/bash
# Build BOKKI, upload it to TestFlight, and prove it landed.
#
#   tools/testflight.sh              normal release: bump, archive, export, upload, wait for VALID
#   tools/testflight.sh --check      credentials + tooling only, nothing is built
#   tools/testflight.sh --prepare-only   archive the working tree and export locally, never upload or commit
#   tools/testflight.sh --upload-prepared PATH --build N   upload that exact local export without rebuilding
#   tools/testflight.sh --build 80   force a build number
#   tools/testflight.sh --allow-dirty    build with uncommitted changes (they are named in the report)
#
# Why this script exists instead of four commands in a doc: the build number has to be the one
# App Store Connect does not have yet (a reused number is a 409), the archive step reports failure
# in its exit code even when it succeeded (sandbox stderr), and "uploaded" is not "usable" — the
# build is only real once its processingState is VALID.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
ROOT=$(pwd)
APP_DIR="$ROOT/App"
GEN="$APP_DIR/generate_xcodeproj.py"
ASC="$ROOT/tools/asc.py"

CHECK_ONLY=0
PREPARE_ONLY=0
PREPARED_IPA=""
ALLOW_DIRTY=0
DO_COMMIT=1
DO_PUSH=0
SKIP_WAIT=0
FORCED_BUILD=""
WAIT_TIMEOUT=900

while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK_ONLY=1 ;;
    --prepare-only) PREPARE_ONLY=1 ;;
    --upload-prepared)
      shift
      [[ "${1:-}" == /*.ipa && -f "$1" ]] || exit 64
      PREPARED_IPA="$1" ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --no-commit) DO_COMMIT=0 ;;
    --push) DO_PUSH=1 ;;
    --skip-wait) SKIP_WAIT=1 ;;
    --build) shift; FORCED_BUILD="${1:-}"; [[ "$FORCED_BUILD" =~ ^[1-9][0-9]*$ ]] || exit 64 ;;
    --timeout) shift; WAIT_TIMEOUT="${1:-}"; [[ "$WAIT_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || exit 64 ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
  shift
done
if [ -n "$PREPARED_IPA" ]; then
  [[ "$PREPARE_ONLY" == 0 && -n "$FORCED_BUILD" && "$DO_PUSH" == 0 ]] || exit 64
  DO_COMMIT=0
fi

STAMP=$(date +%Y%m%d-%H%M%S)
# Archive, derived data, IPA and logs go here. BOKKI_BUILD_ROOT points it off the Mac's disk (the external drive).
OUT=${BOKKI_BUILD_ROOT:-$ROOT/build}
mkdir -p "$OUT/testflight" || exit 1
LOGS=$(mktemp -d "$OUT/testflight/$STAMP.XXXXXX") || exit 1
SUMMARY="$LOGS/summary.txt"
: > "$SUMMARY"

say()  { printf '%s\n' "$*" | tee -a "$SUMMARY"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$*" | tee -a "$SUMMARY"; }
fail() { printf '\033[31mFAIL\033[0m %s\n' "$*" | tee -a "$SUMMARY"; exit 1; }
ok()   { printf '\033[32mok\033[0m   %s\n' "$*" | tee -a "$SUMMARY"; }

# xcodebuild's exit code is not trustworthy here (sandbox stderr makes a good build look failed),
# so a step passes when its success marker is in the log.
run_marked() {
  local marker="$1" log="$2"; shift 2
  "$@" >"$log" 2>&1
  if grep -qF "$marker" "$log"; then
    ok "$marker"
    return 0
  fi
  printf '\033[31mFAIL\033[0m %s not in %s\n' "$marker" "$log" | tee -a "$SUMMARY"
  grep -E "error:|The following build commands failed|FAILED" "$log" | head -20 | tee -a "$SUMMARY"
  return 1
}

step "1/7  credentials"
[ -x "$ASC" ] || fail "tools/asc.py is missing or not executable"
AUTH=$("$ASC" auth 2>&1) || fail "App Store Connect authentication or build lookup failed"
LATEST=$(printf '%s\n' "$AUTH" | sed -n 's/^latest build on ASC: //p')
[ "$LATEST" != none ] || LATEST=0
[[ "$LATEST" =~ ^[0-9]+$ ]] || fail "could not determine latest build on App Store Connect"
ok "key/issuer answer, latest build on App Store Connect: $LATEST"

if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Distribution"; then
  fail "no 'Apple Distribution' identity in the keychain — the export step would fail"
fi
ok "Apple Distribution identity present"

command -v xcodebuild >/dev/null || fail "xcodebuild not found"
ok "$(xcodebuild -version | head -1)"

TEAM=$(python3 - "$GEN" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'"DEVELOPMENT_TEAM":\s*"([A-Z0-9]+)"', s)
print(m.group(1) if m else "")
PY
)
[ -n "$TEAM" ] || fail "could not read DEVELOPMENT_TEAM from $GEN"
ok "team $TEAM (from generate_xcodeproj.py)"

if [ "$CHECK_ONLY" = 1 ]; then
  step "check only — nothing was built"
  say "would build the next number ($((LATEST + 1)) or the one in the generator, whichever is higher)"
  exit 0
fi

step "2/7  working tree"
DIRTY=$(git status --porcelain | sed '/^?? build\//d') || fail "cannot read working tree status"
if [ -n "$DIRTY" ]; then
  say "$DIRTY" | head -30
  if [ "$ALLOW_DIRTY" = 0 ] && [ "$PREPARE_ONLY" = 0 ]; then
    fail "uncommitted changes — commit them, or pass --allow-dirty (the build then carries no commit id)"
  fi
  printf '\033[33mwarn\033[0m building with uncommitted changes\n' | tee -a "$SUMMARY"
  HEAD_SHA="$(git rev-parse --short HEAD)-dirty"
else
  HEAD_SHA=$(git rev-parse --short HEAD)
  ok "clean at $HEAD_SHA"
fi
say "working tree: $HEAD_SHA"

step "3/7  build number"
CURRENT=$(python3 - "$GEN" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'"CURRENT_PROJECT_VERSION":\s*"(\d+)"', s)
print(m.group(1) if m else "0")
PY
)
[ -n "$CURRENT" ] || fail "could not read CURRENT_PROJECT_VERSION from $GEN"
if [ -n "$FORCED_BUILD" ]; then
  BUILD="$FORCED_BUILD"
  [ "$BUILD" -gt "$LATEST" ] || fail "--build $BUILD is not above the latest on App Store Connect ($LATEST)"
elif [ "$CURRENT" -gt "$LATEST" ]; then
  BUILD="$CURRENT"
else
  BUILD=$((LATEST + 1))
fi
build_and_export() {
if [ "$BUILD" != "$CURRENT" ]; then
  if [ "$DO_COMMIT" = 1 ] && [ "$PREPARE_ONLY" = 0 ]; then
    git diff --cached --quiet -- "$GEN" && git diff --quiet -- "$GEN" \
      || fail "generator contains local edits; use --no-commit to avoid committing them"
  fi
  python3 - "$GEN" "$BUILD" <<'PY' || fail "could not write the build number into generate_xcodeproj.py"
import os, re, shutil, sys, tempfile
path, build = sys.argv[1], sys.argv[2]
s = open(path).read()
s2, n = re.subn(r'("CURRENT_PROJECT_VERSION":\s*")\d+(")', r'\g<1>' + build + r'\g<2>', s)
if n != 1:
    sys.exit(f"expected exactly one CURRENT_PROJECT_VERSION, found {n}")
with tempfile.NamedTemporaryFile(mode="w", dir=os.path.dirname(path), delete=False) as temp:
    try:
        temp.write(s2)
        temp.close()
        shutil.copymode(path, temp.name)
        if os.path.islink(path) or open(path).read() != s:
            sys.exit("generator changed while preparing build number")
        os.replace(temp.name, path)
    finally:
        if os.path.exists(temp.name):
            os.unlink(temp.name)
PY
  ok "generate_xcodeproj.py: $CURRENT -> $BUILD"
  BUMP_HASH=$(git hash-object "$GEN") || fail "cannot record build number change"
else
  ok "keeping $BUILD (already above $LATEST)"
fi

# The generator writes relative paths; run it from App/ so it cannot land somewhere else.
( cd "$APP_DIR" && python3 generate_xcodeproj.py ) >/dev/null || fail "generate_xcodeproj.py failed"
[ -d "$APP_DIR/BOKKI.xcodeproj" ] || fail "BOKKI.xcodeproj was not generated"
# Assert the number actually reached the project. A stale project file is how a 409 happens at the
# very end of a five-minute build: the archive carries the old number and nobody notices until altool.
if ! grep -q "CURRENT_PROJECT_VERSION = $BUILD;" "$APP_DIR/BOKKI.xcodeproj/project.pbxproj"; then
  fail "BOKKI.xcodeproj does not carry $BUILD — the project was not regenerated from generate_xcodeproj.py"
fi
ok "project regenerated, CURRENT_PROJECT_VERSION = $BUILD"

step "4/7  archive ($BUILD)"
PRODUCTS="$OUT"
PROVISION=-allowProvisioningUpdates
if [ "$PREPARE_ONLY" = 1 ]; then
  PRODUCTS=$(mktemp -d "$OUT/local-$BUILD.XXXXXX") || fail "could not reserve local output directory"
  PROVISION=""
  say "Local export only, using existing signing profiles: $PRODUCTS"
elif [[ -e "$OUT/BOKKI-$BUILD.xcarchive" || -L "$OUT/BOKKI-$BUILD.xcarchive" ||
        -e "$OUT/export-$BUILD" || -L "$OUT/export-$BUILD" ]]; then
  PRODUCTS=$(mktemp -d "$OUT/retry-$BUILD.XXXXXX") || fail "could not reserve retry directory"
  say "Preserving previous signed products. New archive and export: $PRODUCTS"
fi
ARCHIVE="$PRODUCTS/BOKKI-$BUILD.xcarchive"
# Remote packages (PostHog) are checked out under the derived data. On the exFAT drive macOS adds `._` metadata files
# beside every file, and the compiler reads `._*.h` as source and fails: resolve first, delete them, then archive.
xcodebuild -resolvePackageDependencies -jobs 1 -project "$APP_DIR/BOKKI.xcodeproj" -scheme BOKKI \
  -derivedDataPath "$OUT/dd-archive" > "$LOGS/resolve.log" 2>&1 || fail "package resolution failed (log: $LOGS/resolve.log)"
find "$OUT/dd-archive/SourcePackages" -name '._*' -delete 2>/dev/null || true
run_marked "** ARCHIVE SUCCEEDED **" "$LOGS/archive.log" \
  xcodebuild archive -jobs 1 -project "$APP_DIR/BOKKI.xcodeproj" -scheme BOKKI -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -derivedDataPath "$OUT/dd-archive" $PROVISION \
    OTHER_SWIFT_FLAGS="-disable-sandbox" \
  || fail "archive failed (log: $LOGS/archive.log)"

step "5/7  export IPA"
EXPORT_DIR="$PRODUCTS/export-$BUILD"
OPTS="$LOGS/ExportOptions.plist"
cat > "$OPTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key><string>export</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>method</key><string>app-store-connect</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM</string>
	<key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST
run_marked "** EXPORT SUCCEEDED **" "$LOGS/export.log" \
  xcodebuild -exportArchive -jobs 1 -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OPTS" $PROVISION \
  || fail "export failed (log: $LOGS/export.log)"
IPA="$EXPORT_DIR/BOKKI.ipa"
}

if [ -n "$PREPARED_IPA" ]; then
  [ "$BUILD" = "$CURRENT" ] || fail "requested build differs from the project"
  IPA="$PREPARED_IPA"
  PRODUCTS=$(dirname "$(dirname "$IPA")")
  ARCHIVE="$PRODUCTS/BOKKI-$BUILD.xcarchive"
  [[ "$IPA" == "$OUT"/local-"$BUILD".*/export-"$BUILD"/BOKKI.ipa && -d "$ARCHIVE" ]] || fail "expected a local Editor export and matching archive"
  EXPECTED=$(cat "$PRODUCTS/ipa.sha256") || fail "missing local IPA checksum"
  ACTUAL=$(cd "$PRODUCTS" && shasum -a 256 "export-$BUILD/BOKKI.ipa") || fail "cannot hash local IPA"
  [ "$ACTUAL" = "$EXPECTED" ] || fail "local IPA checksum mismatch"
  ok "using existing local export, no rebuild or commit"
else
  build_and_export
fi
[ -f "$IPA" ] || fail "missing IPA: $IPA"
# What App Store Connect reads is this plist, not the filename and not our intentions.
unzip -p "$IPA" Payload/BOKKI.app/Info.plist > "$LOGS/ipa-info.plist" 2>/dev/null || fail "could not read the IPA's Info.plist"
IPA_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$LOGS/ipa-info.plist" 2>/dev/null)
IPA_BUNDLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$LOGS/ipa-info.plist" 2>/dev/null)
[ "$IPA_BUNDLE" = com.bokki.editor ] || fail "unexpected app identifier in IPA"
[ "$IPA_VERSION" = "$BUILD" ] || fail "the IPA says CFBundleVersion '$IPA_VERSION' but this run is build $BUILD — not uploading it"
ok "$(basename "$IPA") $(du -h "$IPA" | cut -f1), CFBundleVersion $IPA_VERSION"

if [ "$PREPARE_ONLY" = 1 ]; then
  (cd "$PRODUCTS" && shasum -a 256 "export-$BUILD/BOKKI.ipa" > ipa.sha256) || fail "could not checksum local IPA"
  say "Prepared locally only (no upload, commit or push): $IPA"
  exit 0
fi

step "6/7  upload"
# altool needs the key id and the issuer id; both come from the same place asc.py reads.
KEY_ID=${ASC_KEY_ID:-$(ls "$HOME/.appstoreconnect/private_keys"/AuthKey_*.p8 2>/dev/null | head -1 | sed 's/.*AuthKey_//; s/\.p8$//')}
ISSUER=${ASC_ISSUER_ID:-$(cat "$HOME/.appstoreconnect/issuer-id.txt" 2>/dev/null | tr -d '[:space:]')}
[ -n "$KEY_ID" ] && [ -n "$ISSUER" ] || fail "ASC_KEY_ID / ASC_ISSUER_ID not resolvable for altool"
xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER" \
  >"$LOGS/upload.log" 2>&1
if grep -q "UPLOAD SUCCEEDED" "$LOGS/upload.log"; then
  DELIVERY=$(sed -n 's/^Delivery UUID: //p' "$LOGS/upload.log" | head -1)
  ok "UPLOAD SUCCEEDED  delivery ${DELIVERY:-?}"
else
  grep -E "ERROR|Failed to upload" "$LOGS/upload.log" | head -12 | tee -a "$SUMMARY"
  fail "upload failed (log: $LOGS/upload.log)"
fi

step "7/7  processing"
if [ "$SKIP_WAIT" = 1 ]; then
  say "skipped (--skip-wait); check later with: tools/asc.py wait --version $BUILD"
else
  say "waiting for App Store Connect to finish processing (up to ${WAIT_TIMEOUT}s)…"
  if "$ASC" wait --version "$BUILD" --timeout "$WAIT_TIMEOUT" 2>&1 | tee -a "$SUMMARY" | grep -E "^build $BUILD: VALID([[:space:]]|$)" >/dev/null; then
    ok "build $BUILD is VALID"
  else
    fail "build $BUILD did not reach VALID — see the states above; it may still be processing"
  fi
fi

if [ "$DO_COMMIT" = 1 ] && [ "$BUILD" != "$CURRENT" ]; then
  if git diff --quiet -- "$GEN"; then
    ok "no version change to commit"
  else
    [ "$(git hash-object "$GEN")" = "$BUMP_HASH" ] || fail "generator changed during build; not committing"
    git diff --cached --quiet -- "$GEN" || fail "generator was staged during build; not committing"
    git commit --only -q -m "Build $BUILD" -- "$GEN" \
      && ok "committed the build number bump" || fail "could not commit the bump"
    if [ "$DO_PUSH" = 1 ]; then
      git push origin HEAD >/dev/null 2>&1 && ok "pushed" || fail "push failed"
    fi
  fi
fi

step "done"
say "build     $BUILD  (marketing version from generate_xcodeproj.py)"
say "working tree    $HEAD_SHA"
say "ipa       $IPA"
say "archive   $ARCHIVE"
say "delivery  ${DELIVERY:-unknown}"
say "logs      $LOGS"
say "status    $(tools/asc.py builds --limit 3 2>/dev/null | head -3)"
