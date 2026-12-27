#!/bin/zsh
# Pulls what the app uploaded to iCloud Drive › BOKKI Editor (Settings › iCloud Drive) onto this Mac and verifies every file
# against its manifest.json (size + SHA-256), so a download that is still partial is never mistaken for the original.
# Usage: tools/pull-icloud.sh [Logs|Videos] [dest-dir]     (default: both, into ~/Documents/BOKKI-icloud)
set -eu
setopt pipefail
SRC="${BOKKI_ICLOUD_SRC:-$HOME/Library/Mobile Documents/iCloud~com~bokki~editor/Documents}"
KIND="${1:-}"; DEST="${2:-$HOME/Documents/BOKKI-icloud}"
[[ -d "$SRC" ]] || { echo "iCloud folder not found: $SRC (open the app once and sign in to iCloud Drive)"; exit 1; }
case "$KIND" in
  '') kinds=(Logs Videos) ;;
  Logs|Videos) kinds=("$KIND") ;;
  *) echo "expected Logs or Videos" >&2; exit 64 ;;
esac
mkdir -p "$DEST"
failed=0
for sub in "${kinds[@]}"; do
  [[ -d "$SRC/$sub" ]] || continue
  # ask iCloud to download everything that is only a placeholder (.name.icloud), then wait for it
  find "$SRC/$sub" -name '.*.icloud' | while IFS= read -r p; do brctl download "${p%/*}/$(basename "$p" | sed 's/^\.//; s/\.icloud$//')" 2>/dev/null || true; done
  for i in {1..120}; do
    pending=$(find "$SRC/$sub" -name '.*.icloud' -print -quit)
    [[ -z "$pending" ]] && break
    sleep 5
  done
  pending=$(find "$SRC/$sub" -name '.*.icloud' -print -quit)
  if [[ -n "$pending" ]]; then
    echo "Incomplete iCloud download: $sub" >&2
    failed=1
    continue
  fi
  for dir in "$SRC/$sub"/*(N/); do
    target="$DEST/$sub/${dir:t}"
    if ! python3 - "$dir" "$target" <<'PY'
import hashlib, json, os, shutil, sys, tempfile
from pathlib import Path

source, target = map(Path, sys.argv[1:])
if source.resolve() in target.resolve().parents or source.resolve() == target.resolve():
    sys.exit("Destination must be outside the source folder")
manifest = (source / "manifest.json").read_bytes()
files = json.loads(manifest)["files"]
if not isinstance(files, list):
    sys.exit("Invalid file list in " + str(source))

def verify(folder):
    record = folder / "manifest.json"
    if folder.is_symlink() or record.is_symlink() or record.read_bytes() != manifest:
        sys.exit("Different manifest, preserving " + str(folder))
    for entry in files:
        name = entry["name"]
        if not name or name in (".", "..") or Path(name).name != name:
            sys.exit("Invalid file name in " + str(source))
        path = folder / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size != entry["bytes"]:
            sys.exit("Missing or incomplete file: " + str(path))
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1 << 22), b""):
                digest.update(chunk)
        if digest.hexdigest() != entry["sha256"]:
            sys.exit("Checksum mismatch: " + str(path))

if os.path.lexists(target):
    # Older versions sometimes left a manifest next to an incomplete copy.
    verify(target)
else:
    target.parent.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(target.parent).free <= sum(f["bytes"] for f in files) + 200000 * 1024:
        sys.exit("Not enough free space for " + str(target))
    with tempfile.TemporaryDirectory(prefix=".bokki-pull-", dir=str(target.parent)) as work:
        staged = Path(work) / "copy"
        shutil.copytree(source, staged, symlinks=True)
        verify(staged)
        if os.path.lexists(target):
            sys.exit("Destination already exists: " + str(target))
        staged.rename(target)
print(f"verified {target} ({len(files)} files)")
PY
    then
      echo "FAILED $target — existing files preserved" >&2
      failed=1
    fi
  done
done
exit "$failed"
