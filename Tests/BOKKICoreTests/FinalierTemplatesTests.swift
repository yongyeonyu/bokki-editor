import FinalierProjectFormatKit
import XCTest
@testable import BOKKICore

/// `settings.json` is the one document BOKKI and FINALiER both write, so its key set has to have one owner. That owner
/// is now the format kit (`FinalierSettingsKeys`); this test pins what BOKKI actually emits, because a key that quietly
/// disappears is exactly the failure the shared contract exists to prevent — and BOKKI, as the producer, would notice it
/// last: FINALiER would just open the project with a setting reset to default.
final class FinalierTemplatesTests: XCTestCase {
    func testTheDocumentCarriesExactlyTheFormatsKeys() throws {
        let document = try FinalierTemplates.settingsDocument()
        // the contract's own verdict, at the producer rather than at the consumer
        XCTAssertNoThrow(try FinalierSettingsContract.validate(document))
        let object = try XCTUnwrap(document.object)
        // everything required, plus the provenances key we write deliberately — and no `browser_memo`, which BOKKI has
        // no concept of and must therefore not invent
        XCTAssertEqual(Set(object.keys),
                       Set(FinalierSettingsKeys.required + [FinalierSettingsKeys.speechAnalysisProvenances]),
                       "a key appeared or disappeared")
        XCTAssertEqual(object[FinalierSettingsKeys.schema]?.string, FinalierSettingsKeys.schemaLiteral)
    }

    func testEveryBlobIsAnObjectAndTheEmptyListsStayLists() throws {
        let object = try XCTUnwrap(try FinalierTemplates.settingsDocument().object)
        for key in [FinalierSettingsKeys.editEnvironment, FinalierSettingsKeys.userSettings,
                    FinalierSettingsKeys.videoCanvasDisplaySettings, FinalierSettingsKeys.waveformVADSettings] {
            XCTAssertNotNil(object[key]?.object, "\(key) is not an object")
        }
        for key in [FinalierSettingsKeys.referenceTracks, FinalierSettingsKeys.speechAnalysisProvenances,
                    FinalierSettingsKeys.speechRanges] {
            XCTAssertEqual(object[key]?.array?.count, 0, "\(key) should be an empty list")
        }
        XCTAssertEqual(object[FinalierSettingsKeys.waveformVADEnabled]?.bool, FinalierTemplates.waveformVADEnabled)
        XCTAssertEqual(object[FinalierSettingsKeys.waveformVADNoiseSuppressionEnabled]?.bool,
                       FinalierTemplates.waveformVADNoiseSuppressionEnabled)
    }

    /// The editor state is reset on every new project. The value inside the blob is already 0 today; `zeroingPlayhead`
    /// sets it again on purpose, so a refreshed template cannot make a new package open mid-film.
    func testANewProjectStartsAtFrameZero() throws {
        let object = try XCTUnwrap(try FinalierTemplates.settingsDocument().object)
        let editor = try XCTUnwrap(object[FinalierSettingsKeys.editEnvironment]?["editor"]?.object)
        XCTAssertEqual(editor["last_playhead_frame"]?.int, 0)
    }

    func testThePlayheadIsForcedToZeroEvenWhenTheTemplateCarriesOne() {
        let environment = TaptionFinalierJSONValue.object([
            "editor": .object(["last_playhead_frame": .int(4_200)]),
        ])
        let zeroed = FinalierTemplates.zeroingPlayhead(environment)
        XCTAssertEqual(zeroed["editor"]?["last_playhead_frame"]?.int, 0)
    }

    /// A blob that is not an object is a programming error, and it has to surface as one rather than as a package that
    /// opens with no settings.
    func testAMalformedBlobIsReportedByKey() {
        XCTAssertThrowsError(try FinalierTemplates.object("[1, 2]", key: "waveform_vad_settings")) { error in
            XCTAssertEqual(String(describing: error),
                           "FinalierTemplates.waveform_vad_settings is not a JSON object")
        }
    }
}
