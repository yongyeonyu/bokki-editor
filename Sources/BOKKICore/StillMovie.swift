import AVFoundation
import CoreGraphics

/// A silent movie for photo and map scenes (30 fps) and overlays (1 fps by default).
/// Keep transparency with HEVC alpha.
public enum StillMovie {
    public static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: false; default: true }
    }

    struct InputStall: LocalizedError {
        var errorDescription: String? {
            tr("Video encoding stalled. Please try again.", "영상 처리가 지연됐어요. 다시 시도해 주세요.")
        }
    }

    // A stalled encoder may stop issuing readiness callbacks. Bound the wait
    // per frame, not per movie, and keep cancellation responsive under load.
    private static func waitForInput(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        try Task.checkCancellation()
        guard !input.isReadyForMoreMediaData else { return }
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else {
                throw writer.error ?? CoreError(tr("Video encoding stopped.", "영상 처리가 중단됐어요."))
            }
            guard ContinuousClock.now < deadline else {
                throw InputStall()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    public static func write(_ image: CGImage, seconds: Int, fps: Int32 = 1, preserveAlpha: Bool = true, to url: URL) async throws {
        try await retryStalledPicture {
            try await writePicture(image, seconds: seconds, fps: fps, preserveAlpha: preserveAlpha, to: url)
        }
    }

    // Only a still image is replayable. The old writer has been cancelled and
    // its staged file discarded before a replacement checks the destination.
    static func retryStalledPicture(_ writeOnce: () async throws -> Void) async throws {
        do {
            try await writeOnce()
        } catch is InputStall {
            try Task.checkCancellation()
            try await writeOnce()
        }
    }

    private static func writePicture(_ image: CGImage, seconds: Int, fps: Int32, preserveAlpha: Bool, to url: URL) async throws {
        guard fps > 0, seconds > 0, seconds <= Int.max / Int(fps) else {
            throw CoreError(tr("Invalid photo duration or frame rate.", "사진 길이와 프레임 설정을 확인하세요."))
        }
        try Task.checkCancellation()
        try CutExporter.requireNewOutput(url)
        let staged = url.deletingLastPathComponent().appendingPathComponent("photo-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: staged) }
        let width = max(image.width / 2 * 2, 2), height = max(image.height / 2 * 2, 2)       // even sizes
        let alpha = preserveAlpha && hasAlpha(image)
        let writer = try AVAssetWriter(outputURL: staged, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw CoreError(tr("Unsupported photo format.", "지원하지 않는 사진 형식이에요.")) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let pixels = buffer, CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess else {
            throw CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다."))
        }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            CVPixelBufferUnlockBaseAddress(pixels, [])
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
        let frames = seconds * Int(fps)
        for next in 0..<frames {
            try await waitForInput(input, writer: writer)
            guard adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(next), timescale: fps)) else {
                throw writer.error ?? CoreError(tr("Could not write the whole photo scene.", "사진 장면을 끝까지 저장하지 못했어요."))
            }
        }
        try Task.checkCancellation()
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? CoreError(tr("Couldn't write the picture.", "사진을 쓰지 못했습니다.")) }
        try FileManager.default.moveItem(at: staged, to: url)
    }
}

extension StillMovie {
    /// Stream one picture at a time. Presentation timestamps can be irregular (VFR and words).
    public static func sequence(times: [CMTime], duration: CMTime, alpha: Bool, to url: URL,
                                frame: (Int) async throws -> CGImage) async throws {
        try CutExporter.requireNewOutput(url)
        let bad = CoreError(tr("Cannot render these frames.", "이 프레임들을 처리할 수 없습니다."))
        guard let last = times.last, times.first == .zero, duration.isNumeric, last < duration,
              zip(times, times.dropFirst()).allSatisfy({ $0.isNumeric && $1.isNumeric && $0 < $1 }) else { throw bad }
        try Task.checkCancellation()
        let first = try await frame(0)
        let w = first.width / 2 * 2, h = first.height / 2 * 2
        let staged = url.deletingLastPathComponent().appendingPathComponent("render-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: staged) }
        let writer = try AVAssetWriter(outputURL: staged, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.hevc,
            AVVideoWidthKey: w, AVVideoHeightKey: h
        ])
        writer.movieTimeScale = 600000
        input.mediaTimeScale = 600000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
        ])
        guard writer.canAdd(input) else { throw bad }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? bad }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw bad }
        for i in times.indices {
            try Task.checkCancellation()
            let image = i == 0 ? first : try await frame(i)
            try await waitForInput(input, writer: writer)
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == 0, let pixels = buffer,
                      CVPixelBufferLockBaseAddress(pixels, []) == 0 else { throw bad }
                let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                context?.setBlendMode(.copy)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                CVPixelBufferUnlockBaseAddress(pixels, [])
                guard context != nil, adaptor.append(pixels, withPresentationTime: times[i]) else { throw writer.error ?? bad }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? bad }
        try FileManager.default.moveItem(at: staged, to: url)
    }
}
