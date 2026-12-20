import Foundation

/// A rendered prefix has no decode delay. A following H.264 copy may have B-frames.
/// AVFoundation then writes two edits, separated by the decoder delay. Some readers
/// discard the format change with the first edit's preroll when seeking into the second.
/// Move that same delay to the start of the track. Never touch a source or sample bytes.
enum MixedMovieTiming {
    /// Only the small, unfragmented, moov-last layout written by our passthrough session.
    /// Unsupported layouts keep the original export. A write failure must abort the export.
    static func normalize(_ destination: URL, copiedFrames: Int) throws {
        let file = try FileHandle(forUpdating: destination)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        var position: UInt64 = 0
        for _ in 0..<16 {
            guard end - position >= 8 else { return }
            try file.seek(toOffset: position)
            guard let header = try file.read(upToCount: 8), header.count == 8 else { return }
            var length = UInt64(header.word(0))
            if length == 1 {
                guard let extended = try file.read(upToCount: 8), extended.count == 8 else { return }
                length = UInt64(extended.word(0)) << 32 | UInt64(extended.word(4))
                guard length >= 16 else { return }
            }
            guard length >= 8, length <= end - position else { return }
            if header.tag(4) == "moov" {
                guard length == end - position, length <= 8 * 1024 * 1024 else { return }
                try file.seek(toOffset: position)
                guard let movie = try file.read(upToCount: Int(length)), movie.count == length,
                      let fixed = normalized(movie, copiedFrames: copiedFrames) else { return }
                try file.seek(toOffset: position)
                try file.write(contentsOf: fixed)
                return
            }
            guard ["ftyp", "wide", "free", "mdat"].contains(header.tag(4)) else { return }
            position += length
        }
    }

    /// Box ranges exclude the header. Validate every sibling before using an offset.
    private static func boxes(_ data: Data, in range: Range<Int>, named name: String) -> [Range<Int>]? {
        var matches: [Range<Int>] = [], offset = range.lowerBound
        while offset < range.upperBound {
            guard range.upperBound - offset >= 8 else { return nil }
            let size = data.word(offset)
            guard size >= 8, size <= range.upperBound - offset else { return nil }
            if data.tag(offset + 4) == name { matches.append((offset + 8)..<(offset + size)) }
            offset += size
        }
        return matches
    }

