# Notes for App Review

BOKKI Editor edits videos from the Photos library and saves the result as a **new** video in the
library. Originals are never modified. No account, no network requests of its own, no tracking.

## How to try it

The app opens on an empty editor. **The quickest way in is the "Try with sample videos" button** under
the **+**: it adds six short sample videos (a day at the sea, bundled in the app) to Photos once, in an
album called "BOKKI Samples" when full access is given, and opens them joined in the editor. Nothing
else is added to the library, and only when that button is tapped.

1. Allow Photos access when asked (full or limited access both work).
2. Tap **Try with sample videos**, or tap **+** and pick your own videos from the album grid.
3. Under the preview are the time, the transport (jump to a cut edge, step one frame, play, step one
   frame, next cut), undo and redo. Swipe the preview left or right to move between videos.
4. The timeline shows the picture strip with thumbnails, with lanes for overlays above it and for sound
   and subtitles below it. Drag a cut's edge to trim it; long-press and drag a tile to move it.
5. The bottom tool row: **Split**, **Delete**, **Text**, **Music** and **More** (overlay, gap,
   subtitles from `.srt`). Selecting a cut shows its own tools (speed and volume, fit or fill,
   dissolve, delete).
6. **Export** (top right) asks for the frame shape and size, then exports. The result is checked
   against the sources frame by frame before it is saved as a new video; if the check finds a
   difference, the app says what it found and offers to save anyway, marked as unverified.

## Purchase model

The app is paid up front ($0.99). Every feature is available from the first launch. There is no trial, no
in-app purchase, no subscription and no account.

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
Photos when you open it. Nothing is collected.
