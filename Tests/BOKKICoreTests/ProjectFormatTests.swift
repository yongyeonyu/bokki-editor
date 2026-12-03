import AVFoundation
import XCTest
@testable import BOKKICore

/// Format 7: what this build does not understand in a project file survives opening and saving it.
final class ProjectFormatTests: XCTestCase {
    func clip(_ name: String, seconds: Int64 = 10) -> ClipRef {
        ClipRef(assetIdentifier: "ID-\(name)", filename: "\(name).MOV", creationDate: nil, pixelWidth: 1920, pixelHeight: 1080,
                duration: RationalTime(value: seconds * 600, timescale: 600))
    }
    func project() -> EditProject { var p = EditProject(name: "test"); p.addClip(clip("a")); return p }

    /// The saved project as a JSON dictionary that a test can edit.
    func object(_ p: EditProject) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: p.jsonData()) as? [String: Any])
    }
    func decode(_ object: [String: Any]) throws -> EditProject {
        try EditProject.decode(JSONSerialization.data(withJSONObject: object))
    }

    func testANewProjectIsFormatSevenAndSaysWhoCanReadIt() throws {
        let saved = try object(project())
        XCTAssertEqual(saved["version"] as? Int, 7)
        XCTAssertEqual(saved["minReaderVersion"] as? Int, 7)
    }

    /// The frame chosen for an edit (9:16, 1080p, fill) is saved with it; an edit without a choice has no such key.
    func testTheChosenFrameIsSavedWithTheProject() throws {
        var p = project()
        XCTAssertNil(try object(p)["output"])
        p.output = OutputChoice(canvas: .portrait, preset: .hd1080, fit: .fill, frameRate: 30)
        let back = try decode(object(p))
        XCTAssertEqual(back.output, p.output)
        XCTAssertEqual(back.output?.canvas, "portrait")
    }

    func testUnknownKeysAtEveryLevelSurviveASave() throws {
        var p = project()
        try p.addAudio(AudioClip(fileName: "song.m4a", displayName: "song", start: RationalTime(.zero), end: RationalTime(value: 600, timescale: 600),
                                 timelineStart: RationalTime(.zero)))
        var saved = try object(p)
        saved["speakers"] = ["a": 1, "b": [true, "x"]] as [String: Any]
        var cuts = try XCTUnwrap(saved["cuts"] as? [[String: Any]])
        cuts[0]["marker"] = "chapter 1"
        saved["cuts"] = cuts
        var sounds = try XCTUnwrap(saved["audioClips"] as? [[String: Any]])
        sounds[0]["ducking"] = 0.4
        saved["audioClips"] = sounds

        var back = try decode(saved)
        back.name = "renamed"                                       // an edit in this build
        let again = try object(back)
        XCTAssertEqual((again["speakers"] as? [String: Any])?["a"] as? Int, 1, "a top-level key of another build is written back")
        XCTAssertEqual((again["cuts"] as? [[String: Any]])?[0]["marker"] as? String, "chapter 1")
        XCTAssertEqual((again["audioClips"] as? [[String: Any]])?[0]["ducking"] as? Double, 0.4)
        XCTAssertEqual(again["name"] as? String, "renamed")
    }

    func testATransitionThisBuildDoesNotKnowPlaysAsACutAndIsKept() throws {
        var saved = try object(project())
        var cuts = try XCTUnwrap(saved["cuts"] as? [[String: Any]])
        cuts[0]["transitionOut"] = 0.5
        cuts[0]["transitionStyle"] = "starWipe"
        saved["cuts"] = cuts

        var back = try decode(saved)
        XCTAssertNil(back.cuts[0].transitionStyle, "unknown here")
        XCTAssertEqual((try object(back)["cuts"] as? [[String: Any]])?[0]["transitionStyle"] as? String, "starWipe", "and still in the file")

        back.cuts[0].transitionStyle = .wipe                        // chosen in this build: it wins
        XCTAssertEqual((try object(back)["cuts"] as? [[String: Any]])?[0]["transitionStyle"] as? String, "wipe")
    }

    func testAnEffectOfAnUnknownKindIsKeptAndALookIsReadFromTheEffects() throws {
        var p = project()
        p.cuts[0].effects = [CutEffect(kind: "speakerAvatar", params: .object(["pack": .string("cats"), "size": .int(3)]))]
        p.cuts[0].look = CutLook(id: "hanoi_90s", intensity: 0.6)
        XCTAssertEqual(p.cuts[0].effects?.count, 2, "the look is added beside the other effect")

        let back = try EditProject.decode(p.jsonData())
        XCTAssertEqual(back.cuts[0].look, CutLook(id: "hanoi_90s", intensity: 0.6))
        XCTAssertEqual(back.cuts[0].effects?.first { $0.kind == "speakerAvatar" }?.params["pack"]?.stringValue, "cats")
        XCTAssertTrue(back.cuts[0].needsRender, "a cut with a look cannot be a copy")

        var cleared = back
        cleared.cuts[0].look = nil
        XCTAssertEqual(cleared.cuts[0].effects?.map(\.kind), ["speakerAvatar"], "removing the look leaves the other effect")
        XCTAssertFalse(cleared.cuts[0].needsRender)

        cleared.cuts[0].look = CutLook(id: "hanoi_90s", intensity: 0)
        XCTAssertNil(cleared.cuts[0].look, "strength 0 is no look")
    }

    func testASplitCutKeepsItsEffectsOnBothPieces() throws {
        var p = project()
        p.cuts[0].look = CutLook(id: "tokyo_street")
        try p.split(atTimeline: CMTime(value: 3000, timescale: 600), snap: { _, t in t })
        XCTAssertEqual(p.cuts.map(\.look?.id), ["tokyo_street", "tokyo_street"])
    }

    func testANewerFileIsOpenedWhenItSaysThisReaderIsEnough() throws {
        var saved = try object(project())
        saved["version"] = 9
        saved["minReaderVersion"] = 7
        saved["chapters"] = ["intro"]
        let back = try decode(saved)
        XCTAssertEqual(back.version, 9, "the file keeps its own version: this build only adds to it")
        XCTAssertEqual(back.minReaderVersion, 7)
        XCTAssertEqual(try object(back)["chapters"] as? [String], ["intro"])

        saved["minReaderVersion"] = 8
        XCTAssertThrowsError(try decode(saved)) { error in
            guard case EditError.newerVersion(let v) = error else { return XCTFail("wrong error \(error)") }
            XCTAssertEqual(v, 9)
        }
    }

    func testAFormatSixFileComesUpToSeven() throws {
        var saved = try object(project())
        saved["version"] = 6
        saved.removeValue(forKey: "minReaderVersion")
        let back = try decode(saved)
        XCTAssertEqual(back.version, 7)
        XCTAssertEqual(back.minReaderVersion, 7)
        XCTAssertNil(back.cuts[0].effects)
    }

    func testSoundKindIsWorkedOutForOldFilesAndKeptWhenUnknown() throws {
        var p = project()
        let second = RationalTime(value: 600, timescale: 600)
        try p.addAudio(AudioClip(fileName: "song.m4a", displayName: "song", start: RationalTime(.zero), end: second, timelineStart: RationalTime(.zero)))
        try p.addAudio(AudioClip(clipID: p.clips[0].id, displayName: "a", start: RationalTime(.zero), end: second, timelineStart: RationalTime(.zero)))
        try p.addAudio(AudioClip(fileName: "ding.m4a", displayName: "ding", start: RationalTime(.zero), end: second, timelineStart: RationalTime(.zero), kind: .effect))
        XCTAssertEqual(p.audioList.map(\.resolvedKind), [.music, .videoSound, .effect])
        XCTAssertEqual(Set(p.audioList.map(\.lane)), [0, 1, 2], "three sounds at one time, each on its own lane")
        XCTAssertThrowsError(try p.addAudio(AudioClip(fileName: "x.m4a", displayName: "x", start: RationalTime(.zero), end: second, timelineStart: RationalTime(.zero))),
                             "a fourth at the same time has no lane")

        var saved = try object(p)
        var sounds = try XCTUnwrap(saved["audioClips"] as? [[String: Any]])
        sounds[0]["kind"] = "voiceover"
        saved["audioClips"] = sounds
        let back = try decode(saved)
        XCTAssertEqual(back.audioList[0].resolvedKind, .music, "an unknown kind plays as what the sound looks like")
        XCTAssertEqual((try object(back)["audioClips"] as? [[String: Any]])?[0]["kind"] as? String, "voiceover")
        XCTAssertEqual(back.audioList[2].kind, .effect)
    }
}
