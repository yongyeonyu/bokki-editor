import BOKKIBYOA
import SwiftUI

/// A host and account must come from the authenticated Editor service.
/// Never accept a ticket, host or owner from a text field or deep link.
public struct EditorAgentConnection: Sendable {
    let hub: BYOAHub
    private let account: UUID
    let journal: RestoreJournal
    private let offers = RestoreOffers()

    init(hub: BYOAHub, account: UUID, root: URL? = nil) {
        self.hub = hub
        self.account = account
        journal = RestoreJournal(account: account, host: hub.connection.host, root: root)
    }

    @MainActor func recoverApplied() async throws {
        let rows = try journal.entries()
        for row in rows.values where row.phase == .applied {
            try Task.checkCancellation()
            try await journal.reconcile(row, hub: hub)
        }
    }

    public static func open(connection: AgentConnection, account: UUID,
                            ticket: @Sendable () async throws -> String) async throws -> Self {
        if let saved = try await Task.detached(operation: {
            try HubKeychain.load(connection, account: account)
        }).value {
            let session = Self(hub: saved, account: account)
            try await session.recoverApplied()
            return session
        }
        let hub = try await BYOAHub.connect(to: connection, ticket: ticket())
        do {
            try await Task.detached { try HubKeychain.save(hub, account: account) }.value
        } catch {
            try? await hub.revoke()
            throw error
        }
        let session = Self(hub: hub, account: account)
        try await session.recoverApplied()
        return session
    }

    public func disconnect() async throws {
        try await hub.revoke()
        try await Task.detached { try HubKeychain.forget(hub.connection, account: account) }.value
    }
}

public enum RestorePolicy {
    public static let local = "editor.restore.local"
    public static let external = "editor.restore.external"
    public static func canOffer(local: Bool, external: Bool, authenticated: Bool) -> Bool {
        local && external && authenticated
    }
}

public struct AgentConnectionView: View {
    @Environment(\.editorAgentSession) private var session
    @AppStorage(RestorePolicy.local) private var local = true
    @AppStorage(RestorePolicy.external) private var external = false
    private let korean: Bool
    public init(korean: Bool) { self.korean = korean }
    public var body: some View {
        BYOAAppSettings(product: "editor", hub: session?.hub) {
            Toggle(korean ? "기기에서 복원 범위 입력" : "Describe a range on device", isOn: $local)
            Toggle(korean ? "외부 에이전트에 후보 보내기 허용" : "Allow offering a preview to an agent", isOn: $external)
                .disabled(!local || session == nil)
            Text(korean ? "직접 보낸 후보만 공유합니다. 원본과 입력 문장은 기기에 남아요. 복원은 미리보기 후 매번 직접 승인해야 합니다." :
                "Only explicitly offered previews are shared. Media and text stay local. Review and approve every restore.")
                .font(.footnote)
        }
    }
}

/// Only a verified sign-in coordinator may inject a session. An absent
/// coordinator leaves all network actions unavailable, including publication.
public extension EnvironmentValues {
    @Entry var editorAgentSession: EditorAgentConnection? = nil
}

extension EditorAgentConnection {
    @MainActor public func offer(_ preview: RestorePreview) async throws {
        guard preview.phase == .pending else { throw RestorePreview.Failure.stale }
        let proposal = preview.proposal
        do {
            try await offers.update(proposal, visible: true, hub: hub)
            try Task.checkCancellation()
        } catch {
            try? await offers.update(proposal, visible: false, hub: hub)
            throw error
        }
    }

    /// Check only the offer currently displayed. A resumed running or completed
    /// job is never a new permission to mutate the project.
    @MainActor public func pending(_ preview: RestorePreview) async throws -> AgentStatus? {
        let jobs = try await hub.inbox()
        guard preview.phase == .pending,
              let job = jobs.first(where: { $0.proposal == preview.proposal }) else { return nil }
        switch job.phase {
        case .accepted: return try await hub.report(job, .previewReady)
        case .pending: return job
        default: return nil
        }
    }

    public func withdraw(_ proposal: AgentProposal) async throws {
        try await offers.update(proposal, visible: false, hub: hub)
        guard let job = try await hub.inbox().first(where: { $0.proposal == proposal }) else { return }
        if job.phase == .pending { _ = try await hub.report(job, .reject) }
        if job.phase == .accepted { _ = try await hub.report(job, .cancel) }
        if job.phase == .running, try await journal.entries()[proposal.command] == nil {
            _ = try await hub.report(job, .cancel)
        }
    }

