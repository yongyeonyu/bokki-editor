import CoreMedia
import XCTest
@testable import BOKKICore
import EditorAgent
import BOKKIBYOA

final class EditorAgentTests: XCTestCase {
    private func fixture() -> (EditProject, Cut, [CMTime]) {
        var p = EditProject(name: "private project")
        p.addClip(ClipRef(assetIdentifier: "private-id", filename: "private.mov", creationDate: nil,
                          pixelWidth: 640, pixelHeight: 480, duration: RationalTime(value: 40, timescale: 10)))
        p.cuts[0].isDeleted = true
        return (p, p.cuts[0], (0...40).map { CMTime(value: Int64($0), timescale: 10) })
    }

    @MainActor func testPreviewAndOneApproval() async throws {
        let (snapshot, cut, grid) = fixture()
        var project = snapshot
        let offer = try RestorePreview(request: "마지막 2초만 복원해줘", project: project, cut: cut, boundaries: grid)
        XCTAssertEqual(offer.lower, 20)
        XCTAssertEqual(offer.upper, 40)
        XCTAssertEqual(offer.proposal.tool, "restore_selection")
        let body = String(decoding: try JSONEncoder().encode(offer.proposal), as: UTF8.self)
        XCTAssertFalse(body.contains("private"))
        XCTAssertFalse(body.contains(cut.id.uuidString))
        XCTAssertThrowsError(try offer.apply(to: &project, approvedCommand: UUID(), selection: offer.range))
        XCTAssertThrowsError(try offer.apply(to: &project, approvedCommand: offer.proposal.command, selection: .zero))
        XCTAssertEqual(project, snapshot)
        try offer.apply(to: &project, approvedCommand: offer.proposal.command, selection: offer.range)
        XCTAssertEqual(project.cuts.filter { !$0.isDeleted }.count, 1)
        XCTAssertEqual(project.timelineDuration.seconds, 4)
        XCTAssertEqual(project.keptDuration.seconds, 2)
        XCTAssertEqual(offer.phase, .applied)
        project = snapshot
        XCTAssertThrowsError(try offer.apply(to: &project, approvedCommand: offer.proposal.command, selection: offer.range))
    }

    @MainActor func testOneSecondButtonsAndRequestsStayInsideVariableFrames() throws {
        let (project, cut, _) = fixture()
        let times = [0, 9, 11, 29, 31, 40].map { CMTime(value: $0, timescale: 10) }
        let second = CMTime(value: 1, timescale: 1)
        for (request, fromEnd, expected) in [("앞 1초", false, 0..<1), ("last 1 second", true, 4..<5)] {
            let offer = try RestorePreview(request: request, project: project, cut: cut, boundaries: times)
            XCTAssertEqual(offer.lower..<offer.upper, expected)
            XCTAssertEqual(RestorePreview.edgeSelection(in: times, length: second, fromEnd: fromEnd), expected)
            XCTAssertNil(RestorePreview.edgeSelection(in: [times[0], times[5]], length: second, fromEnd: fromEnd))
        }
        let offset = [900, 930, 961, 992].map { CMTime(value: $0, timescale: 30) }
        XCTAssertEqual(RestorePreview.edgeSelection(in: offset, length: second, fromEnd: false), 0..<1)
        XCTAssertNil(RestorePreview.edgeSelection(in: offset, length: second, fromEnd: true))
    }

    @MainActor func testInvalidStaleAndCancelled() async throws {
        var (p, cut, grid) = fixture()
        for text in ["앞 0초", "앞 4초", "앞 1초 복원하지마", "중간 2초", "앞 1초 뒤 2초", ""] {
            XCTAssertThrowsError(try RestorePreview(request: text, project: p, cut: cut, boundaries: grid))
        }
        let a = try RestorePreview(request: "first 1 second", project: p, cut: cut, boundaries: grid)
        XCTAssertEqual(a.upper, 10)
        a.cancel()
        XCTAssertThrowsError(try a.apply(to: &p, approvedCommand: a.proposal.command, selection: a.range))
        let b = try RestorePreview(request: "가운데 절반", project: p, cut: cut, boundaries: grid)
        XCTAssertEqual(b.lower, 10)
        XCTAssertEqual(b.upper, 30)
        p.modifiedAt = .distantPast
        XCTAssertThrowsError(try b.apply(to: &p, approvedCommand: b.proposal.command, selection: b.range))
        XCTAssertTrue(p.cuts[0].isDeleted)
    }

