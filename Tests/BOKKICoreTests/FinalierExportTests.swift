import CoreMedia
import FinalierPackageIO
import FinalierProjectFormatKit
import XCTest
@testable import BOKKICore

final class FinalierExportTests: XCTestCase {
    func testImportSkipsOverflowingFrameNumbersAndAnchorsValidCaptions() {
        let media = UUID()
        let ref = ClipRef(assetIdentifier: "local", filename: "a.mov", creationDate: nil,
                          pixelWidth: 100, pixelHeight: 100, duration: RationalTime(value: 6, timescale: 1))
        let clips = [Int.max, 90].map {
            FinalierImport.TimelineClip(id: String($0), mediaID: media, sourceStartFrame: 30,
                                        sourceEndFrame: $0, fpsNumerator: 60, fpsDenominator: 2, isDeleted: false)
        }
        let cues = [Int.max, 60].map {
            FinalierImport.Subtitle(id: UUID(), startFrame: 30, endFrame: $0, text: "one", speaker: nil, isGap: false)
        }
        let package = FinalierImport.Package(fpsNumerator: 60, fpsDenominator: 2, subtitles: cues,
                                             transitions: [], name: "example", projectID: UUID(), media: [],
                                             clips: clips, notes: [], unavailable: [])
        let project = FinalierImport.project(from: package, refs: [media: ref])
        XCTAssertEqual(project.cuts.count, 1)
        XCTAssertEqual(project.subtitleList.count, 1)
        XCTAssertEqual(project.subtitleList.first?.anchorClipID, ref.id)
        XCTAssertEqual(project.subtitleList.first?.anchorSource?.seconds, 2)
    }

    func testRationalFrameRates() {
        XCTAssertEqual(FinalierExport.rational(fromFPS: 29.97).numerator, 30000)
        XCTAssertEqual(FinalierExport.rational(fromFPS: 29.903847).denominator, 1001, "29.90 fps (variable-rate phone footage) is nearest to 29.97")
        XCTAssertEqual(FinalierExport.rational(fromFPS: 59.973606).numerator, 60, "59.97 average is nearest to 60")
        XCTAssertEqual(FinalierExport.rational(fromFPS: 30).denominator, 1)
        XCTAssertEqual(FinalierExport.rational(fromFPS: 23.5).numerator, 23500)
    }

