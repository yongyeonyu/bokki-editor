import AVFoundation

/// Identifies where a segment's media comes from. `id` is stable (a Photos asset identifier or a file path);
/// `url` is set when the media is a plain local file. Media that has no file (slow-motion compositions,
/// assets still in iCloud) is supplied by a `SourceAssetProvider` instead.
public struct SourceRef: Hashable, Sendable, Codable {
    public var id: String
    public var url: URL?
    /// How this clip's picture fills a chosen canvas: true = fill (cropped), false = fit (black bars), nil = the output's choice.
    public var fill: Bool? = nil
    /// This clip's turn, mirror and crop, nil when it is shown as filmed. A source with one is always re-encoded.
    public var adjust: ClipAdjust? = nil

    public init(id: String, url: URL? = nil) {
        self.id = id
        self.url = url
    }

    public init(url: URL) {
        self.init(id: url.standardizedFileURL.absoluteString, url: url)
    }

    // JSON is {"id": ..., "url": ...}; a bare URL string (the older plan format) is still accepted.
    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let url = try? single.decode(URL.self) {
            self.id = url.standardizedFileURL.absoluteString
            self.url = url
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.url = try c.decodeIfPresent(URL.self, forKey: .url)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(url, forKey: .url)
    }

    private enum CodingKeys: String, CodingKey { case id, url }

    public var displayName: String { url?.lastPathComponent ?? id }
}

/// Supplies the `AVAsset` for a source. The default provider opens local files.
public protocol SourceAssetProvider: Sendable {
    func asset(for source: SourceRef) async throws -> AVAsset
}

public struct FileSourceProvider: SourceAssetProvider {
    private let grids: [SourceRef: FrameGrid]

    /// Optional editor snapshot. Check the file independently at planning, writing and verification.
    public init(grids: [SourceRef: FrameGrid] = [:]) { self.grids = grids }

    func currentGrid(for source: SourceRef) -> FrameGrid? {
        guard let url = source.url, let grid = grids[source], grid.matchesFile(url) else { return nil }
        return grid
    }

    public func asset(for source: SourceRef) async throws -> AVAsset {
        guard let url = source.url else {
            throw CoreError(tr("No file is available for \(source.displayName).", "\(source.displayName)에 사용할 파일이 없습니다."))
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw CoreError(tr("Can't read the source file: \(url.path)", "원본 파일을 읽을 수 없습니다: \(url.path)"))
        }
        return AVURLAsset(url: url)
    }
}

/// Caches the assets of one run so a source is opened once.
actor SourceAssets {
    private let provider: SourceAssetProvider
    private var cache: [SourceRef: AVAsset] = [:]

    init(provider: SourceAssetProvider) { self.provider = provider }

    func frameGrid(for source: SourceRef) async throws -> FrameGrid {
        try Task.checkCancellation()
        let media = try await asset(for: source)
        if let grid = (provider as? FileSourceProvider)?.currentGrid(for: source) { return grid }
        return try await FrameGrid.load(media, name: source.displayName)
    }

    func asset(for source: SourceRef) async throws -> AVAsset {
        if let hit = cache[source] { return hit }
        let asset = try await provider.asset(for: source)
        cache[source] = asset
        return asset
    }
}

extension SourceRef {
    var isAdjusted: Bool { adjust.map { !$0.isIdentity } ?? false }
}
