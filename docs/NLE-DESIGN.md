# Multi-track NLE (design, 2026-10-20)

Decision (owner): clips can be placed independently of the order the video files were added, like an editor, and the timeline
gets several tracks. The lossless-first principle stays: only what must change is re-encoded.

## Today
`EditProject` = `clips` (sources) + `cuts` (an ordered list; each cut is a range of one clip). The timeline is one magnetic
track: cut N starts where cut N-1 ends (minus a dissolve). `EditPlan` = the kept cuts in order; `CutExporter` copies each
segment's samples (stream copy) and re-encodes only partial GOPs / different formats / speed. The preview is one
`AVMutableComposition` with one video track (+ one overlay track for dissolves).

## Target model
- `Track { id, kind (video | audio), order, isMuted, isHidden }`. Video tracks stack (higher order is on top). Every project has V1 and A1.
- `Cut` gains `trackID` and `timelineStart: RationalTime?`. `nil` = magnetic (follows the previous cut on its track, today's
  behaviour, so every existing project loads unchanged: all cuts on V1, magnetic). A set start places the cut anywhere (gaps allowed).
- A cut's audio is part of it (linked); a detached audio cut goes on an audio track.
- The output timeline = the union of all placed cuts. A gap on V1 with nothing above is black picture and silence.

## Rules for the export (what stays lossless)
1. Only V1 has cuts, no overlaps, no gaps: exactly today's stream copy path.
2. A gap on V1 (nothing above it): a rendered black segment of that length, the rest stays a copy.
3. Overlap (a cut on V2 over V1, or a dissolve): rendered only for the overlapping seconds (what `Dissolve.swift` already does for dissolves, generalised to a compositor with layer order, opacity and position/scale).
4. Audio tracks mix: a region with one audio source stays a copy; a region with several is mixed and re-encoded.
5. The verifier checks every region by the same rules as today (frames and bursts), per output region.

## Stages (each one shippable, each keeps all old projects working)
1. (done, build 29) Data: `Track`, `Cut.trackID/timelineStart`, migration (version 6), `timelineStart(of:)` honoring explicit starts and gaps, unit tests. No UI change.
2. (done, build 30) Engine: `EditPlan` with gaps (black filler segments) and the export + verifier + preview for it. A single-track timeline with gaps works end to end.
3. (done, build 31, as decided: drag stays magnetic; gaps via a button, deleted by tapping them; whole-video tile drag) UI, single track: drag a cut anywhere on the timeline (free position, not only reorder), drop on the gap area, snapping to cut edges and the playhead.
4. (done, build 32: no overlay trim yet, no preview gestures) Engine + UI, second video track (overlay): layered preview composition, rendered overlap export, track header (hide/mute), drag between tracks.
5. (done, build 34; FINALiER has one video track and no audio tracks, so those are noted, not exported) Audio tracks (detach audio, music bed), mixing export, FINALiER `track_id/track_order` round trip (V1 = `video_track_0`).

## Open questions for the owner (ask before stage 3)
- Gaps: black + silence, or must the timeline always close up (ripple) unless the user drags?
- Overlay clips: only pictures on top (opacity/position), or also split-screen layouts?
