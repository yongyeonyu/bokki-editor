import AVFoundation

public struct MediaInfo: Sendable {
    public var codec: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var duration: Double
    public var bytes: Int64
    public var isHDR: Bool

    public var summary: String {
        var parts = [codec.uppercased(), "\(width)×\(height)"]
        if fps > 0 { parts.append(String(format: "%.0ffps", fps)) }
        if isHDR { parts.append("HDR") }
        parts.append(Self.formatDuration(duration))
        parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

public enum MediaProbe {
    public static func probe(_ url: URL) async -> MediaInfo? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let formats = try? await track.load(.formatDescriptions),
              let format = formats.first
        else { return nil }

        let fps = (try? await track.load(.nominalFrameRate)) ?? 0
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0

        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        let isHDR = transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)

        return MediaInfo(
            codec: fourCC(CMFormatDescriptionGetMediaSubType(format)),
            width: Int(size.width),
            height: Int(size.height),
            fps: Double(fps),
            duration: duration,
            bytes: bytes,
            isHDR: isHDR
        )
    }
}

func fourCC(_ value: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
    return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "????"
}
