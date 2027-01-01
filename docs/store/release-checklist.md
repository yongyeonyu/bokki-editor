# Release checklist · 2027-01-01

App Store Connect returned `READY_FOR_SALE` for 1.0.1 (104) and 1.0 (95). See [build history](../STATUS.md) and [pending checks](../../test.md). The local five-mode editor and instrumented QA apps are outside build 104.

## Version 1.0 release record

Version 1.0 (build 95) is on the App Store (`READY_FOR_SALE` read on 2026-12-03); what is left is below. Items marked **owner** need a person in App Store Connect, on the
website, or a legal decision; nothing here is done by an agent without the owner's word. The same items, with every
other open task, are in `test.md` §1.

## Submission steps

Done by the owner on 2026-12-02: items 1 to 3 (price $0.99 with the Paid Applications agreement active, in-app purchase removed, App Privacy and EU trader status already set). Item 5 (submit) was also done that day; version 1.0 with build 95 was approved and released automatically. Left: 4 (legal call).

1. **Owner — price.** App Store Connect → Pricing: $0.99, all territories. The Paid Applications agreement must be
   active (Business section; not visible through the API).
2. **Owner — remove the in-app purchase** `com.bokki.editor.pro` ("BOKKI Editor Unlock", `READY_TO_SUBMIT`). The code
   has had no StoreKit since build 79; submitting the purchase with such a build would be rejected.
3. **Owner — App Privacy questionnaire**: "Data Not Collected" (web only). EU trader status if distributing in the EU.
4. **Owner — LGPL 2.1 §6.** The open-source page makes a written offer and lists the pairs of builds 95, 87, 86 and 76; the
   files are in `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/` (SHA-256 values in `docs/TESTING.md`). Whether a written offer is enough is the owner's legal call.
5. **Owner — submit** version 1.0 with build 95.

## After submitting

- Released. Check the store page, a real purchase and install, and the site's download link (test.md 1-7).

**Draft (2026-12-09), for the first build with PostHog (the build after 1.0.1):** App Privacy must change from "Data Not
Collected" to "Product Interaction — not linked to the user, not used for tracking, purposes App Functionality and
Analytics" (matches `PrivacyInfo.xcprivacy`), and the site's `/privacy/editor/` page, which says there are no
analytics, must say so too. Both are the owner's to change; a build with a project token must not go to review before.

For an update (1.0.1 or later): create the version in App Store Connect with its "What's New" text (owner's word), attach the build (`tools/asc.py attach`), make its LGPL pair
(`Vendor/OpenSourceCompliance/bokki/README.md`), list the pair on the site's open-source page, and check that the
review notes and screenshots still match the screens.

## Done (2026-12-02, `tools/asc.py`, owner's "출시 준비 진행")

- Build **95** attached to version 1.0 (replacing 87), read back.
- Review notes pushed again (tool rows of 95; filters, timelapse, built-in sound effects), read back identical.
- EN and KO description: a line for filters and timelapse, and the built-in sound effects.
- Seven EN and seven KO screenshots retaken on build 95's screens (owner's pick) and uploaded, all COMPLETE:
  `StoreShotsUITests` on a temporary iPhone 18 Pro Max simulator (6.9", 1320×2868; erased between languages, Photos
  access granted before the run), framed with `tools/store_frames.py` (no TV background), uploaded with `tools/asc.py shots`
  from a Mac folder (the exFAT drive's `._` files stop the upload). Framed files kept in
  `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/store-shots-95/`.

## Done (2026-11-17, `tools/asc.py`, owner's picks)

- Build **87** attached to version 1.0 (replacing 76, which had the purchase and trial); replaced by 95 on 2026-12-02.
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
