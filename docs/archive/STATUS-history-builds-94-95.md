# STATUS history: the rounds that became builds 94 and 95 (moved out of docs/STATUS.md, 2026-12-02)

Kept as written at the time: "not in any build" and "not committed" below are out of date, all of it is in builds 94 and 95.
The test.md numbers point to `test-history-2026-12-02.md`.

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

