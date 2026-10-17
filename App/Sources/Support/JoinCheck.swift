import BOKKICore
import Foundation

/// Decides what happens when videos of different formats share one timeline.
enum JoinCheck {
    struct Result {
        /// Clips that cannot be joined at all (for example HDR next to SDR), with the reasons.
        var refused: [String]
        /// Clips that differ from the first one and will be re-encoded to match it on export.
        var reencoded: [String]
    }

    static func evaluate(_ urls: [URL]) async throws -> Result {
        let found = try await Compatibility.issues(for: urls.map { SourceRef(url: $0) })
        return Result(refused: found.filter { !$0.isConformable }.map(\.message), reencoded: found.filter(\.isConformable).map { $0.source.displayName })
    }

    static var refusedMessage: String { tr("These videos can't be joined, even with re-encoding, so nothing was added.\n", "재인코딩으로도 이어붙일 수 없는 영상이 있어 추가하지 않았습니다.\n") }
    static var reencodeNotice: String { tr("These videos differ from the first one, so they will be re-encoded to match it when you export.", "첫 영상과 형식이 달라, 내보낼 때 첫 영상에 맞춰 재인코딩됩니다.") }
}
