import AVFoundation
import CoreGraphics

/// Why one clip cannot share an output file with another without re-encoding.
public enum CompatibilityIssue: Hashable, Sendable {
    case noVideoTrack
    case codec(String, String)
    case resolution(Int, Int, Int, Int)
    case frameRate(Double, Double)
    /// Different media timescales make frame times round differently (the 600 vs 30000 pitfall).
    case timescale(Int32, Int32)
    case colorSpace(String, String)
    case dolbyVision(Int?, Int?)
    case rotation
    case audioLayout(String, String)
    /// Same codec but different parameter sets (hvcC/avcC); AVFoundation would write two sample descriptions.
    case codecConfiguration

    public var message: String {
        switch self {
        case .noVideoTrack: tr("No video track", "영상 트랙이 없습니다")
        case .codec(let a, let b): tr("Codec differs (\(a) / \(b))", "코덱이 다릅니다 (\(a) / \(b))")
        case .resolution(let w, let h, let ow, let oh): tr("Resolution differs (\(w)×\(h) / \(ow)×\(oh))", "해상도가 다릅니다 (\(w)×\(h) / \(ow)×\(oh))")
        case .frameRate(let a, let b): String(format: tr("Frame rate differs (%.2f / %.2f fps)", "프레임레이트가 다릅니다 (%.2f / %.2f fps)"), a, b)
        case .timescale(let a, let b): tr("Media timescale differs (\(a) / \(b))", "미디어 타임스케일이 다릅니다 (\(a) / \(b))")
        case .colorSpace(let a, let b): tr("Color space / HDR differs (\(a) / \(b))", "색 공간/HDR 설정이 다릅니다 (\(a) / \(b))")
        case .dolbyVision: tr("Dolby Vision settings differ", "Dolby Vision 설정이 다릅니다")
        case .rotation: tr("Video rotation differs", "영상 회전 방향이 다릅니다")
        case .audioLayout(let a, let b): tr("Audio layout differs (\(a) / \(b))", "오디오 구성이 다릅니다 (\(a) / \(b))")
        case .codecConfiguration: tr("Encoder settings differ (parameter sets)", "인코더 설정(파라미터 세트)이 다릅니다")
        }
    }
}

extension CompatibilityIssue {
    static func isHDR(_ transfer: String) -> Bool { transfer.contains("HLG") || transfer.contains("2084") || transfer.contains("PQ") }

    /// Whether a re-encode can make the clip match the first one. A different colour space or dynamic range (SDR next
    /// to HDR) is converted by the render: the video composition delivers the frames in the reference clip's colour
    /// properties, so the picture is tone mapped (HDR to SDR) or lifted into the HDR container (SDR to HDR).
    public var isConformable: Bool {
        switch self {
        case .noVideoTrack: false
        default: true
        }
    }
}

/// The issues found for one source compared with the first one.
public struct SourceIssues: Sendable {
    public var source: SourceRef
    public var issues: [CompatibilityIssue]
    public var message: String { "\(source.displayName): " + issues.map(\.message).joined(separator: "; ") }
    public var isConformable: Bool { issues.allSatisfy(\.isConformable) }
}

/// Everything that decides whether two clips can share one output file without re-encoding AND
/// still play correctly in common players. AVFoundation can place different codecs in one track
/// (multiple sample descriptions), but that is not reliably supported outside Apple's players, so
/// anything that would need it is reported as incompatible.
public struct FormatSignature: Hashable, Sendable {
    public struct Audio: Hashable, Sendable {
        public var codec: String
        public var sampleRate: Double
        public var channels: Int

        public var summary: String { "\(codec) \(channels)ch" }
    }

    public var codec: String
    public var width: Int
    public var height: Int
    public var frameRate: Double
    public var timescale: Int32
    public var transfer: String
    public var primaries: String
    public var matrix: String
    public var dolbyVisionProfile: Int?
    public var transform: [Double]
    public var codecConfiguration: Data?
    public var audio: [Audio]
    public var metadataTracks: Int
    public var fullRange: Bool? = nil

    public static func read(_ url: URL) async throws -> FormatSignature {
        try await read(AVURLAsset(url: url), name: url.lastPathComponent)
    }

