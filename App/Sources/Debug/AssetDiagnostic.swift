import AVFoundation
import Photos
import SwiftUI

/// Spike S2: for every video in the library, record how Photos hands it out (`.current` vs `.original`),
/// whether it is a plain file or a composition (slow-motion, edited), and what tracks it has.
/// Output: Documents/diag.json plus a readable log. Run with `-diag` or from the Settings tab.
@MainActor @Observable
final class AssetDiagnostic {
    var log = ""
    var isRunning = false
    private(set) var outputURL: URL?

    func run(limit: Int = 200) async {
        isRunning = true
        defer { isRunning = false }
        log = "Library video diagnostic\n"
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .video, options: options)
        var report: [[String: Any]] = []
        for i in 0..<min(assets.count, limit) {
            let asset = assets.object(at: i)
            var entry: [String: Any] = [
                "index": i,
                "pixelWidth": asset.pixelWidth, "pixelHeight": asset.pixelHeight,
                "duration": asset.duration,
                "mediaSubtypesRaw": asset.mediaSubtypes.rawValue,
                "subtypeNames": Self.subtypeNames(asset.mediaSubtypes),
                "hasAdjustments": asset.hasAdjustments,
                "isFavorite": asset.isFavorite,
                "resources": PHAssetResource.assetResources(for: asset).map { "\($0.type.rawValue):\($0.uniformTypeIdentifier):\($0.originalFilename)" },
            ]
            for (name, version) in [("current", PHVideoRequestOptionsVersion.current), ("original", PHVideoRequestOptionsVersion.original)] {
                entry[name] = await describe(asset, version: version)
            }
            report.append(entry)
            let cur = entry["current"] as? [String: Any]
            log += "\n#\(i) \(asset.pixelWidth)x\(asset.pixelHeight) \(String(format: "%.1f", asset.duration))s subtypes=\(entry["subtypeNames"] ?? "") adjusted=\(asset.hasAdjustments)\n"
            log += "   current: \(cur?["class"] ?? "?") \(cur?["urlScheme"] ?? "") tracks=\(cur?["tracks"] ?? "")\n"
            let org = entry["original"] as? [String: Any]
            log += "   original: \(org?["class"] ?? "?") tracks=\(org?["tracks"] ?? "")\n"
        }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let dir = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
            let url = dir.appendingPathComponent("diag.json")
            try? data.write(to: url)
            outputURL = url
        }
        log += "\nDONE (\(report.count) videos)\n"
        if let dir = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
            try? log.write(to: dir.appendingPathComponent("diag.log"), atomically: true, encoding: .utf8)
        }
    }

    private func describe(_ asset: PHAsset, version: PHVideoRequestOptionsVersion) async -> [String: Any] {
        let options = PHVideoRequestOptions()
        options.version = version
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false          // report iCloud-only items instead of downloading them
        return await withCheckedContinuation { (c: CheckedContinuation<[String: Any], Never>) in
            let once = Once()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, info in
                once.run {
                    var result: [String: Any] = [:]
                    if let av {
                        result["class"] = String(describing: type(of: av))
                        if let url = (av as? AVURLAsset)?.url { result["urlScheme"] = url.scheme ?? ""; result["isFile"] = url.isFileURL }
                        let tracks = av.tracks.map { "\($0.mediaType.rawValue):" + Self.codec(of: $0) }
                        result["tracks"] = tracks.joined(separator: ",")
                        result["isPlayable"] = av.isPlayable
                    } else {
                        result["class"] = "nil"
                        result["inCloud"] = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                        result["error"] = (info?[PHImageErrorKey] as? NSError)?.localizedDescription ?? ""
                    }
                    c.resume(returning: result)
                }
            }
        }
    }

    nonisolated private static func codec(of track: AVAssetTrack) -> String {
        guard let desc = track.formatDescriptions.first else { return "?" }
        let sub = CMFormatDescriptionGetMediaSubType(desc as! CMFormatDescription)
        let bytes = [24, 16, 8, 0].map { UInt8((sub >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii) ?? "?"
    }

    private static func subtypeNames(_ s: PHAssetMediaSubtype) -> String {
        var names: [String] = []
        if s.contains(.videoHighFrameRate) { names.append("slowmo/high-fps") }
        if s.contains(.videoTimelapse) { names.append("timelapse") }
        if s.contains(.videoCinematic) { names.append("cinematic") }
        if s.contains(.spatialMedia) { names.append("spatial") }
        if s.contains(.photoLive) { names.append("live") }
        return names.isEmpty ? "-" : names.joined(separator: "+")
    }
}
