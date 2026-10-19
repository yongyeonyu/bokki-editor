import Foundation

public enum FindingSeverity: String, Sendable, Codable {
    /// Checked and fine.
    case ok
    /// Worth telling the user, does not invalidate the result (e.g. a sample-boundary rounding).
    case note
    /// The result does not match its plan.
    case failure
}

public struct VerifyFinding: Sendable, Hashable, Codable {
    public var severity: FindingSeverity
    public var text: String
    /// The plan segment (0-based) the finding is about; nil for findings about the whole file (length, track inventory).
    public var segment: Int?

    public init(_ severity: FindingSeverity, _ text: String, segment: Int? = nil) {
        self.severity = severity
        self.text = text
        self.segment = segment
    }
}

/// Outcome of a verification. `findings` is the structured form; `details` is the same text for display.
public struct VerifyReport: Sendable {
    public var ok: Bool
    public var findings: [VerifyFinding]

    public var details: [String] { findings.map(\.text) }
    public var failures: [String] { findings.filter { $0.severity == .failure }.map(\.text) }
    public var notes: [String] { findings.filter { $0.severity == .note }.map(\.text) }
    /// The segments with a failure, and whether some failure belongs to no single segment.
    public var failedSegments: Set<Int> { Set(findings.compactMap { $0.severity == .failure ? $0.segment : nil }) }
    public var hasUnattributedFailure: Bool { findings.contains { $0.severity == .failure && $0.segment == nil } }

    public init(findings: [VerifyFinding]) {
        self.findings = findings
        self.ok = !findings.contains { $0.severity == .failure }
    }

    /// Older call sites that only have strings.
    public init(ok: Bool, details: [String]) {
        self.ok = ok
        self.findings = details.map { VerifyFinding(ok ? .ok : .failure, $0) }
    }
}
