import AVFoundation
import CoreGraphics

/// Everything that decides whether two clips can share one output file without re-encoding AND
/// still play correctly in common players. AVFoundation can place different codecs in one track
/// (multiple sample descriptions), but that is not reliably supported outside Apple's players, so
/// anything that would need it is reported as incompatible.
public struct FormatSignature: Equatable, Sendable {
    struct Audio: Equatable, Sendable {
        var codec: String
        var sampleRate: Double
        var channels: Int
    }

    var codec: String
    var width: Int
    var height: Int
    var frameRate: Double
    var transfer: String
    var primaries: String
    var matrix: String
    var dolbyVisionProfile: Int?
    var transform: [Double]
    var audio: [Audio]
    var metadataTracks: Int

    public static func read(_ url: URL) async throws -> FormatSignature {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await video.load(.formatDescriptions).first
        else { throw CoreError(tr("No video track in \(url.lastPathComponent)", "영상 트랙이 없습니다: \(url.lastPathComponent)")) }

        let size = try await video.load(.naturalSize)
        let fps = Double(try await video.load(.nominalFrameRate))
        let t = try await video.load(.preferredTransform)

        func ext(_ key: CFString) -> String { (CMFormatDescriptionGetExtension(format, extensionKey: key) as? String) ?? "-" }
        var dvProfile: Int?
        if let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
           let dv = (atoms["dvvC"] ?? atoms["dvcC"]) as? Data, dv.count > 3 {
            dvProfile = Int(dv[2] >> 1)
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
            width: Int(size.width), height: Int(size.height), frameRate: fps,
            transfer: ext(kCMFormatDescriptionExtension_TransferFunction),
            primaries: ext(kCMFormatDescriptionExtension_ColorPrimaries),
            matrix: ext(kCMFormatDescriptionExtension_YCbCrMatrix),
            dolbyVisionProfile: dvProfile,
            transform: [Double(t.a), Double(t.b), Double(t.c), Double(t.d)].map { (($0 * 1000).rounded()) / 1000 },
            audio: audio, metadataTracks: meta
        )
    }

    /// Human-readable reasons `other` cannot be appended to `self` losslessly. Empty means compatible.
    public func differences(from other: FormatSignature) -> [String] {
        var d: [String] = []
        if codec != other.codec { d.append(tr("Codec differs (\(codec) / \(other.codec))", "코덱이 다릅니다 (\(codec) / \(other.codec))")) }
        if width != other.width || height != other.height { d.append(tr("Resolution differs (\(width)×\(height) / \(other.width)×\(other.height))", "해상도가 다릅니다 (\(width)×\(height) / \(other.width)×\(other.height))")) }
        if abs(frameRate - other.frameRate) > max(frameRate, other.frameRate) * 0.01 {
            d.append(String(format: tr("Frame rate differs (%.2f / %.2f fps)", "프레임레이트가 다릅니다 (%.2f / %.2f fps)"), frameRate, other.frameRate))
        }
        if transfer != other.transfer || primaries != other.primaries || matrix != other.matrix {
            d.append(tr("Color space / HDR differs (\(transfer) / \(other.transfer))", "색 공간/HDR 설정이 다릅니다 (\(transfer) / \(other.transfer))"))
        }
        if dolbyVisionProfile != other.dolbyVisionProfile { d.append(tr("Dolby Vision settings differ", "Dolby Vision 설정이 다릅니다")) }
        if transform != other.transform { d.append(tr("Video rotation differs", "영상 회전 방향이 다릅니다")) }
        if audio != other.audio {
            let mine = audio.map { "\($0.codec) \($0.channels)ch" }.joined(separator: "+"), theirs = other.audio.map { "\($0.codec) \($0.channels)ch" }.joined(separator: "+")
            d.append(tr("Audio layout differs (\(mine) / \(theirs))", "오디오 구성이 다릅니다 (\(mine) / \(theirs))"))
        }
        return d
    }
}

public enum Compatibility {
    /// Checks every source against the first. Returns one message per incompatible source (empty = all compatible).
    public static func check(_ sources: [URL]) async throws -> [String] {
        guard let first = sources.first else { return [] }
        let base = try await FormatSignature.read(first)
        var issues: [String] = []
        for url in sources.dropFirst() {
            let reasons = base.differences(from: try await FormatSignature.read(url))
            if !reasons.isEmpty { issues.append("\(url.lastPathComponent): " + reasons.joined(separator: "; ")) }
        }
        return issues
    }

    /// Metadata (mebx) tracks are copied only when every source has the same number of them.
    static func sameMetadataLayout(_ sources: [URL]) async throws -> Bool {
        var counts = Set<Int>()
        for url in sources { counts.insert(try await FormatSignature.read(url).metadataTracks) }
        return counts.count <= 1
    }
}
