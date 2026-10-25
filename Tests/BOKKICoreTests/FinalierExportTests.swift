import CoreMedia
import FinalierPackageIO
import FinalierProjectFormatKit
import XCTest
@testable import BOKKICore

final class FinalierExportTests: XCTestCase {
    func testRationalFrameRates() {
        XCTAssertEqual(FinalierExport.rational(fromFPS: 29.97).numerator, 30000)
        XCTAssertEqual(FinalierExport.rational(fromFPS: 29.903847).denominator, 1001, "29.90 fps (variable-rate phone footage) is nearest to 29.97")
        XCTAssertEqual(FinalierExport.rational(fromFPS: 59.973606).numerator, 60, "59.97 average is nearest to 60")
        XCTAssertEqual(FinalierExport.rational(fromFPS: 30).denominator, 1)
        XCTAssertEqual(FinalierExport.rational(fromFPS: 23.5).numerator, 23500)
    }

    /// A project with two clips, a split and a deleted middle piece exports as one generation with the kept cuts as clips.
    func testWritesAPackageWithKeptCutsAsFrames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Trip")
        let a = clip("A", 10), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        try p.split(atTimeline: CMTime(seconds: 4, preferredTimescale: 600), snap: { _, t in CMTime(value: Int64((t.seconds * 30).rounded()) * 20, timescale: 600) })
        try p.setDeleted(true, cutID: p.cuts[1].id)                       // A[4-10] deleted, so A[0-4] + B[0-6] are kept
        let builder = try FinalierExport.Builder(parent: dir, name: "Trip")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            let file = try builder.mediaURL(clipID: c.id, fileName: c.filename)
            try Data(repeating: 7, count: 3_000_000).write(to: file)      // stands in for the original
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1920, height: 1080))
        }
        let result = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")
        XCTAssertEqual(result.clipCount, 2)
        XCTAssertEqual(result.totalFrames, 300, "4 s + 6 s at 30 fps")
        XCTAssertEqual(result.packageURL.lastPathComponent, "Trip.finalier")
        let generations = try FileManager.default.contentsOfDirectory(atPath: result.packageURL.appendingPathComponent("Generations").path)
        XCTAssertEqual(generations.count, 1)
        let g = result.packageURL.appendingPathComponent("Generations/\(generations[0])")
        let timeline = try JSONSerialization.jsonObject(with: Data(contentsOf: g.appendingPathComponent("timeline.json"))) as! [String: Any]
        let clips = timeline["clips"] as! [[String: Any]]
        XCTAssertEqual(clips.map { $0["timeline_end_frame"] as! Int }, [120, 300])
        XCTAssertEqual(clips.map { $0["source_start_frame"] as! Int }, [0, 0])
        XCTAssertEqual(clips.map { $0["source_end_frame"] as! Int }, [120, 180])
        let media = try JSONSerialization.jsonObject(with: Data(contentsOf: g.appendingPathComponent("media.json"))) as! [String: Any]
        XCTAssertEqual((media["records"] as! [[String: Any]]).count, 2)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasSuffix(".partial") }, "no staging folder is left behind")
        // a second export of the same name does not overwrite the first
        let again = try FinalierExport.Builder(parent: dir, name: "Trip")
        for c in [a, b] { try Data(repeating: 7, count: 10).write(to: try again.mediaURL(clipID: c.id, fileName: c.filename)) }
        XCTAssertEqual(try again.finish(project: p, sources: sources, appBuild: "bokki-test").packageURL.lastPathComponent, "Trip 2.finalier")
    }

    /// Export then import: the kept cuts come back as the same ranges, in order, and the package is checked against its ledger.
    func testImportReadsWhatExportWrote() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Round trip")
        let a = clip("A", 10), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        try p.split(atTimeline: CMTime(seconds: 4, preferredTimescale: 600), snap: { _, t in CMTime(value: Int64((t.seconds * 30).rounded()) * 20, timescale: 600) })
        try p.setDeleted(true, cutID: p.cuts[1].id)
        let builder = try FinalierExport.Builder(parent: dir, name: "Round trip")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 1, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        p.subtitles = [SubtitleSegment(start: RationalTime(value: 30, timescale: 30), end: RationalTime(value: 90, timescale: 30), text: "Hello", speaker: "S1"),
                       SubtitleSegment(start: RationalTime(value: 120, timescale: 30), end: RationalTime(value: 120, timescale: 30), text: "empty is dropped")]
        let exported = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")

        let package = try FinalierImport.read(exported.packageURL)
        XCTAssertEqual(package.subtitles.map(\.text), ["Hello"])
        XCTAssertEqual(package.subtitles.first.map { ($0.startFrame, $0.endFrame) }.map { [$0.0, $0.1] }, [30, 90])
        XCTAssertEqual(package.name, "Round trip")
        XCTAssertEqual(package.clips.count, 2)
        XCTAssertTrue(package.unavailable.isEmpty)
        XCTAssertEqual(package.media.count, 2)
        var refs: [UUID: ClipRef] = [:]
        for m in package.media { refs[m.mediaID] = m.mediaID == a.id ? a : b }
        let imported = FinalierImport.project(from: package, refs: refs)
        XCTAssertEqual(imported.cuts.count, 2)
        XCTAssertEqual(imported.cuts.map { $0.start.seconds }, [0, 0])
        XCTAssertEqual(imported.cuts.map { $0.end.seconds }, [4, 6])
        XCTAssertEqual(imported.clips.count, 2)
        XCTAssertEqual(imported.subtitles?.first?.text, "Hello")
        XCTAssertEqual(imported.subtitles?.first?.start.seconds ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(imported.subtitles?.first?.speaker, "S1")

        // a package whose file was changed after saving no longer validates
        let generation = try FileManager.default.contentsOfDirectory(atPath: exported.packageURL.appendingPathComponent("Generations").path)[0]
        try Data("{}".utf8).write(to: exported.packageURL.appendingPathComponent("Generations/\(generation)/timeline.json"))
        XCTAssertThrowsError(try FinalierImport.read(exported.packageURL))
    }

    /// A dissolve between two kept cuts is written as a FINALiER clip transition between the two clip records.
    func testDissolveBecomesAClipTransition() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-dissolve-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Dissolve")
        let a = clip("A", 10), b = clip("B", 8)
        p.addClip(a); p.addClip(b)
        try p.setTransition(0.5, afterCutID: p.cuts[0].id)
        let builder = try FinalierExport.Builder(parent: dir, name: "Dissolve")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 1, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let result = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")
        XCTAssertFalse(result.notes.contains { $0.contains("Dissolves") })
        let generation = try FileManager.default.contentsOfDirectory(atPath: result.packageURL.appendingPathComponent("Generations").path)[0]
        let timeline = try JSONSerialization.jsonObject(with: Data(contentsOf: result.packageURL.appendingPathComponent("Generations/\(generation)/timeline.json"))) as! [String: Any]
        let transitions = timeline["clip_transitions"] as! [[String: Any]]
        XCTAssertEqual(transitions.count, 1)
        XCTAssertEqual(transitions[0]["kind"] as? String, "dissolve")
        XCTAssertEqual(transitions[0]["durationFrames"] as? Int, 15, "0.5 s at 30 fps")
        let clips = timeline["clips"] as! [[String: Any]]
        XCTAssertEqual(transitions[0]["leftClipID"] as? String, clips[0]["id"] as? String)
        XCTAssertEqual(transitions[0]["rightClipID"] as? String, clips[1]["id"] as? String)

        // and back: the dissolve returns as the first cut's transition
        let package = try FinalierImport.read(result.packageURL)
        var refs: [UUID: ClipRef] = [:]
        for m in package.media { refs[m.mediaID] = m.mediaID == a.id ? a : b }
        let imported = FinalierImport.project(from: package, refs: refs)
        XCTAssertEqual(imported.cuts[0].transitionOut ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertNil(imported.cuts[1].transitionOut)
    }

    /// Media that FINALiER only links to is reported as unavailable, and relinking picks the same file by its fingerprint.
    func testRelinkMatchesAFileByFingerprint() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-relink-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = dir.appendingPathComponent("trip.mov")
        try Data((0..<5000).map { UInt8($0 % 251) }).write(to: original)
        let other = dir.appendingPathComponent("other.mov")
        try Data(repeating: 9, count: 5000).write(to: other)
        let mediaID = UUID()
        var media = FinalierImport.Media(mediaID: mediaID, fileName: "trip.mov", fileURL: nil, width: 1, height: 1, durationFrames: 30, fpsNumerator: 30, fpsDenominator: 1,
                                         byteSize: 5000, headSHA256: "", tailSHA256: "")
        let (size, head, tail) = try FinalierExport.Builder.fingerprint(of: original)
        media.byteSize = size; media.headSHA256 = head; media.tailSHA256 = tail
        let package = FinalierImport.Package(fpsNumerator: 30, fpsDenominator: 1, subtitles: [], transitions: [], name: "x", projectID: UUID(), media: [media], clips: [], notes: [], unavailable: ["trip.mov"])
        let wrong = FinalierImport.relink(package, files: [other])
        XCTAssertEqual(wrong.stillMissing, ["trip.mov"], "a different file of the same size is not accepted")
        let right = FinalierImport.relink(package, files: [other, original])
        XCTAssertTrue(right.stillMissing.isEmpty)
        XCTAssertEqual(right.package.media[0].fileURL, original)
    }

    /// A clip the other app deleted must not come back as footage.
    ///
    /// FINALiER keeps a deleted clip in the file and marks it `is_deleted`, so a
    /// delete stays reversible. This editor has no restore, so importing the
    /// record would put back exactly what the person removed — the opposite of
    /// what the flag says. The skip has to be reported too, because a silently
    /// shorter film looks like a damaged file.
    func testAClipDeletedInFinalierIsNotImportedAsFootage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-tombstone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Tombstone")
        let a = clip("A", 4), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        let builder = try FinalierExport.Builder(parent: dir, name: "Tombstone")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 3, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let exported = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")
        XCTAssertEqual(try FinalierImport.read(exported.packageURL).clips.count, 2)

        // Republish the same document with the second clip marked deleted — the
        // shape a FINALiER that keeps deleted clips writes. Publishing recomputes
        // the ledger, so the package still validates; only the timeline differs.
        let package = FinalierPackage(url: exported.packageURL)
        var document = try package.open().head.document
        document.timeline = Self.markingSecondClipDeleted(document.timeline)
        _ = try package.publish(FinalierGenerationInput(document: document, appBuild: "bokki-test"))

        let read = try FinalierImport.read(exported.packageURL)
        XCTAssertEqual(read.clips.count, 1, "the deleted clip must not be imported as footage")
        XCTAssertEqual(read.clips.first?.sourceEndFrame, 120, "the 4 s clip survives; the deleted 6 s one does not")
        XCTAssertTrue(read.notes.contains { $0.contains("deleted in FINALiER") }, "the skip is reported, not silent")
    }

    /// A project whose clips were all deleted must say that, not claim the file
    /// holds no video. The two read the same to a guard but not to a person: one
    /// is a damaged file, the other is someone who deleted everything.
    func testAProjectWhoseClipsWereAllDeletedSaysSo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-allgone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "All gone")
        let a = clip("A", 4), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        let builder = try FinalierExport.Builder(parent: dir, name: "All gone")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 3, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let exported = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")

        let package = FinalierPackage(url: exported.packageURL)
        var document = try package.open().head.document
        document.timeline = Self.markingAllClipsDeleted(document.timeline)
        _ = try package.publish(FinalierGenerationInput(document: document, appBuild: "bokki-test"))

        XCTAssertThrowsError(try FinalierImport.read(exported.packageURL)) { error in
            guard case .allClipsDeleted(let count)? = error as? FinalierImport.ImportError else {
                return XCTFail("expected allClipsDeleted, got \(error)")
            }
            XCTAssertEqual(count, 2)
        }
    }

    private static func markingSecondClipDeleted(_ value: TaptionFinalierJSONValue) -> TaptionFinalierJSONValue {
        guard case .object(var root) = value,
              case .array(var clips)? = root["clips"], clips.count > 1,
              case .object(var second) = clips[1] else { return value }
        second["is_deleted"] = .bool(true)
        clips[1] = .object(second)
        root["clips"] = .array(clips)
        return .object(root)
    }

    private static func markingAllClipsDeleted(_ value: TaptionFinalierJSONValue) -> TaptionFinalierJSONValue {
        guard case .object(var root) = value,
              case .array(var clips)? = root["clips"] else { return value }
        for index in clips.indices {
            guard case .object(var clip) = clips[index] else { continue }
            clip["is_deleted"] = .bool(true)
            clips[index] = .object(clip)
        }
        root["clips"] = .array(clips)
        return .object(root)
    }
}
