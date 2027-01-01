import BOKKICore
import ImageIO
import UIKit

/// Stores photo and map scenes in Application Support. The engine also writes picture overlays.
enum StillMovie {
    static var folder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BOKKI/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The image, no larger than `maxSide` on its long side, from picture data (any format ImageIO reads).
    nonisolated static func image(from data: Data, maxSide: CGFloat = 1920) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Main-track photos always cover the background. Even opaque UIKit
    /// drawings can have an alpha channel, which requests a second HEVC layer.
    static func makeScene(from image: CGImage, seconds: Int) async throws -> String {
        try await make(from: image, seconds: seconds, fps: 30, preserveAlpha: false)
    }

    static func make(from image: CGImage, seconds: Int = 60, fps: Int32 = 1, preserveAlpha: Bool = true) async throws -> String {
        let name = "\(UUID().uuidString).mov"
        let url = folder.appendingPathComponent(name)
        do {
            try await BOKKICore.StillMovie.write(image, seconds: seconds, fps: fps, preserveAlpha: preserveAlpha, to: url)
            return name
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
