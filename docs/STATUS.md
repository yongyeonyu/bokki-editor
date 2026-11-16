# BOKKI Editor — status (2026-11-16)

This is the one current-state document. It replaces `docs/NEXT-SESSION-PROMPT.md` and `temp.md`. Engine history is in
`docs/ENGINE.md`, test records in `docs/TESTING.md`, what the store submission still needs in
`docs/store/release-checklist.md`, working rules in `CLAUDE.md`.

## What the product is (owner's decision, 2026-11-14)

**A cut-only video editor for complete beginners.** Someone who can't edit joins the videos they shot into one file
and watches it on a TV. Five things, nothing more: join videos, cut out what isn't wanted (split, reorder and move
easily), a transition (dissolve), simple text, music. Exports are fast, and iPhone clips shot with the same settings
join losslessly. Results can be sent on to FINALiER. Portfolio: BOKKI Cam → BOKKI Filter → **BOKKI Editor** → FINALiER.

- Deleted cuts stay where they were, dimmed (never hidden).
- "Dimming" meant the dissolve; there is no separate fade-to-black transition.
- MOV by default, MP4 as a choice. Turn, mirror and crop per clip.
- Paid app, **$0.99**, every feature from the first launch.
- No pro features and no automatic subtitles.
- The encoder core is shared with BOKKI Encoder and FINALiER through `../bokki-encoder-kit` (`BokkiEncoderCore`
  01.00.00). The Encoder and FINALiER sides sit on `encoder-core-kit` branches in their own worktrees, not merged.

## Builds

| Build | Source | State |
|---|---|---|
| 76 | `809d53f` | Attached to version 1.0. Still has the in-app purchase. **Must be replaced before submitting.** |
| 79 | `de16a32` | First build without purchase or trial. TestFlight only. |
| 80, 81 | `4119d0a`, `67dd11e` | Tile dragging. TestFlight only. |
| 82 | this round (see the commit log) | Review fixes, sample videos, refactors. TestFlight only. |
| 83 | `068dd8a` | Engine review round 2 (cancel, temp files, fades under overlays, mix check memory, fallback round), a long press no longer carries into the next swipe. TestFlight only, VALID. |
| 84 | `096ee14` | Handle tap-select trims at once; bottom bar scrolls sideways, More menus gone, undo/redo at its right end. TestFlight only, VALID. |
| 85 | `118d281` | Trim leaves a hatched deleted piece and pushes the boundary; SRT import: Korean code page, <b>/<i>/colour, output times, keep or replace. TestFlight only, VALID. |

## This round (2026-11-16)

- **Sample videos**: the empty editor offers "Try with sample videos". Six bundled clips go into Photos once (an
  album "BOKKI Samples" with full access; only added with limited access) and open joined. A sample deleted from Photos is
  added again on its own. Access denied says so instead of doing nothing.
- **Review fixes, editor**: edits that throw no longer leave a half-applied state, selections of deleted pieces are
  cleared, playback pauses before an edit, an export can't be started twice or cancelled while saving to Photos,
  closing the editor stops its export, "Save without verifying" can't save twice, the end-of-playback observer only
  reacts to the current item, drags cancelled by the system end the touch, the preview's accessibility element no
  longer swallows the empty editor's buttons, the full-screen preview has a VoiceOver escape, the seconds unit is
  localized, the design-system page is Debug-only.
- **Review fixes, engine**: listed in `docs/ENGINE.md`, "Review fixes (2026-11-16)".
- **Refactors**: `EditorView.swift` split into `EditorSheets.swift`, `ExportViews.swift`, `PreviewOverlays.swift`;
  `EditorModel.swift` split into `EditorModel+Layers.swift`, `+Touches.swift`, `+Debug.swift`. No behaviour change.
- **Release copy**: the listings no longer promise "nothing is saved" or "videos never leave your device"; the review
  notes lead with the sample button; paywall remnants removed from the README and comments.
- **Store creatives**: iOS 27 header and search-result images are on App Store Connect (EN and KO, made with
  `tools/store_creatives.py`).
- Test clips moved from `--help/` to `Tests/Fixtures/clips/`.

## Open, in order

1. **Owner, App Store Connect**: set the price to $0.99, remove the in-app purchase `com.bokki.editor.pro`, attach a
   current build (82 or later) to version 1.0, push the review notes (`tools/asc.py review`) and the listing text,
   answer the App Privacy questionnaire ("Data Not Collected"), Paid Applications agreement.
2. **Owner, site**: support, privacy, product and open-source pages still answer 404. The source is
   `~/Documents/bokkiyaw-site`; production deploys belong to the main session after the owner says so.
3. **LGPL**: the relink materials were made for build 76. Each shipped build needs its own pair
   (`Vendor/OpenSourceCompliance/bokki/README.md`). The relink script now reads `minimumOS` from the link command (it was
   hard-coded to 17); it does not include `bokki-encoder-kit` yet. Whether a written offer alone satisfies LGPL 2.1 §6 is the owner's legal call.
