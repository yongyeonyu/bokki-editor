import AVFoundation
import BOKKICore
import Photos

/// `-corpus`: runs the engine over the videos of the device's library (cuts, deletes, joins, volume, speed),
/// verifies every result with the engine's own verifier, and writes `Documents/corpus.log`. Nothing is saved to
/// the library. Inputs and outputs of failed runs are kept in `Documents/failures/` for analysis on a Mac.
@MainActor
enum CorpusRunner {
    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private static func log(_ text: String) {
        let url = docs.appendingPathComponent("corpus.log")
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    struct Variant { var name: String; var parts: [(clip: Int, from: Double, to: Double, speed: Double, volume: Double)] }

    /// `since`: only videos added to the library after that moment (the ones `FormatRecorder` just filmed).
    static func run(library: PhotoLibrary, maxClips: Int = 30, maxSeconds: Double = 60, keepAll: Bool = false, since: Date? = nil, slowMotionOnly: Bool = false, timelapseOnly: Bool = false) async {
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("corpus.log"))
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("failures"))
        log("corpus start \(Date()) — \(library.videos.count) videos in library")

        if timelapseOnly {   // every smart album of the device, to find the one Photos shows as "Timelapse"
            let all = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .albumRegular, options: nil)
            _ = all
            for raw in [202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225] {
                if let st = PHAssetCollectionSubtype(rawValue: raw) {
                    let found = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: st, options: nil)
                    found.enumerateObjects { album, _, _ in
                        let count = PHAsset.fetchAssets(in: album, options: nil).count
                        log("smart album \(raw) \(album.localizedTitle ?? "?"): \(count)")
                    }
                }
            }
        }
        if timelapseOnly {   // the Photos "Timelapses" album
            let albums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumTimelapses, options: nil)
            log("timelapse albums: \(albums.count)")
            albums.enumerateObjects { album, _, _ in
                let items = PHAsset.fetchAssets(in: album, options: nil)
                log("timelapse album \(album.localizedTitle ?? "?"): \(items.count) videos")
                items.enumerateObjects { asset, _, _ in
                    log("timelapse: \(String(format: "%.1f", asset.duration)) s, \(asset.pixelWidth)x\(asset.pixelHeight), subtypes \(asset.mediaSubtypes.rawValue), created \(asset.creationDate.map { "\($0)" } ?? "?")")
                }
            }
        }
        if false {
            var n = 0
            library.videos.enumerateObjects { asset, _, _ in
                // anything that is not a plain video, or that is long (a timelapse can be minutes)
                if asset.mediaSubtypes.rawValue != 0 || asset.duration > 30 {
                    if n < 60 { log("kind: \(String(format: "%.1f", asset.duration)) s, \(asset.pixelWidth)x\(asset.pixelHeight), subtypes \(asset.mediaSubtypes.rawValue), created \(asset.creationDate.map { "\($0)" } ?? "?")") }
                    n += 1
                }
            }
            log("kinds found: \(n)")
        }
        if timelapseOnly {   // what Photos hands the app for the newest slow-motion clips: class, duration, time mapping
            var found: [PHAsset] = []
            library.videos.enumerateObjects { asset, _, stop in
                if asset.mediaSubtypes.contains(.videoHighFrameRate) { found.append(asset) }
                if found.count >= 2 { stop.pointee = true }
            }
            for (n, asset) in found.enumerated() {
                let av: AVAsset? = await withCheckedContinuation { (c: CheckedContinuation<AVAsset?, Never>) in
                    let options = PHVideoRequestOptions()
                    options.version = .current
                    options.deliveryMode = .highQualityFormat
                    options.isNetworkAccessAllowed = true
                    let once = Once()
                    PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, _ in once.run { c.resume(returning: av) } }
                }
                guard let av else { log("slomo \(n + 1): no AVAsset"); continue }
                let d = (try? await av.load(.duration).seconds) ?? -1
                log("slomo \(n + 1): \(type(of: av)) duration \(String(format: "%.2f", d)) s, PHAsset \(String(format: "%.2f", asset.duration)) s, \(asset.pixelWidth)x\(asset.pixelHeight)")
                if let v = try? await av.loadTracks(withMediaType: .video).first {
                    let segs = (try? await v.load(.segments)) ?? []
                    log("slomo \(n + 1): video segments \(segs.count): " + segs.prefix(6).map { "src \(String(format: "%.3f", $0.timeMapping.source.start.seconds))+\(String(format: "%.3f", $0.timeMapping.source.duration.seconds)) -> dst \(String(format: "%.3f", $0.timeMapping.target.start.seconds))+\(String(format: "%.3f", $0.timeMapping.target.duration.seconds))" }.joined(separator: "; "))
                    log("slomo \(n + 1): nominal \((try? await v.load(.nominalFrameRate)) ?? 0) fps, timeRange \(String(format: "%.3f", (try? await v.load(.timeRange).duration.seconds) ?? -1))")
                }
            }
        }
        var picked: [PHAsset] = []
        if timelapseOnly {   // the newest videos as Photos reports them (duration, size), to pick the two fan clips
            var n = 0
            library.videos.enumerateObjects { asset, _, stop in
                log("candidate: \(String(format: "%.2f", asset.duration)) s, \(asset.pixelWidth)x\(asset.pixelHeight), created \(asset.creationDate.map { "\($0)" } ?? "?")")
                n += 1
                if n >= 15 { stop.pointee = true }
            }
        }
        library.videos.enumerateObjects { asset, _, _ in
            if let since, (asset.creationDate ?? .distantPast) < since { return }
            if slowMotionOnly, !asset.mediaSubtypes.contains(.videoHighFrameRate) { return }
            // the newest timelapse-like clips: the Photos timelapse album, or anything made in the last hour
            if timelapseOnly, !(asset.mediaSubtypes.contains(.videoTimelapse) || (asset.creationDate ?? .distantPast) > Date().addingTimeInterval(-3600)) { return }
            if asset.duration <= maxSeconds, asset.duration >= 1, asset.pixelWidth >= 480 || asset.pixelHeight >= 480 { picked.append(asset) }
        }
        picked.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        picked = Array(picked.prefix(maxClips))
        log("testing \(picked.count) videos up to \(Int(maxSeconds)) s")

        var pass = 0, fail = 0, refused = 0
        var loaded: [(name: String, url: URL, duration: Double)] = []
        for (n, asset) in picked.enumerated() {
            let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "asset\(n)"
            log("step: reading \(name)")
            guard let (_, video) = try? await library.makeClip(for: asset) else { log("SKIP \(name): can't be read as a plain file (slow-motion, composed, or iCloud failure)"); continue }
            log("step: read \(name)")
            let seconds = (try? await video.load(.duration).seconds) ?? asset.duration
            loaded.append((name, video.url, seconds))
            log("--- [\(n)] \(name)  \(String(format: "%.2f", seconds)) s  \(await describe(video))")

            var variants = [
                Variant(name: "whole", parts: [(0, 0, 1, 1, 1)]),
                Variant(name: "from-start", parts: [(0, 0, 0.5, 1, 1)]),
                Variant(name: "middle", parts: [(0, 0.25, 0.75, 1, 1)]),
                Variant(name: "tail", parts: [(0, 0.6, 1, 1, 1)]),
                Variant(name: "delete-middle", parts: [(0, 0, 0.3, 1, 1), (0, 0.5, 1, 1, 1)]),
                Variant(name: "volume-50", parts: [(0, 0.2, 0.7, 1, 0.5)]),
                Variant(name: "mute", parts: [(0, 0.2, 0.7, 1, 0)]),
            ]
            if seconds >= 1.5 {
                variants.append(Variant(name: "speed-2x-mute", parts: [(0, 0.1, 0.6, 2, 0)]))
                variants.append(Variant(name: "speed-0.5x", parts: [(0, 0.3, 0.5, 0.5, 1)]))
                variants.append(Variant(name: "mixed", parts: [(0, 0, 0.25, 1, 1), (0, 0.4, 0.6, 2, 1), (0, 0.7, 1, 1, 0.5)]))
            }
            for variant in variants {
                switch await runVariant(variant, sources: [(name, video.url, seconds)], index: n) {
                case .pass: pass += 1
                case .fail: fail += 1
                case .refused: refused += 1
                }
            }
        }

        // joins of neighbouring clips (in length order)
        if loaded.count >= 2 {
            log("=== joins")
            for i in 0..<(loaded.count - 1) {
                let pair = [loaded[i], loaded[i + 1]]
                let variant = Variant(name: "join", parts: [(0, 0.2, 0.8, 1, 1), (1, 0.1, 0.9, 1, 1)])
                switch await runVariant(variant, sources: pair, index: 1000 + i) {
                case .pass: pass += 1
                case .fail: fail += 1
                case .refused: refused += 1
                }
            }
        }
        log("corpus done \(Date()) — pass \(pass), fail \(fail), refused (incompatible join) \(refused)")
        try? "done".write(to: docs.appendingPathComponent("corpus.done"), atomically: true, encoding: .utf8)
    }

    enum Outcome { case pass, fail, refused }

    private static func runVariant(_ variant: Variant, sources: [(name: String, url: URL, duration: Double)], index: Int) async -> Outcome {
        let started = Date()
        let label = "[\(index)] \(variant.name)" + (sources.count > 1 ? " \(sources.map(\.name).joined(separator: "+"))" : "")
        let out = docs.appendingPathComponent("corpus-tmp.mov")
        var lastPlan = EditPlan(segments: [])
        defer { try? FileManager.default.removeItem(at: out) }
        do {
            var segments: [CutSegment] = []
            for part in variant.parts {
                let source = sources[part.clip]
                segments.append(CutSegment(source: source.url,
                                           start: RationalTime(value: Int64((part.from * source.duration * 60000).rounded()), timescale: 60000),
                                           end: RationalTime(value: Int64((part.to * source.duration * 60000).rounded()), timescale: 60000),
                                           speed: part.speed, volume: part.volume))
            }
            var plan = try await EditPlan(segments: segments).snappedToFrames()
            plan.segments = plan.segments.filter { $0.sourceDuration.seconds > 0 }
            lastPlan = plan
            guard !plan.segments.isEmpty else { log("SKIP \(label): empty after snapping"); return .pass }
            let options = ExportOptions(conformJoins: sources.count > 1)
            log("step: export start [\(index)] \(variant.name)")
            let (notes, used) = try await CutExporter.exportAdaptive(plan: plan, destination: out, container: .mov, options: options) { _ in }
            log("step: export done [\(index)] \(variant.name)")
            let report = try await CutVerifier.verify(plan: plan, output: out, options: used) { _ in }
            log("step: verify done [\(index)] \(variant.name)")
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            if report.ok {
                log("PASS \(label)  (\(seconds) s)" + (notes.isEmpty ? "" : "  notes: " + notes.joined(separator: " | ")))
                return .pass
            }
            log("FAIL \(label)  (\(seconds) s)\n    " + report.failures.joined(separator: "\n    "))
            keepFailure(label: label, plan: plan, output: out, sources: sources)
            return .fail
        } catch {
            let message = error.localizedDescription
            if sources.count > 1, message.contains("without re-encoding") || message.lowercased().contains("can't be joined") || message.contains("이어붙") {
                log("REFUSED \(label): \(message.replacingOccurrences(of: "\n", with: " / "))")
                return .refused
            }
            log("ERROR \(label): \(message)")
            keepFailure(label: label, plan: lastPlan, output: out, sources: sources)
            return .fail
        }
    }

    private static func keepFailure(label: String, plan: EditPlan, output: URL, sources: [(name: String, url: URL, duration: Double)]) {
        let safe = label.replacingOccurrences(of: "[^A-Za-z0-9.+-]", with: "_", options: .regularExpression)
        let dir = docs.appendingPathComponent("failures/\(safe)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: output, to: dir.appendingPathComponent("output.mov"))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(plan) { try? data.write(to: dir.appendingPathComponent("plan.json")) }
        for source in sources {
            let target = dir.appendingPathComponent("source-\(source.name)")
            let size = (try? source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size < 400_000_000 { try? FileManager.default.copyItem(at: source.url, to: target) }
        }
    }

    private static func describe(_ asset: AVURLAsset) async -> String {
        var parts: [String] = []
        if let v = try? await asset.loadTracks(withMediaType: .video).first,
           let f = try? await v.load(.formatDescriptions).first {
            let size = (try? await v.load(.naturalSize)) ?? .zero
            let fps = (try? await v.load(.nominalFrameRate)) ?? 0
            let codec = fourCC(CMFormatDescriptionGetMediaSubType(f))
            parts.append("video \(codec) \(Int(size.width))x\(Int(size.height)) \(String(format: "%.2f", fps))fps ts \((try? await v.load(.naturalTimeScale)) ?? 0)")
        }
        for a in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] {
            if let f = try? await a.load(.formatDescriptions).first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                parts.append("audio \(fourCC(asbd.mFormatID)) \(Int(asbd.mSampleRate))Hz ch\(asbd.mChannelsPerFrame)")
            }
        }
        let meta = ((try? await asset.loadTracks(withMediaType: .metadata)) ?? []).count
        if meta > 0 { parts.append("\(meta) metadata tracks") }
        return parts.joined(separator: ", ")
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }, encoding: .macOSRoman) ?? "\(code)"
    }
}
