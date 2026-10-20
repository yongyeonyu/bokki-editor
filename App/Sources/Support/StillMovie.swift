import AVFoundation
import ImageIO
import UIKit

/// A picture turned into a short silent movie of its own, so it can sit on the overlay lanes like any video (the same preview and
/// export path). One frame per second for `seconds` seconds; a picture with transparency is kept transparent (HEVC with alpha).
enum StillMovie {
    static var folder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BOKKI/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The image, no larger than `maxSide` on its long side, from picture data (any format ImageIO reads).
    static func image(from data: Data, maxSide: CGFloat = 1920) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: false; default: true }
    }

    /// Writes the movie and returns its file name inside `folder`.
    static func make(from image: CGImage, seconds: Int = 60) async throws -> String {
        let name = "\(UUID().uuidString).mov"
        let url = folder.appendingPathComponent(name)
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
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let pixels = buffer else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])

        final class Counter: @unchecked Sendable { var next = 0 }
        let counter = Counter()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "bokki.still")) {
                while input.isReadyForMoreMediaData {
                    if counter.next >= seconds { input.markAsFinished(); done.resume(); return }
                    guard adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(counter.next), timescale: 1)) else { input.markAsFinished(); done.resume(); return }
                    counter.next += 1
                }
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { try? FileManager.default.removeItem(at: url); throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return name
    }
}
