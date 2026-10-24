# Release checklist — verified 2026-10-24

Read from the App Store Connect API on 2026-10-24, not from memory. Anything below marked ✔ was
observed; anything marked ? needs a human in the ASC web UI.

## Done

- ✔ Bundle id `com.bokki.editor` registered, app record exists, iOS 1.0 created 2026-10-16.
- ✔ Builds on App Store Connect, all VALID: **75** (2026-10-24, first build with the Pro unlock removed),
  72, 71, 70, 69, 68, 67.
- ✔ In-app purchase `com.bokki.editor.pro` ("BOKKI Editor Unlock", $4.99 non-consumable), state
  `READY_TO_SUBMIT`.
- ✔ Privacy manifest (`App/Sources/Resources/PrivacyInfo.xcprivacy`), usage descriptions EN/KO,
  `ITSAppUsesNonExemptEncryption=NO`.
- ✔ Listing text EN and KO drafted (`listing-en.md`, `listing-ko.md` in this folder).
- ✔ In-app open-source notices (Settings → About): FFmpeg/LGPL texts ship in `App/Sources/OpenSource/`.
- ✔ App makes no network requests except iCloud-only video downloads from Photos and StoreKit.
- ✔ **Screenshots on version 1.0** (uploaded 2026-10-24 with `tools/asc.py shots`, all six `COMPLETE`):
  three on `APP_IPHONE_67` (the 6.9" slot, 1320×2868) and three on `APP_IPHONE_65` (1242×2688), from
  `docs/store/shots/`, taken in the simulator from generated travel footage. The overlay (PiP) layer is
  missing from the set: any preview with an overlay track fails with `-11800` in the simulator (see
  `test.md`, "오버레이 미리보기 실패"), so the shots use the subtitle and sound lanes only.
- ✔ **The Pro unlock is gone.** `ProStore.init` no longer sets `isPro = true` in Release (commit
  `ec3e7ee`); build 75 is the first one that starts locked and unlocks through the trial and StoreKit.

## Blocking, in the order they hurt

1. **Korean localization missing.** The version has only `en-US`. `listing-ko.md` exists but was never
   entered, so Korean users see English text.
2. **The support and privacy URLs are dead.** `supportUrl` = `https://bokkiyaw.com/support/editor/`
   and `marketingUrl` = `https://bokkiyaw.com/products/editor/`; both return **404** today (the domain
   root answers 200). `https://bokkiyaw.com/privacy/editor/` is also 404. Apple requires a working
   support URL, and the privacy policy URL has to resolve. The pages exist in `docs/site/` — see
   `docs/site/CODEX-PROMPT.md` for the deployment instruction. The support address in the policy and
   in the site pages is `support@bokkiyaw.com`.
3. **The build and the in-app purchase are not attached to version 1.0.** Build 75 is VALID and the
   IAP is `READY_TO_SUBMIT`; both have to be selected on the version page.
4. ? **Paid Applications agreement, EU trader status, age rating questionnaire, App Privacy answers** —
   not exposed by the API. The agreement is an account-owner action in ASC → Business; without it IAP
   review cannot proceed.

## Order of operations

1. Deploy `docs/site/{support,privacy,products}/editor/index.html` to bokkiyaw.com, confirm all three
   answer 200 (plus `/products/editor/opensource/` when the site project adds it).
2. ~~Remove the temporary Pro line, bump the build, upload.~~ Done: commit `ec3e7ee`, build 75 VALID.
3. ~~Take the screenshot set and upload it.~~ Done: six screenshots on version 1.0, all `COMPLETE`.
   To redo one, replace the PNG in `docs/store/shots/` and run `tools/asc.py shots` (it replaces the
   set it finds and waits for each picture to be `COMPLETE`); `--dry-run` shows the plan first.
4. Paste `listing-ko.md` into the Korean localization.
5. Attach build 75 and the IAP to version 1.0 → Submit for review.

## Not a release blocker, but true

- The FFmpeg LGPL decode bridge is statically linked from build 72 on. `NOT-APPLICABLE-TO-BOKKI.md`
  lists what a public release still owes: relinking materials per release and a stable URL for the
  source bundle. **The stable URL is decided (2026-10-24): it lives on bokkiyaw.com**, under
  `https://bokkiyaw.com/products/editor/opensource/`, one `…-Source.tar.xz` and one
  `…-RelinkMaterials.tar.xz` per release, never renamed or deleted. The page and the folder are being
  added by the site project (handed over via `docs/site/CODEX-PROMPT.md`); the files come from
  `Vendor/OpenSourceCompliance/` once a build is final. TestFlight is not the App Store, but the
  obligation follows the binary, not the channel — decide the relinking approach (dynamic framework
  versus object files) before submitting rather than after.
