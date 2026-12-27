import BOKKICore
import BOKKIBYOA
import CoreMedia
import Foundation
import os

/// Only a proposal can cross the service boundary. The snapshot, text and
/// frame indices stay with this particular review on this device.
@MainActor public final class RestorePreview {
    public enum Failure: Error { case unsupported, stale, notApproved }
    public enum Phase: Equatable { case pending, cancelled, applied }
    // SDK isCurrent runs synchronously away from the main actor.
    nonisolated let pendingApproval = OSAllocatedUnfairLock(initialState: true)
    public private(set) var phase = Phase.pending {
        didSet { pendingApproval.withLock { $0 = false } }
    }
    public let proposal: AgentProposal
    public let lower, upper: Int
    public let range: CMTimeRange
    private let snapshot: EditProject
    private let cutID: UUID

    /// Pick only complete frames within the requested time. Both the quick buttons
    /// and typed requests use these same sorted source boundaries (end exclusive).
    public nonisolated static func edgeSelection(in times: [CMTime], length: CMTime, fromEnd: Bool) -> Range<Int>? {
        guard let first = times.first, let last = times.last, length.isNumeric,
              length > .zero, length < last - first else { return nil }
        let target = fromEnd ? last - length : first + length
        var lo = 0, hi = times.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if fromEnd ? times[mid] < target : times[mid] <= target { lo = mid + 1 }
            else { hi = mid }
        }
        let start = fromEnd ? lo : 0
        let end = fromEnd ? times.count - 1 : lo - 1
        return start < end ? start..<end : nil
    }

    public init(request: String, project: EditProject, cut: Cut, boundaries: [CMTime]) throws {
        guard cut.isDeleted, project.cuts.contains(cut), cut.timelapse == nil, cut.speedGroup == nil,
              boundaries.count > 2, boundaries.first == cut.start.cmTime, boundaries.last == cut.end.cmTime,
              zip(boundaries, boundaries.dropFirst()).allSatisfy({ $0.isNumeric && $1.isNumeric && $0 < $1 })
        else { throw Failure.stale }
        let text = request.lowercased().filter { !$0.isWhitespace }
        let last = boundaries.count - 1
        switch text {
        case "가운데절반", "가운데절반복원", "가운데절반복원해줘", "middlehalf", "restoremiddlehalf":
            lower = last / 4
            upper = max(lower + 1, last * 3 / 4)
        default:
            // A closed grammar avoids guessing on negations or multiple edits.
            guard let match = text.wholeMatch(of: try Regex(#"^(앞|처음|뒤|마지막|first|last)([1-9][0-9]?)(초|s|seconds?)(만)?(복원|복원해줘)?$"#)),
                  let side = match[1].substring, let digits = match[2].substring, let seconds = Int64(digits)
            else { throw Failure.unsupported }
            let length = CMTime(value: seconds, timescale: 1)
            guard let selection = Self.edgeSelection(in: boundaries, length: length,
                fromEnd: !["앞", "처음", "first"].contains(String(side))) else { throw Failure.unsupported }
            lower = selection.lowerBound
            upper = selection.upperBound
        }
        guard lower < upper else { throw Failure.unsupported }
        range = CMTimeRange(start: boundaries[lower], end: boundaries[upper])
        snapshot = project
        cutID = cut.id
        proposal = AgentProposal(conversation: UUID(), command: UUID(), target: UUID(), options: UUID(),
                                 revision: 1, tool: "restore_selection")
    }

    public func matches(_ project: EditProject, _ selection: CMTimeRange) -> Bool {
        phase == .pending && project == snapshot && selection == range
    }

    public func cancel() {
        if phase == .pending { phase = .cancelled }
    }

    public func apply(to project: inout EditProject, approvedCommand: UUID, selection: CMTimeRange) throws {
        guard phase == .pending, approvedCommand == proposal.command else { throw Failure.notApproved }
        guard project == snapshot, selection == range else { throw Failure.stale }
        try project.restoreScene(cutID, in: range)
        phase = .applied
    }
}
