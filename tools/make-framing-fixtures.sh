#!/bin/sh
# Sample-only inputs for CanvasSheetUITests. No simulator or Photos access.
# Usage: sh tools/make-framing-fixtures.sh /path/to/a/new/folder
set -eu
out=${1:?Pass a new folder for the three mixed-media fixtures}
samples="$(dirname "$0")/../App/Sources/Resources/Samples"
mkdir "$out"
encode() {
    ffmpeg -v error -n -filter_threads 1 -threads 1 -i "$samples/sample-$1.mp4" \
        -t "$2" -vf "$3,fps=30" -threads 1 -c:v libx264 -pix_fmt yuv420p \
        -c:a aac -ar 48000 -map_metadata -1 "$4"
}
# Bake the inverse quarter turn into the pixels. Playback must use the
# display matrix to recover the same orientation as sample 1.
encode 1 3 'scale=360:640,transpose=2' "$out/turn.mov"
encode 3 4 'crop=704:396,scale=1280:720' "$out/wide.mov"
ffmpeg -v error -n -ss 1 -i "$samples/sample-2.mp4" -frames:v 1 -map_metadata -1 -q:v 2 "$out/bk7-photo.jpg"
# macOS date. Newest first in the system picker, even if imported together.
stamp=$(date +%s)
ffmpeg -v error -n -i "$out/wide.mov" -map_metadata -1 -metadata creation_time="$(date -u -r "$((stamp-2))" +%FT%TZ)" \
    -c copy "$out/bk7-landscape.mov"
touch -t "$(date -r "$((stamp-1))" +%Y%m%d%H%M.%S)" "$out/bk7-photo.jpg"
ffmpeg -v error -n -display_rotation:v:0 -90 -i "$out/turn.mov" -map_metadata -1 \
    -metadata creation_time="$(date -u -r "$stamp" +%FT%TZ)" -c copy "$out/bk7-portrait.mov"
# Only the intermediate files created in this invocation's new folder.
rm "$out/turn.mov" "$out/wide.mov"
