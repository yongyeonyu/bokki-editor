# BOKKI Editor — status (2026-12-14)

The one current-state document: what the product is, the builds, the decisions in force. **What is left to do and every
check is in `test.md`**; **the prompt to start the next session with is `docs/NEXT-PROMPT.md`**. Engine design:
`docs/ENGINE.md`. Test commands and results: `docs/TESTING.md`. Store submission: `docs/store/release-checklist.md`.
Working rules: `CLAUDE.md`. Finished rounds and plans: `docs/archive/` (rounds of builds 82–87 and 94–95 are in
`STATUS-history-builds-82-87.md` and `STATUS-history-builds-94-95.md`).

## What the product is (owner's decision, 2026-11-14)

**A cut-only video editor for complete beginners.** Someone who can't edit joins the videos they shot into one file
and watches it on a TV. Five things, nothing more: join videos, cut out what isn't wanted (split, reorder and move
easily), a transition (dissolve), simple text, music. Exports are fast, and iPhone clips shot with the same settings
join losslessly. Added since on the owner's word: timelapse cuts (2026-11-27), filters, sound effects and an overlay
(2026-11-29). Results can be sent on to FINALiER. Portfolio: BOKKI Cam → BOKKI Filter → **BOKKI Editor** → FINALiER.

Owner, 2026-11-16 (after build 85): model the UI on the commercial editors (Meta Edits, CapCut, VLLO) but keep only what a
beginner needs. The core is **fast, comfortable cut editing**, and **the footage that was cut stays visible** (hatched),
because seeing it is what makes re-editing easy. Put the effort into the cut-editing UI/UX.

- Deleted cuts stay where they were, dimmed (never hidden).
- "Dimming" meant the dissolve; there is no separate fade-to-black transition.
- MOV by default, MP4 as a choice. Turn, mirror and crop per clip.
- Paid app, **$0.99**, every feature from the first launch.
- No pro features and no automatic subtitles.
- The encoder core is shared with BOKKI Encoder and FINALiER through `../bokki-encoder-kit` (`BokkiEncoderCore`
  01.00.00, one commit `d07b3e2`). Newer encoder fixes live in the BOKKI Encoder app; what was taken from it is in
  ENGINE.md "Fixes taken from BOKKI Encoder". Changing the kit means rechecking every app that uses it.

## Builds

