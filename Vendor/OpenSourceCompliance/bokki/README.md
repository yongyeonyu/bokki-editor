# BOKKI's licence record for FFmpeg (LGPL 2.1 §6)

The files in this folder are BOKKI's own; the rest of `Vendor/OpenSourceCompliance/` came from
Taption Encoder and does not describe this app (see `../NOT-APPLICABLE-TO-BOKKI.md`).

BOKKI ships **FFmpeg 8.1.1, LGPL-2.1-or-later, statically linked, decode only**. Static linking
means §6 applies: anyone who has the app must be able to get the corresponding source **and** to
relink the app against a modified FFmpeg. The decision for 1.0 is the classic pair — source
bundle plus object files and the link command — not a dynamic framework.

## What to run for each release

After the build has been uploaded (the build number must be final), make a **clean worktree at the commit the build
was made from, on the Mac disk**, and run the two scripts there. On the external exFAT drive the relinked binary came
out 16 bytes off and the script refused it (build 87, 2026-11-17); a dirty tree would package files the build did not
have. The worktree must sit next to `finalier-kit` and `bokki-encoder-kit` or the package does not resolve.
Remove it afterwards (`git worktree remove`); keep only the pair.

```sh
git worktree add ../bokki-lgpl-87 78da908   # the build's commit; beside ../finalier-kit and ../bokki-encoder-kit
cd ../bokki-lgpl-87
Vendor/OpenSourceCompliance/bokki/prepare_source_bundle.sh \
    --marketing-version 1.0 --build-version 87
Vendor/OpenSourceCompliance/bokki/prepare_relink_materials.sh \
    --marketing-version 1.0 --build-version 87
```

Both write into `build/opensource/` (not committed — they are release artefacts, not source). Copy the pair into the
main checkout's `build/opensource/`, record the SHA-256 values in `docs/TESTING.md` ("LGPL §6 자료, 빌드 N"), and
list them on the site's open-source page (owner's word before a production deploy).

| File | Size, build 87 | What it is |
|---|---|---|
| `BOKKIEditor-1.0-87-Source.tar.xz` | 11.7 MB | FFmpeg 8.1.1 tarball (SHA-256 checked against the pinned value), the bridge source, the build script, the configure flags, the licence texts |
| `BOKKIEditor-1.0-87-RelinkMaterials.tar.xz` | 5.2 MB | 64 object files in link order (with `BokkiEncoderCore.o` from `../bokki-encoder-kit`), `BOKKI.LinkFileList`, `BOKKI.swiftmodule`, the normalised link command, metadata |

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
