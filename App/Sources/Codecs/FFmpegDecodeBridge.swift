import BOKKICore
import Foundation

#if canImport(TaptionFFmpegDecodeBridge)
import TaptionFFmpegDecodeBridge

/// Swift side of the bundled FFmpeg decode bridge (LGPL, decode only — see `Vendor/FFmpegLGPLDecodeBridge`).
/// It reads the containers AVFoundation refuses (AVI, ASF/WMV, RealMedia, DV, raw VC-1) and hands back BGRA frames
/// and interleaved 16-bit audio, which `VideoNormalizer` turns into an editable file.
enum FFmpegDecodeBridge {
    enum BridgeError: LocalizedError {
        case open(String)
        case noFrames
        case cancelled

        var errorDescription: String? {
            switch self {
            case .open(let reason): tr("Couldn't read the video: \(reason)", "영상을 읽지 못했습니다: \(reason)")
            case .noFrames: tr("The video has no frames that can be decoded.", "디코딩할 수 있는 프레임이 없습니다.")
            case .cancelled: tr("Cancelled.", "취소되었습니다.")
            }
        }
    }

    struct VideoProbe {
        var width: Int
        var height: Int
        var frameCount: Int
        var duration: Double
        var frameRate: Double
        var codecName: String
        var pixelFormatName: String
    }

    struct AudioProbe {
        var sampleRate: Int
        var channelCount: Int
        var sampleCount: Int
        var duration: Double
        var codecName: String
    }

    static var isAvailable: Bool { true }

    // MARK: Probing

    static func probeVideo(_ url: URL) -> VideoProbe? {
        var result = TaptionFFmpegDecodeBridgeProbeResult()
        var error = [CChar](repeating: 0, count: 512)
        let status = url.path.withCString { path in
            taption_ffmpeg_decode_bridge_probe_video(path, &result, &error, Int32(error.count))
        }
        guard status == 0, result.width > 0, result.height > 0 else { return nil }
        let codecName = string(&result.codecName)
        let pixelFormatName = string(&result.pixelFormatName)
        return VideoProbe(
            width: Int(result.width), height: Int(result.height), frameCount: Int(result.frameCount),
            duration: result.durationSeconds, frameRate: result.averageFrameRate,
            codecName: codecName, pixelFormatName: pixelFormatName
        )
    }

    /// Why the probe refused the file, in FFmpeg's own words. The probe itself only answers yes or no, so a file
    /// that fails is asked once more just to have something to show the user.
    static func probeFailure(_ url: URL) -> String {
        var result = TaptionFFmpegDecodeBridgeProbeResult()
        var error = [CChar](repeating: 0, count: 512)
        _ = url.path.withCString { path in
            taption_ffmpeg_decode_bridge_probe_video(path, &result, &error, Int32(error.count))
        }
        // The error buffer is an array of C characters, so it has to be read through its elements: the generic
        // `string(_:)` above only works for the fixed-size C arrays inside the result structs.
        let message = error.withUnsafeBufferPointer { buffer in
            String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? tr("no video track this build can read", "이 빌드가 읽을 수 있는 영상 트랙이 없습니다") : text
    }

    static func probeAudio(_ url: URL) -> AudioProbe? {
        var result = TaptionFFmpegDecodeBridgeAudioProbeResult()
        var error = [CChar](repeating: 0, count: 512)
        let status = url.path.withCString { path in
            taption_ffmpeg_decode_bridge_probe_audio_s16(path, &result, &error, Int32(error.count))
        }
        guard status == 0, result.sampleRate > 0, result.channelCount > 0 else { return nil }
        let codecName = string(&result.codecName)
        return AudioProbe(
            sampleRate: Int(result.sampleRate), channelCount: Int(result.channelCount),
            sampleCount: Int(result.sampleCount), duration: result.durationSeconds,
            codecName: codecName
        )
    }

    // MARK: Decoding

    struct Frame {
        var width: Int
        var height: Int
        var bytesPerRow: Int
        var seconds: Double
        var bytes: UnsafePointer<UInt8>
    }

    struct Samples {
        var sampleRate: Int
        var channelCount: Int
        var count: Int
        var seconds: Double
        var data: UnsafePointer<Int16>
    }

    /// Decodes every video frame. `onFrame` returns false to stop early (a cancelled import).
    static func decodeVideo(_ url: URL, onFrame: @escaping (Frame) -> Bool) throws {
        let box = FrameBox(onFrame)
        var result = TaptionFFmpegDecodeBridgeProbeResult()
        var error = [CChar](repeating: 0, count: 512)
        let status = url.path.withCString { path in
            taption_ffmpeg_decode_bridge_decode_video_to_bgra(
                path, Int32.max, { frame, opaque in
                    guard let frame, let opaque else { return 1 }
                    let box = Unmanaged<FrameBox>.fromOpaque(opaque).takeUnretainedValue()
                    let value = Frame(width: Int(frame.pointee.width), height: Int(frame.pointee.height),
                                      bytesPerRow: Int(frame.pointee.bytesPerRow), seconds: frame.pointee.ptsSeconds,
                                      bytes: frame.pointee.bgraBytes)
                    return box.handler(value) ? 0 : 1
                },
                Unmanaged.passUnretained(box).toOpaque(), &result, &error, Int32(error.count)
            )
        }
        guard status == 0 else {
            if box.stopped { throw BridgeError.cancelled }
            throw BridgeError.open(string(&error))
        }
        guard result.frameCount > 0 else { throw BridgeError.noFrames }
    }

    /// Decodes the whole audio track as interleaved 16-bit samples.
    static func decodeAudio(_ url: URL, onSamples: @escaping (Samples) -> Bool) throws {
        let box = AudioBox(onSamples)
        var result = TaptionFFmpegDecodeBridgeAudioProbeResult()
        var error = [CChar](repeating: 0, count: 512)
        let status = url.path.withCString { path in
            taption_ffmpeg_decode_bridge_decode_audio_s16(
                path, { frame, opaque in
                    guard let frame, let opaque else { return 1 }
                    let box = Unmanaged<AudioBox>.fromOpaque(opaque).takeUnretainedValue()
                    let value = Samples(sampleRate: Int(frame.pointee.sampleRate), channelCount: Int(frame.pointee.channelCount),
                                        count: Int(frame.pointee.sampleCount), seconds: frame.pointee.ptsSeconds,
                                        data: frame.pointee.interleavedS16Samples)
                    return box.handler(value) ? 0 : 1
                },
                Unmanaged.passUnretained(box).toOpaque(), &result, &error, Int32(error.count)
            )
        }
        guard status == 0 else {
            if box.stopped { throw BridgeError.cancelled }
            throw BridgeError.open(string(&error))
        }
    }

    // MARK: Helpers

    private final class FrameBox {
        let handler: (Frame) -> Bool
        var stopped = false
        init(_ handler: @escaping (Frame) -> Bool) { self.handler = handler }
    }

    private final class AudioBox {
        let handler: (Samples) -> Bool
        var stopped = false
        init(_ handler: @escaping (Samples) -> Bool) { self.handler = handler }
    }

    private static func string<T>(_ value: inout T) -> String {
        withUnsafeBytes(of: &value) { raw in
            guard let base = raw.baseAddress else { return "" }
            return String(cString: base.assumingMemoryBound(to: CChar.self))
        }
    }
}
#endif
