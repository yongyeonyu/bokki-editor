# This directory is Taption Encoder's release gate, not BOKKI's

Everything in this folder was carried over from Taption Encoder, which ships
**libVLC / MobileVLCKit**. BOKKI Editor ships **no libVLC** — its only
third-party component is the statically linked FFmpeg 8.1.1 decode bridge in
`Vendor/FFmpegLGPLDecodeBridge`.

That makes the following files inapplicable to BOKKI, and actively misleading if
they are treated as BOKKI's licence record:

- `libvlc-ios-provenance.json` — pins the SwiftVLC package and libVLC archive.
- `libvlc-ios-contrib-manifest.tsv` — 56 VideoLAN contrib source archives.
- `generate_libvlc_contrib_notices.sh` — builds a libVLC contrib notice.
- `legal-approval.pending.json` — a pending template whose `bundleIdentifier`
  is `com.taption.encoder`, i.e. not this app.
- `verify_public_distribution_gate.sh` — checks the libVLC inventory, so on
  BOKKI it would pass or fail against the wrong component list.

Running any of those against BOKKI gives a false answer. Either delete this
folder from the BOKKI tree or keep it strictly as reference for Taption.

## What BOKKI's licence record actually is

- Component: FFmpeg 8.1.1, LGPL-2.1-or-later, statically linked, decode only.
- Build: `Vendor/FFmpegLGPLDecodeBridge/build_ffmpeg_lgpl_decode_bridge.sh`
  (no `--enable-gpl`, no `--enable-nonfree`, no external libraries).
- Bridge source: `Vendor/FFmpegLGPLDecodeBridge/Sources`.
- Notice shown in the app: `App/Sources/OpenSource/FFmpeg-LGPL-Decode-Bridge.txt`,
  reachable at Settings → About → Open-source notices.
- Licence texts shown in the app: `App/Sources/OpenSource/LGPL-2.1.txt`,
  `LGPL-3.0.txt`.
- Provenance and the full flag list: `FFMPEG_LGPL_DECODE_BRIDGE_BUILD.txt`.

## Still outstanding before a public release

1. Static linking means LGPL 2.1 §6 applies: ship (or offer) the complete
   corresponding source **and** allow relinking. The source side exists; the
   relinking side — the app's own object files plus the exact link command for
   each release — is not archived yet.
2. The written offer needs a stable URL that hosts the source bundle. The in-app
   text currently points at the store page's support link, which only works if
   that link actually answers.
3. App Store distribution and LGPL §6 relinking are a known tension (DRM,
   Apple's terms). Either ship FFmpeg as a dynamic framework inside the bundle,
   which makes relinking practical, or have the offer + object files reviewed
   before shipping. This is a release decision, not a code one.
