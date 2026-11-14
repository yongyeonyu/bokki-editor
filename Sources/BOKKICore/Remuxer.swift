import AVFoundation
import BokkiEncoderCore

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
        do {
            _ = try await asset.load(.tracks)
        } catch {
            throw CoreError(tr("Not a readable video file: \(source.lastPathComponent)", "영상 파일로 인식할 수 없습니다: \(source.lastPathComponent)"))
        }
        let duration = try await asset.load(.duration).seconds

        // The copy itself is the encoder core's, shared with BOKKI Encoder and FINALiER. What stays here is this app's
        // side of it: the checks above, the wording of a failure, the progress throttle and the file dates.
        let throttle = ProgressThrottle(total: duration, report: progress)
        do {
            try await LosslessCopy.copy(source: source, destination: destination, fileType: container.fileType,
                                        options: .init(copiesMetadataTracks: container == .mov)) { throttle.update($0) }
        } catch let failure as LosslessCopy.Failure {
            switch failure {
            case .nothingToCopy: throw CoreError(tr("There are no video or audio tracks to copy.", "복사할 수 있는 영상/오디오 트랙이 없습니다."))
            case .cannotStartReading(let why): throw CoreError(why ?? tr("Can't read the source.", "원본을 읽을 수 없습니다."))
            case .cannotStartWriting(let why): throw CoreError(why ?? tr("Can't create the output file.", "출력 파일을 만들 수 없습니다."))
            case .readFailed(let why): throw CoreError(why ?? tr("An error occurred while reading the source.", "원본을 읽는 중 오류가 발생했습니다."))
            case .writeFailed(let why): throw CoreError(why ?? tr("Couldn't finish the output file.", "출력 파일을 완성하지 못했습니다."))
            }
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

