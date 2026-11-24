# Release checklist — version 1.0 (rewritten 2026-11-18)

What still stands between the app and submission. Items marked **owner** need a person in App Store Connect, on the
website, or a legal decision; nothing here is done by an agent without the owner's word. The same items, with every
other open task, are in `test.md` §1.

## Before submitting

1. **Owner — price.** App Store Connect → Pricing: $0.99, all territories. The Paid Applications agreement must be
   active (Business section; not visible through the API).
2. **Owner — remove the in-app purchase** `com.bokki.editor.pro` ("BOKKI Editor Unlock", `READY_TO_SUBMIT`). The code
   has had no StoreKit since build 79; submitting the purchase with such a build would be rejected.
3. **Owner — App Privacy questionnaire**: "Data Not Collected" (web only). EU trader status if distributing in the EU.
4. **Owner — LGPL 2.1 §6.** The open-source page makes a written offer for build 87's pair (`/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`,
   SHA-256 values in `docs/TESTING.md`). Whether that is enough is the owner's legal call.
5. **Owner — submit** version 1.0 with build 87.

If a newer build replaces 87 before submission: attach it (`tools/asc.py attach`), make its LGPL pair
(`Vendor/OpenSourceCompliance/bokki/README.md`), list the pair on the site's open-source page, and check that the
review notes and screenshots still match the screens.

## Done (2026-11-17, `tools/asc.py`, owner's picks)

- Build **87** attached to version 1.0 (replacing 76, which had the purchase and trial).
- Review notes pushed (`review`, from `review-notes.md`; it refuses over 4000 characters and reads the field back).
- EN and KO description, promotional text and keywords pushed (`listing`, from `listing-en.md` / `listing-ko.md`).
- Seven EN and seven KO screenshots uploaded (`shots`, all COMPLETE), made from the sample videos with
  `StoreShotsUITests` and `tools/store_frames.py` (files in `build/store-shots/` (regenerated, not kept), not in git).
- Site: product, support, privacy and open-source pages answer 200; the open-source page lists build 87's pair
  (site commit `efb34bb`, deployed on the owner's word).

## Already in place

- Bundle id `com.bokki.editor`, app record, iOS 1.0 version. Minimum OS iOS 18.0 (from `../finalier-kit`).
- Privacy manifest with UserDefaults (CA92.1), file timestamps (C617.1, 3B52.1) and disk space (E174.1) reasons;
  usage descriptions EN/KO; `ITSAppUsesNonExemptEncryption=NO`.
- Korean localization of the listing; age rating answered (4+).
- iOS 27 product-page header and search-result images, EN and KO (2026-11-16, `tools/store_creatives.py`).
- In-app open-source notices (Settings → About).
- The app makes no network requests of its own; iOS downloads iCloud-only Photos videos when one is opened.
- App Review gets the "Try with sample videos" button, so an empty review device can test everything.

## History

The 2026-10-24 to 11-16 record (builds 67–86, the trial and purchase era, the 76 LGPL pair) is in the git history of
this file (`git log -p docs/store/release-checklist.md`), in `docs/STATUS.md` and in `docs/ENGINE.md`.