4. **Engine, still open from the review**: reference-frame memory; ProRes can't be re-encoded (a failing fallback round
   now keeps the earlier file); the free-space estimate; a decode check across a B-frame join; fades inside a dissolve.
   Fixed on 2026-11-16 (second round, `docs/ENGINE.md`): cancel, temporary files, fades under overlays, the mix check's
   memory, the fallback round. Not checked on a device.
5. **Timeline drag picked the cut up (owner's recording, build 82, 2026-11-16)**: a long press stayed armed into the next
   touch, so a quick swipe lifted the selected cut (blue) instead of moving the film. Every finger-down now clears it
   (`EditorModel.fingerDown`, via `RawTouchProbe`, which now runs outside UI tests too). The new UI test
   `testASwipeAfterALongPressMovesTheFilmAndNotTheCut` passed once; it was not run on the old build, and the reorder
   and swipe tests could not start (the Mac's load average was 50 to 125). **Not checked on a device.**
   **Handles (owner's idea, after build 83)**: a tap on a yellow handle of the selected cut selects it (drawn white and
   larger); a drag that starts on the selected handle trims at once, without the half-second hold. The other handle and
   a handle that was not tapped still wait for the hold, so a swipe near a boundary still moves the film. A second tap
   lets go. Lane pieces (overlay, sound, subtitle) still use the hold. Unit test `testASelectedHandleTrimsAtOnce`;
   not tried on a simulator or a device.
   **Bottom bar (owner's plan A, after build 83)**: every tool row scrolls sideways with fixed 66 pt tools, so the fifth
   tool is cut at the edge as a hint that there is more; the More menus are gone (overlay, photo, gap, subtitle file
   and image file are tools in the main row; transitions, screen, join, to-overlay and detach in the clip row).
   Undo and redo sit at the right end of every row and no longer in the transport row. Main row seen on a simulator;
   the clip, lane and gap rows only built.
   **Trim after build 84 (owner's call)**: shortening a cut leaves the footage it gave up as a deleted (hatched) piece
   beside it, so the next cut keeps its footage and nothing after it moves (before, a kept neighbour of the same clip took
   the footage back). Lengthening fills deleted pieces first, then pushes the boundary into the kept cut right beside them;
   a cut that was moved elsewhere on the timeline is not eaten into from afar. `EditProject.trim`; tests
   `testShorteningLeavesADeletedPieceAndLengtheningPushesTheBoundary`, `testShorteningTheStartKeepsTheGapInFront`. Engine
   suite 173 passed; not tried on a simulator or a device.
   **SRT import after build 84 (owner's picks 1–4)**: the "자막 파일" tool now reads UTF-8, UTF-16 with a byte-order mark
   and CP949/EUC-KR; takes `<b>`, `<i>`, `<font color>` (and ASS `{\b1}` / `{\i1}`) out of the text and makes them the
   subtitle's own look (one look per subtitle; the new `SubtitleStyle.italic` and `color` are drawn in the preview and
   the burn-in, with an 기울임 chip and a 흰색으로 chip in the subtitle sheet); reads the file's times as output times
   (deleted cuts closed up), so an SRT exported from here comes back where it was; and when cues run into subtitles
   already there, asks "파일 자막으로 바꾸기 / 기존 자막 유지". Engine tests in `SubtitleFittingTests`; the app compiles;
   the dialog, the preview drawing and a real Korean file are not tried on a simulator or a device.
6. **Editor, still open**: offline (iCloud-only) clips in a saved project, iCloud download progress and cancel,
   no progress while videos are being inserted, the transport row on an iPhone SE and with long labels, fixed-height
   sheets without scrolling at large text sizes, a language switch rebuilds the root view, deleting the project that
   is open.
7. **Not checked on a device**: the new picture (turn/crop) sheet and MP4 choice, MP4 on a TV, iPad and landscape,
   the sample flow on a real library.
8. Store screenshots show an older UI; regenerate with `StoreShotsUITests` and `tools/store_frames.py`.
9. **UI tests on the simulator**: tapping the picture strip at 30 % of its width does not always select the cut, in
   this round's build and in the build before it alike. `testSpeedAdjust…` and `testAddingVideosLetsGoOfTheSelectedCutFirst`
   fail on it every time, `testEmptyLanePills…` now and then (`docs/TESTING.md`, 2026-11-16). Find out whether the tap
   lands before the clip starts (the playhead is in the middle) or the selection really is lost.

## Commands

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor

# engine (173 tests); only ** TEST SUCCEEDED ** counts
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core

# app UI tests on a simulator
xcodebuild build-for-testing -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=<UDID> -derivedDataPath $X/dd
xcodebuild test-without-building -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=<UDID> \
  -derivedDataPath $X/dd -only-testing:BOKKIUITests/SampleVideosUITests

# TestFlight (only when the owner says so)
tools/testflight.sh
```

Device commands (install, launch with arguments, pull logs, screenshots) are in `docs/TESTING.md`.
