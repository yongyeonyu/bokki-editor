# Notes for App Review

BOKKI Editor edits videos from the Photos library and saves the result as a **new** video in the
library. Originals are never modified. No account, no network requests of its own, no tracking.

## How to try it

The app opens on a start screen with three steps (choose, delete, save). **The quickest way in is
"Practice with sample videos"**: it adds six short sample videos (a day at the sea, bundled in the app)
to Photos once, in an album called "BOKKI Samples" when full access is given, and opens them joined in
the editor. Nothing else is added to the library, and only when that button is tapped. "How to use"
opens the built-in guide.

1. Allow Photos access when asked (full or limited access both work).
2. Tap **Practice with sample videos**, or **Choose videos** and pick your own from the album grid.
3. A one-line hint above the tools says what to do next. Under the preview are the time, the
   transport (jump to a cut edge, step one frame, play, step one frame, next cut). Swipe the preview
   left or right to move between videos.
4. The timeline shows the picture strip with thumbnails, with lanes for overlays above it and for sound
   and subtitles below it. Deleted footage stays in place, hatched, so it can be brought back. Drag a
   cut's edge to trim it; long-press and drag a tile to move it.
5. The bottom tool row scrolls sideways: **Split**, **Delete**, **Media** (videos, photo, image file,
   empty stretch), **Music**, **Effects** (built-in sound effects or one from Files), **Text**, subtitle
   file (`.srt`), subtitle list, **Overlay**, with undo and redo at its right end. Selecting a cut shows
   its own tools (split, delete, speed and volume, filter, timelapse, transition, crop and turn,
   duplicate, join). A dimmed tool says why when tapped.
6. **Export** (top right) asks how to save: same as the original (MOV), for a TV or another device
   (MP4), or a small file; the detailed settings are under "More settings". The result is checked
   against the sources frame by frame before it is saved as a new video; if the check finds a
   difference, the app says what it found and offers to save anyway, marked as unverified. The done
   screen can share the saved video.

## Purchase model

The app is paid up front ($0.99). Every feature is available from the first launch. There is no trial, no
in-app purchase, no subscription and no account.

## What is in the app, in case it matters for review

- Lossless cuts, joining clips of different sizes and frame rates, speed 0.25×–16× with pitch kept,
  per-cut volume and fades, speed curves, transitions (dissolve, fade through black or white,
  push, zoom, wipe), crop, turn and mirror per clip, gaps.
- Overlay lanes (video or a still picture as a picture-in-picture), sound lanes (music from Files, or a
  clip's own sound detached), subtitles typed in or imported from `.srt`, burned in or exported as
  `.srt`.
- Filters (colour looks with a strength slider) per cut, and timelapse per cut (one picture every
  0.5 s to 60 s). A cut with a filter or a re-encoded timelapse is encoded again; the other cuts stay
  lossless.
- Ten built-in sound effects, made by the app itself (no third-party audio).
- Canvas 9:16 / 1:1 / 16:9 with fit or fill per clip, and a frame rate choice.
- Import of unusual containers (AVI, WMV, DV, MKV…) through a bundled FFmpeg decoder. Open-source
  notices are in Settings → About.

## Privacy

The app makes no network requests. The only network use is iOS downloading an iCloud-only video from
Photos when you open it. Nothing is collected.
