#!/bin/zsh
# Pulls what the app uploaded to iCloud Drive › BOKKI Editor (Settings › iCloud Drive) onto this Mac and verifies every file
# against its manifest.json (size + SHA-256), so a download that is still partial is never mistaken for the original.
# Usage: tools/pull-icloud.sh [Logs|Videos] [dest-dir]     (default: both, into ~/Documents/BOKKI-icloud)
set -eu
SRC="${BOKKI_ICLOUD_SRC:-$HOME/Library/Mobile Documents/iCloud~com~bokki~editor/Documents}"
KIND="${1:-}"; DEST="${2:-$HOME/Documents/BOKKI-icloud}"
[[ -d "$SRC" ]] || { echo "iCloud folder not found: $SRC (open the app once and sign in to iCloud Drive)"; exit 1; }
mkdir -p "$DEST"
for sub in ${KIND:-Logs Videos}; do
  [[ -d "$SRC/$sub" ]] || continue
  # ask iCloud to download everything that is only a placeholder (.name.icloud), then wait for it
  find "$SRC/$sub" -name '.*.icloud' | while read -r p; do brctl download "${p%/*}/$(basename "$p" | sed 's/^\.//; s/\.icloud$//')" 2>/dev/null || true; done
  for i in {1..120}; do [[ -z "$(find "$SRC/$sub" -name '.*.icloud' -print -quit)" ]] && break; sleep 5; done
  for dir in "$SRC/$sub"/*(N/); do
    name="${dir:t}"; target="$DEST/$sub/$name"
    [[ -f "$target/manifest.json" ]] && { echo "have   $sub/$name"; continue; }
    free=$(df -k "$DEST" | awk 'NR==2{print $4}'); need=$(du -sk "$dir" | awk '{print $1}')
    (( free > need + 2000000 )) || { echo "SKIP $sub/$name: needs ${need}K, only ${free}K free"; continue; }
    mkdir -p "$target"; cp -R "$dir/." "$target/"
    python3 - "$target" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]; m = json.load(open(os.path.join(d, "manifest.json"))); bad = 0
for f in m["files"]:
    p = os.path.join(d, f["name"]); h = hashlib.sha256()
    try:
        with open(p, "rb") as fh:
            for c in iter(lambda: fh.read(1 << 22), b""): h.update(c)
    except OSError: bad += 1; print("  MISSING", f["name"]); continue
    if os.path.getsize(p) != f["bytes"] or h.hexdigest() != f["sha256"]: bad += 1; print("  MISMATCH", f["name"])
print(("FAILED " if bad else "verified ") + d + f" ({len(m['files'])} files)"); sys.exit(1 if bad else 0)
PY
  done
done
