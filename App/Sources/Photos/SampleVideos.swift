import AVFoundation
import BOKKICore
import UIKit

/// The sample IDs are stable across installs. Older projects keep their Photos IDs.
enum SampleVideos {
    static let numbers = 1...6
    private static func identifier(_ number: Int) -> String { "bokki-sample:v1:\(number)" }

    static func url(for id: String) -> URL? {
        guard let n = numbers.first(where: { identifier($0) == id }) else { return nil }
        return Bundle.main.url(forResource: "sample-\(n)", withExtension: "mp4")
    }

    static func grid(for clip: ClipRef, video: AVURLAsset) async throws -> FrameGrid {
        if url(for: clip.assetIdentifier) == video.url {
            return try await FrameGrid.loadPracticeMovie(video.url)
        }
        return try await FrameGrid.load(video.url)
    }

    static func clip(_ number: Int) async throws -> (ClipRef, AVURLAsset) {
        let id = identifier(number)
        guard let url = url(for: id) else { throw PhotoError.notFound }
        let video = AVURLAsset(url: url)
        guard let track = try await video.loadTracks(withMediaType: .video).first else { throw PhotoError.notFound }
        let (size, transform, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
        let display = size.applying(transform)
        let ref = ClipRef(assetIdentifier: id, filename: url.lastPathComponent, creationDate: nil,
                          pixelWidth: Int(abs(display.width)), pixelHeight: Int(abs(display.height)),
                          duration: RationalTime(range.end))
        return (ref, video)
    }
}

extension ClipRef {
    /// Never resolve a project-supplied path outside the app's known media.
    static var renderFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BOKKI/Renders", isDirectory: true)
    }
    var editorFile: URL? {
        if creatorPhotoID == nil, let image = imageFileName, image == (image as NSString).lastPathComponent, image.hasSuffix(".mov") {
            return StillMovie.folder.appendingPathComponent(image)
        }
        if assetIdentifier.hasPrefix("bokki-render:"),
           let id = UUID(uuidString: String(assetIdentifier.dropFirst("bokki-render:".count))) {
            return Self.renderFolder.appendingPathComponent(id.uuidString + ".mov")
        }
        return SampleVideos.url(for: assetIdentifier)
    }
}

extension PhotoLibrary {
    func projectThumbnail(_ clip: ClipRef, side: CGFloat) async -> UIImage? {
        if let url = clip.editorFile {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: side, height: side)
            guard let frame = try? await generator.image(at: .zero).image else { return nil }
            return UIImage(cgImage: frame)
        }
        guard let asset = asset(id: clip.creatorPhotoID ?? clip.assetIdentifier) else { return nil }
        return await thumbnail(for: asset, side: side)
    }
}
