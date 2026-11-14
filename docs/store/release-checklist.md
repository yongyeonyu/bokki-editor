# Release checklist — verified 2026-10-24

Read from the App Store Connect API on 2026-10-24, not from memory. Anything below marked ✔ was
observed; anything marked ? needs a human in the ASC web UI.

Re-checked 2026-11-03, before build 77 was uploaded: `tools/asc.py builds` listed 76 as the newest build (VALID), and all four site
URLs still answered 404. The version's attached build, the listing and the `?` items were not read again.

## Done

- ✔ Bundle id `com.bokki.editor` registered, app record exists, iOS 1.0 created 2026-10-16.
- ✔ Builds on App Store Connect, all VALID: **78** (2026-11-03, delivery `7b075db1-7dac-4717-8915-9fe193ab6993`,
  **test-only with Pro on, never attach it to a version**), **77** (2026-11-03, delivery `291eff3f-7c55-440e-97a1-215018df5f5c`,
  source `66f7a64`, TestFlight only, not attached to version 1.0), **76** (2026-10-24, delivery `a8227b2c-8d0e-459a-81f2-14ad857a09a3`),
  75 (2026-10-24, first build with the Pro unlock removed), 72, 71, 70, 69, 68, 67.
- ✔ **Minimum OS is now iOS 18.0** (2026-10-24). `BOKKICore` depends on the shared `.finalier` format kit at
  `../finalier-kit`, whose manifest floors at iOS 18 / macOS 15, so `Package.swift` and
  `App/generate_xcodeproj.py` were raised to match. Nothing in the app needs 18 on its own, and 1.0 has not
  shipped, so no existing install is left behind — but **the App Store listing will read "iOS 18.0 or later"**,
  and the archive needs `../finalier-kit` present next to this checkout.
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
  `test.md`, "오버레이 미리보기 실패"), so the shots use the subtitle and sound lanes only. As of
  2026-10-25 that failure is known to be simulator-only — on an iPhone 11 Pro the same build renders
  the overlay preview — so a device capture can fill the gap later; it does not block the release.
- ✔ **The Pro unlock is gone.** `ProStore.init` no longer sets `isPro = true` in Release (commit
  `ec3e7ee`); build 75 is the first one that starts locked and unlocks through the trial and StoreKit.
- ✔ **Build 76 is attached to version 1.0** (`PATCH …/relationships/build`, 2026-10-24), replacing 75. Before
  that the version had been pointing at build **4** from 2026-10-17 — the release would have shipped that
  instead. Build 76 is the first one carrying the format-kit refactor and the iOS 18 floor.
- ✔ **Korean localization entered** (2026-10-24): `appStoreVersionLocalizations` for `ko` with the
  description, keywords, promotional text and both URLs from `listing-ko.md`; `appInfoLocalizations`
  for `ko` with the name and subtitle. The English subtitle was empty and is now filled too.
- ✔ **Age rating answered** (2026-10-24): every content category `NONE`/false, no gambling, no
  loot box, no unrestricted web access, no user-generated content sharing → **4+**.
- ✔ **In-app purchase localized for Korean** ("BOKKI Editor 잠금 해제"). It already had an English
  localization, a review screenshot (219 KB) and a manual USD price.

- ✔ **App Review Information carries the current notes** (2026-10-25, `tools/asc.py review`): 2715
  characters of plain text written from `docs/store/review-notes.md` and read back identical. It
  replaced a 905-character note that still described the build-72 UI ("Pick a video", the ••• menu →
  Export to Photos). The notes are not re-verified on a device; they were checked against the view
  code in `App/Sources/Screens/EditorView.swift`.
- ✔ **The fourth site page exists in the repository** (2026-10-25):
  `docs/site/products/editor/opensource/index.html` — what is bundled, the written offer, the 76 pair
  with its SHA-256 values, the licence links. The support page's "four steps" were rewritten against
  the build-76 UI at the same time (the app opens in an empty editor with a +; Export is a button on
  the top bar, not a ••• menu item; there is no "Adjust" — it is Speed/Volume in the cut row).

## Paid app at $0.99 (owner's decision 2026-11-14; code done 2026-11-15, App Store Connect not touched)

The in-app purchase, the 7-day trial, the paywall and the Keychain trial date are gone from the code
(`ProStore`, `PaywallSheet`, `ProStore.storekit`, every `isPro` gate, the `TESTFLIGHT_PRO` flag and
`tools/testflight.sh --test-pro`). Every feature is on from the first launch. The listing, review notes,
privacy policy and the `docs/site/` copies say so. **Build 79** (2026-11-15, VALID, delivery
`71fab8af-6f5d-4676-8292-bf597a62524d`, source `de16a32`, TestFlight only) is the first build without the purchase;
builds 76–78 still carry it, and 76 is still the one attached to version 1.0. Still to do, by a person, before a paid build is submitted:

1. App Store Connect → Pricing: set the app price to $0.99 (tier and territories).
2. Remove the in-app purchase `com.bokki.editor.pro` from the version (it is `READY_TO_SUBMIT`; it must not be
   submitted with a build that has no StoreKit code).
