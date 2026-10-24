# Release checklist — verified 2026-10-24

Read from the App Store Connect API on 2026-10-24, not from memory. Anything below marked ✔ was
observed; anything marked ? needs a human in the ASC web UI.

## Done

- ✔ Bundle id `com.bokki.editor` registered, app record exists, iOS 1.0 created 2026-10-16.
- ✔ Builds on App Store Connect, all VALID: 72 (2026-10-24), 71, 70, 69, 68, 67 (2026-10-22 and earlier).
- ✔ In-app purchase `com.bokki.editor.pro` ("BOKKI Editor Unlock", $4.99 non-consumable), state
  `READY_TO_SUBMIT`.
- ✔ Privacy manifest (`App/Sources/Resources/PrivacyInfo.xcprivacy`), usage descriptions EN/KO,
  `ITSAppUsesNonExemptEncryption=NO`.
- ✔ Listing text EN and KO drafted (`listing-en.md`, `listing-ko.md` in this folder).
- ✔ In-app open-source notices (Settings → About): FFmpeg/LGPL texts ship in `App/Sources/OpenSource/`.
- ✔ App makes no network requests except iCloud-only video downloads from Photos and StoreKit.

## Blocking, in the order they hurt

1. **Screenshots: a draft set exists, not uploaded.** `docs/store/shots/` now holds three shots per
   size (start, editor, layers) at exactly 1320×2868 (6.9") and 1242×2688 (6.5"), taken from the
   simulator with generated travel footage, so no personal video is in them. `appScreenshotSets` for
   version 1.0 is still empty — uploading is a human step in the ASC web UI. The overlay (PiP) layer
   is missing from the set: any preview with an overlay track fails with `-11800` in the simulator
   (see `test.md`, "Overlay preview"), so those shots are taken with the subtitle and sound lanes only.
2. **Korean localization missing.** The version has only `en-US`. `listing-ko.md` exists but was never
   entered, so Korean users see English text.
3. **The support and privacy URLs are dead.** `supportUrl` = `https://bokkiyaw.com/support/editor/`
   and `marketingUrl` = `https://bokkiyaw.com/products/editor/`; both return **404** today (the domain
   root answers 200). `https://bokkiyaw.com/privacy/editor/` is also 404. Apple requires a working
   support URL, and the privacy policy URL has to resolve. The pages exist in `docs/site/` — see
   `docs/site/CODEX-PROMPT.md` for the deployment instruction. The support address in the policy and
   in the site pages is `support@bokkiyaw.com`.
4. **The build is Pro-unlocked.** `ProStore.init` sets `isPro = true` in the `#else` (Release) branch,
   commented "TEMPORARY (TestFlight phase) … remove before the App Store submission". Every build
   through 72 has it. **Remove that line and upload a new build before submitting**, or the purchase
   is free and the IAP review makes no sense.
5. **The in-app purchase is not attached to version 1.0.** State is `READY_TO_SUBMIT`; it has to be
   added on the version page, together with the build.
6. ? **Paid Applications agreement, EU trader status, age rating questionnaire, App Privacy answers** —
   not exposed by the API. The agreement is an account-owner action in ASC → Business; without it IAP
   review cannot proceed.

## Order of operations

1. Deploy `docs/site/{support,privacy,products}/editor/index.html` to bokkiyaw.com, confirm all three
   answer 200.
2. Remove the temporary Pro line in `ProStore.init`, bump the build, archive and upload.
3. Take the screenshot set from the simulator (6.9" and 6.5"), upload. The draft is in
   `docs/store/shots/`; regenerate it with `-open N -layers=sub,music -subtitle="…"` on a simulator
   that has `clip-*.mov` in its album (see `docs/NEXT-SESSION-PROMPT.md`).
4. Paste `listing-ko.md` into the Korean localization.
5. Attach the build and the IAP to version 1.0 → Submit for review.

## Not a release blocker, but true

- The FFmpeg LGPL decode bridge is statically linked from build 72 on. `NOT-APPLICABLE-TO-BOKKI.md`
  lists what a public release still owes: relinking materials per release and a stable URL for the
  source bundle. TestFlight is not the App Store, but the obligation follows the binary, not the
  channel — decide this before submitting rather than after.
