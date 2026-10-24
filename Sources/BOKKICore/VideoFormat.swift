import Foundation

/// The video formats BOKKI can open, and which engine opens them.
///
/// Two engines exist: AVFoundation (anything Apple ships a demuxer/decoder for) and the bundled FFmpeg decode
/// bridge (VC-1, DV, ProRes RAW, WMV2, RealVideo, MJPEG, VP8/VP9/AV1 in AVI/ASF/RM/DV/MKV/WebM). This file only
/// holds the catalog and the decision; the bridge itself lives in the app target (`App/Sources/Codecs`).
public enum VideoContainer: String, Codable, Sendable, CaseIterable {
    case mp4, mov, m4v, avi, dv, asf, wmv, rm, mkv, webm, flv, ogg, ts, mpg, mxf, threeGP, gif, unknown

    public var fileExtensions: [String] {
        switch self {
        case .mp4: ["mp4"]
        case .mov: ["mov", "qt"]
        case .m4v: ["m4v"]
        case .avi: ["avi", "divx"]
        case .dv: ["dv"]
        case .asf: ["asf"]
        case .wmv: ["wmv"]
        case .rm: ["rm", "rmvb"]
        case .mkv: ["mkv"]
        case .webm: ["webm"]
        case .flv: ["flv"]
        case .ogg: ["ogg", "ogv"]
        case .ts: ["ts", "m2ts", "mts"]
        case .mpg: ["mpg", "mpeg", "vob"]
        case .mxf: ["mxf"]
        case .threeGP: ["3gp", "3g2"]
        case .gif: ["gif"]
        case .unknown: []
        }
    }

    public var displayName: String {
        switch self {
        case .mp4: "MP4"
        case .mov: "QuickTime"
        case .m4v: "M4V"
        case .avi: "AVI"
        case .dv: "DV"
        case .asf: "ASF"
        case .wmv: "Windows Media"
        case .rm: "RealMedia"
        case .mkv: "Matroska"
        case .webm: "WebM"
        case .flv: "Flash Video"
        case .ogg: "Ogg"
        case .ts: "MPEG-TS"
        case .mpg: "MPEG-PS"
        case .mxf: "MXF"
        case .threeGP: "3GPP"
        case .gif: "GIF"
        case .unknown: "Unknown"
        }
    }

    public static func forExtension(_ ext: String) -> VideoContainer {
        let lower = ext.lowercased()
        return allCases.first { $0.fileExtensions.contains(lower) } ?? .unknown
    }
}

/// A video codec as the catalog knows it. The set covers what the two engines can actually decode; codecs that
/// only exist on paper in other catalogs are left out on purpose, so nothing is offered that cannot be opened.
public enum VideoCodec: String, Codable, Sendable, CaseIterable {
    // AVFoundation
    case h264, hevc, hevcWithAlpha, dolbyVisionHEVC, proRes, proResRaw, dv, mpeg2, mpeg4Visual, h263, mjpeg, jpeg
    // FFmpeg decode bridge
    case vc1, wmv2, msrle, smc, rv10, rv20, utVideo, snow, y41p, rawVideo, r10k, r210, msmpeg4v3
    /// Codecs the bridge also decodes, mostly met inside Matroska/WebM (and H.264/HEVC in files AVFoundation
    /// refuses to demux at all).
    case vp8, vp9
    // not recognised
    case unknown

    public var displayName: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .hevcWithAlpha: "HEVC with Alpha"
        case .dolbyVisionHEVC: "Dolby Vision HEVC"
        case .proRes: "ProRes"
        case .proResRaw: "ProRes RAW"
        case .dv: "DV"
        case .mpeg2: "MPEG-2"
        case .mpeg4Visual: "MPEG-4 Visual"
        case .h263: "H.263"
        case .mjpeg: "Motion JPEG"
        case .jpeg: "JPEG"
        case .vc1: "VC-1"
        case .wmv2: "Windows Media Video 8"
        case .msrle: "Microsoft RLE"
        case .smc: "QuickTime Graphics"
        case .rv10: "RealVideo 1"
        case .rv20: "RealVideo 2"
        case .utVideo: "Ut Video"
        case .snow: "Snow"
        case .y41p: "Y41P"
        case .rawVideo: "Raw Video"
        case .r10k: "R10k"
        case .r210: "R210"
        case .msmpeg4v3: "Microsoft MPEG-4 v3"
        case .vp8: "VP8"
        case .vp9: "VP9"
        case .unknown: "Unknown"
        }
    }

    /// The FFmpeg decoder name the bridge reports, when it is the engine that decoded the file.
    public var bridgeDecoderName: String? {
        switch self {
        case .vc1: "vc1"
        case .wmv2: "wmv2"
        case .msrle: "msrle"
        case .smc: "smc"
        case .rv10: "rv10"
        case .rv20: "rv20"
        case .utVideo: "utvideo"
        case .snow: "snow"
        case .y41p: "y41p"
        case .rawVideo: "rawvideo"
        case .r10k: "r10k"
        case .r210: "r210"
        case .msmpeg4v3: "msmpeg4v3"
        case .vp8: "vp8"
        case .vp9: "vp9"
        case .mpeg4Visual: "mpeg4"
        case .mjpeg: "mjpeg"
        case .h263: "h263"
        case .proResRaw: "prores_raw"
        case .dv: "dvvideo"
        default: nil
        }
    }

    /// The name FFmpeg's `avcodec_get_name` returns, mapped back to a codec (the bridge probe reports it).
    public init(bridgeName name: String) {
        let lower = name.lowercased()
        if let hit = VideoCodec.allCases.first(where: { $0.bridgeDecoderName == lower }) { self = hit; return }
        switch lower {
        case "h264": self = .h264
        case "hevc": self = .hevc
        case "prores": self = .proRes
        case "dvvideo": self = .dv
        case "mpeg2video": self = .mpeg2
        default: self = .unknown
        }
    }
}

