import CoreMedia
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
}