    @MainActor public func approve(_ job: AgentStatus, preview: RestorePreview,
                                    stillSelected: @escaping @MainActor () -> Bool,
                                    apply: @MainActor () -> Bool) async throws {
        let proposal = preview.proposal
        guard job.proposal == proposal, stillSelected(),
              try journal.entries()[proposal.command] == nil else { throw RestorePreview.Failure.stale }
        let running = try await hub.begin(job, confirm: { candidate in
            await MainActor.run {
                candidate == proposal && preview.phase == .pending && stillSelected()
            }
        }, isCurrent: { candidate in
            // The synchronous SDK callback can run off-main. Selection changes
            // cancel this task. Recheck the actual document on MainActor below.
            !Task.isCancelled && candidate == proposal && preview.pendingApproval.withLock { $0 }
        })
        var row = RestoreJournal.Entry(proposal: proposal, receipt: UUID(), phase: .claimed)
        do {
            try Task.checkCancellation()
            guard preview.phase == .pending, stillSelected() else { throw RestorePreview.Failure.stale }
            try journal.record(row)
            guard !Task.isCancelled, stillSelected(), apply(), preview.phase == .applied else {
                throw RestorePreview.Failure.stale
            }
        } catch {
            let cancelled = Task.isCancelled
            await Task { _ = try? await hub.report(running, cancelled ? .cancel : .fail) }.value
            throw error
        }
        row.phase = .applied
        try journal.record(row)
        // The edit dismisses its view. Finish independently of view cancellation.
        try await Task { @MainActor in
            try? await offers.update(proposal, visible: false, hub: hub)
            try await journal.reconcile(row, hub: hub)
        }.value
    }
}

/// Explicit sharing only. No automatic publishing when opening an editor.
public struct RestoreAgentActions: View {
    @Environment(\.editorAgentSession) private var session
    @AppStorage(RestorePolicy.local) private var local = true
    @AppStorage(RestorePolicy.external) private var external = false
    private var canOffer: Bool {
        RestorePolicy.canOffer(local: local, external: external, authenticated: session != nil)
    }
    @State private var job: AgentStatus?
    @State private var offered = false
    @State private var busy = false
    @State private var message = ""
    @State private var active = false
    @State private var work: Task<Void, Never>?
    @State private var owner: EditorAgentConnection?
    private let preview: RestorePreview
    private let current: @MainActor () -> Bool
    private let apply: @MainActor () -> Bool
    private let discard: @MainActor () -> Void
    private let korean: Bool

    public init(preview: RestorePreview, korean: Bool, current: @escaping @MainActor () -> Bool,
                apply: @escaping @MainActor () -> Bool, discard: @escaping @MainActor () -> Void) {
        self.preview = preview
        self.korean = korean
        self.current = current
        self.apply = apply
        self.discard = discard
    }

    public var body: some View {
        VStack {
            if canOffer, let session {
                if !offered {
                    Button(korean ? "에이전트에 복원 후보 보내기" : "Offer to agent") {
                        run {
                            guard current() else { throw RestorePreview.Failure.stale }
                            owner = session
                            try await session.offer(preview)
                            try Task.checkCancellation()
                            offered = true
                        }
                    }
                } else if job == nil {
                    Button(korean ? "에이전트 요청 확인" : "Check agent request") {
                        run {
                            job = try await session.pending(preview)
                            if job == nil { message = korean ? "대기 중인 요청이 없어요." : "No pending request." }
                        }
                    }
                }
            }
            if !offered || job != nil {
                Button(korean ? "승인하고 복원" : "Approve and restore") {
                    if let job, let session {
                        run {
                            try await session.approve(job, preview: preview,
                                stillSelected: { active && canOffer && current() }, apply: apply)
                        }
                    } else if !offered { _ = apply() }
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("agentRestoreApprove")
            }
            Button(korean ? "미리보기 취소" : "Discard preview") {
                if offered, let session {
                    run { try await session.withdraw(preview.proposal); owner = nil; discard() }
                } else { discard() }
            }.accessibilityIdentifier("agentRestoreCancel")
            if !message.isEmpty { Text(message).font(.footnote) }
        }
        .disabled(busy)
        .onAppear { active = true }
        .onChange(of: current()) { _, valid in
            if !valid && preview.phase == .pending { preview.cancel(); stop() }
        }
        .onChange(of: canOffer) { _, allowed in
            if !allowed && owner != nil { preview.cancel(); stop(); discard() }
        }
        .onDisappear { active = false; stop() }
    }

    private func stop() {
        work?.cancel()
        guard let owner else { return }
        self.owner = nil
        let proposal = preview.proposal
        let previous = work
        Task {
            await previous?.value
            try? await owner.withdraw(proposal)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy, active else { return }
        busy = true
        message = ""
        work = Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { message = korean ? "연결과 현재 선택을 확인해 주세요." : "Check the connection and selection." }
        }
    }
}
