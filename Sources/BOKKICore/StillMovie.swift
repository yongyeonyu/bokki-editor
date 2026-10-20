import AVFoundation
import CoreGraphics

/// A picture as a short silent movie (one frame per second): the way a picture or a burned-in subtitle sits on an overlay lane like any
/// video. A picture with transparency stays transparent (HEVC with alpha).
public enum StillMovie {
    public static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: false; default: true }
    }

    public static func write(_ image: CGImage, seconds: Int, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = max(image.width / 2 * 2, 2), height = max(image.height / 2 * 2, 2)       // even sizes
        let alpha = hasAlpha(image)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let pixels = buffer else { throw CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        final class Counter: @unchecked Sendable { var next = 0 }
        let counter = Counter()
        let frames = max(seconds, 1)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.still")) {
                while input.isReadyForMoreMediaData {
                    if counter.next >= frames { input.markAsFinished(); done.resume(); return }
                    guard adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(counter.next), timescale: 1)) else { input.markAsFinished(); done.resume(); return }
                    counter.next += 1
                }
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { try? FileManager.default.removeItem(at: url); throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
    }
}
