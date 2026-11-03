# BOKKI's licence record for FFmpeg (LGPL 2.1 §6)

The files in this folder are BOKKI's own; the rest of `Vendor/OpenSourceCompliance/` came from
Taption Encoder and does not describe this app (see `../NOT-APPLICABLE-TO-BOKKI.md`).

BOKKI ships **FFmpeg 8.1.1, LGPL-2.1-or-later, statically linked, decode only**. Static linking
means §6 applies: anyone who has the app must be able to get the corresponding source **and** to
relink the app against a modified FFmpeg. The decision for 1.0 is the classic pair — source
bundle plus object files and the link command — not a dynamic framework.

## What to run for each release

After the build has been uploaded (the build number must be final), from the repository root:

```sh
Vendor/OpenSourceCompliance/bokki/prepare_source_bundle.sh \
    --marketing-version 1.0 --build-version 75

Vendor/OpenSourceCompliance/bokki/prepare_relink_materials.sh \
    --marketing-version 1.0 --build-version 75
```

Both write into `build/opensource/` (not committed — they are release artefacts, not source):

| File | Size, build 75 | What it is |
|---|---|---|
| `BOKKIEditor-1.0-75-Source.tar.xz` | 11.7 MB | FFmpeg 8.1.1 tarball (SHA-256 checked against the pinned value), the bridge source, the build script, the configure flags, the licence texts |
| `BOKKIEditor-1.0-75-RelinkMaterials.tar.xz` | 4.0 MB | 46 object files in link order, `BOKKI.LinkFileList`, `BOKKI.swiftmodule`, the normalised link command, metadata |

Do not upload them (owner's decision, 2026-11-03). The relink materials carry a local path, so
the site's page, `https://bokkiyaw.com/products/editor/opensource/`, makes a written offer and
lists the SHA-256 values, and requests are answered from support@bokkiyaw.com. Keep each pair,
unchanged and never renamed, for as long as the offer runs: `build/` is not committed. Whether a
written offer alone meets LGPL 2.1 §6 has not been reviewed. See `docs/site/README.md`.

## What each script actually proves

`prepare_source_bundle.sh` refuses to package unless the FFmpeg tarball hashes to the value pinned
in `build_ffmpeg_lgpl_decode_bridge.sh`, so the archive cannot silently be the wrong version.

`prepare_relink_materials.sh` does not trust the archive it just wrote. It builds Release into
`build/relink-dd`, extracts the real link command from that build's activity log, normalises every
machine-specific path into a variable, then runs the command twice:

1. against the build's own object directory — the binary it writes must be **byte-identical** to
   the one that build produced (build 75: `9b7df23e…`), otherwise nothing is packaged;
2. from the extracted package layout — it must link with no extra input, which is what proves the
   set is self-contained.

The second run is not byte-identical on purpose: the link embeds a debug AST (`-add_ast_path`)
that records where `BOKKI.swiftmodule` was read from, so moving the package changes those bytes
and nothing else. Both facts are written into `relink-metadata.json` rather than asserted here.

Two things the scripts cannot check, and that no script can: whether Apple's delivery terms and
the LGPL sit together comfortably, and whether a relinked unsigned binary can be installed by the
person who asked for it. Those are legal and platform facts, not build facts. The package says so
in `RELINK_README.txt` rather than pretending otherwise.

## When a release is withdrawn

Keep the two tarballs up. The offer is tied to the binary having been distributed, not to it still
being on sale.
