import AVFoundation
import Foundation

/// Local preparation only. The caller owns the destination until it discards the preview.
public enum CaptionAudio {
    public enum Failure: Error { case noAudio, invalidDuration }

    /// Envelope the approved preview without keeping a second copy of the whole recording in RAM.
    /// The body is valid only while the caller is reading/uploading it.
    public static func withUploadBody(audio: URL, byteCount: Int, header: Data, footer: Data,
                                      use: (URL) async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        guard byteCount > 0 else { throw Failure.noAudio }
        let source = try FileHandle(forReadingFrom: audio)
        defer { try? source.close() }
        let body = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try header.write(to: body, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: body) }
        let output = try FileHandle(forWritingTo: body)
        do {
            try output.seekToEnd()
            var remaining = byteCount
            while remaining > 0 {
                try Task.checkCancellation()
                // FileHandle can retain autoreleased buffers across this synchronous loop.
                try autoreleasepool {
                    guard let chunk = try source.read(upToCount: min(remaining, 256 * 1024)), !chunk.isEmpty else {
                        throw Failure.noAudio
                    }
                    try output.write(contentsOf: chunk)
                    remaining -= chunk.count
                }
            }
            guard try source.read(upToCount: 1)?.isEmpty != false else { throw Failure.noAudio }
            try output.write(contentsOf: footer)
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try Task.checkCancellation()
        return try await use(body)
    }

    public static func write(asset: AVAsset, mix: AVAudioMix?, duration: CMTime, to url: URL) async throws {
        try Task.checkCancellation()
        guard duration.isNumeric, duration > .zero,
              !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure.noAudio
        }
        session.audioMix = mix
        session.metadata = []
        session.timeRange = CMTimeRange(start: .zero, duration: duration)
        try await session.export(to: url, as: .m4a)
        try Task.checkCancellation()
        // Reject a shortened track (e.g. dropped leading silence) before sending it for timing.
        let audio = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let length = try await audio.load(.duration)
        guard abs(length.seconds - duration.seconds) < 0.06 else { throw Failure.invalidDuration }
        // A successful export may consist entirely of muted cuts. Avoid spending credits on silence.
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { throw Failure.noAudio }
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            for channel in 0..<Int(file.processingFormat.channelCount) {
                let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
                if samples.contains(where: { abs($0) > 0.0001 }) { return }
            }
        }
        throw Failure.noAudio
    }
}

private struct Transcript: Decodable {
    struct Word: Decodable {
        let text, type: String
        let start, end: Double?
    }
    let words: [Word]
}

extension EditProject {
    /// Group word times on the kept soundtrack. Start a new cue across a deletion even
    /// when the two words touch in the rendered audio. Restoring the clip must not fill it with text.
    public func speechSRT(from data: Data) throws -> String {
        let words = try JSONDecoder().decode(Transcript.self, from: data).words
        let duration = keptDuration.seconds
        let joins = keptTimelineRanges().dropFirst().map { keptTime(forTimeline: $0.start).seconds }
        var lines = [String](), text = "", start = 0.0, end = 0.0, space = false, join = 0
        func stamp(_ seconds: Double) -> String {
            Self.srtTime(CMTime(seconds: seconds, preferredTimescale: 1000))
        }
        func flush() {
            if !text.isEmpty, end > start, stamp(start) != stamp(end) {
                lines.append("\(lines.count + 1)\n\(stamp(start)) --> \(stamp(end))\n\(text)")
            }
            text = ""
            space = false
        }
        for word in words {
            if word.type == "spacing" { space = true; continue }
            guard word.type == "word", let a = word.start, let b = word.end,
                  a >= 0, b >= a, a < duration, a >= start else { continue }
            let token = word.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !token.isEmpty else { continue }
            while join < joins.count, joins[join] <= a { flush(); join += 1 }
            let stop = min(b, duration, join < joins.count ? joins[join] : duration)
            if a - end > 0.65 || stop - start > 4 || text.count + token.count + (space ? 1 : 0) > 32 { flush() }
            if text.isEmpty { start = max(a, end) }
            else if space { text += " " }
            space = false
            text += token
            end = max(end, stop)
            if let last = token.last, ".?!。？！".contains(last) { flush() }
        }
        flush()
        return lines.joined(separator: "\n\n")
    }
}
