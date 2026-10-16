import sys, struct
def boxes(f, s, e):
    while s + 8 <= e:
        f.seek(s); sz, t = struct.unpack(">I4s", f.read(8)); h = 8
        if sz == 1: sz = struct.unpack(">Q", f.read(8))[0]; h = 16
        if sz == 0: sz = e - s
        yield t.decode("latin1"), s + h, s + sz
        s += sz
f = open(sys.argv[1], "rb"); f.seek(0, 2); end = f.tell()
moov = next((a, b) for t, a, b in boxes(f, 0, end) if t == "moov")
mv_ts = 1; traks = []
for t, a, b in boxes(f, *moov):
    if t == "mvhd": f.seek(a + 12); mv_ts, mv_dur = struct.unpack(">II", f.read(8)); print(f"movie timescale {mv_ts}, duration {mv_dur} ({mv_dur/mv_ts:.6f}s)")
    if t == "trak": traks.append((a, b))
for i, (a, b) in enumerate(traks):
    info = {}
    def walk(s, e):
        for t, x, y in boxes(f, s, e):
            if t in ("edts", "mdia", "minf", "stbl"): walk(x, y)
            elif t in ("elst", "mdhd", "hdlr", "stts", "stsz"): info[t] = (x, y)
    walk(a, b)
    f.seek(info["mdhd"][0]); f.seek(info["mdhd"][0] + 12); ts, dur = struct.unpack(">II", f.read(8))
    f.seek(info["hdlr"][0] + 8); sub = f.read(4).decode("latin1")
    f.seek(info["stsz"][0] + 8); cnt = struct.unpack(">I", f.read(4))[0]
    el = []
    if "elst" in info:
        f.seek(info["elst"][0]); f.read(4); n = struct.unpack(">I", f.read(4))[0]
        for _ in range(n):
            sd, mt, rate = struct.unpack(">IiI", f.read(12)); el.append((sd, mt))
    print(f"trak{i} {sub}: media ts={ts} dur={dur} samples={cnt} | elst(seg_dur@movie_ts, media_time)={el} -> plays {sum(s for s,_ in el)/mv_ts:.6f}s")
