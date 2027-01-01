#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d "${TMPDIR:?}/bridge-check.XXXXXX")
ffmpeg -v error -f lavfi -i testsrc2=size=160x90:rate=30 -f lavfi -i sine=frequency=500:sample_rate=16000 \
  -t 2 -c:v libx264 -threads 1 -bf 2 -c:a aac -movflags +faststart "$dir/full.mov"
head -c $(( $(stat -f %z "$dir/full.mov") / 2 )) "$dir/full.mov" >"$dir/truncated.mov"
clang tools/check-decode-bridge.c $(pkg-config --cflags --libs libavcodec libavformat libavutil libswscale libswresample) -o "$dir/test"
"$dir/test" "$dir/full.mov" "$dir/truncated.mov"
