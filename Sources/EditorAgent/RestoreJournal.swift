import Foundation
import BOKKIBYOA
import CryptoKit

/// Contains only opaque IDs. A claim is written before touching the timeline.
/// An interrupted claim is ambiguous and must never be replayed or reported as success.
struct RestoreJournal: Sendable {
    struct Entry: Codable {
        enum Phase: String, Codable { case claimed, applied, confirmed }
        let proposal: AgentProposal
        let receipt: UUID
        var phase: Phase
    }
    let url: URL

    init(account: UUID, host: String, root: URL? = nil) {
        let scope = SHA256.hash(data: Data((host.lowercased() + "/" + account.uuidString).utf8))
            .map { String(format: "%02x", $0) }.joined()
        url = (root ?? URL.applicationSupportDirectory).appending(path: "EditorRestore/" + scope + ".json")
    }

    @MainActor func entries() throws -> [UUID: Entry] {
        do { return try JSONDecoder().decode([UUID: Entry].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }

    @MainActor func record(_ entry: Entry) throws {
        var rows = try entries()
        let id = entry.proposal.command
        if let old = rows[id] {
            guard entry.phase != .claimed, old.receipt == entry.receipt, old.proposal == entry.proposal,
                  old.phase != .confirmed else { throw RestorePreview.Failure.stale }
        } else if entry.phase != .claimed { throw RestorePreview.Failure.stale }
        rows[id] = entry
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(rows).write(to: url, options: .atomic)
    }

    @MainActor func reconcile(_ row: Entry, hub: BYOAHub) async throws {
        guard row.phase == .applied else { return }
        let remote = try await hub.recover(row.proposal)
        switch remote.phase {
        case .running: _ = try await hub.report(remote, .complete(row.receipt))
        case .completed:
            guard remote.progress == 100, remote.result == row.receipt else { throw BYOAHub.Failure.invalidResponse }
        default: throw BYOAHub.Failure.blocked
        }
        var confirmed = row
        confirmed.phase = .confirmed
        try record(confirmed)
    }
}

/// The SDK replaces the entire choices list. Serialize writes across windows
/// sharing this connection, including late withdrawals after a view disappears.
actor RestoreOffers {
    private var offers: [UUID: AgentProposal] = [:]
    private var retry = Set<UUID>()
    private var tail: Task<Void, Error>?

    func update(_ proposal: AgentProposal, visible: Bool, hub: BYOAHub) async throws {
        if visible {
            try Task.checkCancellation()
            offers[proposal.command] = proposal
        } else {
            guard offers.removeValue(forKey: proposal.command) != nil || retry.contains(proposal.command) else { return }
        }
        let previous = tail
        let items = Array(offers.values)
        let write = Task {
            _ = await previous?.result
            try await hub.publish(items)
        }
        tail = write
        do { try await write.value; retry.remove(proposal.command) }
        catch {
            if !visible { retry.insert(proposal.command) }
            throw error
        }
    }
}