    @MainActor func testLocalSDKPermissionAndReceipt() async throws {
        let (base, cut, times) = fixture()
        var project = base
        let preview = try RestorePreview(request: "앞 2초", project: base, cut: cut, boundaries: times)
        let proposal = preview.proposal
        let owner = UUID()
        let scope = AgentScope(owner: owner, product: UUID(), room: UUID(), agent: UUID())
        let flow = AgentWorkflow(owner: owner)
        let invite = try await flow.issue(by: owner, scope: scope, permissions: [.preview, .execute, .result],
                                          tools: [proposal.tool], exchangeBy: Date().addingTimeInterval(30),
                                          expires: Date().addingTimeInterval(60))
        let session = try await flow.exchange(invite, scope: scope)
        do { _ = try await flow.exchange(invite, scope: scope); XCTFail("Invite reused") }
        catch AgentFailure.unauthorized {}
        let accepted = try await flow.submit(proposal, session: session, scope: scope)
        XCTAssertEqual(accepted.phase, .accepted)
        let pending = try await flow.update(proposal, session: session, scope: scope, action: .previewReady)
        XCTAssertEqual(pending.phase, .pending)
        do { _ = try await flow.update(proposal, session: session, scope: scope, action: .approve(UUID())); XCTFail("Wrong owner") }
        catch AgentFailure.forbidden {}
        XCTAssertEqual(project, base)
        _ = try await flow.update(proposal, session: session, scope: scope, action: .approve(owner))
        let receipt = UUID()
        func expectBlocked(_ candidate: AgentProposal) async throws {
            do {
                _ = try await flow.update(candidate, session: session, scope: scope, action: .complete(receipt))
                XCTFail("Completed without a matching saved result")
            } catch AgentFailure.conflict {}
        }
        try await expectBlocked(proposal)

        struct SavedRestore: Codable {
            let proposal: AgentProposal
            let project: EditProject
            let receipt: UUID
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lookup: @Sendable (AgentProposal) throws -> UUID? = { candidate in
            let file = root.appendingPathComponent(candidate.command.uuidString)
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            let saved = try JSONDecoder().decode(SavedRestore.self, from: Data(contentsOf: file))
            return saved.proposal == candidate && saved.project != base ? saved.receipt : nil
        }
        let failed = try RestorePreview(request: "앞 1초", project: base, cut: cut, boundaries: times)
        let other = failed.proposal
        _ = try await flow.submit(other, session: session, scope: scope)
        _ = try await flow.update(other, session: session, scope: scope, action: .previewReady)
        _ = try await flow.update(other, session: session, scope: scope, action: .approve(owner))
        let failedID = try await flow.applyOnce(other, session: session, scope: scope) { $0.command }
        var draft = base
        try failed.apply(to: &draft, approvedCommand: failedID, selection: failed.range)
        // The parent directory intentionally does not exist for this first save.
        let unsaved = try JSONEncoder().encode(SavedRestore(proposal: other, project: draft, receipt: receipt))
        XCTAssertThrowsError(try unsaved.write(to: root.appendingPathComponent(failedID.uuidString), options: .atomic))
        do {
            try await flow.confirmSaved(other, receipt: receipt, session: session, scope: scope, lookup: lookup)
            XCTFail("Confirmed an unsaved edit")
        } catch AgentFailure.conflict {}
        try await expectBlocked(other)
        _ = try await flow.update(other, session: session, scope: scope, action: .fail)
        try await expectBlocked(other)

        let command = try await flow.applyOnce(proposal, session: session, scope: scope) { $0.command }
        try preview.apply(to: &project, approvedCommand: command, selection: preview.range)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(SavedRestore(proposal: proposal, project: project, receipt: receipt))
        try data.write(to: root.appendingPathComponent(command.uuidString), options: .atomic)
        do {
            try await flow.confirmSaved(proposal, receipt: UUID(), session: session, scope: scope, lookup: lookup)
            XCTFail("Accepted a different receipt")
        } catch AgentFailure.conflict {}
        try await expectBlocked(proposal)
        try await flow.confirmSaved(proposal, receipt: receipt, session: session, scope: scope, lookup: lookup)
        _ = try await flow.update(proposal, session: session, scope: scope, action: .complete(receipt))
        let replay = try await flow.submit(proposal, session: session, scope: scope)
        XCTAssertEqual(replay.phase, .completed)
        XCTAssertEqual(replay.result, receipt)
        try await flow.revoke(invite, by: owner)
        do { _ = try await flow.status(proposal.command, session: session, scope: scope); XCTFail("Revoked") }
        catch AgentFailure.unauthorized {}
    }

    func testCancellationReachesReader() async throws {
        let (events, signal) = AsyncStream<Void>.makeStream()
        let job = Task {
            try await CutVerifier.readChecked {
                signal.yield(())
                for _ in 0..<2000 {
                    if Task.isCancelled { return true }
                    Thread.sleep(forTimeInterval: 0.001)
                }
                throw CoreError("Reader did not observe cancellation")
            }
        }
        for await _ in events { break }
        job.cancel()
        do { _ = try await job.value; XCTFail("Cancelled reader returned success") }
        catch is CancellationError {}
    }
}
