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

    public init(_ severity: FindingSeverity, _ text: String) {
        self.severity = severity
        self.text = text
    }
}

/// Outcome of a verification. `findings` is the structured form; `details` is the same text for display.
public struct VerifyReport: Sendable {
    public var ok: Bool
    public var findings: [VerifyFinding]

    public var details: [String] { findings.map(\.text) }
    public var failures: [String] { findings.filter { $0.severity == .failure }.map(\.text) }
    public var notes: [String] { findings.filter { $0.severity == .note }.map(\.text) }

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
