import AVFoundation
import BOKKICore
import CoreGraphics
import CoreText
import Foundation

/// Builds test movies whose content can be checked without looking at any source file:
///  - every frame carries a 24-bit barcode (4 bits clip id, 20 bits frame index) and a readable number;
///  - the sound is silent except for an 80 ms tone burst that starts exactly at every 0.5 s (every 15th frame at 30 fps);
///    burst k of clip c has the frequency 500 + 60 * ((k % 8) + 8 * (c - 1)) Hz.
/// So after any cut, join or speed change, the frames that are present and the beeps that line up with them
/// prove which footage was kept and whether picture and sound still agree.
public enum VerifyVideoMaker {
    public static let width = 1280, height = 720, fps = 30
    public static let cellWidth = 48, cellHeight = 96, bits = 24
    public static let burstEvery = 15           // frames
    public static let burstLength = 0.080       // seconds

    public static func frequency(clip: Int, burst: Int) -> Double { 500 + 60 * Double((burst % 8) + 8 * (clip - 1)) }

    public struct Spec {
        public var clip: Int; public var hevc: Bool; public var sampleRate: Int; public var seconds: Int; public var name: String
        public var width = 1280, height = 720, fps = 30
        public init(clip: Int, hevc: Bool, sampleRate: Int, seconds: Int, name: String, width: Int = 1280, height: Int = 720, fps: Int = 30) {
            self.clip = clip; self.hevc = hevc; self.sampleRate = sampleRate; self.seconds = seconds; self.name = name; self.width = width; self.height = height; self.fps = fps
        }
    }

    public static func make(_ spec: Spec, to url: URL) async throws {
        try Task.checkCancellation()
        guard let fps = Int32(exactly: spec.fps), fps > 0, spec.seconds > 0,
              spec.sampleRate >= 2, Int32(exactly: spec.sampleRate) != nil,
              spec.width > 0, spec.height > 0, (1...15).contains(spec.clip),
              spec.seconds <= (1 << 20) / spec.fps,
              spec.seconds <= Int.max / spec.sampleRate else { throw NSError(domain: "verify", code: 3) }
        let staged = url.deletingLastPathComponent().appendingPathComponent("bokki-fixture-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: staged) }
        let writer = try AVAssetWriter(outputURL: staged, fileType: .mov)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: spec.hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width, AVVideoHeightKey: spec.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000, AVVideoMaxKeyFrameIntervalKey: 45, AVVideoExpectedSourceFrameRateKey: spec.fps,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        // Preserve the old timebase for 24/30 fps. At 240 fps a 600 Hz clock
        // would alternate between two and three ticks per frame.
        videoIn.mediaTimeScale = 600 % fps == 0 ? 600 : fps
        // Keep the pool alive for the entire video lane. Repeated high-rate
        // exports have crashed inside the writer adaptor's transient pool.
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: spec.width,
            kCVPixelBufferHeightKey as String: spec.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        var created: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == kCVReturnSuccess,
              let pool = created else { throw NSError(domain: "verify", code: 8) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: nil)
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: spec.sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
        ])
        guard writer.canAdd(videoIn) else { throw NSError(domain: "verify", code: 4) }
        writer.add(videoIn)
        guard writer.canAdd(audioIn) else { throw NSError(domain: "verify", code: 5) }
        writer.add(audioIn)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "verify", code: 1) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)

        let frames = spec.seconds * spec.fps
        let total = spec.seconds * spec.sampleRate
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(spec.sampleRate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
                                               mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)

        guard let format else { throw NSError(domain: "verify", code: 6) }
        var frame = 0, sample = 0
        // Reserve both lanes first. Failure or cancellation must wake even an
        // input that the writer will never call again.
        await PumpLanes.run(count: 2) { lanes in
            lanes.feed(0, input: videoIn, queue: "verify.video") {
                guard frame < frames else { return .finished }
                return autoreleasepool {
                    var buffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
                          draw(buffer, clip: spec.clip, index: frame, width: spec.width, height: spec.height, fps: spec.fps),
                          adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: fps)) else { return .failed }
                    frame += 1
                    return frame == frames ? .finished : .more
                }
            }
            lanes.feed(1, input: audioIn, queue: "verify.audio") {
                guard sample < total else { return .finished }
                let n = min(1024, total - sample)
                guard let buffer = audioBuffer(clip: spec.clip, rate: spec.sampleRate, start: sample, count: n, format: format),
                      audioIn.append(buffer) else { return .failed }
                sample += n
                return sample == total ? .finished : .more
            }
        }
        try Task.checkCancellation()
        guard frame == frames, sample == total, writer.status == .writing else {
            throw writer.error ?? NSError(domain: "verify", code: 7)
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? NSError(domain: "verify", code: 2) }
        try FileManager.default.moveItem(at: staged, to: url)
    }

    private static func rgb(_ h: CGFloat, _ s: CGFloat, _ v: CGFloat) -> CGColor {
        let i = Int(h * 6) % 6, f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = [(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)][i]
        return CGColor(red: r, green: g, blue: b, alpha: 1)
    }

    private static func draw(_ buffer: CVPixelBuffer, clip: Int, index: Int, width: Int, height: Int, fps: Int) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
        // moving background so compression has real work to do
        ctx.setFillColor(rgb(CGFloat(index % 120) / 120, 0.35, 0.55))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // barcode in the top row (y grows upwards in CoreGraphics)
        let value = (clip << 20) | (index & 0xFFFFF)
        // the barcode always spans the same fraction of the picture, whatever its size
        let cellWidth = self.cellWidth * width / VerifyVideoMaker.width, cellHeight = self.cellHeight * width / VerifyVideoMaker.width
        let left = (width - cellWidth * bits) / 2
        for b in 0..<bits {
            let on = (value >> (bits - 1 - b)) & 1 == 1
            ctx.setFillColor(CGColor(gray: on ? 1 : 0, alpha: 1))
            ctx.fill(CGRect(x: left + b * cellWidth, y: height - cellHeight, width: cellWidth, height: cellHeight))
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.8))
        ctx.fill(CGRect(x: (index * 9) % max(width - 80, 1), y: height * 440 / 720, width: 80, height: 40))
        let text = String(format: "clip %d  frame %d  t=%.3f s", clip, index, Double(index) / Double(fps))
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, CGFloat(56 * width / VerifyVideoMaker.width), nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.textPosition = CGPoint(x: 40 * width / VerifyVideoMaker.width, y: 300 * height / 720)
        CTLineDraw(line, ctx)
        return true
    }

    private static func audioBuffer(clip: Int, rate: Int, start: Int, count: Int, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        var samples = [Float](repeating: 0, count: count * 2)
        let period = rate / 2                                    // a burst every 0.5 s
        let length = Int(Double(rate) * burstLength)
        let attack = max(1, rate / 1000)
        for i in 0..<count {
            let n = start + i
            let k = n / period, offset = n - k * period
            guard offset < length else { continue }
            let envelope = Float(min(1, Double(offset) / Double(attack)) * min(1, Double(length - offset) / Double(attack)))
            let value = Float(0.8 * sin(2 * Double.pi * frequency(clip: clip, burst: k) * Double(offset) / Double(rate))) * envelope
            samples[2 * i] = value; samples[2 * i + 1] = value
        }
        let bytes = samples.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        guard copied == noErr else { return nil }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
                                                             presentationTimeStamp: CMTime(value: Int64(start), timescale: Int32(rate)), packetDescriptions: nil, sampleBufferOut: &buffer)
        return buffer
    }
}
