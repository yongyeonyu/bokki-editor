import BOKKICore
import AVFoundation
import Photos
import SwiftUI

@MainActor @Observable final class SpikeLog {
    var text = "BOKKI spike\n"
    func add(_ s: String) {
        text += s + "\n"; print(s)
        if let dir = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
            try? text.write(to: dir.appendingPathComponent("spike.log"), atomically: true, encoding: .utf8)
        }
    }
}

@MainActor struct Spike {
    let log: SpikeLog

    func run() async {
        log.add("== PhotoKit spike ==")
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        log.add("authorization: \(status.rawValue) (3 = authorized, 4 = limited)")
        guard status == .authorized || status == .limited else { log.add("DONE (no access)"); return }

        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .video, options: opts)
        log.add("videos in library: \(assets.count)")
        for i in 0..<min(assets.count, 4) {
            let a = assets.object(at: i)
            log.add("\n--- asset \(i): \(a.pixelWidth)x\(a.pixelHeight) \(String(format: "%.3f", a.duration))s subtypes=\(a.mediaSubtypes.rawValue) created=\(a.creationDate.map { "\($0)" } ?? "-") loc=\(a.location != nil)")
            let resources = PHAssetResource.assetResources(for: a)
            log.add("resources: " + resources.map { "\($0.type.rawValue):\($0.originalFilename)" }.joined(separator: ", "))
            await process(a)
        }
        log.add("\nDONE")
    }

    func process(_ asset: PHAsset) async {
        guard let res = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video || $0.type == .fullSizeVideo }) else { log.add("no video resource"); return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let src = tmp.appendingPathComponent("source.mov")
        do {
            try await export(res, to: src)
            let size = (try? FileManager.default.attributesOfItem(atPath: src.path)[.size] as? Int) ?? 0
            log.add("original exported: \(size) bytes, tracks: \(await trackSummary(src))")

            // plan: keep the middle 40% of the clip, frame-snapped
            let grid = try await FrameGrid.load(src)
            let end = grid.end
            let a = grid.nearest(CMTimeMultiplyByFloat64(end, multiplier: 0.3)), b = grid.nearest(CMTimeMultiplyByFloat64(end, multiplier: 0.7))
            let plan = EditPlan(segments: [CutSegment(source: src, start: RationalTime(a), end: RationalTime(b))])
            let out = tmp.appendingPathComponent("cut.mov")
            let notes = try await CutExporter.export(plan: plan, destination: out, container: .mov) { _ in }
            notes.forEach { log.add("note: \($0)") }
            let report = try await CutVerifier.verify(plan: plan, output: out) { _ in }
            log.add("CUT \(report.ok ? "VERIFIED" : "MISMATCH") [\(String(format: "%.3f", a.seconds))..\(String(format: "%.3f", b.seconds))s]")
            report.details.forEach { log.add("  \($0)") }
            log.add("cut file: \((try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0) bytes, tracks: \(await trackSummary(out)), boxes: \(boxes(out))")

            // save into the Photos library as a new item, keeping date and location of the original
            var newID: String?
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let o = PHAssetResourceCreationOptions(); o.shouldMoveFile = false
                req.addResource(with: .video, fileURL: out, options: o)
                req.creationDate = asset.creationDate
                req.location = asset.location
                newID = req.placeholderForCreatedAsset?.localIdentifier
            }
            log.add("saved to library: \(newID ?? "?")")

            // read the saved item back and compare with what we wrote
            guard let id = newID, let saved = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                  let sres = PHAssetResource.assetResources(for: saved).first(where: { $0.type == .video || $0.type == .fullSizeVideo }) else { log.add("could not fetch saved asset"); return }
            let back = tmp.appendingPathComponent("saved.mov")
            try await export(sres, to: back)
            log.add("saved-back file: \((try? FileManager.default.attributesOfItem(atPath: back.path)[.size] as? Int) ?? 0) bytes, tracks: \(await trackSummary(back)), boxes: \(boxes(back))")
            let same = try await Verifier.verify(source: out, destination: back) { _ in }
            log.add("PHOTOS ROUND-TRIP \(same.ok ? "IDENTICAL" : "CHANGED")")
            same.details.forEach { log.add("  \($0)") }
            log.add("saved asset created=\(saved.creationDate.map { "\($0)" } ?? "-") (original \(asset.creationDate.map { "\($0)" } ?? "-")) loc=\(saved.location != nil)")
        } catch {
            log.add("ERROR: \(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: tmp)
    }

    func export(_ res: PHAssetResource, to url: URL) async throws {
        let o = PHAssetResourceRequestOptions(); o.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: res, toFile: url, options: o) { e in if let e { c.resume(throwing: e) } else { c.resume() } }
        }
    }

    func trackSummary(_ url: URL) async -> String {
        let a = AVURLAsset(url: url)
        guard let tracks = try? await a.load(.tracks) else { return "?" }
        var count: [String: Int] = [:]
        for t in tracks { count[t.mediaType.rawValue, default: 0] += 1 }
        return count.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    func boxes(_ url: URL) -> String {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped) else { return "?" }
        return ["dvvC", "hvcC", "colr", "amve", "mebx"].map { k in "\(k)=\(d.range(of: Data(k.utf8)) != nil ? "Y" : "n")" }.joined(separator: " ")
    }
}
