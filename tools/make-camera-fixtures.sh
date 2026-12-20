#!/bin/sh
# Generate short, non-personal tracks with exact NTSC timestamps and a portrait display matrix.
# Synthetic color bars test metadata transport, not camera exposure or HDR appearance.
set -eu
cd "$(dirname "$0")/../Tests/Fixtures/clips"
work=$(mktemp -d)
trap 'rm -f "$work/source.mov"; rmdir "$work"' EXIT
make_camera_movie() {
    name=$1
    clock=$2
    shift 2
    ffmpeg -hide_banner -loglevel error -y -filter_threads 1 \
        -f lavfi -i "testsrc2=size=192x112:rate=$clock/1001:duration=2.002" \
        -f lavfi -i 'sine=frequency=550:sample_rate=48000:duration=2.002' \
        -threads:v 1 -bf 0 -g "$((clock/1000))" -flags +cgop -color_range tv "$@" \
        -c:a aac -b:a 64k -video_track_timescale "$clock" -movie_timescale "$clock" "$work/source.mov"
    ffmpeg -hide_banner -loglevel error -n -display_rotation 90 -i "$work/source.mov" -map 0 -c copy \
        -video_track_timescale "$clock" -movie_timescale "$clock" "$name.mov"
}
# CAM HEVC files can signal a 601 matrix alongside 709 primaries and transfer.
# Use a synthetic NTSC timebase to exercise both properties in the cut engine.
make_camera_movie camera-601-2997 30000 -c:v libx265 -tag:v hvc1 -pix_fmt yuv420p \
    -colorspace smpte170m -color_trc bt709 -color_primaries bt709 \
    -x265-params 'pools=none:frame-threads=1:log-level=error:open-gop=0:colorprim=1:transfer=1:colormatrix=6'
if [ "${1:-}" = "--matrix-only" ]; then exit 0; fi
# Reordered decode samples with a 1001-tick final sample, matching the Chart handoff.
ffmpeg -hide_banner -loglevel error -y -filter_threads 1 \
    -f lavfi -i "testsrc2=size=192x112:rate=30000/1001:duration=2.002" \
    -c:v libx264 -threads 1 -pix_fmt yuv420p -bf 3 -g 30 -x264-params "b-adapt=0:scenecut=0" \
    -video_track_timescale 30000 -movie_timescale 30000 camera-bframes-2997.mov
make_camera_movie camera-2997 30000 -c:v libx264 -x264-params 'colorprim=bt709:transfer=bt709:colormatrix=bt709' -pix_fmt yuv420p -colorspace bt709 -color_trc bt709 -color_primaries bt709
make_camera_movie camera-hlg-5994 60000 -c:v libx265 -tag:v hvc1 -pix_fmt yuv420p10le \
    -colorspace bt2020nc -color_trc arib-std-b67 -color_primaries bt2020 \
    -x265-params 'pools=none:frame-threads=1:log-level=error:open-gop=0:colorprim=9:transfer=18:colormatrix=9'
