import AVFoundation

/// Reads what a file is with AVFoundation. Files it cannot open come back as nil; the app then asks the FFmpeg
/// bridge (see `App/Sources/Codecs/FFmpegDecodeBridge.swift`), and that probe fills the same `SourceFormat`.
public enum FormatProbe {
    public static func probe(_ url: URL) async -> SourceFormat? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let format = (try? await track.load(.formatDescriptions))?.first
        else { return nil }

        let size = (try? await track.load(.naturalSize)) ?? .zero
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let display = size.applying(transform)
        let fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        var audio: [AudioCodec] = []
        for track in audioTracks {
            guard let f = (try? await track.load(.formatDescriptions))?.first else { continue }
            audio.append(Self.audioCodec(fourCC(CMFormatDescriptionGetMediaSubType(f))))
        }

        let codec = codec(fourCC(CMFormatDescriptionGetMediaSubType(format)))
        // AVFoundation opens some containers it cannot decode (an AVI of y41p, for one): only a codec it names and a
        // frame it actually produces count as "native", so those files go to the bridge instead.
        guard codec != .unknown, await canDecodeFrame(asset) else { return nil }

        return SourceFormat(
            container: VideoContainer.forExtension(url.pathExtension),
            video: codec,
            audio: audio,
            width: Int(abs(display.width).rounded()),
            height: Int(abs(display.height).rounded()),
            frameRate: fps,
            duration: duration
        )
    }

    /// Whether AVFoundation can actually produce a picture, not just read the header.
    private static func canDecodeFrame(_ asset: AVAsset) async -> Bool {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        return (try? await generator.image(at: .zero)) != nil
    }

    /// `fourCC` arrives trimmed of its padding spaces (`"aac "` → `"aac"`), so the cases are trimmed too.
    static func codec(_ fourCC: String) -> VideoCodec {
        switch fourCC {
        case "avc1", "avc3": .h264
        case "hvc1", "hev1": .hevc
        case "ap4h", "ap4x", "apch", "apcn", "apcs", "apco": .proRes
        case "dvc", "dvcp", "dv5n", "dv5p", "dvh5", "dvh6", "dvhq", "dv25", "dv50": .dv
        case "m2v1", "xdvc", "xd5c": .mpeg2
        case "mp4v": .mpeg4Visual
        case "jpeg", "mjpa", "mjpb": .mjpeg
        case "h263": .h263
        case "aprn": .proResRaw
        case "dvh1", "dvhe": .dolbyVisionHEVC
        default: .unknown
        }
    }

    static func audioCodec(_ fourCC: String) -> AudioCodec {
        switch fourCC {
        case "aac", "mp4a": .aac
        case "lpcm", "sowt", "twos", "in24", "in32", "raw": .pcm
        case "mp3", ".mp3": .mp3
        case "ac-3", "sac3", "ec-3": .ac3
        case "alac": .alac
        case "Opus", "opus": .opus
        case "fLaC", "flac": .flac
        default: .unknown
        }
    }
}
