# Notes for App Review

BOKKI Editor edits videos from the Photos library and saves the result as a **new** video in the
library. Originals are never modified. No account, no network requests of its own, no tracking.

## How to try it (build 76)

1. Allow Photos access. The start screen is an empty editor with a **+**; tap it and pick one or two
   videos from the album grid.
2. The editor is a single dark screen. Top bar: **×** (close) on the left; on the right the frame chip
   (e.g. 1080P), the grid button, a **⋯** button (More: add videos, save frame, projects, settings,
   revert) and the blue **Export**.
3. Under the preview there is a row with the time (mm:ss / total), the transport
   (**«  ‹  ▶  ›  »** — jump to cut edges, step one frame, play, step one frame, next cut), undo,
   redo and full screen.
4. The timeline has a ruler; overlay lanes above the picture strip; the picture strip with the **+**
   at its end; sound lanes and a subtitle lane below.
5. Tap a cut to select it. The tool row switches to the cut tools: **Split**, **Join**, **Fit/Fill**,
   **Speed/Volume**, **Delete**, and under **More** the pair **To overlay** and **Detach sound**.
   Drag a cut's edge to trim; drag its middle to move it.
6. **Export** opens a sheet with the canvas (9:16 / 1:1 / 16:9), the size and the frame rate, then
   exports. The result is verified against the sources frame by frame before it is saved; if
   verification fails the app offers to save anyway and marks the file unverified.

The device library of the review account may be empty. Please add two videos from the Photos app (or
record them) before testing — joining and the overlay lane both need at least two.

## Purchase model

Every feature is free for **7 days from first launch** (the date is kept in the keychain). After that a
single non-consumable in-app purchase, **"BOKKI Editor Unlock"** (`com.bokki.editor.pro`), unlocks the
app permanently. "Restore purchase" is in Settings and on the purchase sheet. There is no subscription
and no account.

## What is in the app, in case it matters for review

- Lossless cuts, joining clips of different sizes and frame rates, speed 0.25×–16× with pitch kept,
  per-cut volume and fades, dissolves, gaps.
- Overlay lanes (video or a still picture as a picture-in-picture), sound lanes (music from Files, or a
  clip's own sound detached), subtitles typed in or imported from `.srt`, burned in or exported as
  `.srt`.
- Canvas 9:16 / 1:1 / 16:9 with fit or fill per clip, and a frame rate choice.
- Import of unusual containers (AVI, WMV, DV, MKV…) through a bundled FFmpeg decoder. Open-source
  notices are in Settings → About.

## Privacy

The app makes no network requests. The only network use is iOS downloading an iCloud-only video from
Photos when you open it, and the App Store purchase APIs. Nothing is collected.
