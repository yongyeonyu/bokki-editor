# BOKKI Editor · 개발 현황 · 2027-01-01

## 현재 기준

- **출시본** — App Store Connect에서 1.0.1과 104, 1.0과 95의 연결 및 두 버전의 `READY_FOR_SALE`을 읽기 전용으로 확인했다. 국가별 상품 페이지 노출은 별도 확인 대상이다.
- **TestFlight** — 2027-01-01 KST [1.0.2(105)](https://appstoreconnect.apple.com/apps/6823811975/testflight/ios/e0ceac0a-0ffb-451d-9762-daf625fd25e8) 업로드 후 `VALID`, 내부 `IN_BETA_TESTING`, 외부 `READY_FOR_BETA_SUBMISSION` 확인. 105 실기기 설치·회귀는 미확인.
- **개발 기준** — 편집기 변경은 `main`의 `42c83e7`에 반영했다. 왼쪽 카메라 다이얼로 컷·자막·꾸밈·소리·색감을 전환한다. [앱 구조](../App/README.md)와 [12월 변경 이력](archive/editor-dial-2026-12.md)을 참고한다.
- **검증 범위** — QA01H는 별도 서명한 개발 앱이다. iPad 가로에서 미리보기 고정을 확인했다. 정지 첫 전환 지연과 실행 취소 편차는 열려 있다. 일반 앱의 파형 계산은 Swift를 유지한다.
- [우선순위와 완료 기준](../test.md) · [기기별 결과](TESTING.md) · [다음 작업 인계](NEXT-PROMPT.md) · [출시 체크리스트](store/release-checklist.md)

## 이전 개발 및 제출 이력

아래 날짜별 제출 상태와 시험 결과는 당시 기록이다.

## Local development after 104 · 2026-12-28

- The ruler and playhead share a bidirectional playback index. The editor caches snap points and source visibility and reuses full-strip timing on plain deletion and undo. The Mac regression selection passed 205 tests.
- On iPhone 11 Pro, two repositioned ranges from numbered 1080p footage were saved five times for each combination of 120/240 fps and MOV/MP4. All 3,600 output frames and 40 audio markers matched. This covers synthetic app-local files. Camera footage, sustained multilayer use and Photos delivery remain open.

- iPhone allows rotation in the framing sheet and restores portrait on exit. Launch activates audio off the main thread.
- The timeline also caches strip geometry and visible ruler ranges. Thumbnail and waveform generation share two worker slots per editor. The framing sheet lists affected cuts, including removed ones. Recovery checks source references and guards partial edits on speed curves. See `App/README.md` and `docs/ENGINE.md` for high-rate rendering and verification.
- The timeline caches mapping, cut starts and transition locations. Plain visibility edits reuse the full preview and defer kept playback preparation. Short lists of holes in plain footage can be removed from a composition copy. Explicit placement, fades, mixed layers and other timed edits retain the normal builder where needed. See the 11 Pro measurements in TESTING.md.
- Saves during live property edits use the last committed snapshot. Done schedules a fresh save with its undo step. Undo and redo each retain up to 100 steps and 12,000 total clips, cuts and layer entries, always keeping at least the newest step when present. Interrupted frame gestures roll back. Reset clears inherited Fit/Fill for the shown sources. FINALiER omission notes include Fit/Fill, position and size.

- Local after 104 — Frame in both tool rows controls fit/fill, zoom, canvas offsets, rotation and mirror per cut. Frame opens on This cut. Same source and All cuts copy the frame on Done. Select a cut to drag, pinch and turn in the preview. With no cut selected, horizontal swipes page between videos. Preview and render share JoinLayout. Older clip-wide values are inherited until overridden. Simple uncropped previews update the player layer during a drag and commit once on release. Composited previews still use throttled updates. Pinch and rotation lock to the dominant gesture until release.

Recovery now offers a silent source-only comparison with up to one second of kept footage on either side. Explicit gaps are excluded. Batch restore validates visible selections again at commit. The verifier reuses source sound windows during one verification. Both FFmpeg 8.1.1 libraries were rebuilt to reject failed reads, corrupt packets, truncated indexed MOV and drain errors and to respect frame limits. These changes are **not** in submission 104. See TESTING.md for host and simulator coverage.

## App Review · 2026-12-27

1.0.1 (104) supports iPhone and iPad. TestFlight VALID. Submission 3d0c0891-6921-4f59-a013-c0bfdcd95da7 was WAITING_FOR_REVIEW with automatic release after approval. The previous submission for 103 was withdrawn. No physical-device run of 104 yet.

## Code review · local development after 102

The album uses one selection model. Opening or filtering it no longer briefly exposes an unfiltered grid. Quick recovery and typed requests choose the same complete frames. Undo checks saved layers and source bounds. Exporters protect existing files and isolate temporary outputs. The whole Copy only row is tappable. Sticker insertion can be cancelled while the image and optional audio are being prepared. Caption preparation reuses the audio mix without creating a player. The upload body is written to a temporary file in bounded chunks. See [engine details](ENGINE.md), [test evidence](TESTING.md) and [remaining checks](../test.md).

## Recovery-first editing · local development after 102

The primary workflow is to review excluded footage, choose the exact part to return, and undo the change if needed. The [VLLO feature overview](https://apps.apple.com/kr/iphone/story/id1767976013) highlights accessible controls for text, decoration, transitions and audio. Editor already has tools in those categories. The current pass makes them searchable, adds left/right removal and clip mute, and brings recovery directly to the selected cut. See [UX decisions](UX-MODEL.md), [app behavior](../App/README.md) and [open release checks](../test.md). No change to store builds or pricing.

## BYOA integration · post-102 development

The app registers `bokki-byoa-editor://connect` and opens Settings → Editing assistant only for that exact URL. The link carries no credentials or edit command. The editor's Swift package dependency is pinned to the `bokki-byoa-swift` 1.0.1 release `ce54ac7145f9438af4bbacdb42cc4beaf59ca562`. The query scheme `bokkibyoa` lets the shared settings view offer an App Store link if the manager is missing. Authentication, registration, and applying a proposed restore remain separate user actions. See `docs/TESTING.md` for verification and remaining gates.

## Editor assistant · post-102 development

The removed-scene screen can preview a bounded restoration from a local Korean or English request. It uses a separate EditorAgent target and the pinned remote BOKKI BYOA SDK. Confirmation rechecks the project snapshot, command and frame selection before one undoable edit. Editor has no authenticated ticket issuer. Remote connection stays off. No account or paid model was used for this assistant path. See App/README.md and test.md for scope and gates.

## Development changes after 102 (committed on main, 2026-12-19)

The verifier reuses the winning PCM alignment score, still checks AAC boundaries and length, and overlaps sound with picture checks for short single-source high-resolution copies with one audio track.

Single-file copy joins can batch video and fully covered audio. The verifier indexes ordered edit lists and overlaps independent short-cut checks within a device budget. Reports retain timeline order. No change to the copy eligibility rules or quality thresholds.

The join planner scores duplicate format signatures once. Verification reuses its own format analysis, shortens PCM alignment searches and combines short B-frame checks. These changes are local. See TESTING.md for the synthetic HDR handoff and outstanding physical capture check.

## TestFlight 1.0.1 (102), 2026-12-18

FrameGrid now computes variable frame rate once and finds cut boundaries by binary search. Export previews reuse matching source grids. During export, each stage checks the local APFS file version before reusing the editor’s frame index. The verifier still reads and compares the actual media. See ENGINE.md for the implementation and TESTING.md for timing by cut count. Build 102 also improves join checks, preserves fractional cut timing and shows estimated picture copy percentage. Apple processing is VALID.

## Beginner and FINALiER (2.0 in development, 2026-12-15)

The play triangle on the glass B stands for starting a first edit. The app icon matches
`design/icons/Beginner-play.png`. The demo in `design/preview/` uses six bundled samples.
The preview at `design/preview/?speech=1` plays the selected parts of the sample audio
with a three-second pause for a photo and optional added effects. It inserts sample captions,
simulates saving and uses browser speech for narration.
Do not describe the demo as the App Store version. The last recorded shipping version is 1.0 (95).

Frame shape and size now previews one thumbnail per affected source, with a per-source Fit/Fill choice
and an estimate of the combined edge crop. The export sheet offers another review before saving.
Mixed-size SDR edits have an optional H.264 MP4 sharing choice. It keeps the framing and re-encodes the whole movie.
For a rendered prefix and a complete H.264 clip with B-frames, MixedMovieTiming can unify
the MOV video edit list for seeking without changing compressed samples. See ENGINE.md for limits.
The local demo at `design/preview/?frame=1` starts with six sample videos in a square frame.

The development app registers for MOV and MP4 file opens. Confirming saves a copy to
Photos and appends it. Editor uses the shared encoder's capture parser and render policy.
CAM still-photo look settings can travel in an Editor project. The 64 display names include
formula and photo-only looks. Editor has 28 matching cube files. See the Looks README.
Mixed exports no longer inherit the first take's Photos location.
2026-12-15 MAX11 · 28 synthetic checks passed on iPhone 11 Pro in the isolated host, including overlay frame boundaries. The dedicated simulator passed five Creator import/export iterations. The installed Editor 99 remained unchanged. Native Files approval, real Photos round trips and 18 Pro Max capture verification remain open.
Creator imports now expose progress, cancellation and a Photos Settings shortcut. A failed load can be retried without saving empty history. A pending Files result is ignored after a new CAM link. Camera project refresh protects redo-only edits as well as the active project. The isolated Editor Checks host uses synthetic assets and does not replace the installed Editor.
Creator resolves only the requested Photos IDs. The album video list is loaded on demand and invalidated on library changes.
CAM can share a local Creator v1 project by folder, file or ID. Editor reads the same device’s Photos references, arranges shots and protects open or modified edits. The project list counts videos and photos separately.
The 2.0 development features are in TestFlight 1.0.1 (102). Earlier simulator tests used a local build numbered 100. The public App Store build remains separate.
A complete unchanged local QuickTime MOV can use the Encoder kit’s intact copy path to retain B-frame timing. External drives reporting zero important-usage capacity get a second free-space check.
Editor render callbacks share PumpLanes so cancellation can release stalled video and audio inputs.
See App/README.md for the controls and ENGINE.md for the update rules. A 709 transfer can now be distinguished from a 601 matrix in shooting details.

The video album's Trips view groups adjacent shooting times up to 36 hours apart and lists
each group oldest first. Undated shots stay separate. Add → Map previews an OpenStreetMap
card on request, with an approximate pin by default. The card becomes a 2, 3 or 5 second
scene at the playhead. More → BOKKI shooting details can preview one CAM recipe on compatible,
ungraded clips and apply it to one or all of them as a single undoable edit. The web demo
at `design/preview/?trip=1` uses example dates, a fixed Jeju location and a simulated look.

Add → Freeze 3s inserts a silent scene from the source frame. The frame stays in the project.
By default, adding a scene shifts later captions, sounds and overlays with the footage. Settings
can keep their timeline positions, including visible captions imported from FINALiER. Subtitle export uses the selected text color.

The editor can combine ordered photos and videos and review deleted scenes. The sample lesson
opens the bundled videos without Photos access. It walks through splitting, deleting,
reviewing, restoring and saving. Export settings can be dismissed without ending the lesson.
The done screen plays the newly saved asset from Photos. A photo becomes a three-second movie.
The starter library has 150 searchable Lucide symbols, 100 sounds and 20 text styles.
Stickers can carry an optional sound. Insertion is a single undo step, then the two layers
can be moved separately. Removed scenes show the picture, sound and caption counts for
the selected range. Tips can be dismissed individually or switched off until re-enabled.
The optional speech
tools support local recording and a key-free preview of the actual M4A before uploading.
Captions use the main video's kept audio by default. Added audio and overlays are opt-in.
The user confirms before sending audio or narration text to ElevenLabs. Saving a personal key
in this device's Keychain is optional. The offline fixture does not verify the live service. The shared encoder package must include `EncoderOutputPolicy.swift`. Copy-only
export stops if the chosen picture or audio requires encoding or verification fails.
The output sheet checks the source format and cut points before export. Photos and maps use
the same still writer. The app can reopen recent cut undo and redo steps when the footage and
layers match. See ENGINE.md for the local history limits.

Import a Filter result saved to Photos. Export a FINALiER project from Projects to iCloud Drive
→ BOKKI Editor → Projects. The package includes the source files (including deleted footage),
cut order, deletion flags, caption text and timing. New photos travel as generated movies.
Speed, Editor filters, crop, overlay graphics, audio tracks and volume edits do not transfer.
The export dialog warns about full source files and original sound. It lists the affected
edits before iCloud copying begins, including the counts of overlays and added sounds.
Share a finished video when the recipient should never receive the deleted material.

### Editor 2.0 demo and media paths

- For the ten-second mixed example, use `BOKKI-Editor-Seek-10s.mov` or
  `BOKKI-Editor-Share-10s.mp4` in the same folder below. The older Mixed MOV is
  a regression case. The two videos and the photo are derived from bundled samples.
- The local 36.25 s sample export and a four-frame preview are
  `BOKKI-Editor-Travel-36s.mov` and `BOKKI-Editor-Travel-36s.png` under
  `~/.codex/visualizations/2026/12/14/01a27503-91da-7522-ad9b-76598afe19be/`.
  They show the 2.0 simulator output from six bundled clips, a fixed example city, a
  freeze frame and a sticker. The Welcome! text is an offline caption fixture. Keep the
  OpenStreetMap credit visible. No live speech request or personal location was used.
- The development icon is `design/icons/Beginner-play.png`. The app uses the same bytes in
  `App/Sources/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.
- Serve `design/preview/` with the resource paths from `design/preview/index.html` and `preview.js`.
  `?lesson=1` starts the guided edit. `?trip=1` starts the Jeju example. `?mix=1` opens a 3-second photo
  between two videos with Copy only enabled. Remove the photo to compare the estimates.
  `?freeze=1` starts at 2.5 seconds with the freeze action open. Play after inserting to see the arrow
  resume. The browser keeps the captured picture only in the current tab.
  `?stickers=1` opens the sticker and sound picker. Include `App/Sources/Resources/stickers.json`,
  `App/Sources/Resources/SFX/sfx.json` and the SFX directory's M4A files at the same relative
  paths. The web sample supports one sticker and one effect per scene. The app has separate lanes.
  The six MP4s live in
  `App/Sources/Resources/Samples/`. The website simulates saving. It cannot write to Photos.
  These are development assets, separate from the 1.0 store screenshots.
- In the app, StartScreen → One-minute sample walkthrough → Split → Delete → Removed →
  original thumbnail → Middle half → Play selection → Restore selection → Save → Export →
  Play saved video. See `App/Sources/Screens/{StartScreen,EditorView,RemovedScenes,ExportViews}.swift`.
  Check simulator and device coverage separately in TESTING.md and test.md.
- The native input to `EditProject.editPlan` is a local AVURLAsset per ClipRef. Sources include
  Photos, bundled clips, and app-created still movies. `EditorModel+Export` passes the timeline to
  `CutExporter.exportVerified`, then saves the result to Photos. `Remuxer` calls the sibling
  `BokkiEncoderCore.LosslessCopy`. `EncoderOutputPolicy` supplies codec, dimensions and container.
  Keep clean cut eligibility, exact source ranges, transforms, color and metadata checks across
  shared core updates. Copy-only must stop when encoding is required. FINALiER project export
  packages the media separately. The sample lesson does not change the encoder API.

### BOKKI CAM → Editor → Filter

See [the four-app conventions](../../BOKKI%20Cam/docs/bokki-apps.md).
Editor reads the selected videos locally through Photos. A CAM software prefix or capture
dictionary identifies likely CAM footage. The source track supplies resolution, orientation,
color and frame rate. The More menu shows shooting details and can sort untouched camera
takes by their Photos dates in one undo step. It leaves ties in selection order. The export
sheet can reset format choices to original MOV without undoing the edit.

The CAM look selection, the v1 full-frame applied flag, the calibration matrix's applied flag
and Filter's QR-consumed marker have different meanings. Editor does not apply a LUT automatically.
A single-source MOV preserves the source's flags on a direct copy. When the encoder changes
any pictures, including a cut boundary, it removes the editable-original flag and recipe
version from an unapplied recipe. Mixed-source output must not inherit one take's CAM
software, capture dictionary, calibration or QR status. MP4 and Photos round trips can lose metadata.
Editor excludes conflicting roles and duplicate recipe keys from color matching. It verifies
the actual camera fields after the MOV write and audio mix. Conforming a lower-rate source
now fills repeated frame times on the reference clock. See `docs/ENGINE.md` for the rules.
The web demo at `design/preview/?cam=1` uses illustrative times and CSS color settings.
It shows two originals and a processed shot. Sorting keeps the chosen strength.

## Earlier product scope (2026-11-14)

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
- Automatic subtitles were outside the original scope. The 2.0 direction above supersedes this.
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

| 99 | `8d17eb2` (bump `63fb386`) | VALID (2026-12-04, delivery `c5564ac4`). Version 1.0.1 (iPhone only). Over 98: code-review fixes — the export sheet's "Small file" is no longer kept with the edit, a leftover fit is not saved, `addClips` measures the dissolve frame before building the preview (ENGINE.md 2026-12-04, "After build 98"). LGPL pair made and on the site (TESTING.md). Previously attached to 1.0.1 (created 2026-12-04, release after approval; What's New from the listing drafts, not submitted). **Not seen on a device.** |
| 100 | `e46cd02` (bump `3df1311`) | VALID (2026-12-14, delivery `bae4858a`). Version 1.0.1 (iPhone + iPad, `TARGETED_DEVICE_FAMILY "1,2"`). Over 99: iPad mode step 1 (`H`), PostHog anonymous usage events (off without key, `P`), lane tap fallback (`RawLaneTouch`, `b1f8ca9`), `RecentProjectCard` hit-testing fix and `CanvasStartSheet` `[.medium, .large]` detents (`aa9077d`). `tools/testflight.sh` `._*` cleanup verified (`V4`). LGPL pair made (TESTING.md), not on the site. **Not attached to a version (not for 1.0.1 — iPad included), not seen on a device.** |
| 101 | Working tree based on `ceb38fb`, no release commit | VALID (2026-12-15, delivery `3c788693`). Version 1.0.1 for iPhone and iPad. Includes Creator v1 import, camera look handling, timeline recovery, captions, narration and Beginner icon. PostHog disabled. No new tester groups, App Store attachment or review submission. No LGPL pair yet. Build 101 has not been run on a device. See TESTING.md for the signed IPA and source hashes. |
| 102 | Working tree based on `ceb38fb`, no release commit | TestFlight 1.0.1 for iPhone and iPad. VALID (2026-12-18, delivery `56f06381`). Release IPA from `local-102.ZESwSZ`. No App Store submission. |
| 103 | `dff2577` | 1.0.1 iPhone Release. Recovery, media safety, optional connections. VALID. Submitted 2026-12-27. Withdrawn for 104. |
| 104 | `23adadd` | Universal iPhone and iPad 1.0.1. VALID, submitted 2026-12-27. READY_FOR_SALE verified 2027-01-01. |

**Version 1.0 (build 95) release history**: submitted by the owner on 2026-12-02, approved and released automatically
(`READY_FOR_SALE` read on 2026-12-03). Approved 1.0 takes no more builds, so the generator is at 1.0.1. What each round of 2026-11-29 to 12-01 changed (builds 94 and 95) is in
`docs/archive/STATUS-history-builds-94-95.md`.

## Decisions in force

- 2026-12-06 (owner): iPad mode, step 1 = the proposal's P0 plus keyboard shortcuts; Split View and Stage Manager supported
  (narrow window = phone layout). Merged into main (`db274a8`), in **build 100** on TestFlight (not for 1.0.1); checks in
  `test.md` H1–H4, how it works in `App/README.md` "아이패드".
- 2026-12-27: The owner requested iPhone and iPad together starting with 1.0.1 (104).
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

[작업표](../test.md)에서 현재 우선순위, 대표 결정 사항(§1), 구현(§2), 자동 검증(§3), 실기기 확인(§4)을 관리한다.

## Commands

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
tools/testflight.sh --check     # credentials and tools only; the real run only when the owner says so
```

Build, test and device commands are in `CLAUDE.md` ("Building and testing") and `docs/TESTING.md`.