    /// A project with two clips, a split and a deleted middle piece exports as one generation. The package describes the
    /// timeline the editor holds: the deleted piece keeps its frames and says `is_deleted`, so the two kept cuts sit at
    /// the frames they occupy in the edit rather than closing up over the hole.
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
        XCTAssertEqual(result.clipCount, 2, "the film is two cuts; the deleted one is written but is not one of them")
        XCTAssertEqual(result.totalFrames, 480, "4 s + 6 s + 6 s at 30 fps: the deleted cut keeps its frames")
        XCTAssertTrue(result.notes.contains { $0.contains(tr("deleted cut is kept", "지운 구간 1개")) }, "the extra record is reported, not silent")
        XCTAssertEqual(result.packageURL.lastPathComponent, "Trip.finalier")
        let generations = try FileManager.default.contentsOfDirectory(atPath: result.packageURL.appendingPathComponent("Generations").path)
        XCTAssertEqual(generations.count, 1)
        let g = result.packageURL.appendingPathComponent("Generations/\(generations[0])")
        let timeline = try JSONSerialization.jsonObject(with: Data(contentsOf: g.appendingPathComponent("timeline.json"))) as! [String: Any]
        XCTAssertEqual(timeline["schema"] as? String, "finalier.timeline.v2", "the version that defines is_deleted")
        let clips = timeline["clips"] as! [[String: Any]]
        XCTAssertEqual(clips.map { $0["timeline_start_frame"] as! Int }, [0, 120, 300])
        XCTAssertEqual(clips.map { $0["timeline_end_frame"] as! Int }, [120, 300, 480])
        XCTAssertEqual(clips.map { $0["source_start_frame"] as! Int }, [0, 120, 0])
        XCTAssertEqual(clips.map { $0["source_end_frame"] as! Int }, [120, 300, 180])
        XCTAssertEqual(clips.map { $0["is_deleted"] as? Bool ?? false }, [false, true, false], "only the deleted cut carries the flag")
        let media = try JSONSerialization.jsonObject(with: Data(contentsOf: g.appendingPathComponent("media.json"))) as! [String: Any]
        XCTAssertEqual((media["records"] as! [[String: Any]]).count, 2, "the deleted cut is a piece of A, whose video is already listed")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasSuffix(".partial") }, "no staging folder is left behind")
        // a second export of the same name does not overwrite the first
        let again = try FinalierExport.Builder(parent: dir, name: "Trip")
        for c in [a, b] { try Data(repeating: 7, count: 10).write(to: try again.mediaURL(clipID: c.id, fileName: c.filename)) }
        XCTAssertEqual(try again.finish(project: p, sources: sources, appBuild: "bokki-test").packageURL.lastPathComponent, "Trip 2.finalier")
    }

    /// A project with nothing deleted writes no `is_deleted` key at all, and its clips close up exactly as before.
    ///
    /// The flag is additive, not a rewrite: every package BOKKI already wrote must stay byte-for-byte the kind of file it
    /// was, so only a delete can change the shape of a record.
    func testAPackageWithNoDeletesCarriesNoTombstone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-nodelete-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Clean")
        let a = clip("A", 4), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        let builder = try FinalierExport.Builder(parent: dir, name: "Clean")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 5, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let result = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")
        XCTAssertEqual(result.totalFrames, 300, "4 s + 6 s at 30 fps, nothing added")
        XCTAssertFalse(result.notes.contains { $0.contains("deleted") })
        let generation = try FileManager.default.contentsOfDirectory(atPath: result.packageURL.appendingPathComponent("Generations").path)[0]
        let timeline = try JSONSerialization.jsonObject(with: Data(contentsOf: result.packageURL.appendingPathComponent("Generations/\(generation)/timeline.json"))) as! [String: Any]
        let clips = timeline["clips"] as! [[String: Any]]
        XCTAssertEqual(clips.count, 2)
        XCTAssertTrue(clips.allSatisfy { $0["is_deleted"] == nil }, "no key when nothing was deleted")
    }

    /// The delete a BOKKI user made survives the package: the sibling app gets the same film and can still undo it.
    ///
    /// This is the half that was missing. The export used to filter a deleted cut out, so the package described a shorter
    /// film with nothing in it saying a cut had ever been there — the delete became unrecoverable the moment the edit left
    /// this app. Reading it back here now yields both cuts, the second one marked deleted, so the round trip is closed.
    func testADeletedCutTravelsWithThePackage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-kept-tombstone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Kept delete")
        let a = clip("A", 4), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        try p.setDeleted(true, cutID: p.cuts[1].id)                        // the whole 6 s B cut
        let builder = try FinalierExport.Builder(parent: dir, name: "Kept delete")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 4, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let result = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")
        XCTAssertEqual(result.clipCount, 1)
        XCTAssertEqual(result.totalFrames, 300, "the deleted cut keeps its 6 s")
        let generation = try FileManager.default.contentsOfDirectory(atPath: result.packageURL.appendingPathComponent("Generations").path)[0]
        let root = result.packageURL.appendingPathComponent("Generations/\(generation)")
        let timeline = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("timeline.json"))) as! [String: Any]
        let clips = timeline["clips"] as! [[String: Any]]
        XCTAssertEqual(clips.count, 2, "the deleted cut is written, not filtered")
        XCTAssertEqual(clips.map { $0["is_deleted"] as? Bool ?? false }, [false, true])
        XCTAssertEqual(clips[1]["timeline_start_frame"] as? Int, 120)
        XCTAssertEqual(clips[1]["timeline_end_frame"] as? Int, 300)
        // its video has to be in the package too, or an importer that checks the reference would call it "not video"
        let media = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("media.json"))) as! [String: Any]
        XCTAssertEqual((media["records"] as! [[String: Any]]).count, 2, "a wholly deleted clip's video is still listed")

        // and this editor reads it back as two cuts, the second one deleted, rather than as a film that lost a stretch
        let read = try FinalierImport.read(result.packageURL)
        XCTAssertEqual(read.clips.count, 2)
        XCTAssertEqual(read.clips.map(\.isDeleted), [false, true])
        XCTAssertEqual(read.media.count, 2)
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
        // three cuts: A[0-4], the deleted A[4-10], and B[0-6]. All three travel,
        // because a deleted cut keeps its frames on both sides of the file.
        XCTAssertEqual(package.clips.count, 3)
        XCTAssertEqual(package.clips.map(\.isDeleted), [false, true, false])
        XCTAssertTrue(package.unavailable.isEmpty)
        XCTAssertEqual(package.media.count, 2)
        var refs: [UUID: ClipRef] = [:]
        for m in package.media { refs[m.mediaID] = m.mediaID == a.id ? a : b }
        let imported = FinalierImport.project(from: package, refs: refs)
        XCTAssertEqual(imported.cuts.count, 3)
        XCTAssertEqual(imported.cuts.map { $0.start.seconds }, [0, 4, 0])
        XCTAssertEqual(imported.cuts.map { $0.end.seconds }, [4, 10, 6])
        XCTAssertEqual(imported.cuts.map(\.isDeleted), [false, true, false])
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

    /// A clip the other app deleted arrives as a deleted cut — not as footage, and
    /// not as nothing.
    ///
    /// FINALiER keeps a deleted clip in the file and marks it `is_deleted`, so a
    /// delete stays reversible. This editor keeps a deleted cut the same way:
    /// dimmed, skipped on playback and export, and restorable. The flag is
    /// therefore honoured by importing the record as one.
    ///
    /// The two wrong answers this rules out are both real. Importing it as
    /// ordinary footage would put back exactly what the person removed. Dropping
    /// it — what this importer did until now — lost the delete for good, because
    /// the export then had nothing left to write: a delete made in FINALiER died
    /// on the way in, which is the round trip the flag exists to keep.
    func testAClipDeletedInFinalierArrivesAsADeletedCut() throws {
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
        XCTAssertEqual(read.clips.count, 2, "the deleted clip travels with its frames")
        XCTAssertEqual(read.clips.map(\.isDeleted), [false, true])
        XCTAssertEqual(read.clips[1].sourceEndFrame, 180, "the deleted 6 s cut keeps its source range")
        XCTAssertTrue(
            read.notes.contains { $0.contains("shown as deleted cuts") },
            "the person is told why part of the film is dimmed, not left to guess"
        )

        // and the cut it becomes is deleted, so both apps read the same film
        var refs: [UUID: ClipRef] = [:]
        for media in read.media {
            refs[media.mediaID] = clip((media.fileName as NSString).deletingPathExtension, media.fileName == "A.mov" ? 4 : 6)
        }
        let project = FinalierImport.project(from: read, refs: refs)
        XCTAssertEqual(project.cuts.count, 2)
        XCTAssertEqual(project.cuts.map(\.isDeleted), [false, true])
        XCTAssertEqual(project.keptTimelineRanges().count, 1, "only the 4 s cut plays")
    }

    /// The round trip the flag exists for: a delete made here survives a save and
    /// a reopen, and the footage comes back when the cut is restored.
    ///
    /// End to end in one test, because each half can look right on its own while
    /// the pair still loses the delete. Before the import honoured the flag the
    /// middle step dropped the record, so there was nothing left to restore and the
    /// delete became permanent the moment the package left this app.
    func testADeleteSurvivesTheRoundTripAndCanBeUndone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finalier-roundtrip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func clip(_ name: String, _ seconds: Int64) -> ClipRef {
            ClipRef(assetIdentifier: name, filename: "\(name).mov", creationDate: nil, pixelWidth: 1280, pixelHeight: 720, duration: RationalTime(value: seconds * 600, timescale: 600))
        }
        var p = EditProject(name: "Round trip")
        let a = clip("A", 4), b = clip("B", 6)
        p.addClip(a); p.addClip(b)
        try p.setDeleted(true, cutID: p.cuts[1].id)
        let builder = try FinalierExport.Builder(parent: dir, name: "Round trip")
        var sources: [FinalierExport.Source] = []
        for c in [a, b] {
            try Data(repeating: 5, count: 1000).write(to: try builder.mediaURL(clipID: c.id, fileName: c.filename))
            sources.append(.init(clipID: c.id, fileName: c.filename, fpsNumerator: 30, fpsDenominator: 1, frameCount: Int(c.duration.seconds * 30), width: 1280, height: 720))
        }
        let exported = try builder.finish(project: p, sources: sources, appBuild: "bokki-test")

        let read = try FinalierImport.read(exported.packageURL)
        var refs: [UUID: ClipRef] = [:]
        for media in read.media {
            refs[media.mediaID] = clip((media.fileName as NSString).deletingPathExtension, media.fileName == "A.mov" ? 4 : 6)
        }
        var reopened = FinalierImport.project(from: read, refs: refs)
        XCTAssertEqual(reopened.cuts.map(\.isDeleted), [false, true], "the delete came back with the file")
        XCTAssertEqual(
            reopened.keptTimelineRanges().reduce(0) { $0 + $1.duration.seconds }, 4, accuracy: 0.001,
            "and it is still deleted, so only the 4 s cut plays"
        )

        try reopened.setDeleted(false, cutID: reopened.cuts[1].id)
        XCTAssertEqual(
            reopened.keptTimelineRanges().reduce(0) { $0 + $1.duration.seconds }, 10, accuracy: 0.001,
            "restoring it brings the footage back: 4 s + 6 s, the whole film"
        )
    }

    /// A project whose clips were all deleted must say that, not claim the file
    /// holds no video. The two read the same to a guard but not to a person: one
    /// is a damaged file, the other is someone who deleted everything.
    ///
    /// It is still refused, now for a different and narrower reason: nothing in it
    /// is playable. Importing it would open an editor with no footage and no
    /// player item, which is a state this editor has never been asked to show. The
    /// message names the way back instead of claiming a restore is impossible,
    /// because it no longer is.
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
            XCTAssertFalse(
                error.localizedDescription.contains("cannot restore"),
                "a deleted cut can be restored now, so the message must not say otherwise"
            )
            XCTAssertTrue(error.localizedDescription.contains("FINALiER"), "the way back is named")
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

