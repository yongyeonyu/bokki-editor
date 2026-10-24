# Multi-track NLE (design, 2026-10-20 — implemented through build 72)

Decision (owner): clips can be placed independently of the order the video files were added, like an editor, and the timeline
gets several tracks. The lossless-first principle stays: only what must change is re-encoded.

**Status: every stage below is done.** The app now has 3 overlay lanes (video or still pictures), 2 sound lanes and 1 subtitle
lane; the engine model is `EditProject` with `overlays`, `audioClips`, `subtitles` and `gapBefore`, all described in
`ENGINE.md`. What is left is not in this document's scope — see `docs/NEXT-SESSION-PROMPT.md`.

## Where it started (2026-10-20)

`EditProject` = `clips` (sources) + `cuts` (an ordered list; each cut is a range of one clip). The timeline was one magnetic
track: cut N starts where cut N-1 ends (minus a dissolve). `EditPlan` = the kept cuts in order; `CutExporter` copies each
segment's samples (stream copy) and re-encodes only partial GOPs / different formats / speed. The preview was one
`AVMutableComposition` with one video track (+ one overlay track for dissolves).

## Target model

- `Track { id, kind (video | audio), order, isMuted, isHidden }`. Video tracks stack (higher order is on top). Every project has V1 and A1.
- `Cut` gains `trackID` and `timelineStart: RationalTime?`. `nil` = magnetic (follows the previous cut on its track, today's
  behaviour, so every existing project loads unchanged: all cuts on V1, magnetic). A set start places the cut anywhere (gaps allowed).
- A cut's audio is part of it (linked); a detached audio cut goes on an audio track.
- The output timeline = the union of all placed cuts. A gap on V1 with nothing above is black picture and silence.

## Rules for the export (what stays lossless)

1. Only V1 has cuts, no overlaps, no gaps: exactly the original stream copy path.
2. A gap on V1 (nothing above it): a rendered black segment of that length, the rest stays a copy.
3. Overlap (a cut on V2 over V1, or a dissolve): rendered only for the overlapping seconds (what `Dissolve.swift` already does for dissolves, generalised to a compositor with layer order, opacity and position/scale).
4. Audio tracks mix: a region with one audio source stays a copy; a region with several is mixed and re-encoded.
5. The verifier checks every region by the same rules as today (frames and bursts), per output region.

## Stages (each one shippable, each keeps all old projects working)

1. (done, build 29) Data: `Track`, `Cut.trackID/timelineStart`, migration (version 6), `timelineStart(of:)` honoring explicit starts and gaps, unit tests. No UI change.
2. (done, build 30) Engine: `EditPlan` with gaps (black filler segments) and the export + verifier + preview for it. A single-track timeline with gaps works end to end.
3. (done, build 31) UI, single track: gaps via a button, deleted by tapping them; a whole video moves by dragging its tile. Drag on the timeline stays magnetic (reorder) — the decision below.
4. (done, build 32; overlay trim build 34, drag/pinch on the preview build 33) Engine + UI, second video track (overlay): layered preview composition, rendered overlap export, lane above the strip, settings sheet.
5. (done, build 34; FINALiER has one video track and no audio tracks, so those are noted, not exported) Audio tracks (detach audio, music bed), mixing export, FINALiER `track_id/track_order` round trip (V1 = `video_track_0`).
6. (done, build 35) Three overlay lanes (videos and still pictures), two sound lanes, one subtitle lane; subtitles anchored to footage, burned in or exported as `.srt`.

## Decisions taken (these were the open questions)

- **Gaps**: black picture and silence in the output; deleting a cut still closes the space up (ripple) in the output. A gap is a
  relative `gapBefore` on the following cut, so trimming or deleting earlier cuts never changes a gap's length.
- **Overlay clips**: opacity, position and size only — no split-screen layouts. Dragging and pinching on the preview moves and
  resizes the selected overlay.
- **Dragging on the timeline** stays magnetic (reorder). Free placement is expressed with gaps, not by dropping a cut anywhere.
- **Subtitles** follow their footage and are carried at output times in `EditPlan.subtitles`.
- **NLE features are Pro** (paywall `.multitrack`).
