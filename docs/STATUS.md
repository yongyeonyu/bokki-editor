# BOKKI Editor — status (2026-11-28)

The one current-state document: what the product is, the builds, the decisions in force. **What is left to do and every
check is in `test.md`**; **the prompt to start the next session with is `docs/NEXT-PROMPT.md`**. Engine design:
`docs/ENGINE.md`. Test commands and results: `docs/TESTING.md`. Store submission: `docs/store/release-checklist.md`.
Working rules: `CLAUDE.md`. Finished rounds and plans: `docs/archive/` (rounds of builds 82–87 are in
`STATUS-history-builds-82-87.md`).

## What the product is (owner's decision, 2026-11-14)

**A cut-only video editor for complete beginners.** Someone who can't edit joins the videos they shot into one file
and watches it on a TV. Five things, nothing more: join videos, cut out what isn't wanted (split, reorder and move
easily), a transition (dissolve), simple text, music. Exports are fast, and iPhone clips shot with the same settings
join losslessly. Results can be sent on to FINALiER. Portfolio: BOKKI Cam → BOKKI Filter → **BOKKI Editor** → FINALiER.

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
| 90 | `4d2d8a1` | VALID (2026-11-28, delivery `9d50e802`). Over 89: **timelapse cuts** (below), clip strip scrolls to a tapped tile. **Not attached to 1.0, no LGPL pair, not seen on a device.** **Known bug: a project with a timelapse cut between cuts with sound can fail to save (verification refuses it); fixed in 91.** |
| 91 | `d90dd86` | VALID (2026-11-28, delivery `7e0af368`). Over 90: saving with a timelapse cut fixed (rendered sound ends on the cut's last sample, ENGINE.md 2026-11-28); a narrow timelapse cut shows "N×" or an icon; the log says how long a timelapse took. Saved on the simulator and checked in Photos. **Not attached to 1.0, no LGPL pair, not seen on a device.** |
| 92 | `da1c8df` | VALID (2026-11-28, delivery `64dd233b`). Over 91: "Remove timelapse" puts subtitles and overlays back exactly (ENGINE.md 2026-11-28); recent-project cards and the preview speaker stop growing past xLarge text (A5). **Not attached to 1.0, no LGPL pair, not seen on a device.** | **Known bug: a re-encoded timelapse with sound can stall and fail (30 s at 0.5 s · 24 fps stopped at 42 %); fixed in 93.**
| 93 | `114d79c` | VALID (2026-11-28, delivery `b5b204f1`). Over 92: a timelapse with sound no longer stalls (two-pass writing, one run of decoding; ENGINE.md "Timelapse writing: two passes"); applying again or "Try again" remakes a failed timelapse; "Send the log" (share sheet) on the timelapse failure alert, the export failure screen and in Settings. **Not attached to 1.0, no LGPL pair, not seen on a device.** |
| 94 | `02c5cb4` | VALID (2026-12-02, delivery `19027464`). Over 93: the 2026-11-29 round (filters/looks, sound effects, project format 7, tool-row table), sound mixing and `PCMStream` rate conversion (music over an 8 kHz video), encoder fixes (`EncoderPortTests`), the 2026-11-30 polish (duplicate, rename, …), **디자인: Apple 레퍼런스** (blue #0066CC, corner tokens), busy cards dim the screen behind them. **Known bug: a 5 s (or longer) timelapse of a short sample cut fails with "Cannot Open" (owner's iPhone, 2026-12-02); fixed in 95.** Not attached to 1.0, no LGPL pair. |
| 95 | `2127200` (bump `d4db4fe`) | Latest on TestFlight, VALID (2026-12-02, delivery `d209799b`). **Attached to version 1.0** (2026-12-02, owner's "출시 준비 진행"), review notes, EN/KO description (filters, timelapse, sound effects) and the EN/KO screenshots (retaken on 95's screens) updated the same day. Over 94: the timelapse key-frame copy takes the key frame by its read, not its time (ENGINE.md 2026-12-02), Delete right after Split in the cut row, the subtitle keyboard leaves the preview, the album picker names what it adds. LGPL pair: see TESTING. **Not seen on a device.** |

Since 93 (2026-11-29, committed, not in any build): the `cutlist` UI-test probe is its own `UITestProbe` view so a touch no
longer redraws the editor and its ⋯ menu (fixed `testSaveCurrentFrameShowsConfirmation`, `-ui-test` only; the old 2-2 tap
loss shows again, test.md 2-2); `-failtimelapse` makes the next timelapse fail once (UI test of the failure alert); Settings
"Send the log…" is a plain text row; a lane piece's name stays inside the piece (`TimelineView.laneRow`).

**Round of 2026-11-29 (committed `68bb584`, docs `0be4d47`; not in any build; simulator only):** the beginner scope the owner set (cut and
join, subtitles written or imported, music, sound effects, one overlay) plus filters.
- Project format 7 keeps what it does not understand (unknown keys, transitions, effects; `minReaderVersion`), cuts carry
  `effects`, sounds carry a kind, three sound lanes (ENGINE.md "Project format 7").
- The tool row is a table and the editor has one sheet and one file importer (`EditorTools.swift`; App/README.md "도구
  줄, 시트, 기능 추가 규칙"): the place FINALiER features would plug in. FINALiER's touch pad is not planned.
- Filters: 28 looks from BOKKI Cam (`App/Sources/Resources/Looks`, its README has the source commit), baked per cut like
  a timelapse, reused when the cut is split or shortened (ENGINE.md "Colour looks are baked like timelapses"). This is
  not the compositor design of the approved plan; the owner has been told in the round's report.
- Sound effects: ten sounds synthesized by `tools/make_sfx.py`, a sheet with hear and add, Files import, orange pieces.
- From BOKKI Encoder: progress polling and the filler stall (ENGINE.md "Fixes taken from BOKKI Encoder").
- Fixes: a quick tap whose touch never reported a start is now taken as a tap (`TimelineView`, test.md 2-2); `-settings`
  and `-projects` launches stay open (`RootView`); `-layers` no longer lands on the empty editor after ✕; a filtered or
  timelapse cut shows the orange re-encode line and the done screen no longer calls such a film lossless.
- After that round (committed `8244ae6`, not in any build): a music or effect file at another sample rate than the video was mixed a few ms off
  and the export was refused; short effects were never placement-fitted (ENGINE.md "Sound layers are converted to the mix
  rate first", test.md 2-9). Seen fixed on the simulator with a 35 s project.
- Then, on the owner's word (committed `a03bbfa`, not in any build): a new subtitle's text sheet opens empty (`SubtitleSheet.untyped`,
  `EditorModel.newSubtitleText`), and the + at the end of the film adds videos after the last cut (`EditorSheet.addClipsAtEnd`,
  `insertClips(atEnd:)`); Media → Videos still inserts at the playhead (test.md 2-9 (a), (c)). Found on the way: Line break
  put the break at the end and left the cursor before it (`SubtitleSheet.breakLine` now inserts at the cursor), and an empty
  field's cursor one past the end crashed `cursorIndex` (now nil).
- Then the rest of the owner's picks (committed `a279ad0`, not in any build): an empty stretch's subtitle is 3 s; a piece put into an empty stretch
  starts at the playhead when it is inside the stretch (`EditorModel.emptyStart(in:)`); overlay pieces named only by a UUID
  show "Overlay N" (`EditorModel.overlayName`); the first tap on a stretch changes the hint and the pill to "tap again"; the
  main tool row shows a › while more tools are off to the right (`BKScrollingToolRow`) (test.md 2-9 (b), (d)~(g)).
- Then (2026-11-30, committed `ce9b85b`, not in any build): UI tests open one fixed film, `Tests/Fixtures/clips/ui-film.mov`, with `-ui-test -open`
  (`RootView`); they used to open the newest video, which was the previous export test's result (test.md 2-9, 2-2, 2-4).
- Then (2026-11-30, committed `2ae5b5c`, not in any build): AAC bitrates are moved into what the encoder takes at the sample rate (`Renderer.encodableAACBitrate`,
  BOKKI Encoder `567f473`): an 8 or 16 kHz video with its volume changed, or with music over it, failed to save (ENGINE.md
  "Fixes taken from BOKKI Encoder", test.md 2-5).
- Then (2026-11-30, committed `c3660b1`, not in any build): a chosen 29.97 frame rate is written on a 30000-tick clock (`ConformTarget.clock(holding:from:)`,
  BOKKI Encoder `7b1e7b9`): from 600-tick clips the frames were 20/20/20/21 ticks apart, up to 2.8 ms off (test.md 2-5).
- Then (2026-11-30): a polish round from looking at the simulator: Duplicate for a cut (`EditProject.duplicateCut`,
  `duplicateTool`), project rename (editor ⋯ menu, projects list) with duplicate and delete in the list, a speed label on the
  speed lane, ellipsis for narrow lane names, date-only names on recent cards, the loading screen, a prominent Export button; and
  a tap the strip's drag gesture never reports is made from the raw touch (`RawTouchProbe` `onUp`, test.md 2-2, 2-10). Also: the tool row starts over when the row changes, a black launch
  background, a white label on the sheet's Export button, and a rename UI test (probe field `name=`). Deleting a project
  from the list now asks first (`ProjectsTab` `deleting`; menu and swipe), seen on the simulator (`5ab2dec`, in no build).
- Then (2026-11-30, first device run of the filter round, iPhone 11 Pro): a filter on a 60 s 4K cut ran the phone out of
  memory and the save failed (-11819). Fixed in `LookGrader.graded` (a pool per picture, pooled buffers; `docs/ENGINE.md`),
  and a save now waits for a look clip the preview is making. Two saves passed on the phone after the fix. New harness
  options `-layers=look[:id],sfx`; `-export` leaves `Documents/export-last.mov`. Committed `cf38f86`, in no build.
- Then (2026-12-01, two code reviews): ten fixes, committed `08157b0`, pushed. A writer whose one input fails now
  ends its other inputs too, without cutting off one that is mid-append (`PumpLanes`, `FillerWaits`, `TimelapseBaker`;
  `docs/ENGINE.md`). A save waits for the preview's look run only while it makes progress (300 s limit), and the preview
  reopens clips the save made. Smaller fixes: stale look runs, a tap handled twice, the delete dialog title, the duplicate
  error text. Engine suite passes; the filter UI test failed 5/5 under load 619 and passed 5/5 at load 36–190 (a slow
  bake under load, not a hang; test.md 2-11).
- Then (2026-12-01, device check on the iPhone 11 Pro, not committed): music over an 8 kHz video was refused at every save on
  the phone; iOS `AVAssetReader` rate conversion is not sample accurate. `CutVerifier.PCMStream` now decodes at the track's
  rate and converts with one `AVAudioConverter` (`docs/ENGINE.md` "Sound read at another rate"; test.md 2-5). Engine 245/246
  (1 skipped), the phone 2/2.

Which build goes to review (87 as attached, or 89/91/93; not 88, 90 or 92) is the owner's call: test.md §1.

## Decisions in force

- 2026-12-02: the 28 filter looks ship as they are (owner: they are the owner's own work); store screenshots retaken on the current screens. The site's editor open-source page keeps builds 95, 87, 86 and 76 (owner: every distributed build keeps its LGPL source offer); the site went live with 95 after merging origin (site `7e8515d`).
- Design reference: Apple (getdesign.md `DESIGN.md` at the repo root), HIG first; owner's pick, 2026-12-01. Work on
  branch `design/apple-reference`, merged into main 2026-12-01 (test.md 2-12).
- Build when the engine suite and the app compile pass; UI-test failures that are only the Mac's load are reported, not
  blocking (owner, 2026-11-16).
- A trim leaves the footage it gave up as a hatched deleted piece beside the cut; lengthening fills those first
  (`EditProject.trim`).
- The canvas sheet still opens on the first add; the done screen has a share button; menu names unchanged (2026-11-17).
- The tap-diagnostic in `SelectionBeforeAddUITests` stays (owner, 2026-11-18).
- LGPL: the open-source page makes a written offer and lists SHA-256 values; the pair is not uploaded (2026-11-03).
  Whether that satisfies §6 is the owner's legal call (test.md 1-5).
- Site (`bokkiyaw.com`): product, support, privacy and open-source pages say "paid once, no trial, no in-app purchase";
  the open-source page lists the pairs for 87, 86 and 76.

## Disk (owner, 2026-11-24)

Everything that is not source and can be rebuilt was deleted on the Mac and the external HDD; the repo's `build/` is gone. What
remains outside git: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/{store-media,creatives}` and `mac-build/opensource/` (the build 87
LGPL pair only). Build folders were deleted then; `dd` (UI tests) was rebuilt on 2026-11-25, `dd-core` (engine) on 2026-11-28. LGPL materials are made on the Mac disk.

## Open

All in **`test.md`**: the owner's App Store Connect steps and legal call (§1), development work (§2), device checks (§3).
Nothing has been seen on a device since build 82. Engine review items are all closed (`docs/ENGINE.md`, third round);
those were checked on the Mac only.

2026-11-25, in build 90: tapping a clip tile scrolls the clip strip to that video even when the
playhead is already in it (`ClipStrip`). Simulator UI tests only.

2026-11-28, in build 90: **timelapse cuts** (owner's request 2026-11-27): the Timelapse tool turns the selected cut into one picture
every 0.5 s–1 min played at 24/30/60 fps, made once into a file, by copying key frames when they line up and by
re-encoding otherwise; the cut's sound is off, its subtitles shrink, later layers move up, music stays (`docs/ENGINE.md`
"Timelapse cuts"). Engine suite and simulator UI test only (test.md 2-7, C6, C7).

## Commands

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
tools/testflight.sh --check     # credentials and tools only; the real run only when the owner says so
```

Build, test and device commands are in `CLAUDE.md` ("Building and testing") and `docs/TESTING.md`.
