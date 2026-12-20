import AVFoundation
import CoreGraphics

/// A silent movie for photo and map scenes (30 fps) and overlays (1 fps by default).
/// Keep transparency with HEVC alpha.
public enum StillMovie {
    public static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: false; default: true }
    }

    public static func write(_ image: CGImage, seconds: Int, fps: Int32 = 1, preserveAlpha: Bool = true, to url: URL) async throws {
        guard fps > 0, seconds > 0, seconds <= Int.max / Int(fps) else {
            throw CoreError(tr("Invalid photo duration or frame rate.", "사진 길이와 프레임 설정을 확인하세요."))
        }
        try? FileManager.default.removeItem(at: url)
        let width = max(image.width / 2 * 2, 2), height = max(image.height / 2 * 2, 2)       // even sizes
        let alpha = preserveAlpha && hasAlpha(image)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw CoreError(tr("Unsupported photo format.", "지원하지 않는 사진 형식이에요.")) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let pixels = buffer else { throw CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        CVPixelBufferLockBaseAddress(pixels, [])
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            CVPixelBufferUnlockBaseAddress(pixels, [])
            writer.cancelWriting()
            throw CoreError(tr("Could not draw this photo.", "사진을 그리지 못했어요."))
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if alpha {
            context.clear(bounds)
        } else {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(bounds)
        }
        context.draw(image, in: bounds)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        final class Counter: @unchecked Sendable { var next = 0 }
        let counter = Counter()
        let frames = seconds * Int(fps)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.still")) {
                while input.isReadyForMoreMediaData {
                    if counter.next >= frames { input.markAsFinished(); done.resume(); return }
                    guard adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(counter.next), timescale: fps)) else { input.markAsFinished(); done.resume(); return }
                    counter.next += 1
                }
            }
        }
        guard counter.next == frames else {
            writer.cancelWriting()
            throw writer.error ?? CoreError(tr("Could not write the whole photo scene.", "사진 장면을 끝까지 저장하지 못했어요."))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { try? FileManager.default.removeItem(at: url); throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
    }
}
