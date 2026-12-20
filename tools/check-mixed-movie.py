"""Regression for the original-priority MOV made from make-framing-fixtures.sh."""

import argparse
import hashlib
import json
import subprocess
from pathlib import Path


def run(tool, *args):
    result = subprocess.run([tool, "-v", "error", *args], capture_output=True, check=True)
    if result.stderr:
        raise SystemExit(result.stderr.decode(errors="replace")[:500])
    return result.stdout


def packets(movie, stream):
    result = run("ffprobe", "-select_streams", stream, "-show_packets", "-show_entries",
                 "packet=pts_time,data_hash", "-show_data_hash", "sha256", "-of", "json", movie)
    return json.loads(result)["packets"]


def frame(movie, seconds, direct):
    seek = ["-ss", str(seconds)]
    args = [*seek, "-i", movie] if direct else ["-reinit_filter", "0", "-i", movie, *seek]
    data = run("ffmpeg", *args, "-map", "0:v:0", "-frames:v", "1", "-pix_fmt", "yuv420p",
               "-f", "rawvideo", "-")
    if len(data) != 1280 * 720 * 3 // 2:
        raise SystemExit(f"No complete 720p frame at {seconds}s, direct={direct}")
    return hashlib.sha256(data).digest()


def check(movie, landscape):
    for kind in ["v:0", "a:0"]:
        original = packets(landscape, kind)
        output = packets(movie, kind)
        if not original or len(output) <= len(original):
            raise SystemExit(f"Missing samples for {kind}")
        for i, (a, b) in enumerate(zip(original, output[-len(original):])):
            if a["data_hash"] != b["data_hash"] or abs(float(b["pts_time"]) - float(a["pts_time"]) - 6) > 1e-6:
                raise SystemExit(f"Copied {kind} packet {i} differs in contents or presentation time")
        print(f"{kind} matches all {len(original)} source packets at +6 seconds")
        if kind == "v:0":
            times = sorted(float(p["pts_time"]) for p in output)
            if len(times) != 300 or any(abs(t - i / 30) > 1e-6 for i, t in enumerate(times)):
                raise SystemExit("Expected exactly 300 video timestamps at 30 fps")
    for t in [0, 1, 2.966, 3, 4, 5.966, 6, 6.033, 6.066, 7, 9.9, 9.966]:
        if frame(movie, t, True) != frame(movie, t, False):
            raise SystemExit(f"Seek mismatch at {t}s")
    print("300 video timestamps and 12 direct seeks match")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    parser.add_argument("landscape", type=Path, help="Original bk7-landscape.mov")
    args = parser.parse_args()
    check(args.movie, args.landscape)
