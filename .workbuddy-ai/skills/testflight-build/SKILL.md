---
name: bokki-testflight-build
description: Build BOKKI Editor and publish it to TestFlight in one step. Use whenever the user says "테스트플라이트 연결해서 빌드업해", "테스트플라이트 올려", "빌드업해", "TestFlight 업로드", "테스트플라이트 빌드", or otherwise asks for a TestFlight build of this repo. Runs tools/testflight.sh, which bumps the build number to one App Store Connect does not have yet, archives, exports a signed IPA, uploads it with altool, and waits until the build is VALID.
agent_created: true
---

# BOKKI Editor → TestFlight

**One command. Do not hand-run the four xcodebuild/altool steps.**

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
tools/testflight.sh                    # normal release
tools/testflight.sh --check            # credentials only, builds nothing
tools/testflight.sh --allow-dirty      # uncommitted changes (named in the report)
tools/testflight.sh --push             # also push the "Build N" commit
```

The script is the whole procedure: it reads the credentials, asks App Store Connect which build
number is taken, writes the next one into `App/generate_xcodeproj.py`, regenerates the project,
archives, exports, uploads, and polls until `processingState` is `VALID`.

## What to do when it is triggered

1. Run `tools/testflight.sh` from the repo root. It takes about five minutes; run it in the
   background and wait for it rather than polling with sleeps.
2. If it stops at **step 2** with uncommitted changes, decide with the user: commit first (normal), or
   rerun with `--allow-dirty` if the build is only for a quick check. Never `--allow-dirty` silently.
3. Report **all** of these, because a successful upload is not a usable build:
   - the build number and the commit it was built from,
   - `UPLOAD SUCCEEDED` + the Delivery UUID,
   - the final state from step 7 (`build N is VALID`) — if that line is missing, say the build is
     still processing rather than that it worked,
   - the IPA path and the log directory.
4. The script commits the build-number bump as `Build N` when it changed. Push only if the user asks
   (or `--push` was used).

## Rules that come from real failures

- **Never reuse a build number.** App Store Connect answers `409 ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE`.
  The script prevents this by reading the latest build from the API first; do not bypass it with
  `--build N` unless `N` is above that.
- **The exit code lies.** `xcodebuild` and `altool` return non-zero on success in this sandbox because
  stderr is polluted. The script greps for `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **` and
  `UPLOAD SUCCEEDED`. If you ever run a step by hand, judge it the same way.
- **`destination: upload` does not work headless.** It fails with "App Store Connect access is
  required" / "Failed to Use Accounts" even with valid keys. Export locally, upload with `altool`.
- **The Key ID is not the Issuer ID.** `AGB82JKGT3` is the key; the issuer is the UUID in
  `~/.appstoreconnect/issuer-id.txt`. Using the key id as the issuer gives `401 NOT_AUTHORIZED`.
- **altool may log "Failed to write plist … CDUploads"** and still finish with `UPLOAD SUCCEEDED`.
  The last line is the answer.
- Every build from 72 on links the FFmpeg LGPL bridge statically. If the user is heading for App Store
  submission rather than TestFlight, say that `Vendor/OpenSourceCompliance/NOT-APPLICABLE-TO-BOKKI.md`
  lists the relinking materials still owed — and that `ProStore.init`'s `#else` branch must stop
  forcing `isPro = true` before submitting.

## Credentials

`tools/asc.py` resolves them in this order, so nothing secret lives in the repo:

1. `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` in the environment,
2. `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` and `~/.appstoreconnect/issuer-id.txt`.

`tools/asc.py auth` is the cheapest way to prove the pair works (it signs an ES256 JWT with openssl,
converts the DER signature to raw r||s, and calls `/v1/apps`).