    public static func read(_ asset: AVAsset, name: String = "") async throws -> FormatSignature {
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first
        else { throw CoreError(tr("No video track in \(name)", "영상 트랙이 없습니다: \(name)")) }

        let size = try await video.load(.naturalSize)
        let fps = Double(try await video.load(.nominalFrameRate))
        let t = try await video.load(.preferredTransform)
        let timescale = try await video.load(.naturalTimeScale)

        func ext(_ key: CFString) -> String { (CMFormatDescriptionGetExtension(format, extensionKey: key) as? String) ?? "-" }
        var dvProfile: Int?
        var configuration: Data?
        if let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] {
            if let dv = (atoms["dvvC"] ?? atoms["dvcC"]) as? Data, dv.count > 3 { dvProfile = Int(dv[2] >> 1) }
            configuration = (atoms["hvcC"] ?? atoms["avcC"]) as? Data
        }

        var audio: [Audio] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            guard let f = try await track.load(.formatDescriptions).first,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee else { continue }
            audio.append(Audio(codec: fourCC(CMFormatDescriptionGetMediaSubType(f)), sampleRate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame)))
        }
        let meta = try await asset.loadTracks(withMediaType: .metadata).count

        return FormatSignature(
            codec: fourCC(CMFormatDescriptionGetMediaSubType(format)),
            width: Int(size.width), height: Int(size.height), frameRate: fps, timescale: timescale,
            transfer: ext(kCMFormatDescriptionExtension_TransferFunction),
            primaries: ext(kCMFormatDescriptionExtension_ColorPrimaries),
            matrix: ext(kCMFormatDescriptionExtension_YCbCrMatrix),
            dolbyVisionProfile: dvProfile,
            transform: [Double(t.a), Double(t.b), Double(t.c), Double(t.d)].map { (($0 * 1000).rounded()) / 1000 },
            codecConfiguration: configuration,
            audio: audio, metadataTracks: meta,
            fullRange: CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool
        )
    }

    /// Read the three fields independently. CAM can write a 601 matrix with
    /// 709 primaries and transfer. Neither the resolution nor the codec selects it.
    public var colorDescription: String {
        if dolbyVisionProfile != nil { return "Dolby Vision" }
        if transfer.contains("HLG") { return "HDR · HLG" }
        if transfer.contains("2084") || transfer.contains("PQ") { return "HDR · PQ" }
        if primaries.contains("709"), transfer.contains("709") {
            if matrix.contains("709") { return "Rec. 709" }
            if matrix.contains("601") { return tr("Rec. 709 · 601 matrix", "Rec. 709 · 601 행렬") }
        }
        if primaries == "-", transfer == "-", matrix == "-" { return "—" }
        return [primaries, transfer, matrix].joined(separator: " · ")
    }

    /// Nominal fps and container clocks can be rounded on remux. CutVerifier
    /// compares the compressed samples and their actual presentation times.
    func matchesCopiedPicture(_ other: Self) -> Bool {
        codec == other.codec && width == other.width && height == other.height &&
        transform == other.transform && primaries == other.primaries && transfer == other.transfer &&
        matrix == other.matrix && fullRange == other.fullRange && dolbyVisionProfile == other.dolbyVisionProfile
    }

    /// Typed reasons `other` cannot be appended to `self` losslessly. Empty means compatible.
    public func issues(comparedWith other: FormatSignature) -> [CompatibilityIssue] {
        var d: [CompatibilityIssue] = []
        if codec != other.codec { d.append(.codec(codec, other.codec)) }
        if width != other.width || height != other.height { d.append(.resolution(width, height, other.width, other.height)) }
        // 0.2 %: frame rates measured from variable-rate iPhone footage wobble slightly, but 24/25/30/60 stay apart.
        if abs(frameRate - other.frameRate) > max(frameRate, other.frameRate) * 0.002 { d.append(.frameRate(frameRate, other.frameRate)) }
        if timescale != other.timescale { d.append(.timescale(timescale, other.timescale)) }
        if transfer != other.transfer {
            d.append(.colorSpace(transfer, other.transfer))
        } else if primaries != other.primaries {
            d.append(.colorSpace(primaries, other.primaries))
        } else if matrix != other.matrix {
            d.append(.colorSpace(matrix, other.matrix))
        }
        if let fullRange, let otherRange = other.fullRange, fullRange != otherRange {
            d.append(.colorSpace(fullRange ? "Full" : "Video", otherRange ? "Full" : "Video"))
        }
        if dolbyVisionProfile != other.dolbyVisionProfile { d.append(.dolbyVision(dolbyVisionProfile, other.dolbyVisionProfile)) }
        if transform != other.transform { d.append(.rotation) }
        if audio != other.audio { d.append(.audioLayout(audio.map(\.summary).joined(separator: "+"), other.audio.map(\.summary).joined(separator: "+"))) }
        if codec == other.codec, let a = codecConfiguration, let b = other.codecConfiguration, a != b { d.append(.codecConfiguration) }
        return d
    }
}

