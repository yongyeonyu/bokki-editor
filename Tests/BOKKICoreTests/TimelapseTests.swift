import AVFoundation
import XCTest
@testable import BOKKICore

/// Timelapse cuts (2026-11-27): the length, what moves with them, and the made clip on both ways (key frames copied, or
/// frames re-encoded). The fixture clips are 12 s at 30 fps with a key frame every 1.5 s.
final class TimelapseTests: XCTestCase {
    private func t(_ seconds: Double) -> CMTime { CMTime(value: CMTimeValue((seconds * 600).rounded()), timescale: 600) }
    private func clip(_ name: String, seconds: Int64) -> ClipRef {
        ClipRef(assetIdentifier: "ID-\(name)", filename: "\(name).MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                duration: RationalTime(value: seconds * 600, timescale: 600))
    }
    private func snap30(_ c: ClipRef, _ time: CMTime) -> CMTime { CMTime(value: CMTimeValue((time.seconds * 30).rounded()) * 20, timescale: 600) }

    private func fixture(_ name: String) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/bokki-timelapse/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: to.path) { return to }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = name.hasPrefix("hdr10-") ? "Tests/Fixtures/timelapse" : "Tests/Fixtures/clips"   // not in the UI tests' album
        let from = root.appendingPathComponent(folder).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing clip \(from.path)") }
        try FileManager.default.copyItem(at: from, to: to)
        return to
    }

    override func setUp() {
        super.setUp()
        DissolveFrame.duration = CMTime(value: 1, timescale: 30)
        TimelapseBaker.clearCache()
    }

    // MARK: - Length

    func testOneHourAtOneSecondAndThirtyFpsIsTwoMinutes() {
        let tl = Timelapse(seconds: 1, fps: 30)
        XCTAssertEqual(tl.frameCount(sourceDuration: t(3600)), 3600)
        XCTAssertEqual(tl.timelineDuration(sourceDuration: t(3600)).seconds, 120, accuracy: 1e-9)
        XCTAssertEqual(tl.ratio, 30)
        // a part interval left at the end makes no picture; a cut shorter than one interval still has one
        XCTAssertEqual(tl.frameCount(sourceDuration: t(10.9)), 10)
        XCTAssertEqual(Timelapse(seconds: 5, fps: 24).frameCount(sourceDuration: t(2)), 1)
        XCTAssertEqual(Timelapse.rate(nearest: 29.97), 30)
        XCTAssertEqual(Timelapse.rate(nearest: 59.94), 60)
    }

    func testCutLengthAndTimeMappingFollowTheTimelapse() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 60))
        p.addClip(clip("b", seconds: 10))
        try p.setTimelapse(Timelapse(seconds: 1, fps: 30), cutID: p.cuts[0].id)   // 60 s → 2 s
        XCTAssertEqual(p.cuts[0].timelineDuration.seconds, 2, accuracy: 1e-9)
        XCTAssertEqual(p.timelineDuration.seconds, 12, accuracy: 1e-9)
        XCTAssertEqual(p.cuts[0].effectiveVolume, 0, "a timelapse is silent")
        // one second into the result is thirty seconds into the footage
        let loc = try XCTUnwrap(p.location(atTimeline: t(1)))
        XCTAssertEqual(loc.index, 0)
        XCTAssertEqual(loc.sourceTime.seconds, 30, accuracy: 1e-6)
        XCTAssertEqual(p.timelineTime(cutIndex: 0, sourceTime: t(45)).seconds, 1.5, accuracy: 1e-6)
        // back to the footage
        try p.setTimelapse(nil, cutID: p.cuts[0].id)
        XCTAssertEqual(p.timelineDuration.seconds, 70, accuracy: 1e-9)
    }

    func testSpeedIsResetAndDissolvesAroundATimelapseGo() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 30)); p.addClip(clip("b", seconds: 30)); p.addClip(clip("c", seconds: 30))
        _ = try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        _ = try p.setTransition(0.5, afterCutID: p.cuts[1].id)
        _ = try p.setSpeed(2, cutID: p.cuts[1].id)
        try p.setTimelapse(Timelapse(seconds: 1, fps: 30), cutID: p.cuts[1].id)
        XCTAssertEqual(p.cuts[1].speed, 1)
        XCTAssertNil(p.cuts[1].transitionOut)
        XCTAssertNil(p.cuts[0].transitionOut)
        XCTAssertFalse(p.canDissolve(afterCutAt: 0))
        XCTAssertFalse(p.canDissolve(afterCutAt: 1))
    }

    func testSubtitlesShrinkOrMoveOverlaysKeepTheirLengthMusicStays() throws {
        var p = EditProject(name: "t")
        let a = clip("a", seconds: 60), b = clip("b", seconds: 20)
        p.addClip(a); p.addClip(b)
        let inside = try p.addSubtitle(text: "inside", atTimeline: t(30), length: t(6))       // 30–36 s of the 60 s cut
        let after = try p.addSubtitle(text: "after", atTimeline: t(65), length: t(2))         // 5 s into the next cut
        let across = try p.addSubtitle(text: "across", atTimeline: t(58), length: t(4))       // 58–62: half in, half out
        let overlay = try p.addOverlay(b, atTimeline: t(30), range: CMTimeRange(start: .zero, duration: t(5)))
        let later = try p.addOverlay(b, atTimeline: t(70), range: CMTimeRange(start: .zero, duration: t(3)))
        p.audioClips = [AudioClip(fileName: "song.m4a", displayName: "song", start: RationalTime(.zero), end: RationalTime(t(100)), timelineStart: RationalTime(t(10)))]
        let music = p.audioClips

        try p.setTimelapse(Timelapse(seconds: 1, fps: 30), cutID: p.cuts[0].id)   // the first 60 s become 2 s: 58 s earlier
        func sub(_ id: UUID) -> SubtitleSegment { p.subtitles!.first { $0.id == id }! }
        XCTAssertEqual(sub(inside).start.seconds, 1, accuracy: 1e-6)
        XCTAssertEqual(sub(inside).end.seconds, 1.2, accuracy: 1e-6, "6 s of footage are 0.2 s of timelapse")
        XCTAssertEqual(sub(after).start.seconds, 7, accuracy: 1e-6)
        XCTAssertEqual(sub(after).end.seconds, 9, accuracy: 1e-6, "after the cut: moved, same length")
        XCTAssertEqual(sub(across).start.seconds, 58.0 / 30, accuracy: 1.0 / 30 + 1e-6)
        XCTAssertEqual(sub(across).end.seconds, 4, accuracy: 1e-6)
        let o = p.overlayList.first { $0.id == overlay }!, l = p.overlayList.first { $0.id == later }!
        XCTAssertEqual(o.timelineStart.seconds, 1, accuracy: 1e-6)
        XCTAssertEqual(o.duration.seconds, 5, accuracy: 1e-6, "an overlay keeps its length")
        XCTAssertEqual(l.timelineStart.seconds, 12, accuracy: 1e-6)
        XCTAssertEqual(p.audioClips, music, "music is not touched")

        // undoing it puts them back where they were (to the frame)
        try p.setTimelapse(nil, cutID: p.cuts[0].id)
        XCTAssertEqual(sub(inside).start.seconds, 30, accuracy: 1e-6)
        XCTAssertEqual(sub(after).start.seconds, 65, accuracy: 1e-6)
        XCTAssertEqual(p.overlayList.first { $0.id == later }!.timelineStart.seconds, 70, accuracy: 1e-6)
    }

    /// The UI test's layout (2026-11-28): one 30.25 s video, a subtitle at 20 %, an overlay from 40 % to the end. Removing
    /// the timelapse puts both back exactly (snapping inside the timelapse lost up to half a second of footage).
    func testRemovingTheTimelapsePutsLayersBackWithAnOverlayPastTheEnd() throws {
        var p = EditProject(name: "t")
        var a = clip("a", seconds: 30), b = clip("b", seconds: 60)
        a.duration = RationalTime(value: 18150, timescale: 600)
        p.addClip(a)
        let sub = try p.addSubtitle(text: "s", atTimeline: t(181.0 / 30), length: t(2.5))   // on a frame, as the app puts it
        let ov = try p.addOverlay(b, atTimeline: t(12.1), range: CMTimeRange(start: .zero, duration: t(18.15)))
        let sub0 = p.subtitles!.first { $0.id == sub }!, ov0 = p.overlayList.first { $0.id == ov }!
        try p.setTimelapse(Timelapse(seconds: 1, fps: 30), cutID: p.cuts[0].id)
        let sub1 = p.subtitles!.first { $0.id == sub }!, ov1 = p.overlayList.first { $0.id == ov }!
        XCTAssertEqual(sub1.start.seconds, sub0.start.seconds / 30, accuracy: 1e-3, "inside the timelapse: exact, not snapped")
        XCTAssertEqual(ov1.timelineStart.seconds, ov0.timelineStart.seconds / 30, accuracy: 1e-3)
        XCTAssertEqual(ov1.duration.seconds, ov0.duration.seconds, accuracy: 1e-9)
        try p.setTimelapse(nil, cutID: p.cuts[0].id)
        let sub2 = p.subtitles!.first { $0.id == sub }!, ov2 = p.overlayList.first { $0.id == ov }!
        XCTAssertEqual(sub2.start.seconds, sub0.start.seconds, accuracy: 1e-3)
        XCTAssertEqual(sub2.end.seconds, sub0.end.seconds, accuracy: 1e-3)
        XCTAssertEqual(ov2.timelineStart.seconds, ov0.timelineStart.seconds, accuracy: 1e-3)
    }

    func testSplitKeepsEveryPictureAndOldProjectsDecode() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 60))
        try p.setTimelapse(Timelapse(seconds: 2, fps: 30), cutID: p.cuts[0].id)   // 30 pictures, 1 s
        try p.split(atTimeline: t(0.51), snap: snap30)                               // between picture 15 and 16
        XCTAssertEqual(p.cuts.count, 2)
        XCTAssertNotNil(p.cuts[1].timelapse)
        let frames = p.cuts.map { $0.timelapse!.frameCount(sourceDuration: $0.duration) }
        XCTAssertEqual(frames.reduce(0, +), 30)
        XCTAssertEqual(p.timelineDuration.seconds, 1, accuracy: 1e-9)

        // round trip, and a cut saved without the key
        let data = try EditProject.makeEncoder().encode(p)
        let back = try EditProject.decode(data)
        XCTAssertEqual(back.cuts[0].timelapse, p.cuts[0].timelapse)
        let plain = try JSONDecoder().decode(Cut.self, from: Data(#"{"id":"\#(UUID())","clipID":"\#(UUID())","start":{"value":0,"timescale":600},"end":{"value":600,"timescale":600}}"#.utf8))
        XCTAssertNil(plain.timelapse)
    }

    func testPlanCarriesTheTimelapseAndNeverMergesIt() throws {
        var p = EditProject(name: "t")
        p.addClip(clip("a", seconds: 60))
        try p.split(atTimeline: t(30), snap: snap30)
        try p.setTimelapse(Timelapse(seconds: 1, fps: 30), cutID: p.cuts[1].id)
        let plan = try p.editPlan(sourceURL: { URL(fileURLWithPath: "/tmp/\($0.filename)") })
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertNil(plan.segments[0].timelapse)
        XCTAssertEqual(plan.segments[1].timelapse, Timelapse(seconds: 1, fps: 30))
        XCTAssertEqual(plan.segments[1].duration.seconds, 1, accuracy: 1e-9)
        XCTAssertEqual(plan.totalDuration.seconds, 31, accuracy: 1e-9)
    }

    // MARK: - Made clips

    func testKeyFramesNearEveryPictureAreCopied() throws {
        let grid = FrameGrid(times: (0..<360).map { CMTime(value: CMTimeValue($0) * 20, timescale: 600) },
                             syncTimes: (0..<8).map { CMTime(value: CMTimeValue($0) * 900, timescale: 600) }, hasReordering: false, end: t(12))
        let all = CMTimeRange(start: .zero, duration: t(12))
        XCTAssertEqual(TimelapseBaker.losslessPicks(grid: grid, range: all, timelapse: Timelapse(seconds: 1.5, fps: 30))?.count, 8)
        XCTAssertEqual(TimelapseBaker.losslessPicks(grid: grid, range: all, timelapse: Timelapse(seconds: 3, fps: 30))?.count, 4)
        XCTAssertNil(TimelapseBaker.losslessPicks(grid: grid, range: all, timelapse: Timelapse(seconds: 1, fps: 30)), "1 s pictures have no key frame within 0.25 s")
        // within a quarter of the interval: 1.4 s pictures still find the 1.5 s key frames for a while, then drift off
        XCTAssertNil(TimelapseBaker.losslessPicks(grid: grid, range: all, timelapse: Timelapse(seconds: 1.4, fps: 30)))
    }

    func testLosslessTimelapseCopiesTheKeyFrames() async throws {
        for name in ["A1.mov", "B.mov"] {   // H.264 and HEVC
            let url = try fixture(name)
            let asset = AVURLAsset(url: url)
            let range = CMTimeRange(start: .zero, duration: t(12))
            let made = try await TimelapseBaker.bake(asset: asset, source: SourceRef(url: url), range: range, timelapse: Timelapse(seconds: 1.5, fps: 30))
            XCTAssertTrue(made.lossless, name)
            XCTAssertEqual(made.frames, 8)
            let grid = try await FrameGrid.load(made.url)
            XCTAssertEqual(grid.count, 8, name)
            XCTAssertEqual(grid.syncTimes.count, 8, "\(name): every picture is a copied key frame")
            for (i, time) in grid.times.enumerated() { XCTAssertEqual(time.seconds, Double(i) / 30, accuracy: 0.002, name) }
            XCTAssertEqual(grid.end.seconds, 8.0 / 30, accuracy: 0.002)
            // the copied samples are byte for byte the footage's key frames
            let original = try await sampleBytes(AVURLAsset(url: url), at: [t(0), t(4.5), t(10.5)])
            let copied = try await sampleBytes(AVURLAsset(url: made.url), at: [.zero, CMTime(value: 3, timescale: 30), CMTime(value: 7, timescale: 30)])
            XCTAssertEqual(original, copied, name)
            // silence where the footage had sound
            let audio = try await AVURLAsset(url: made.url).loadTracks(withMediaType: .audio)
            let sourceAudio = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(audio.count, sourceAudio.isEmpty ? 0 : 1)
            // the cache answers the second time
            let again = try await TimelapseBaker.bake(asset: asset, source: SourceRef(url: url), range: range, timelapse: Timelapse(seconds: 1.5, fps: 30))
            XCTAssertEqual(again.url, made.url)
        }
    }

    func testOtherIntervalsAreReencodedOnTheFramesTheyAskFor() async throws {
        let url = try fixture("A1.mov")
        let range = CMTimeRange(start: t(1), duration: t(10))
        let made = try await TimelapseBaker.bake(asset: AVURLAsset(url: url), source: SourceRef(url: url), range: range, timelapse: Timelapse(seconds: 0.5, fps: 24))
        XCTAssertFalse(made.lossless)
        XCTAssertEqual(made.frames, 20)
        let grid = try await FrameGrid.load(made.url)
        XCTAssertEqual(grid.count, 20)
        for (i, time) in grid.times.enumerated() { XCTAssertEqual(time.seconds, Double(i) / 24, accuracy: 0.002) }
        let fps = try await AVURLAsset(url: made.url).loadTracks(withMediaType: .video).first!.load(.nominalFrameRate)
        XCTAssertEqual(Double(fps), 24, accuracy: 0.5)
    }

    /// 30 s of 10-bit HEVC with 44.1 kHz sound at 0.5 s / 24 fps: the writer held picture 28 back for sound the baker only
    /// gave once a picture went in, and the timelapse stopped at 45 % for good (owner's iPhone, 2026-11-28).
    func testLongReencodedTimelapseWithSoundDoesNotStall() async throws {
        let url = try fixture("hdr10-44k-30s.mov")
        let asset = AVURLAsset(url: url)
        let range = CMTimeRange(start: .zero, duration: t(30))
        let started = Date()
        let made = try await TimelapseBaker.bake(asset: asset, source: SourceRef(url: url), range: range, timelapse: Timelapse(seconds: 0.5, fps: 24))
        XCTAssertFalse(made.lossless)
        XCTAssertEqual(made.frames, 60)
        let grid = try await FrameGrid.load(made.url)
        XCTAssertEqual(grid.count, 60)
        for (i, time) in grid.times.enumerated() { XCTAssertEqual(time.seconds, Double(i) / 24, accuracy: 0.002) }
        let audio = try await AVURLAsset(url: made.url).loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1, "silence where the footage had sound")
        if let track = audio.first {
            let range = try await track.load(.timeRange)
            XCTAssertEqual(range.end.seconds, 60.0 / 24, accuracy: 0.03)
        }
        print("timelapse of 30 s 10-bit footage made in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    }

    func testExportOfATimelapseCutVerifies() async throws {
        let a = try fixture("A1.mov"), b = try fixture("A2.mov")
        var plan = EditPlan(segments: [CutSegment(source: a, start: RationalTime(.zero), end: RationalTime(t(3))),
                                       CutSegment(source: b, start: RationalTime(.zero), end: RationalTime(t(12)))])
        plan.segments[1].timelapse = Timelapse(seconds: 1.5, fps: 30)   // 8 pictures
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        XCTAssertEqual(prepared.plan.totalDuration.seconds, 3 + 8.0 / 30, accuracy: 0.002)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("timelapse-export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: ExportOptions(), progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
        let grid = try await FrameGrid.load(out)
        XCTAssertEqual(grid.count, 90 + 8)
    }

    /// C6 on the simulator (2026-11-28): a re-encoded timelapse between cuts with sound, with the app's export options
    /// (joins conformed, a short fade). The sound of the cuts after it drifted 53 samples more per cut and verification
    /// refused to save.
    func testTimelapseBetweenCutsWithSoundVerifiesWithTheAppsOptions() async throws {
        let a = try fixture("A1.mov"), a2 = try fixture("A2.mov"), b = try fixture("B.mov")
        var plan = EditPlan(segments: [CutSegment(source: a, start: RationalTime(.zero), end: RationalTime(t(3))),
                                       CutSegment(source: a2, start: RationalTime(.zero), end: RationalTime(t(5))),
                                       CutSegment(source: b, start: RationalTime(.zero), end: RationalTime(t(3))),
                                       CutSegment(source: a, start: RationalTime(t(3)), end: RationalTime(t(6))),
                                       CutSegment(source: a2, start: RationalTime(t(6)), end: RationalTime(t(9)))])
        plan.segments[1].timelapse = Timelapse(seconds: 0.5, fps: 30)   // 10 pictures, re-encoded
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("timelapse-between-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let options = ExportOptions(privacyCut: true, conformJoins: true, joinFade: 0.008)
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
    }

    /// The same with the app's own sample videos, as on the simulator: 121 frames at 24 fps with 32 kHz sound, so a cut is
    /// 161,333⅓ samples long and the re-encoded sound of each conformed cut ended a third of a sample short of it.
    func testTimelapseAmongTheAppSamplesVerifies() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = URL(fileURLWithPath: "/tmp/bokki-timelapse/")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var sources: [SourceRef] = []
        for i in 1...4 {
            let from = root.appendingPathComponent("App/Sources/Resources/Samples/sample-\(i).mp4"), to = dir.appendingPathComponent("sample-\(i).mp4")
            guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("missing \(from.path)") }
            if !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.copyItem(at: from, to: to) }
            sources.append(SourceRef(url: to))
        }
        let cut = RationalTime(CMTime(value: 121, timescale: 24))
        var plan = EditPlan(segments: sources.map { CutSegment(source: $0, start: RationalTime(.zero), end: cut) })
        plan.segments[1].timelapse = Timelapse(seconds: 0.5, fps: 30)
        for i in plan.segments.indices.dropLast() where !plan.segments[i].prerendered && i != 1 && i + 1 != 1 {
            plan.segments[i].fadeOut = 0.008; plan.segments[i + 1].fadeIn = 0.008
        }
        let prepared = try await DissolvePlan.prepare(plan)
        defer { prepared.cleanup() }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("timelapse-samples-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: out) }
        let options = ExportOptions(privacyCut: true, conformJoins: true, joinFade: 0.008)
        let (_, report, _) = try await CutExporter.exportVerified(plan: prepared.plan, destination: out, container: .mov, options: options, progress: { _ in }, verifyProgress: { _ in })
        XCTAssertTrue(report.ok, report.failures.joined(separator: "\n"))
    }

    /// 5 s · 24 fps over a whole sample (one picture, its key frame at 0 copied): the sample mp4s store that picture at
    /// 2/24 s and show it at 0 through the edit list, and the copy looked for 0, wrote nothing and failed with "Cannot
    /// Open" (the owner's iPhone, build 94, 2026-12-02).
    func testOneKeyFrameCopyFromAnMp4WithAnEditListIsMade() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for i in 1...6 {
            let url = root.appendingPathComponent("App/Sources/Resources/Samples/sample-\(i).mp4")
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("missing \(url.path)") }
            let asset = AVURLAsset(url: url)
            let end = try await asset.loadTracks(withMediaType: .video).first!.load(.timeRange).end
            let range = CMTimeRange(start: .zero, end: end)
            let timelapse = Timelapse(seconds: 5, fps: 24)
            let source = SourceRef(url: url)
            try? FileManager.default.removeItem(at: TimelapseBaker.cacheURL(source: source, range: range, timelapse: timelapse))
            let made: TimelapseBaker.Result
            do { made = try await TimelapseBaker.bake(asset: asset, source: source, range: range, timelapse: timelapse) }
            catch { XCTFail("sample-\(i): \(error)"); continue }
            XCTAssertEqual(made.frames, 1, "sample-\(i)")
            XCTAssertTrue(made.lossless, "sample-\(i): the key frame at 0 is copied")
            let tracks = try await AVURLAsset(url: made.url).loadTracks(withMediaType: .video)
            XCTAssertEqual(tracks.count, 1, "sample-\(i)")
        }
    }

    private func sampleBytes(_ asset: AVAsset, at times: [CMTime]) async throws -> [Data] {
        let track = try await asset.loadTracks(withMediaType: .video).first!
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var found: [Data] = []
        var wanted = times
        while let s = out.copyNextSampleBuffer(), !wanted.isEmpty {
            guard CMSampleBufferGetNumSamples(s) > 0, abs(CMSampleBufferGetPresentationTimeStamp(s).seconds - wanted[0].seconds) < 0.002,
                  let block = CMSampleBufferGetDataBuffer(s) else { continue }
            var length = 0, pointer: UnsafeMutablePointer<CChar>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
            var data = Data(count: length)
            _ = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            found.append(data)
            wanted.removeFirst()
        }
        reader.cancelReading()
        return found
    }
}
