# Release checklist — version 1.0 (rewritten 2026-11-16)

What still stands between the app and submission, in order. Items marked **owner** need a person in App Store Connect,
on the website, or a legal decision; nothing here is done by an agent without the owner's word.

## Before submitting

1. **Owner — price.** App Store Connect → Pricing: $0.99, all territories. The Paid Applications agreement must be
   active (Business section; not visible through the API).
2. **Owner — remove the in-app purchase** `com.bokki.editor.pro` ("BOKKI Editor Unlock", `READY_TO_SUBMIT`). The code
   has had no StoreKit since build 79; submitting the purchase with such a build would be rejected.
3. **Owner — attach a current build.** Version 1.0 still points at build **76**, which has the purchase and trial.
   Attach build 82 or later (`tools/asc.py builds` lists them).
4. **Push the text** once the build is attached: `tools/asc.py review` (review notes from `review-notes.md`, it
   refuses over 4000 characters and reads the field back) and the EN/KO description, promotional text and keywords
   from `listing-en.md` / `listing-ko.md` (changed 2026-11-16: no more "nothing is saved" or "never leaves your device").
5. **Owner — site.** `https://bokkiyaw.com/support/editor/`, `/privacy/editor/`, `/products/editor/` and
   `/products/editor/opensource/` all answered 404 at the last check. Apple needs a working support URL and privacy URL.
   Source: `~/Documents/bokkiyaw-site` (Cloudflare Pages `bokkiyaw`); `docs/site/` holds copies that already say
   "paid app". Production deploys are the main session's, after the owner says so.
6. **Owner — App Privacy questionnaire**: "Data Not Collected" (web only). EU trader status if distributing in the EU.
7. **LGPL 2.1 §6.** FFmpeg is linked statically, so each shipped build needs its own source and relink-material pair
   (`Vendor/OpenSourceCompliance/bokki/README.md`; run the Release build outside the agent sandbox). The pair on file
   is for build 76. `minimumOS` is now read from the link command (it was a hard-coded 17); the script does not yet
   bundle `../bokki-encoder-kit`. The open-source page makes a written offer; whether that is enough is the owner's call.
8. **Screenshots.** The six on version 1.0 show the build-76 UI. Regenerate with `StoreShotsUITests` +
   `tools/store_frames.py`, upload with `tools/asc.py shots` (`--dry-run` first).

## Already in place

- Bundle id `com.bokki.editor`, app record, iOS 1.0 version. Minimum OS iOS 18.0 (from `../finalier-kit`).
- Privacy manifest with UserDefaults (CA92.1), file timestamps (C617.1, 3B52.1) and disk space (E174.1) reasons;
  usage descriptions EN/KO; `ITSAppUsesNonExemptEncryption=NO`.
- Korean localization of the listing; age rating answered (4+).
- iOS 27 product-page header and search-result images, EN and KO (2026-11-16).
- In-app open-source notices (Settings → About).
- The app makes no network requests of its own; iOS downloads iCloud-only Photos videos when one is opened.
- App Review gets the "Try with sample videos" button, so an empty review device can test everything.

## History

The 2026-10-24 to 11-15 record (builds 67–81, the trial and purchase era, the 76 LGPL pair with its SHA-256 values)
is in git history of this file (`git log -p docs/store/release-checklist.md`) and in `docs/ENGINE.md`.