extension FinalierExportTests {
    func testLeadingMapDoesNotSetFrameRateOrHideAMissingDeletedClip() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let map = ClipRef(assetIdentifier: ClipRef.imagePrefix + "map.mov", filename: "map.mov", creationDate: nil,
                          pixelWidth: 1920, pixelHeight: 1080, duration: RationalTime(value: 3, timescale: 1))
        let video = ClipRef(assetIdentifier: "camera", filename: "camera.mov", creationDate: nil,
                            pixelWidth: 1920, pixelHeight: 1080, duration: RationalTime(value: 5, timescale: 1))
        var project = EditProject(name: "Trip")
        project.addClip(map)
        project.addClip(video)
        let builder = try FinalierExport.Builder(parent: parent, name: "Trip")
        let sources = try [map, video].map { clip -> FinalierExport.Source in
            let file = try builder.mediaURL(clipID: clip.id, fileName: clip.filename)
            try Data(repeating: 8, count: 2048).write(to: file)
            let fps = clip.isImage ? 30 : 24
            return .init(clipID: clip.id, fileName: clip.filename, fpsNumerator: fps, fpsDenominator: 1,
                         frameCount: Int(clip.duration.seconds) * fps, width: 1920, height: 1080)
        }
        let written = try builder.finish(project: project, sources: sources, appBuild: "bokki-test")
        let received = try FinalierImport.read(written.packageURL)
        XCTAssertEqual(received.fpsNumerator, 24)
        XCTAssertEqual(received.clips.map(\.sourceEndFrame), [90, 120])
        XCTAssertEqual(written.totalFrames, 192)
        try project.setDeleted(true, cutID: project.cuts[0].id)
        let incomplete = try FinalierExport.Builder(parent: parent, name: "Missing")
        let videoFile = try incomplete.mediaURL(clipID: video.id, fileName: video.filename)
        try Data(repeating: 8, count: 2048).write(to: videoFile)
        XCTAssertThrowsError(try incomplete.finish(project: project, sources: [sources[1]], appBuild: "bokki-test")) { error in
            guard case FinalierExport.ExportError.missingMedia("map.mov") = error else {
                return XCTFail("Expected a missing source error, got \(error)")
            }
        }
    }
}