    static func normalized(_ data: Data, copiedFrames: Int) -> Data? {
        func one(_ name: String, in range: Range<Int>) -> Range<Int>? {
            guard let all = boxes(data, in: range, named: name), all.count == 1 else { return nil }
            return all.first
        }
        func table(_ name: String, in range: Range<Int>, stride: Int) -> Int? {
            guard let box = one(name, in: range), box.count >= 8, data.word(box.lowerBound) == 0,
                  box.count == 8 + data.word(box.lowerBound + 4) * stride else { return nil }
            return box.lowerBound + 8
        }
        guard data.startIndex == 0, let movie = one("moov", in: data.indices),
              let header = one("mvhd", in: movie), header.count >= 20, data.word(header.lowerBound) == 0,
              let tracks = boxes(data, in: movie, named: "trak") else { return nil }
        let video = tracks.filter { track in
            guard let media = one("mdia", in: track), let handler = one("hdlr", in: media),
                  handler.count >= 12 else { return false }
            return data.tag(handler.lowerBound + 8) == "vide"
        }
        guard video.count == 1, let track = video.first, let media = one("mdia", in: track),
              let clock = one("mdhd", in: media), clock.count >= 20, data.word(clock.lowerBound) == 0,
              data.word(clock.lowerBound + 12) == data.word(header.lowerBound + 12),
              let info = one("minf", in: media), let samples = one("stbl", in: info),
              let formats = one("stsd", in: samples), formats.count >= 8,
              let avc = boxes(data, in: (formats.lowerBound + 8)..<formats.upperBound, named: "avc1"),
              avc.count >= 2, avc.count == data.word(formats.lowerBound + 4),
              let edits = one("edts", in: track), let edit = table("elst", in: edits, stride: 12),
              data.word(edit - 4) == 2, data.word(edit + 4) == 0,
              data.word(edit + 8) == 65536, data.word(edit + 20) == 65536,
              let decode = table("stts", in: samples, stride: 8), data.word(decode - 4) == 2,
              let offsets = table("ctts", in: samples, stride: 8), data.word(offsets - 4) >= 2,
              let sync = table("stss", in: samples, stride: 4),
              let shift = one("cslg", in: samples), shift.count == 24, data.word(shift.lowerBound) == 0,
              let sizes = one("stsz", in: samples), sizes.count >= 12 else { return nil }

        let prefix = data.word(offsets), count = data.word(sizes.lowerBound + 8)
        let step = data.word(decode + 4), duration = data.word(header.lowerBound + 16)
        let delay = data.word(edit + 16) - data.word(edit)
        guard count <= 1_000_000, prefix > 0, prefix < count, count - prefix == copiedFrames,
              step > 0, delay > 0, delay % step == 0, duration == count * step,
              data.word(edit) == prefix * step, data.word(edit + 12) == copiedFrames * step,
              data.word(clock.lowerBound + 16) == duration + delay,
              data.word(decode) == count - 1, data.word(decode + 8) == 1,
              data.word(decode + 12) == step + delay, data.word(offsets + 4) == 0,
              data.word(offsets + 12) == delay,
              data.word(shift.lowerBound + 4) == 0, data.word(shift.lowerBound + 16) == 0,
              (0..<data.word(sync - 4)).contains(where: { data.word(sync + 4 * $0) == prefix + 1 }) else { return nil }

        // Prove the second edit shows every copied sample exactly once, with no hidden
        // preroll, gaps or overlaps. A real trim or a variable clock must keep its edits.
        var seen = [Bool](repeating: false, count: copiedFrames)
        var index = 0, smallest = delay, largest = delay
        for run in 1..<data.word(offsets - 4) {
            let n = data.word(offsets + run * 8), offset = data.word(offsets + run * 8 + 4)
            guard n > 0, n <= copiedFrames - index, offset % step == 0 else { return nil }
            smallest = min(smallest, offset)
            largest = max(largest, offset)
            for _ in 0..<n {
                let shown = index + (offset - delay) / step
                guard seen.indices.contains(shown), !seen[shown] else { return nil }
                seen[shown] = true
                index += 1
            }
        }
        // When the final decoded sample is also the last picture shown, cslg can
        // include its padded stts duration. The movie edit still ends at mdhd.
        let finalOffset = data.word(offsets + 8 * data.word(offsets - 4) - 4)
        let end = data.word(shift.lowerBound + 20)
        guard index == copiedFrames, largest == data.word(shift.lowerBound + 12),
              end == duration + delay || (finalOffset == delay && end == duration + 2 * delay) else { return nil }

        // For each prefix frame, PTS + delay - delay == PTS. For each copied
        // frame the old mapping was PTS - (prefixTime + delay) + prefixTime.
        var result = data
        result.put(delay, at: offsets + 4)
        result.put(smallest, at: shift.lowerBound + 8)
        result.put(delay, at: shift.lowerBound + 16)
        result.put(28, at: edit - 16) // elst header + version/flags + count + one entry
        result.put(1, at: edit - 4)
        result.put(duration, at: edit)
        result.put(delay, at: edit + 4)
        result.put(12, at: edit + 12)
        result.put(0x66726565, at: edit + 16) // free, so every other box stays in place
        result.put(0, at: edit + 20)
        return result
    }
}

private extension Data {
    func word(_ i: Int) -> Int {
        Int(self[i]) << 24 | Int(self[i + 1]) << 16 | Int(self[i + 2]) << 8 | Int(self[i + 3])
    }
    func tag(_ i: Int) -> String { String(decoding: self[i..<(i + 4)], as: UTF8.self) }
    mutating func put(_ value: Int, at i: Int) {
        Swift.withUnsafeBytes(of: UInt32(value).bigEndian) { replaceSubrange(i..<(i + 4), with: $0) }
    }
}