3. Upload a new build, attach it to version 1.0, and push the new review notes (`tools/asc.py review`) and the
   EN/KO descriptions from `listing-*.md`.
4. Bring `~/Documents/bokkiyaw-site` in line with the `docs/site/` copies (trial and purchase wording), then
   deploy. That repo and its production deploy belong to the main session.
5. The Paid Applications agreement is still required for a paid app.

Lines below that describe the trial or the in-app purchase are the record of 2026-10-24 and no longer the plan.

## Blocking, in the order they hurt

1. **The support and privacy URLs are dead.** `supportUrl` = `https://bokkiyaw.com/support/editor/`
   and `marketingUrl` = `https://bokkiyaw.com/products/editor/`; both return **404** today (the domain
   root answers 200). `https://bokkiyaw.com/privacy/editor/` is also 404, and so is
   `/products/editor/opensource/`. Apple requires a working support URL, and the privacy policy URL
   has to resolve. The source of the site is `~/Documents/bokkiyaw-site` (Cloudflare Pages `bokkiyaw`, see
   `docs/site/README.md`); the four rewritten pages and images are committed there, and are not on production yet. `build/site-deploy/` and the zip are obsolete.
   The support address in the policy and in the site pages is `support@bokkiyaw.com`.
2. ? **The LGPL pair is not published (owner's decision relayed by the main session, 2026-11-03).** The open-source
   page makes a written offer instead, and the pair stays in `build/opensource/`. Whether that meets LGPL 2.1 §6 has
   not been reviewed. Build 76's in-app notice has no three-year term; the next build's does.
3. ? **Paid Applications agreement, EU trader status, App Privacy answers** — not exposed by the API
   (`appDataUsages` is not a resource in the ASC API; the privacy questionnaire is web-only). The
   agreement is an account-owner action in ASC → Business; without it IAP review cannot proceed.
   Answer the privacy questionnaire with "Data Not Collected".
4. ? **Which build ships is undecided (2026-11-03).** Build 77 is on TestFlight with five commits after build 76
   (`24ef90b`..`e9af4df`, the FINALiER deleted-cut round trip, changing `FinalierExport`, `FinalierImport`,
   `FinalierImporter` and `CloudFolder`), the ask-before-copy alert and the new LGPL notice. Shipping 76 leaves them
   for 1.1. Shipping 77 means the two LGPL tarballs, their SHA-256 values on the opensource page and the deploy zip must all be
   rebuilt for that build, 77 attached to version 1.0, and the review notes re-read against it,
   all before the site goes up.

## Order of operations

1. Deploy `docs/site/{support,privacy,products}/editor/index.html` and
   `/products/editor/opensource/` to bokkiyaw.com, confirm all four answer 200.
2. ~~Remove the temporary Pro line, bump the build, upload.~~ Done: commit `ec3e7ee`, build 75 VALID.
3. ~~Take the screenshot set and upload it.~~ Done: six screenshots on version 1.0, all `COMPLETE`.
   To redo one, replace the PNG in `docs/store/shots/` and run `tools/asc.py shots` (it replaces the
   set it finds and waits for each picture to be `COMPLETE`); `--dry-run` shows the plan first.
4. ~~Paste `listing-ko.md` into the Korean localization.~~ Done, including the subtitle.
5. ~~Attach a build to version 1.0.~~ Done twice: 75, then **76** (the one that ships).
6. Keep the two LGPL tarballs from `build/opensource/` (the **76** pair) for the written offer, then submit. ~~Paste `docs/store/review-notes.md` into App Review Information~~
   Done 2026-10-25 with `tools/asc.py review` (it converts the markdown to plain text, refuses anything
   over 4000 characters, and reads the field back to confirm).

## The LGPL side, as of 2026-10-24

Static linking means LGPL 2.1 §6 applies. The approach is the offer plus object files (not a dynamic
framework), and both halves are now built and self-checked:

| Artefact | Script | Result |
|---|---|---|
| `BOKKIEditor-1.0-76-Source.tar.xz` (11.7 MB) | `Vendor/OpenSourceCompliance/bokki/prepare_source_bundle.sh` | FFmpeg 8.1.1 tarball SHA-256 matches the pinned value; bridge source, recipe, flags and licence texts inside. `ce949613…` |
| `BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` (4.2 MB) | `…/bokki/prepare_relink_materials.sh` | **48 objects**; its link command reproduced the shipped binary **byte for byte** (`relinkedBinaryMatchesBuild=true`, UUID-normalised `2360c99c…`). `7d969389…` |

Both land in `build/opensource/`, are not committed and are not posted on the site. These are the **build 76** artefacts, which is the build
attached to version 1.0 — the 75 pair (`8ebacb1d…`, `a7275905…`) is superseded. `Vendor/OpenSourceCompliance/bokki/README.md` is the
procedure to follow for 1.1.

One thing the script cannot do for you: the Release build it needs fails inside this agent's sandbox at
`CompileAssetCatalogVariant` (`actool` cannot rename `Assets.car` — "Operation not permitted"), and the script's
own `rm -rf` of the derived data trips the bulk-delete guard. Delete the derived data directory yourself and run
the script outside the sandbox; that is how 76 was produced.
