"""Summarize saved QA01F/G runs without merging cold and repeat measurements."""
import re
import sys
from pathlib import Path


def read_run(path):
    text = path.read_text()
    kernel, build = text.splitlines()[:2]
    if "INVALID" in text or not text.endswith("failed=0 T0") or "thermal=1" in text:
        raise ValueError(f"{path}: invalid run or thermal change")
    turns = re.findall(r"^waits_ms=([0-9.,]+)$", text, re.M)
    waits = [[float(ms) for ms in row.split(",")] for row in turns]
    if (len(waits) != 2 or any(len(row) != 10 for row in waits)
            or text.count("2345154321 #10") != 2 or text.count(" stop0 swap0 ") != 2):
        raise ValueError(f"{path}: incomplete dial trace")
    rects = re.findall(r"^preview .*?(\(.*\))$", text, re.M)
    if not rects:
        raise ValueError(f"{path}: missing preview bounds")
    changes = sum(left != right for left, right in zip(rects, rects[1:]))
    values = [build, kernel, f"{waits[0][0]:.2f}", f"{max(waits[0]):.2f}", f"{waits[1][0]:.2f}", str(changes)]
    for phase in ("edit", "restore"):
        match = re.search(rf"300-{phase} MiB=[\d.]+/([\d.]+)/[\d.]+ n=\d+ p95=([\d.]+) max=([\d.]+) over34=(\d+) actionMax=([\d.]+) thermal=0", text)
        if not match:
            raise ValueError(f"{path}: missing {phase} at nominal temperature")
        peak, p95, longest, slow, action = match.groups()
        values.append(f"{p95}/{longest}/{slow}/{action}/{peak}")
    return " | ".join(values)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise SystemExit("Usage: compare_ipad.py QA01F.txt QA01G.txt [...]")
    print("Build | Kernel | Paused first | Paused max | Playing first | Bounds changes | Undo p95/max/>34/action/peak MiB | Restore p95/max/>34/action/peak MiB")
    for filename in sys.argv[1:]:
        print(read_run(Path(filename)))
