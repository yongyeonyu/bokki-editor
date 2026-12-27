import AVFoundation
import XCTest
@testable import BOKKICore

final class SpeechTests: XCTestCase {
    func testUploadBodyPreservesAudioAndCleansUpOnSuccessOrInterruption() async throws {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bytes = Data(repeating: 0xAC, count: 524_291)
        try bytes.write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        let header = Data("header".utf8), footer = Data("footer".utf8)
        var body: URL?
        let result = try await CaptionAudio.withUploadBody(audio: audio, byteCount: bytes.count,
                                                            header: header, footer: footer) { url in
            body = url
            return try Data(contentsOf: url)
        }
        XCTAssertEqual(result, header + bytes + footer)
        let initial = try XCTUnwrap(body)
        XCTAssertFalse(FileManager.default.fileExists(atPath: initial.path))
        for count in [bytes.count - 1, bytes.count + 1, bytes.count] {
            body = nil
            do {
                _ = try await CaptionAudio.withUploadBody(audio: audio, byteCount: count,
                                                         header: header, footer: footer) { url in
                    body = url
                    throw CancellationError()
                }
                XCTFail("A changed preview or cancelled upload must fail")
            } catch is CancellationError {
                XCTAssertEqual(count, bytes.count)
                let interrupted = try XCTUnwrap(body)
                XCTAssertFalse(FileManager.default.fileExists(atPath: interrupted.path))
            } catch CaptionAudio.Failure.noAudio {
                XCTAssertNotEqual(count, bytes.count)
                XCTAssertNil(body)
            }
        }
        XCTAssertEqual(try Data(contentsOf: audio), bytes)
    }