public enum AudioCodec: String, Codable, Sendable, CaseIterable {
    case aac, pcm, mp3, ac3, wma, alac, opus, flac, vorbis, unknown

    public var displayName: String {
        switch self {
        case .aac: "AAC"
        case .pcm: "PCM"
        case .mp3: "MP3"
        case .ac3: "Dolby Digital"
        case .wma: "Windows Media Audio"
        case .alac: "Apple Lossless"
        case .opus: "Opus"
        case .flac: "FLAC"
        case .vorbis: "Vorbis"
        case .unknown: "Unknown"
        }
    }

    public init(bridgeName name: String) {
        switch name.lowercased() {
        case "aac": self = .aac
        case "pcm_s16le", "pcm_s16be", "pcm_s24le", "pcm_f32le": self = .pcm
        case "mp3": self = .mp3
        case "ac3": self = .ac3
        case "wmav2": self = .wma
        case "alac": self = .alac
        case "opus": self = .opus
        case "flac": self = .flac
        case "vorbis": self = .vorbis
        default: self = .unknown
        }
    }
}

/// What a file turned out to be, whichever engine read it.
public struct SourceFormat: Sendable, Equatable {
    public var container: VideoContainer
    public var video: VideoCodec
    public var audio: [AudioCodec]
    public var width: Int
    public var height: Int
    public var frameRate: Double
    public var duration: Double
    public var frameCount: Int

    public init(container: VideoContainer, video: VideoCodec, audio: [AudioCodec] = [], width: Int, height: Int,
                frameRate: Double, duration: Double, frameCount: Int = 0) {
        self.container = container; self.video = video; self.audio = audio
        self.width = width; self.height = height; self.frameRate = frameRate
        self.duration = duration; self.frameCount = frameCount
    }

    public var summary: String {
        var parts = [container.displayName, video.displayName, "\(width)×\(height)"]
        if frameRate > 0 { parts.append(String(format: "%.2ffps", frameRate)) }
        return parts.joined(separator: " · ")
    }
}

/// Which engine opens a file, and what has to happen before BOKKI's editor (AVFoundation only) can use it.
public enum FormatRoute: Sendable, Equatable {
    /// AVFoundation reads it as it is: the editor opens the file directly.
    case native
    /// Only the FFmpeg bridge can decode it: it is decoded and re-encoded once, into an editable file.
    case bridge
    /// Nothing here can open it.
    case unsupported(String)

    public var isSupported: Bool {
        if case .unsupported = self { return false }
        return true
    }
}

public enum FormatCatalog {
    /// Containers AVFoundation opens on its own.
    public static let nativeContainers: Set<VideoContainer> = [.mp4, .mov, .m4v, .dv, .gif, .threeGP]

    /// Containers the bundled bridge demuxes (its FFmpeg build enables mov, avi, dv, asf, rm, vc1 and matroska;
    /// WebM is read by the same Matroska demuxer).
    public static let bridgeContainers: Set<VideoContainer> = [.avi, .asf, .wmv, .rm, .dv, .mp4, .mov, .mkv, .webm]

    /// Codecs the bridge decodes (its build enables these decoders and nothing else). AV1 is left out on purpose:
    /// FFmpeg's own AV1 decoder is hardware-only, and the software one (libdav1d) is not linked.
    public static let bridgeVideoCodecs: Set<VideoCodec> = [
        .vc1, .wmv2, .msrle, .smc, .rv10, .rv20, .utVideo, .snow, .y41p, .rawVideo,
        .r10k, .r210, .msmpeg4v3, .mpeg4Visual, .mjpeg, .h263, .proResRaw, .dv,
        .h264, .hevc, .vp8, .vp9,
    ]

    /// Audio the bridge decodes (PCM s16, MP3, AAC, AC-3, WMA2, Opus, Vorbis, FLAC).
    public static let bridgeAudioCodecs: Set<AudioCodec> = [.pcm, .mp3, .aac, .ac3, .wma, .opus, .vorbis, .flac]

    /// What the app offers when saving. The editor always writes these; a clip is normalized into one of them on import.
    public static let writableVideoCodecs: [VideoCodec] = [.h264, .hevc, .proRes]
    public static let writableContainers: [VideoContainer] = [.mp4, .mov]

    /// Every extension the open panel should let through.
    public static var openableExtensions: [String] {
        (nativeContainers.union(bridgeContainers)).flatMap(\.fileExtensions).sorted()
    }

    /// Decides the engine for a probed file. `nativeReadable` is whether AVFoundation already opened it.
    public static func route(_ format: SourceFormat, nativeReadable: Bool) -> FormatRoute {
        if nativeReadable { return .native }
        guard bridgeContainers.contains(format.container) else {
            return .unsupported("\(format.container.displayName) files are not supported yet.")
        }
        guard bridgeVideoCodecs.contains(format.video) || format.video == .unknown else {
            return .unsupported("\(format.video.displayName) video is not supported yet.")
        }
        return .bridge
    }
}