| Build | Source | State |
|---|---|---|
| 76 | `809d53f` | Old; had the in-app purchase and trial. Replaced on version 1.0 by 87. |
| 79–86 | `de16a32` … `a8325cf` | TestFlight only. 79 first build without purchase or trial; 86 the cut-editor round (clip panel, speed curves, transition styles, crop and turn, subtitle time popup, recent projects). Details in the archive. |
| 87 | `78da908` | Beginner UX round (start screen, hint bar, guide, three save choices, share). Was on version 1.0 from 2026-11-17 to 2026-12-02 (replaced by 95). LGPL pair made, listed on the site. |
| 88 | `0a40631` | VALID (2026-11-18, delivery `60b7aeeb`). Over 87: preview sound holds its level (flat ramps in `FadeEnvelope` and the preview mix, `VolumeHoldTests`, Debug `-mixcheck`); a dragged subtitle edge snaps to real points; the UI-test tap diagnostic. **Not attached to 1.0, no LGPL pair, not seen on a device.** **Known bug: applying a dissolve to a cut with sound can crash the app (audio-mix ramp overlap in `FadeEnvelope`); fixed in 89.** |
| 89 | `cd28924` | VALID (2026-11-22, delivery `0a5efcfe`). Over 88: dissolve + sound crash fixed (`FadeEnvelope`, `VolumeHoldTests`); transition "apply to all" row taps anywhere; selected cut's box drawn above the next cut; tool row fades its cut-off tool. **Not attached to 1.0, no LGPL pair, not seen on a device.** |
| 90 | `4d2d8a1` | VALID (2026-11-28, delivery `9d50e802`). Over 89: **timelapse cuts** (ENGINE.md "Timelapse cuts"), clip strip scrolls to a tapped tile. **Not attached to 1.0, no LGPL pair, not seen on a device.** **Known bug: a project with a timelapse cut between cuts with sound can fail to save (verification refuses it); fixed in 91.** |
| 91 | `d90dd86` | VALID (2026-11-28, delivery `7e0af368`). Over 90: saving with a timelapse cut fixed (rendered sound ends on the cut's last sample, ENGINE.md 2026-11-28); a narrow timelapse cut shows "N×" or an icon; the log says how long a timelapse took. Saved on the simulator and checked in Photos. **Not attached to 1.0, no LGPL pair, not seen on a device.** |
| 92 | `da1c8df` | VALID (2026-11-28, delivery `64dd233b`). Over 91: "Remove timelapse" puts subtitles and overlays back exactly (ENGINE.md 2026-11-28); recent-project cards and the preview speaker stop growing past xLarge text (A5). **Not attached to 1.0, no LGPL pair, not seen on a device.** **Known bug: a re-encoded timelapse with sound can stall and fail (30 s at 0.5 s · 24 fps stopped at 42 %); fixed in 93.** |
| 93 | `114d79c` | VALID (2026-11-28, delivery `b5b204f1`). Over 92: a timelapse with sound no longer stalls (two-pass writing, one run of decoding; ENGINE.md "Timelapse writing: two passes"); applying again or "Try again" remakes a failed timelapse; "Send the log" (share sheet) on the timelapse failure alert, the export failure screen and in Settings. **Not attached to 1.0, no LGPL pair, not seen on a device.** |
| 94 | `02c5cb4` | VALID (2026-12-02, delivery `19027464`). Over 93: the 2026-11-29 round (filters/looks, sound effects, project format 7, tool-row table), sound mixing and `PCMStream` rate conversion (music over an 8 kHz video), encoder fixes (`EncoderPortTests`), the 2026-11-30 polish (duplicate, rename, …), **디자인: Apple 레퍼런스** (blue #0066CC, corner tokens), busy cards dim the screen behind them. **Known bug: a 5 s (or longer) timelapse of a short sample cut fails with "Cannot Open" (owner's iPhone, 2026-12-02); fixed in 95.** Not attached to 1.0, no LGPL pair. |
| 95 | `2127200` (bump `d4db4fe`) | VALID (2026-12-02, delivery `d209799b`). **Attached to version 1.0** (2026-12-02, owner's "출시 준비 진행"), review notes, EN/KO description (filters, timelapse, sound effects) and the EN/KO screenshots (retaken on 95's screens) updated the same day. Over 94: the timelapse key-frame copy takes the key frame by its read, not its time (ENGINE.md 2026-12-02), Delete right after Split in the cut row, the subtitle keyboard leaves the preview, the album picker names what it adds. **Submitted for review 2026-12-02** (owner). LGPL pair: see TESTING. **Not seen on a device.** |
| 96 | `d840e72` (bump `640370a`) | VALID (2026-12-03, delivery `f0979dca`). **Version 1.0.1**; same app code as 95, only the version and build number differ. No tests rerun for it. **Not attached to a version, no LGPL pair, not seen on a device.** |
| 97 | `db27059` (bump `14affd6`) | VALID (2026-12-03, delivery `c1280186`). Version 1.0.1. Over 96: the ends of a selected subtitle, overlay or sound trim at once (ENGINE.md 2026-12-03). **Builds 95 (App Store) and 96 have the bug.** LGPL pair made (TESTING.md), not on the site. **Not to be submitted (sideways portrait video, fixed in 98). Not attached to a version, not seen on a device.** |
| 98 | `2a4d523` (bump `6aa90d3`) | VALID (2026-12-04, delivery `f56f09b6`). Version 1.0.1. Over 97: a portrait video added to an empty edit stands upright (**builds 95, 96 and 97 show it on its side**; owner's iPhone, 2026-12-03), the chosen frame is saved with the edit, undo stops at the first videos (ENGINE.md 2026-12-04). LGPL pair made (TESTING.md), not on the site. **Not attached to a version, not seen on a device.** |

| 99 | `8d17eb2` (bump `63fb386`) | VALID (2026-12-04, delivery `c5564ac4`). Version 1.0.1 (iPhone only). Over 98: code-review fixes — the export sheet's "Small file" is no longer kept with the edit, a leftover fit is not saved, `addClips` measures the dissolve frame before building the preview (ENGINE.md 2026-12-04, "After build 98"). LGPL pair made and on the site (TESTING.md). **Attached to version 1.0.1** (created 2026-12-04, release after approval; What's New from the listing drafts, not submitted). **Not seen on a device.** |
| 100 | `e46cd02` (bump `3df1311`) | Latest on TestFlight, VALID (2026-12-14, delivery `bae4858a`). Version 1.0.1 (iPhone + iPad, `TARGETED_DEVICE_FAMILY "1,2"`). Over 99: iPad mode step 1 (`H`), PostHog anonymous usage events (off without key, `P`), lane tap fallback (`RawLaneTouch`, `b1f8ca9`), `RecentProjectCard` hit-testing fix and `CanvasStartSheet` `[.medium, .large]` detents (`aa9077d`). `tools/testflight.sh` `._*` cleanup verified (`V4`). LGPL pair made (TESTING.md), not on the site. **Not attached to a version (not for 1.0.1 — iPad included), not seen on a device.** |

**Version 1.0 (build 95) is on the App Store**: submitted by the owner on 2026-12-02, approved and released automatically
(`READY_FOR_SALE` read on 2026-12-03). Approved 1.0 takes no more builds, so the generator is at 1.0.1. What each round of 2026-11-29 to 12-01 changed (builds 94 and 95) is in
`docs/archive/STATUS-history-builds-94-95.md`.

## Decisions in force

- 2026-12-06 (owner): iPad mode, step 1 = the proposal's P0 plus keyboard shortcuts; Split View and Stage Manager supported
  (narrow window = phone layout). Merged into main (`db274a8`), in **build 100** on TestFlight (not for 1.0.1); checks in
  `test.md` H1–H4, how it works in `App/README.md` "아이패드".
- 2026-12-09 (owner): iPad support ships in the build after 1.0.1 is submitted; 1.0.1 goes out with build 99, iPhone only.
  Any build made from main now is iPhone + iPad (`TARGETED_DEVICE_FAMILY "1,2"`), so it is not for 1.0.1.
  The iPad simulator BOKKI-Editor-ipad-rows may be used by this project's sessions (owner, 2026-12-09).

- 2026-12-09 (owner, bridge PHG1208A01): anonymous usage events to PostHog (app open, screens, features, export time,
  error codes; nothing about the video, names or text). In **build 100** on TestFlight, off in any build
  without a project token. Before a build with a token goes to review: App Privacy "Product Interaction" and the site's
  privacy page (owner). How it works: `App/README.md` "분석"; open checks: `test.md` P.
- 2026-12-02: the 28 filter looks ship as they are (owner: they are the owner's own work); store screenshots retaken on the current screens. The site's editor open-source page keeps builds 95, 87, 86 and 76 (owner: every distributed build keeps its LGPL source offer); the site went live with 95 after merging origin (site `7e8515d`); the rebuilt 86 and 76 hashes are live since site `9157805`.
- Design reference: Apple (getdesign.md `DESIGN.md` at the repo root), HIG first; owner's pick, 2026-12-01. Work on
  branch `design/apple-reference`, merged into main 2026-12-01.
- Build when the engine suite and the app compile pass; UI-test failures that are only the Mac's load are reported, not
  blocking (owner, 2026-11-16).
- A trim leaves the footage it gave up as a hatched deleted piece beside the cut; lengthening fills those first
  (`EditProject.trim`).
- The canvas sheet still opens on the first add; the done screen has a share button; menu names unchanged (2026-11-17).
- The tap-diagnostic in `SelectionBeforeAddUITests` stays (owner, 2026-11-18).
- LGPL: the open-source page makes a written offer and lists SHA-256 values; the pair is not uploaded (2026-11-03).
  Whether that satisfies §6 is the owner's legal call (test.md 1-5).
- Site (`bokkiyaw.com`): product, support, privacy and open-source pages say "paid once, no trial, no in-app purchase".

## Disk (owner, 2026-11-24; folders updated 2026-12-14)

Everything that is not source and can be rebuilt was deleted on the Mac and the external HDD; the repo's `build/` is gone. What
remains outside git: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/{store-media,creatives,store-shots-95}` and `mac-build/opensource/` (LGPL pairs
100, 99, 98, 97, 95, 87, 86, 76; keep, they back the site's offer). Rebuildable folders there now: `dd`, `dd-core`, `dd-app`, `dd-device`, `dd-ipad`,
`dd-ipad-core`, `tf-build`, `device-log` (`dd-posthog`, `dd-core-posthog` and old `.log` files deleted 2026-12-14). LGPL materials are made on the Mac disk.
A package checkout on that drive gets `._*` files that break the PostHog build: delete `SourcePackages/**/._*` and build with
`-skipPackageUpdates -disableAutomaticPackageResolution` (`CLAUDE.md` "Machine and disk"; `tools/testflight.sh` does it before an archive).

## Open

All in **`test.md`** (updated 2026-12-14): the owner's steps (§1: submit 1.0.1 with build 99 after M1/M2 on a device, the
PostHog key and privacy label, LGPL legal call), development (§2: device-free items done — H6/V5 iPad fixes in
`ProjectsTab.swift`·`ExportViews.swift`·UI tests and bridge 2-14 moved to `done/`, uploaded in build 100;
2-2, 2-3, 2-5 wait for a device), verification the agent runs (§3: V3; V4 verified in build 100) and device checks (§4).
**No device check of builds 95–100 themselves is recorded.** What has been seen on a device: filter, sound-effect, sound-mixing
and preview runs with Debug builds (iPhone 11 Pro and iPhone 18 Pro Max, 2026-11-30 to 12-02) and automatic UI tests on
iPhone 11 Pro with build 99's code (2026-12-05), all in `docs/TESTING.md`.

## Commands

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
tools/testflight.sh --check     # credentials and tools only; the real run only when the owner says so
```

Build, test and device commands are in `CLAUDE.md` ("Building and testing") and `docs/TESTING.md`.