    private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48000) }
    private func clip(_ name: String, _ seconds: Double) -> ClipRef {
        ClipRef(assetIdentifier: name, filename: name, creationDate: nil, pixelWidth: 100, pixelHeight: 100, duration: RationalTime(t(seconds)))
    }
    private func edit() throws -> EditProject {
        var p = EditProject(name: "Speech")
        p.addClip(clip("camera", 3))
        for second in [1.0, 2.0] { try p.split(atTimeline: t(second), snap: { _, value in value }) }
        try p.setDeleted(true, cutID: p.cuts[1].id)
        p.addClip(clip(ClipRef.imagePrefix + "map.mov", 3))
        p.addClip(clip("end", 1))
        return p
    }

    func testCaptionsAvoidRestoredFootageAndMatchNarrationAfterMap() throws {
        var p = try edit()
        let response = Data(#"""
        {"words":[{"type":"word","text":"첫","start":0.3,"end":0.6},{"type":"spacing","text":" "},
        {"type":"word","text":"장면","start":0.65,"end":1.0},{"type":"word","text":"다음","start":1.0,"end":1.6},
        {"type":"word","text":"도착!","start":5.2,"end":6.4},{"type":"word","text":"outside","start":7,"end":8}]}
        """#.utf8)
        let srt = try p.speechSRT(from: response)
        XCTAssertEqual(p.importSRT(srt).added, 3)
        XCTAssertEqual(p.resolvedSubtitles().map(\.segment.text), ["첫 장면", "다음", "도착!"])
        XCTAssertEqual(p.resolvedSubtitles().map(\.start.seconds), [0.3, 2, 6.2])
        XCTAssertEqual(p.resolvedSubtitles().map(\.end.seconds), [1, 2.6, 7])
        let voice = AudioClip(fileName: "narration.mp3", displayName: "voice", start: RationalTime(.zero),
                              end: RationalTime(t(0.8)), timelineStart: RationalTime(t(6.2)))
        try p.addAudio(voice)
        XCTAssertEqual(p.outputStart(of: voice).seconds, 5.2, accuracy: 0.001)
        XCTAssertEqual(p.keptSubtitleCues.last?.start.seconds, 5.2)
        try p.setDeleted(false, cutID: p.cuts[1].id)
        XCTAssertEqual(p.keptSubtitleCues.map(\.start.seconds), [0.3, 2, 6.2])
        XCTAssertEqual(p.keptSubtitleCues.first?.end.seconds, 1)
        XCTAssertEqual(p.outputStart(of: voice).seconds, 6.2, accuracy: 0.001)
    }

    func testDissolveBeforeDeletionKeepsLayerAndWordsOutOfDeletedTime() throws {
        var p = EditProject(name: "Dissolve")
        for name in ["A", "B", "C", "D"] { p.addClip(clip(name, 2)) }
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        try p.setDeleted(true, cutID: p.cuts[2].id)
        let removed = p.timelineRange(ofCutAt: 2)
        XCTAssertTrue(p.keptPieces(ofTimeline: removed).isEmpty)
        let before = p.keptTime(forTimeline: removed.start)
        XCTAssertEqual(p.timelineTime(forKept: before), removed.end)
        XCTAssertEqual(p.keptTime(forTimeline: p.timelineDuration), p.keptDuration)
        let response = Data(#"{"words":[{"type":"word","text":"before","start":3.1,"end":3.65},{"type":"word","text":"after","start":3.7,"end":4.1}]}"#.utf8)
        let srt = try p.speechSRT(from: response)
        XCTAssertEqual(p.importSRT(srt).added, 2)
        XCTAssertEqual(p.resolvedSubtitles().first?.end, removed.start)
        XCTAssertEqual(p.resolvedSubtitles().last?.start.seconds, 5.7)
    }

    func testFractionalJoinAndOriginalSubtitleInRemovedFootage() throws {
        var p = EditProject(name: "Fractional join")
        let frame = 1001.0 / 30000.0
        p.addClip(clip("A", 31 * frame))
        p.addClip(clip("B", 1))
        p.addClip(clip("C", 2))
        try p.addSubtitle(text: "keep", atTimeline: t(1.2), length: t(0.3))
        try p.setDeleted(true, cutID: p.cuts[1].id)
        let srt = "1\n00:00:00,100 --> 00:00:01,034\nbefore\n\n2\n00:00:01,034 --> 00:00:01,500\nafter"
        XCTAssertEqual(p.srtOverlapCount(srt), 0)
        XCTAssertEqual(p.importSRT(srt, overlap: .replaceExisting).added, 2)
        XCTAssertEqual(p.resolvedSubtitles().count, 3)
        XCTAssertEqual(p.keptSubtitleCues.first?.end, p.keptSubtitleCues.last?.start)
    }

    func testDeletedTailCannotReturnAsAudioLayer() throws {
        var p = try edit()
        try p.setDeleted(true, cutID: p.cuts.last!.id)
        XCTAssertTrue(p.keptPieces(ofTimeline: CMTimeRange(start: t(6), end: t(7))).isEmpty)
        let parts = p.keptPieces(ofTimeline: CMTimeRange(start: t(5), end: t(8)))
        XCTAssertEqual(parts.map(\.timeline.start.seconds), [5, 7])
        XCTAssertEqual(parts.map(\.outputStart.seconds), [4, 5])
        XCTAssertEqual(parts.map(\.timeline.duration.seconds), [1, 1])
        let cue = "1\n00:00:04,500 --> 00:00:05,000\nMap"
        XCTAssertEqual(p.importSRT(cue).added, 1)
        XCTAssertEqual(p.resolvedSubtitles().last?.end.seconds, 6)
    }

    func testEmptyAndInvalidTranscripts() throws {
        let p = try edit()
        let data = Data(#"{"words":[{"type":"spacing","text":" "},{"type":"word","text":"untimed"},{"type":"word","text":"inverted","start":2,"end":1}]}"#.utf8)
        XCTAssertTrue(try p.speechSRT(from: data).isEmpty)
        XCTAssertThrowsError(try p.speechSRT(from: Data()))
    }

    private func tones(to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        pcm.frameLength = 48000
        for hz in [440, 1800, 660, 880] {
            for i in 0..<48000 { pcm.floatChannelData![0][i] = Float(0.4 * sin(Double(i * hz) * .pi / 24000)) }
            try file.write(from: pcm)
        }
    }

    func testPreparedAudioSkipsDeletedToneAndKeepsThreeSecondsOfSilence() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("tones.caf"), output = dir.appendingPathComponent("preview.m4a")
        try tones(to: input)
        let asset = AVURLAsset(url: input)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let source = try XCTUnwrap(tracks.first)
        let mix = AVMutableComposition()
        let track = try XCTUnwrap(mix.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let p = try edit()
        for part in p.keptPieces(ofTimeline: CMTimeRange(start: .zero, end: t(3))) {
            try track.insertTimeRange(part.timeline, of: source, at: part.outputStart)
        }
        try track.insertTimeRange(CMTimeRange(start: t(3), end: t(4)), of: source, at: p.keptTime(forTimeline: t(6)))
        let gains = AVMutableAudioMixInputParameters(track: track)
        let audioMix = AVMutableAudioMix()
        gains.setVolume(0.5, at: .zero)
        audioMix.inputParameters = [gains]
        try await CaptionAudio.write(asset: mix, mix: audioMix, duration: p.keptDuration, to: output)
        let file = try AVAudioFile(forReading: output)
        let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: pcm)
        let rate = Int(file.processingFormat.sampleRate)
        XCTAssertEqual(Double(pcm.frameLength) / Double(rate), 6, accuracy: 0.06)
        guard Int(pcm.frameLength) >= rate * 59 / 10 else { return XCTFail("truncated upload") }
        let samples = pcm.floatChannelData![0]
        func amplitude(_ hz: Int, _ tenth: Int) -> Double {
            var a = 0.0, b = 0.0
            for i in tenth * rate / 10 ..< (tenth + 1) * rate / 10 {
                let phase = 2 * Double.pi * Double(i * hz) / Double(rate)
                a += Double(samples[i]) * cos(phase)
                b += Double(samples[i]) * sin(phase)
            }
            return hypot(a, b) * 20 / Double(rate)
        }
        for tenth in 0..<59 { XCTAssertLessThan(amplitude(1800, tenth), 0.004, "deleted tone at \(tenth)") }
        for (hz, tenth) in [(440, 4), (660, 14), (880, 54)] { XCTAssertGreaterThan(amplitude(hz, tenth), 0.09) }
        for i in (rate * 21 / 10)..<(rate * 49 / 10) where abs(samples[i]) > 0.001 { return XCTFail("map audio at \(i)") }

        gains.setVolume(0, at: .zero)
        audioMix.inputParameters = [gains]
        do {
            try await CaptionAudio.write(asset: mix, mix: audioMix, duration: p.keptDuration, to: dir.appendingPathComponent("muted.m4a"))
            XCTFail("a muted mix must stop before upload")
        } catch CaptionAudio.Failure.noAudio {}
    }
}
