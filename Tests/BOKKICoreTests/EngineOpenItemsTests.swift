import XCTest
import AVFoundation
import CoreMedia
@testable import BOKKICore

/// The engine review items that were still open after the second round (2026-11-16): the reference-frame memory of sped-up
/// cuts, re-encoding ProRes, the free-space estimate, a decode check across a B-frame join, and fades inside a dissolve.
final class EngineOpenItemsTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bokki-open-items", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func fixture(_ name: String) throws -> URL {
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let from = root.appendingPathComponent("Tests/Fixtures/clips").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    private func r(_ seconds: Double) -> RationalTime { RationalTime(value: Int64(seconds * 600), timescale: 600) }
    private func scratch(_ name: String) -> URL { dir.appendingPathComponent("\(name)-\(UUID().uuidString).mov") }
    private func failures(_ report: VerifyReport) -> String { report.failures.joined(separator: "\n") }

    // MARK: - 1. Reference-frame memory

    /// One sped-up cut keeps its 48 grids as before; twenty sped-up 4K cuts (about 1 GB of grids before) fit the budget.
    func testReferenceGridsOfManySpedUpCutsFitTheBudget() {
        XCTAssertEqual(QualityVerifier.referencePlan(cuts: 1, width: 3840, height: 2160).samples, 48)
        XCTAssertEqual(QualityVerifier.referencePlan(cuts: 1, width: 3840, height: 2160).stride, 4)
        XCTAssertEqual(QualityVerifier.referencePlan(cuts: 3, width: 1280, height: 720).samples, 48)
        for cuts in [2, 5, 20, 60] {
            let plan = QualityVerifier.referencePlan(cuts: cuts, width: 3840, height: 2160)
            let grid = ((3840 + plan.stride - 1) / plan.stride) * ((2160 + plan.stride - 1) / plan.stride) * 2
            XCTAssertLessThanOrEqual(cuts * plan.samples * grid, QualityVerifier.referenceBudgetBytes, "\(cuts) cuts: \(plan)")
            XCTAssertGreaterThanOrEqual(plan.samples, 4)
        }
    }

    /// A sped-up cut rendered with a small, coarse reference plan keeps exactly that many grids, and its quality check (which
    /// has to find the coarse stride again from the grid's width) still passes.
    func testACoarseReferencePlanStillChecksTheRender() async throws {
        let source = SourceRef(url: try fixture("A1.mov"))
        let plan = try await EditPlan(segments: [CutSegment(source: source, start: r(0), end: r(4), speed: 2)]).snappedToFrames()
        let asset = AVURLAsset(url: source.url!)
        let grid = try await FrameGrid.load(asset, name: "A1")
        let rendered = try await CutExporter.renderFull(source: asset, segment: plan.segments[0], grid: grid, references: (samples: 8, stride: 16))
        defer { rendered.pieces.forEach { try? FileManager.default.removeItem(at: $0.url) }; if let a = rendered.audio { try? FileManager.default.removeItem(at: a.url) } }
        XCTAssertEqual(rendered.references.count, 8)
        XCTAssertEqual(rendered.references.first?.grid.width, 80, "1280 pixels every 16th")
        XCTAssertTrue(QualityVerifier.passes(rendered.stats), "\(rendered.stats)")
    }

    // MARK: - 2. ProRes

    /// A ProRes 422 copy of the first seconds of A1 (the Mac has a ProRes encoder; the export preset makes it).
    private func proResClip() async throws -> URL {
        let url = dir.appendingPathComponent("prores-422.mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let source = AVURLAsset(url: try fixture("A1.mov"))
        guard AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetAppleProRes422LPCM),
              let session = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetAppleProRes422LPCM) else {
            throw XCTSkip("no ProRes 422 export preset here")
        }
        session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 4, preferredTimescale: 600))
        try await CutExporter.runExport(session, to: url, as: .mov) { _ in }
        return url
    }

    private func videoCodec(_ url: URL) async throws -> String {
        let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0]
        return fourCC(CMFormatDescriptionGetMediaSubType(try await track.load(.formatDescriptions)[0]))
    }

    func testProResFlavoursMapToTheirOwnEncoderAndOtherCodecsFailClearly() throws {
        func code(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
        XCTAssertEqual(try VideoEncoderConfig.encoderCodec(for: code("apcn")), .proRes422)
        XCTAssertEqual(try VideoEncoderConfig.encoderCodec(for: code("apch")), .proRes422HQ)
        XCTAssertEqual(try VideoEncoderConfig.encoderCodec(for: code("ap4h")), .proRes4444)
        XCTAssertEqual(try VideoEncoderConfig.encoderCodec(for: code("hvc1")), .hevc)
        XCTAssertThrowsError(try VideoEncoderConfig.encoderCodec(for: code("mjpa"))) { error in
            XCTAssertTrue((error as? CoreError)?.message.contains("mjpa") ?? false, "the message names the codec: \(error)")
        }
    }

    /// A sped-up ProRes cut is re-encoded as ProRes and verifies. Before, it threw "Re-encoding apcn video isn't supported".
    func testASpedUpProResCutIsReencodedAsProRes() async throws {
        let clip = SourceRef(url: try await proResClip())
        let plan = try await EditPlan(segments: [CutSegment(source: clip, start: r(0), end: r(3), speed: 2)]).snappedToFrames()
        let out = scratch("prores-speed")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await CutExporter.export(plan: plan, destination: out, progress: { _ in })
        let codec = try await videoCodec(out)
        XCTAssertEqual(codec, "apcn")
        let report = try await CutVerifier.verify(plan: plan, output: out, progress: { _ in })
        XCTAssertTrue(report.failures.isEmpty, failures(report))
    }

    /// The fallback round re-encodes a ProRes cut whose copy "failed"; before, that round threw and only the earlier file was kept.
    func testAForcedFallbackReencodesAProResCut() async throws {
        let clip = SourceRef(url: try await proResClip())
        let plan = try await EditPlan(segments: [CutSegment(source: clip, start: r(0.5), end: r(2.5))]).snappedToFrames()
        let out = scratch("prores-fallback")
        defer { try? FileManager.default.removeItem(at: out) }
        let options = ExportOptions(forceRender: [0])
        _ = try await CutExporter.export(plan: plan, destination: out, options: options, progress: { _ in })
        let codec = try await videoCodec(out)
        XCTAssertEqual(codec, "apcn")
        let report = try await CutVerifier.verify(plan: plan, output: out, options: options, progress: { _ in })
        XCTAssertTrue(report.failures.isEmpty, failures(report))
    }

    /// A dissolve between two ProRes cuts is rendered in ProRes (the dissolve's compositor reads 10-bit 4:2:2).
    func testADissolveBetweenProResCutsRenders() async throws {
        let clip = SourceRef(url: try await proResClip())
        let plan = try await EditPlan(segments: [CutSegment(source: clip, start: r(0), end: r(1.5), transitionOut: 0.5),
                                                 CutSegment(source: clip, start: r(2), end: r(3.5))]).snappedToFrames()
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        guard let dissolve = prepared.plan.segments.first(where: \.prerendered), let url = dissolve.source.url else { return XCTFail("no dissolve rendered") }
        let codec = try await videoCodec(url)
        XCTAssertEqual(codec, "apcn")
        let out = scratch("prores-dissolve")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await CutExporter.export(plan: prepared.plan, destination: out, progress: { _ in })
        let report = try await CutVerifier.verify(plan: prepared.plan, output: out, progress: { _ in })
        XCTAssertTrue(report.failures.isEmpty, failures(report))
    }

    // MARK: - 3. Free space

    /// A one-second copy of a 12 s clip needs about a twelfth of the file (the old check asked for the whole file), a sped-up
    /// render needs room for its intermediate file and its copy, and a volume that can't hold it is refused before anything starts.
    func testTheFreeSpaceEstimateFollowsWhatIsWritten() async throws {
        let url = try fixture("A1.mov")
        let source = SourceRef(url: url)
        let fileBytes = Double((try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
        let rates = try await CutExporter.dataRates(AVURLAsset(url: url), url: url)
        XCTAssertGreaterThan(rates.video, 0)
        let second = CutSegment(source: source, start: r(2), end: r(3))
        let copy = CutExporter.spaceNeeded([ResolvedSegment(segment: second, head: nil, copy: second.range)], rates: [source: rates])
        XCTAssertEqual(copy.output, fileBytes / 12, accuracy: fileBytes / 12 * 0.3, "one second of a 12 s file")
        XCTAssertEqual(copy.scratch, 0)

        let fast = CutSegment(source: source, start: r(0), end: r(8), speed: 2)
        let render = CutExporter.spaceNeeded([ResolvedSegment(segment: fast, head: nil, copy: nil, renderAll: true)], rates: [source: rates])
        XCTAssertGreaterThan(render.scratch, 0, "the rendered cut is an intermediate file first")
        XCTAssertEqual(render.output, render.scratch, accuracy: 1)
        XCTAssertGreaterThanOrEqual(render.output, 1_000_000 * Reencoder.bitrateLadder[0] * 4 * 0.99, "4 s of output at the re-encoder's bitrate")

        XCTAssertNoThrow(try CutExporter.checkFreeSpace(need: copy, free: Int64(copy.total * 1.1 + 30_000_000)))
        XCTAssertThrowsError(try CutExporter.checkFreeSpace(need: render, free: Int64(render.total / 2)))
    }

    func testExternalVolumeZeroEstimateUsesActualFreeBytes() {
        XCTAssertEqual(CutExporter.availableSpace(important: 0, capacity: 80_000_000_000), 80_000_000_000)
        XCTAssertEqual(CutExporter.availableSpace(important: 0, capacity: 0), 0)
        XCTAssertEqual(CutExporter.availableSpace(important: 0, capacity: nil), 0)
        XCTAssertEqual(CutExporter.availableSpace(important: nil, capacity: 12), 12)
        XCTAssertEqual(CutExporter.availableSpace(important: 12, capacity: 40), 12)
        XCTAssertNil(CutExporter.availableSpace(important: nil, capacity: nil))
    }

    // MARK: - 4. Decode check across a B-frame join

    /// An H.264 copy of A1 with B-frames (frame reordering) and a key frame every 30 frames, picture only.
    private func bFrameClip() async throws -> URL {
        if let fixture = ProcessInfo.processInfo.environment["BOKKI_REORDER_FIXTURE"] {
            return URL(fileURLWithPath: fixture)
        }
        let url = dir.appendingPathComponent("bframes.mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let asset = AVURLAsset(url: try fixture("A1.mov"))
        let video = try await asset.loadTracks(withMediaType: .video)[0]
        let size = try await video.load(.naturalSize)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 6, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        let partial = dir.appendingPathComponent("bframes-partial.mov")
        try? FileManager.default.removeItem(at: partial)
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: true, AVVideoMaxKeyFrameIntervalKey: 30,
                                              AVVideoAverageBitRateKey: 6_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        XCTAssertTrue(reader.startReading())
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        while let sample = output.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard input.append(sample) else { break }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CoreError("writing the B-frame clip failed") }
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    /// Two cuts of B-frame footage that start in the middle of a GOP and END inside a reorder group (frames shown before the
    /// cut need a P-frame shown after it). With the privacy cut, the copy stops at the last clean end and the rest is
    /// re-encoded, so no deleted frame stays hidden in the file (before, the later P-frame stayed as a hidden frame and the
    /// verifier failed the cut). With the privacy cut off it is a plain stream-copy join: the verifier decodes the frames on
    /// both sides and finds the source's pictures. A stretch of other footage does not pass that check.
    func testFramesBesideABFrameJoinDecode() async throws {
        let url = try await bFrameClip()
        let grid = try await FrameGrid.load(AVURLAsset(url: url), name: "bframes")
        try XCTSkipUnless(grid.hasReordering, "the encoder wrote no B-frames here")
        // cut ends inside a reorder group, found on this clip's own frame list (the encoder's GOPs vary from run to run)
        func unclean(_ from: Double, _ to: Double) -> CMTime? {
            grid.times.first { $0.seconds > from && $0.seconds < to && !grid.isCleanEnd($0) && !grid.syncTimes.contains($0) }
        }
        guard let end1 = unclean(1.4, 2.8), let end2 = unclean(4.4, 5.7) else { throw XCTSkip("no cut end inside a reorder group") }
        let clip = SourceRef(url: url)
        let plan = try await EditPlan(segments: [CutSegment(source: clip, start: r(0.4), end: RationalTime(end1)),
                                                 CutSegment(source: clip, start: r(3.53), end: RationalTime(end2))]).snappedToFrames()
        let resolved = ExportPlanner.resolve(plan: plan, grids: [clip: grid], options: ExportOptions())
        XCTAssertEqual(resolved.map { $0.tail != nil }, [true, true], "each cut's end is re-encoded")
        XCTAssertFalse(resolved.contains(where: \.privacyUnavailable))

        for privacy in [true, false] {
            let out = scratch("bframe-join-\(privacy)")
            defer { try? FileManager.default.removeItem(at: out) }
            let options = ExportOptions(privacyCut: privacy)
            _ = try await CutExporter.export(plan: plan, destination: out, options: options, progress: { _ in })
            let report = try await CutVerifier.verify(plan: plan, output: out, options: options, progress: { _ in })
            XCTAssertTrue(report.failures.isEmpty, "privacy \(privacy): " + failures(report))
            let joins = report.findings.filter { $0.text.contains("beside the join") || $0.text.contains("이음매 옆") }
            XCTAssertEqual(Set(joins.compactMap(\.segment)), [0, 1], "privacy \(privacy): both sides of the join were decoded: \(report.findings.map(\.text))")
            if privacy {
                let asset = AVURLAsset(url: out)
                let track = try await asset.loadTracks(withMediaType: .video)[0]
                let hidden = try await CutVerifier.hiddenFrameCount(asset: asset, track: track, range: CMTimeRange(start: .zero, duration: try await asset.load(.duration)))
                XCTAssertEqual(hidden, 0, "no deleted frame stays hidden in the file")
            }
        }

        // the check itself: the same window against other footage fails
        let other = AVURLAsset(url: try fixture("B.mov"))
        let window = CMTimeRange(start: CMTime(seconds: 1, preferredTimescale: 600), duration: CMTime(seconds: 0.3, preferredTimescale: 600))
        let wrong = try await QualityVerifier.decodeMatch(source: AVURLAsset(url: url), sourceRange: window, output: other, outputRange: window)
        XCTAssertFalse(wrong.ok, "other pictures must not pass: \(wrong)")
        let same = try await QualityVerifier.decodeMatch(source: AVURLAsset(url: url), sourceRange: window, output: AVURLAsset(url: url), outputRange: window)
        XCTAssertTrue(same.ok, "\(same)")
    }

    /// The clean ends of a frame list: a boundary is clean when everything shown before it is decoded before everything after.
    func testCleanEndsOfAReorderedFrameList() {
        let t = { (k: Int) in CMTime(value: CMTimeValue(k), timescale: 30) }
        // display 0 1 2 3 4 5 6, decoded as I0 P3 B1 B2 P6 B4 B5
        let grid = FrameGrid(times: (0...6).map(t), syncTimes: [t(0)], cleanEndTimes: [t(0), t(1), t(4)], hasReordering: true, end: t(7))
        XCTAssertTrue(grid.isCleanEnd(t(4)))
        XCTAssertFalse(grid.isCleanEnd(t(3)), "frames 1 and 2 are shown, and they refer to frame 3")
        XCTAssertTrue(grid.isCleanEnd(t(7)), "the track's end")
        let segment = CutSegment(source: SourceRef(url: URL(fileURLWithPath: "/x.mov")), start: RationalTime(t(0)), end: RationalTime(t(6)))
        let item = ExportPlanner.withCleanEnd(ResolvedSegment(segment: segment, head: nil, copy: segment.range), grid: grid)
        XCTAssertEqual(item.copy, CMTimeRange(start: t(0), end: t(4)))
        XCTAssertEqual(item.tail, CMTimeRange(start: t(4), end: t(6)))
    }

    // MARK: - 5. Fades inside a dissolve

    private func rms(_ url: URL, from: Double, length: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600))
        guard let track = try await Renderer.decodableAudioTrack(in: try await asset.loadTracks(withMediaType: .audio)),
              let stream = CutVerifier.PCMStream(asset: asset, track: track, range: range, settings: CutVerifier.pcmSettings(sampleRate: 48_000, channels: 2)) else {
            XCTFail("no sound in \(url.lastPathComponent)"); return 0
        }
        let samples = stream.take(Int(length * 48_000) * 2)
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count)).squareRoot()
    }

    /// Cut A fades out over its last second and dissolves (0.5 s) into cut B, which fades in over its first second. The fade out
    /// now runs on inside the dissolve: A's shortened copy ends at half volume and the dissolve starts there. Before, A was
    /// silent at the start of the dissolve and then jumped back to full volume inside it, and B faded in a second time after it.
    func testAFadeOutRunsOnInsideTheDissolve() async throws {
        let source = SourceRef(url: try fixture("A1.mov"))
        func plan(fades: Bool) async throws -> EditPlan {
            try await EditPlan(segments: [CutSegment(source: source, start: r(0), end: r(4), transitionOut: 0.5, fadeOut: fades ? 1 : 0),
                                          CutSegment(source: source, start: r(6), end: r(10), fadeIn: fades ? 1 : 0)]).snappedToFrames()
        }
        let faded = try await DissolvePlan.prepare(try await plan(fades: true))
        defer { faded.cleanup() }
        let plain = try await DissolvePlan.prepare(try await plan(fades: false))
        defer { plain.cleanup() }
        let segments = faded.plan.segments
        XCTAssertEqual(segments.count, 3)
        guard segments.count == 3, let shapeA = segments[0].fadeShape, let shapeB = segments[2].fadeShape else { return XCTFail("the shortened cuts carry their share of the fades") }
        let length = segments[1].duration.seconds                     // the dissolve
        XCTAssertEqual(shapeA.last!.gain, length / 1.0, accuracy: 0.02, "A ends where its fade out has got to: \(shapeA)")
        XCTAssertEqual(shapeA.first!.gain, 1, accuracy: 1e-9)
        XCTAssertEqual(shapeB.first!.gain, length / 1.0, accuracy: 0.02, "B goes on from where its fade in got to in the dissolve: \(shapeB)")
        XCTAssertEqual(shapeB.last!.gain, 1, accuracy: 1e-9)
        XCTAssertEqual(segments[0].fadeOut, 1 - length, accuracy: 0.02)
        XCTAssertEqual(segments[2].fadeIn, 1 - length, accuracy: 0.02)

        // the sound on both sides of the boundary between A's copy and the dissolve, against the same edit without fades
        let fadedOut = scratch("fade-dissolve"), plainOut = scratch("plain-dissolve")
        defer { try? FileManager.default.removeItem(at: fadedOut); try? FileManager.default.removeItem(at: plainOut) }
        _ = try await CutExporter.export(plan: faded.plan, destination: fadedOut, progress: { _ in })
        _ = try await CutExporter.export(plan: plain.plan, destination: plainOut, progress: { _ in })
        // A1's sound is a 0.1 s tone about every 0.49 s (at 3.0 s and at 3.49 s here), so each window holds one tone
        let boundary = segments[0].duration.seconds
        let before = (try await rms(fadedOut, from: boundary - 0.55, length: 0.25), try await rms(plainOut, from: boundary - 0.55, length: 0.25))
        let after = (try await rms(fadedOut, from: boundary, length: 0.2), try await rms(plainOut, from: boundary, length: 0.2))
        try XCTSkipIf(before.1 < 1e-3 || after.1 < 1e-3, "the clip is silent around the dissolve; nothing to compare (\(before), \(after))")
        // before: the fade out (3 s to 4 s) has only begun there (about 0.95); it used to run from 2.5 s to 3.5 s (about 0.45)
        XCTAssertEqual(before.0 / before.1, 0.95, accuracy: 0.1, "A fades out on its timeline up to the dissolve (\(before))")
        // after: A is still fading inside the dissolve (about 0.4 of its cross-faded level); it used to come back at full level
        XCTAssertLessThan(after.0 / after.1, 0.6, "the fade out goes on inside the dissolve, not back at full volume (\(after))")
        XCTAssertGreaterThan(after.0 / after.1, 0.1, "and A is not silent there either (\(after))")

        let report = try await CutVerifier.verify(plan: faded.plan, output: fadedOut, progress: { _ in })
        XCTAssertTrue(report.failures.isEmpty, failures(report))
    }

    /// A cut's slice of its fades: the corners inside the slice are kept and the ends are interpolated.
    func testAFadeEnvelopeSlice() {
        let whole = FadeEnvelope.points(fadeIn: 1, fadeOut: 2, duration: 6)
        XCTAssertEqual(FadeEnvelope.gain(whole, at: 0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(FadeEnvelope.gain(whole, at: 3), 1, accuracy: 1e-9)
        XCTAssertEqual(FadeEnvelope.gain(whole, at: 5), 0.5, accuracy: 1e-9)
        let middle = FadeEnvelope.slice(whole, from: 0.5, to: 5)
        XCTAssertEqual(middle.map(\.gain), [0.5, 1, 1, 0.5])
        XCTAssertEqual(middle.map(\.time), [0, 0.5, 3.5, 4.5])
        let segment = CutSegment(source: SourceRef(url: URL(fileURLWithPath: "/x.mov")), start: r(0), end: r(6), fadeIn: 1, fadeOut: 2)
        let flat = FadeEnvelope.piece(segment, of: whole, from: 1.5, to: 3.5)
        XCTAssertNil(flat.fadeShape)
        XCTAssertFalse(flat.hasFade, "a piece between the fades plays at full volume and stays a copy")
        let tail = FadeEnvelope.piece(segment, of: whole, from: 4.5, to: 6)
        XCTAssertTrue(tail.hasFade)
        XCTAssertEqual(tail.fadeOut, 1.5, accuracy: 1e-9)
    }
}