/// Which clip the others are matched to when formats are mixed, and what differs.
public struct JoinAnalysis: Sendable {
    /// The clip whose format group carries the most footage; it is copied as is and sets the output format.
    public var reference: SourceRef
    /// Every source outside the reference's format group, with what differs. Empty means one format throughout.
    public var issues: [SourceIssues]
    let sameMetadataLayout: Bool
}

public enum Compatibility {
    /// Groups the sources by format and picks the reference: the group with the most footage (by `weights`,
    /// seconds per source; the whole asset's duration when a source has no weight), earliest clip on a tie.
    /// That keeps the re-encoded share as small as possible whatever order the clips were added in.
    public static func analyse(
        _ sources: [SourceRef],
        weights: [SourceRef: Double] = [:],
        provider: SourceAssetProvider = FileSourceProvider()
    ) async throws -> JoinAnalysis? {
        guard !sources.isEmpty else { return nil }
        var signatures: [FormatSignature] = [], seconds: [Double] = []
        for source in sources {
            let asset = try await provider.asset(for: source)
            signatures.append(try await FormatSignature.read(asset, name: source.displayName))
            if let weight = weights[source] { seconds.append(weight) } else { seconds.append(try await asset.load(.duration).seconds) }
        }
        // A still generated for the timeline has no microphone or original video format.
        // Keep real footage as the reference whenever there is any.
        let video = sources.indices.filter { !sources[$0].id.hasPrefix(ClipRef.imagePrefix) }
        let candidates = video.isEmpty ? Array(sources.indices) : video
        let best = candidates[referenceIndex(signatures: candidates.map { signatures[$0] }, seconds: candidates.map { seconds[$0] })]
        let issues = sources.indices.map { (i: $0, found: signatures[best].issues(comparedWith: signatures[$0])) }
            .filter { !$0.found.isEmpty }
            .map { SourceIssues(source: sources[$0.i], issues: $0.found) }
        // The signatures already include every source's auxiliary track count.
        return JoinAnalysis(reference: sources[best], issues: issues,
                            sameMetadataLayout: signatures.allSatisfy { $0.metadataTracks == signatures[best].metadataTracks })
    }

    /// The index of the clip the whole join is matched to: the one with the most pixels, so the output keeps the best
    /// picture of the project (its size, frame rate and bit rate; clips with fewer pixels are brought up to it). Equal
    /// pixels: the higher frame rate; then the format group (clips with no issues against it) with the most seconds, so
    /// the most footage stays an exact copy; then the earliest clip. Compatibility is symmetric, so "same group as i" is
    /// just "no issues against i".
    static func referenceIndex(signatures: [FormatSignature], seconds: [Double]) -> Int {
        var best = 0
        var bestKey = (pixels: -1, frameRate: -1.0, weight: -1.0)
        // Equal signatures have the same score, and the first wins ties. Do not
        // group merely compatible clips: fps tolerance and missing tags are not transitive.
        var seen = Set<FormatSignature>()
        for i in signatures.indices {
            let candidate = signatures[i]
            let pixels = candidate.width * candidate.height
            let rate = candidate.frameRate.rounded()
            if pixels < bestKey.pixels || (pixels == bestKey.pixels && rate < bestKey.frameRate) { continue }
            guard seen.insert(candidate).inserted else { continue }
            var weight = 0.0
            for j in signatures.indices where candidate.issues(comparedWith: signatures[j]).isEmpty {
                weight += seconds[j]
            }
            let key = (pixels: pixels, frameRate: rate, weight: weight)
            if (key.pixels, key.frameRate, key.weight) > (bestKey.pixels, bestKey.frameRate, bestKey.weight) { best = i; bestKey = key }
        }
        return best
    }

    /// The sources that differ from the reference clip (see `analyse`).
    public static func issues(
        for sources: [SourceRef],
        weights: [SourceRef: Double] = [:],
        provider: SourceAssetProvider = FileSourceProvider()
    ) async throws -> [SourceIssues] {
        try await analyse(sources, weights: weights, provider: provider)?.issues ?? []
    }

    /// Same as `issues`, as one readable message per incompatible source (empty = all compatible).
    public static func check(_ sources: [URL]) async throws -> [String] {
        try await issues(for: sources.map { SourceRef(url: $0) }).map(\.message)
    }
}
