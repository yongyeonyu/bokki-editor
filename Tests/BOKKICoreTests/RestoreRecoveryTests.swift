import XCTest
import CoreMedia
import BOKKICore
@testable import BOKKIBYOA
@testable import EditorAgent

private actor RestoreServer {
    var status: AgentStatus
    var offers: [AgentProposal] = []
    var lost: Bool
    var starts = 0
    let onBegin: @Sendable () async -> Void

    init(_ proposal: AgentProposal, lost: Bool, onBegin: @escaping @Sendable () async -> Void) throws {
        let payload: [String: Any] = ["proposal": try JSONSerialization.jsonObject(with: JSONEncoder().encode(proposal)),
                                      "phase": "pending", "progress": 0]
        status = try JSONDecoder().decode(AgentStatus.self, from: JSONSerialization.data(withJSONObject: payload))
        self.lost = lost
        self.onBegin = onBegin
    }

    func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(req.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        if url.lastPathComponent == "connect" {
            return (try JSONSerialization.data(withJSONObject: ["token": String(repeating: "a", count: 43),
                                                                  "expires": 4102444800]), response)
        }
        if url.lastPathComponent == "choices" {
            offers = try JSONDecoder().decode([AgentProposal].self, from: XCTUnwrap(req.httpBody))
            return (Data(), response)
        }
        if let body = req.httpBody {
            status = try JSONDecoder().decode(AgentStatus.self, from: body)
            if status.phase == .running { starts += 1; await onBegin() }
            if status.phase == .completed && lost { lost = false; throw URLError(.networkConnectionLost) }
        } else if url.lastPathComponent == "jobs" {
            return (try JSONEncoder().encode([status]), response)
        }
        return (try JSONEncoder().encode(status), response)
    }
}

@MainActor final class RestoreRecoveryTests: XCTestCase {
    private func fixture() throws -> RestorePreview {
        var project = EditProject(name: "test")
        project.addClip(ClipRef(assetIdentifier: "test", filename: "test.mov", creationDate: nil,
                                pixelWidth: 640, pixelHeight: 480, duration: RationalTime(value: 40, timescale: 10)))
        project.cuts[0].isDeleted = true
        return try RestorePreview(request: "앞 2초", project: project, cut: project.cuts[0],
                                  boundaries: (0...40).map { CMTime(value: Int64($0), timescale: 10) })
    }

    private func connection(_ server: RestoreServer) async throws -> EditorAgentConnection {
        let hub = try await BYOAHub.connect(to: XCTUnwrap(AgentConnection(host: "editor.invalid")),
                                            ticket: "fixture", transport: { try await server.send($0) })
        return EditorAgentConnection(hub: hub, account: UUID(), root: FileManager.default.temporaryDirectory)
    }

    func testLostCompletionThenReopen() async throws {
        var project = EditProject(name: "test")
        project.addClip(ClipRef(assetIdentifier: "test", filename: "test.mov", creationDate: nil,
                                pixelWidth: 640, pixelHeight: 480, duration: RationalTime(value: 40, timescale: 10)))
        project.cuts[0].isDeleted = true
        let preview = try RestorePreview(request: "앞 2초", project: project, cut: project.cuts[0],
                                         boundaries: (0...40).map { CMTime(value: Int64($0), timescale: 10) })
        let server = try RestoreServer(preview.proposal, lost: true, onBegin: {})
        let account = UUID()
        let root = FileManager.default.temporaryDirectory
        let hub = try await connection(server).hub
        let session = EditorAgentConnection(hub: hub, account: account, root: root)
        let job = await server.status
        let id = preview.proposal.command
        var edits = 0
        do {
            try await session.approve(job, preview: preview, stillSelected: { true }) {
                edits += 1
                try? preview.apply(to: &project, approvedCommand: id, selection: preview.range)
                return preview.phase == .applied
            }
            XCTFail("Expected lost response")
        } catch is URLError {}
        let saved = try XCTUnwrap(session.journal.entries()[id])
        XCTAssertEqual(saved.phase, .applied)
        let reopened = EditorAgentConnection(hub: hub, account: account, root: root)
        try await reopened.recoverApplied()
        XCTAssertEqual(try reopened.journal.entries()[id]?.phase, .confirmed)
        let remote = await server.status
        XCTAssertEqual(remote.result, saved.receipt)
        do {
            try await reopened.approve(job, preview: preview, stillSelected: { true }) { edits += 1; return true }
            XCTFail("Replay")
        } catch RestorePreview.Failure.stale {}
        XCTAssertEqual(edits, 1)
        let starts = await server.starts
        XCTAssertEqual(starts, 1)
    }

    func testSelectionChangedDuringBegin() async throws {
        let preview = try fixture()
        let server = try RestoreServer(preview.proposal, lost: false) { await preview.cancel() }
        let session = try await connection(server)
        do {
            try await session.approve(await server.status, preview: preview, stillSelected: { preview.phase == .pending }) {
                XCTFail("Stale edit"); return false
            }
            XCTFail("Expected refusal")
        } catch RestorePreview.Failure.stale {}
        let final = await server.status
        XCTAssertEqual(final.phase, .failed)
    }

    func testExitCancelsAndWithdrawsOnlyOne() async throws {
        let preview = try fixture(), other = try fixture()
        let server = try RestoreServer(preview.proposal, lost: false) {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let session = try await connection(server)
        try await session.offer(preview)
        try await session.offer(other)
        let task = Task {
            try await session.approve(await server.status, preview: preview, stillSelected: { true }) {
                XCTFail("Dismissed edit"); return false
            }
        }
        do { try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        try await session.withdraw(preview.proposal)
        let offers = await server.offers
        XCTAssertEqual(offers, [other.proposal])
        XCTAssertTrue(try session.journal.entries().isEmpty)
    }
}

extension RestoreRecoveryTests {
    func testPendingWithdrawalAndAccountIsolation() async throws {
        let preview = try fixture()
        let server = try RestoreServer(preview.proposal, lost: false, onBegin: {})
        let session = try await connection(server)
        try await session.offer(preview)
        try await session.withdraw(preview.proposal)
        let rejected = await server.status
        XCTAssertEqual(rejected.phase, .rejected)
        let claimed = RestoreJournal.Entry(proposal: preview.proposal, receipt: UUID(), phase: .claimed)
        try session.journal.record(claimed)
        try await session.recoverApplied()
        XCTAssertThrowsError(try session.journal.record(claimed))
        let separate = try await connection(server)
        XCTAssertTrue(try separate.journal.entries().isEmpty)
    }
}
