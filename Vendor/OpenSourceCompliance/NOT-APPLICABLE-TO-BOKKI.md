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

## What used to be outstanding, and where it stands (2026-10-24)

1. ~~LGPL 2.1 §6: ship (or offer) the complete corresponding source **and** allow relinking. The
   source side exists; the relinking side is not archived yet.~~ **Done.** `bokki/prepare_source_bundle.sh`
   and `bokki/prepare_relink_materials.sh` build both halves for one release, and the relink script
   refuses to package unless its link command reproduces the shipped binary byte for byte. See
   `bokki/README.md`.
2. ~~The written offer needs a stable URL that hosts the source bundle.~~ **Decided:** one pair of
   tarballs per release under `https://bokkiyaw.com/products/editor/opensource/`, never renamed or
   deleted. Uploading them is a human step; the site side is specified in `docs/site/CODEX-PROMPT.md`.
3. ~~Static linking versus relinking: dynamic framework, or offer plus objects?~~ **Decided: offer
   plus objects.** The residual risk is real and is stated rather than hidden — a relinked unsigned
   binary is not installable by an end user on a non-jailbroken device, so what the offer buys is
   the legal ability to relink, not a working unsigned install path.
