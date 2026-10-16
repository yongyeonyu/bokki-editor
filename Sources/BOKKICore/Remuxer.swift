import AVFoundation

public enum OutputContainer: String, CaseIterable, Identifiable, Sendable {
    case mov
    case mp4

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }
    public var label: String { self == .mov ? tr("MOV (keeps everything)", "MOV (원본 유지)") : "MP4" }
    var fileType: AVFileType { self == .mov ? .mov : .mp4 }
}

public struct CoreError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Re-wraps a movie's compressed samples into a new container without decoding or re-encoding.
/// Output settings are `nil` on both reader and writer, so every sample is passed through byte for byte.
public enum Remuxer {
    public static func remux(
        source: URL,
        destination: URL,
        container: OutputContainer,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard FileManager.default.isReadableFile(atPath: source.path) else {
            throw CoreError(tr("Can't read the source file: \(source.path)", "원본 파일을 읽을 수 없습니다: \(source.path)"))
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw CoreError(tr("The output file already exists: \(destination.path)", "출력 파일이 이미 존재합니다: \(destination.path)"))
        }
        guard source.standardizedFileURL != destination.standardizedFileURL else {
            throw CoreError(tr("The source and output paths are the same.", "원본과 출력 경로가 같습니다."))
        }

        let asset = AVURLAsset(url: source)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.load(.tracks)
        } catch {
            throw CoreError(tr("Not a readable video file: \(source.lastPathComponent)", "영상 파일로 인식할 수 없습니다: \(source.lastPathComponent)"))
        }
        let assetDuration = try await asset.load(.duration)
        let duration = assetDuration.seconds

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: destination, fileType: container.fileType)
        writer.shouldOptimizeForNetworkUse = false
        // Keep the movie-level timescale so edit-list offsets (A/V start offsets) are not rounded.
        if assetDuration.timescale > 0 { writer.movieTimeScale = assetDuration.timescale }

        // QuickTime metadata (creation date, location, make/model...) is only valid in MOV.
        if container == .mov {
            writer.metadata = try await asset.load(.metadata)
        }

        var pipes: [Pipe] = []
        for track in tracks {
            let type = track.mediaType
            guard type == .video || type == .audio || (type == .metadata && container == .mov) else { continue }

            let formats = try await track.load(.formatDescriptions)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { continue }

            let input = AVAssetWriterInput(mediaType: type, outputSettings: nil, sourceFormatHint: formats.first)
            input.expectsMediaDataInRealTime = false
            // The writer defaults to a 600 timescale for video, which rounds frame times like
            // 1001/30000 s. Reuse the source timescale so every timestamp stays exact. (Audio
            // inputs reject a custom value and already run at the sample rate.)
            if type == .video {
                let timescale = try await track.load(.naturalTimeScale)
                if timescale > 0 { input.mediaTimeScale = timescale }
            }
            if type == .video {
                input.transform = try await track.load(.preferredTransform)
            }
            if let tag = try? await track.load(.extendedLanguageTag) {
                input.extendedLanguageTag = tag
            }
            guard writer.canAdd(input) else { continue }

            reader.add(output)
            writer.add(input)
            pipes.append(Pipe(output: output, input: input, isVideo: type == .video))
        }
        guard !pipes.isEmpty else { throw CoreError(tr("There are no video or audio tracks to copy.", "복사할 수 있는 영상/오디오 트랙이 없습니다.")) }

        guard reader.startReading() else { throw reader.error ?? CoreError(tr("Can't read the source.", "원본을 읽을 수 없습니다.")) }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? CoreError(tr("Can't create the output file.", "출력 파일을 만들 수 없습니다."))
        }
        writer.startSession(atSourceTime: .zero)

        let throttle = ProgressThrottle(total: duration, report: progress)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let group = DispatchGroup()
                for pipe in pipes {
                    group.enter()
                    let queue = DispatchQueue(label: "bokki.remux.\(pipe.input.mediaType.rawValue)")
                    pipe.input.requestMediaDataWhenReady(on: queue) {
                        while pipe.input.isReadyForMoreMediaData {
                            guard let sample = pipe.output.copyNextSampleBuffer() else {
                                pipe.input.markAsFinished()
                                group.leave()
                                return
                            }
                            if pipe.isVideo {
                                throttle.update(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                            }
                            if !pipe.input.append(sample) {
                                pipe.input.markAsFinished()
                                group.leave()
                                return
                            }
                        }
                    }
                }
                group.notify(queue: .global()) { done.resume() }
            }
        } onCancel: {
            reader.cancelReading()
        }

        if reader.status == .cancelled || Task.isCancelled {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw reader.error ?? CoreError(tr("An error occurred while reading the source.", "원본을 읽는 중 오류가 발생했습니다."))
        }

        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            throw writer.error ?? CoreError(tr("Couldn't finish the output file.", "출력 파일을 완성하지 못했습니다."))
        }

        // Keep Finder's created/modified dates identical to the original capture.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: source.path) {
            var copied: [FileAttributeKey: Any] = [:]
            if let created = attrs[.creationDate] { copied[.creationDate] = created }
            if let modified = attrs[.modificationDate] { copied[.modificationDate] = modified }
            try? FileManager.default.setAttributes(copied, ofItemAtPath: destination.path)
        }
        progress(1)
    }

    private struct Pipe: @unchecked Sendable {
        let output: AVAssetReaderTrackOutput
        let input: AVAssetWriterInput
        let isVideo: Bool
    }
}

/// Collapses per-frame progress into at most one report per 0.5%.
final class ProgressThrottle: @unchecked Sendable {
    private let total: Double
    private let report: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var last = -1.0

    init(total: Double, report: @escaping @Sendable (Double) -> Void) {
        self.total = total
        self.report = report
    }

    func update(_ seconds: Double) {
        guard total > 0, seconds.isFinite else { return }
        let value = min(max(seconds / total, 0), 1)
        lock.lock()
        let shouldReport = value - last >= 0.005
        if shouldReport { last = value }
        lock.unlock()
        if shouldReport { report(value) }
    }
}

