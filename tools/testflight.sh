#!/bin/bash
# Build BOKKI, upload it to TestFlight, and prove it landed.
#
#   tools/testflight.sh              normal release: bump, archive, export, upload, wait for VALID
#   tools/testflight.sh --check      credentials + tooling only, nothing is built
#   tools/testflight.sh --build 80   force a build number
#   tools/testflight.sh --allow-dirty    build with uncommitted changes (they are named in the report)
#   tools/testflight.sh --test-pro   a test-only build with Pro on; never attach it to a version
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
ALLOW_DIRTY=0
DO_COMMIT=1
DO_PUSH=0
SKIP_WAIT=0
TEST_PRO=0
FORCED_BUILD=""
WAIT_TIMEOUT=900

while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK_ONLY=1 ;;
    --test-pro) TEST_PRO=1 ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --no-commit) DO_COMMIT=0 ;;
    --push) DO_PUSH=1 ;;
    --skip-wait) SKIP_WAIT=1 ;;
    --build) shift; FORCED_BUILD="${1:-}" ;;
    --timeout) shift; WAIT_TIMEOUT="${1:-900}" ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
  shift
done

STAMP=$(date +%Y%m%d-%H%M%S)
LOGS="$ROOT/build/testflight/$STAMP"
mkdir -p "$LOGS"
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
AUTH=$("$ASC" auth 2>&1) || { say "$AUTH"; fail "credentials rejected (see above)"; }
say "$AUTH"
LATEST=$(printf '%s\n' "$AUTH" | sed -n 's/^latest build on ASC: //p')
LATEST=${LATEST:-0}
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
DIRTY=$(git status --porcelain | grep -v '^?? build/' || true)
if [ -n "$DIRTY" ]; then
  say "$DIRTY" | head -30
  if [ "$ALLOW_DIRTY" = 0 ]; then
    fail "uncommitted changes — commit them, or pass --allow-dirty (the build then carries no commit id)"
  fi
  printf '\033[33mwarn\033[0m building with uncommitted changes (--allow-dirty)\n' | tee -a "$SUMMARY"
  HEAD_SHA="$(git rev-parse --short HEAD)-dirty"
else
  HEAD_SHA=$(git rev-parse --short HEAD)
  ok "clean at $HEAD_SHA"
fi
say "source: $HEAD_SHA"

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
if [ "$BUILD" != "$CURRENT" ]; then
  python3 - "$GEN" "$BUILD" <<'PY' || fail "could not write the build number into generate_xcodeproj.py"
import re, sys
path, build = sys.argv[1], sys.argv[2]
s = open(path).read()
s2, n = re.subn(r'("CURRENT_PROJECT_VERSION":\s*")\d+(")', r'\g<1>' + build + r'\g<2>', s)
if n != 1:
    sys.exit(f"expected exactly one CURRENT_PROJECT_VERSION, found {n}")
open(path, "w").write(s2)
PY
  ok "generate_xcodeproj.py: $CURRENT -> $BUILD"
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

SWIFT_FLAGS="-disable-sandbox"
[ "$TEST_PRO" = 1 ] && SWIFT_FLAGS="$SWIFT_FLAGS -DTESTFLIGHT_PRO"

step "4/7  archive ($BUILD)"
ARCHIVE="$ROOT/build/BOKKI-$BUILD.xcarchive"
rm -rf "$ARCHIVE"
run_marked "** ARCHIVE SUCCEEDED **" "$LOGS/archive.log" \
  xcodebuild archive -project "$APP_DIR/BOKKI.xcodeproj" -scheme BOKKI -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -derivedDataPath "$ROOT/build/dd-archive" -allowProvisioningUpdates \
    OTHER_SWIFT_FLAGS="$SWIFT_FLAGS" \
  || fail "archive failed (log: $LOGS/archive.log)"

step "5/7  export IPA"
EXPORT_DIR="$ROOT/build/export-$BUILD"
OPTS="$LOGS/ExportOptions.plist"
rm -rf "$EXPORT_DIR"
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
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OPTS" -allowProvisioningUpdates \
  || fail "export failed (log: $LOGS/export.log)"
IPA="$EXPORT_DIR/BOKKI.ipa"
[ -f "$IPA" ] || fail "no BOKKI.ipa in $EXPORT_DIR"
# What App Store Connect reads is this plist, not the filename and not our intentions.
unzip -p "$IPA" Payload/BOKKI.app/Info.plist > "$LOGS/ipa-info.plist" 2>/dev/null || fail "could not read the IPA's Info.plist"
IPA_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$LOGS/ipa-info.plist" 2>/dev/null)
[ "$IPA_VERSION" = "$BUILD" ] || fail "the IPA says CFBundleVersion '$IPA_VERSION' but this run is build $BUILD — not uploading it"
ok "$(basename "$IPA") $(du -h "$IPA" | cut -f1), CFBundleVersion $IPA_VERSION"
# The test-only unlock must be in a --test-pro build and in no other. Read the shipped binary, not our intentions.
unzip -p "$IPA" Payload/BOKKI.app/BOKKI > "$LOGS/ipa-binary" 2>/dev/null || fail "could not read the IPA's binary"
if grep -aqF "TESTFLIGHT_PRO:" "$LOGS/ipa-binary"; then PRO_IN_IPA=1; else PRO_IN_IPA=0; fi
rm -f "$LOGS/ipa-binary"
[ "$PRO_IN_IPA" = "$TEST_PRO" ] || fail "test-only Pro in the IPA: $PRO_IN_IPA, asked for: $TEST_PRO — not uploading it"
if [ "$TEST_PRO" = 1 ]; then ok "test-only Pro is in this IPA"; else ok "no test-only Pro in this IPA"; fi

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
  if "$ASC" wait --version "$BUILD" --timeout "$WAIT_TIMEOUT" 2>&1 | tee -a "$SUMMARY" | grep -q "^build $BUILD: VALID"; then
    ok "build $BUILD is VALID"
  else
    fail "build $BUILD did not reach VALID — see the states above; it may still be processing"
  fi
fi

if [ "$DO_COMMIT" = 1 ] && [ "$BUILD" != "$CURRENT" ]; then
  if git diff --quiet -- "$GEN"; then
    ok "no version change to commit"
  else
    MESSAGE="Build $BUILD"
    [ "$TEST_PRO" = 1 ] && MESSAGE="Build $BUILD (test-only Pro, never attach to a version)"
    git add "$GEN" && git commit -q -m "$MESSAGE" \
      && ok "committed the build number bump" || fail "could not commit the bump"
    if [ "$DO_PUSH" = 1 ]; then
      git push origin HEAD >/dev/null 2>&1 && ok "pushed" || fail "push failed"
    fi
  fi
fi

step "done"
say "build     $BUILD  (marketing version from generate_xcodeproj.py)"
[ "$TEST_PRO" = 1 ] && say "WARNING   test-only build with Pro on: never attach it to a version"
say "source    $HEAD_SHA"
say "ipa       $IPA"
say "archive   $ARCHIVE"
say "delivery  ${DELIVERY:-unknown}"
say "logs      $LOGS"
say "status    $(tools/asc.py builds --limit 3 2>/dev/null | head -3)"
