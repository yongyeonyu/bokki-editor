import AVFoundation
import CoreImage

/// A colour look: a 3D table that maps every colour to another one (a "LUT"). The files are BOKKI Cam's `.cubebin`
/// looks (the ones BOKKI Filter shows), read here with no dependency on its engine: only the table is applied, mixed
/// with the original by a strength. BOKKI Filter's formulas, face guard and finishes (grain, bloom) are not part of it.
public struct Look: Sendable {
    public var id: String
    public var title: String?
    /// Points per side of the table.
    public var size: Int
    /// size³ × RGBA `Float32`, red changing fastest: what Core Image's colour cube takes.
    public var rgba: Data

    public enum ReadError: Error { case notALook, unsupportedVersion, wrongLength, badSize }

    /// Reads a `.cubebin`: `"BKCB"`, then little-endian `UInt32` version (1), size, title byte count, the UTF-8 title, and
    /// size³ × (red, green, blue) as `Float32` over the domain 0…1.
    public init(cubebin data: Data, id: String) throws {
        let header = 16
        guard data.count >= header, data.prefix(4).elementsEqual(Array("BKCB".utf8)) else { throw ReadError.notALook }
        func word(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) })
        }
        guard word(4) == 1 else { throw ReadError.unsupportedVersion }
        let size = word(8), titleBytes = word(12)
        guard size >= 2, size <= 128 else { throw ReadError.badSize }   // Core Image's colour cube takes up to 128
        let count = size * size * size, start = header + titleBytes
        guard data.count == start + count * 12 else { throw ReadError.wrongLength }
        var floats = [Float](repeating: 1, count: count * 4)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                for c in 0..<3 {
                    floats[i * 4 + c] = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: start + i * 12 + c * 4, as: UInt32.self)))
                }
            }
        }
        self.id = id
        self.title = titleBytes == 0 ? nil : String(decoding: data.subdata(in: header..<start), as: UTF8.self)
        self.size = size
        self.rgba = floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public init(contentsOf url: URL) throws {
        try self.init(cubebin: Data(contentsOf: url), id: url.deletingPathExtension().lastPathComponent)
    }

    /// A table that changes nothing (tests, and a stand-in for a look whose file is missing).
    public static func identity(id: String = "identity", size: Int = 17) -> Look {
        var floats = [Float](); floats.reserveCapacity(size * size * size * 4)
        let last = Float(size - 1)
        for b in 0..<size { for g in 0..<size { for r in 0..<size { floats += [Float(r) / last, Float(g) / last, Float(b) / last, 1] } } }
        return Look(id: id, title: nil, size: size, rgba: floats.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    init(id: String, title: String?, size: Int, rgba: Data) { self.id = id; self.title = title; self.size = size; self.rgba = rgba }

    /// The same data in the `.cubebin` layout (tests).
    func cubebin() -> Data {
        var data = Data("BKCB".utf8)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let name = Data((title ?? "").utf8)
        append(1); append(UInt32(size)); append(UInt32(name.count)); data.append(name)
        rgba.withUnsafeBytes { raw in
            let floats = raw.bindMemory(to: Float.self)
            for i in 0..<(size * size * size) { for c in 0..<3 { append(floats[i * 4 + c].bitPattern) } }
        }
        return data
    }
}

/// Where the app's look files are. The app sets `folder` at launch (its bundled `Looks` folder); the engine has no
/// resources of its own.
public enum LookLibrary {
    public nonisolated(unsafe) static var folder: URL?
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: Look] = [:]

    public static func look(id: String) -> Look? {
        lock.lock(); defer { lock.unlock() }
        if let look = cache[id] { return look }
        guard let folder, let look = try? Look(contentsOf: folder.appendingPathComponent("\(id).cubebin")) else { return nil }
        cache[id] = look
        return look
    }

    /// The ids of the looks in the folder, by name.
    public static var ids: [String] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "cubebin" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }
}

/// Applies one look at one strength to pictures.
public final class LookGrader: @unchecked Sendable {
    public let look: Look
    public let intensity: Double
    private let context: CIContext

    public init(look: Look, intensity: Double) {
        self.look = look
        self.intensity = min(max(intensity, 0), 1)
        // no intermediate caching: a video is thousands of pictures that are each drawn once
        self.context = CIContext(options: [.cacheIntermediates: false])
    }

    /// The picture with the look. The table is read in sRGB coordinates whatever the picture's own colour space is;
    /// values over 1 (HDR highlights) are carried past the table's end instead of being clipped.
    public func graded(_ image: CIImage) -> CIImage {
        guard intensity > 0, let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(look.size, forKey: "inputCubeDimension")
        filter.setValue(look.rgba, forKey: "inputCubeData")
        filter.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        if filter.inputKeys.contains("inputExtrapolate") { filter.setValue(true, forKey: "inputExtrapolate") }
        guard let full = filter.outputImage else { return image }
        guard intensity < 1 else { return full }
        // a part of the look: the original shows through by the rest
        let mix = CIFilter(name: "CIMix") ?? CIFilter()
        mix.setValue(full, forKey: kCIInputImageKey)
        mix.setValue(image, forKey: kCIInputBackgroundImageKey)
        mix.setValue(intensity, forKey: kCIInputAmountKey)
        return mix.outputImage ?? full
    }

    /// A still with the look (thumbnails in the look panel).
    public func graded(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        return context.createCGImage(graded(input), from: input.extent, format: .RGBA8, colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// A decoded video frame with the look, in a new buffer of the same format, size and colour tags, with the frame's
    /// own times. nil when it could not be drawn (the caller keeps the original frame).
    public func graded(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        // The pump draws many pictures in one pass of its loop. Core Image's objects are autoreleased and each holds a
        // picture, so without a pool per picture they pile up until the pass ends: a 60 s 4K cut on an iPhone 11 Pro
        // took the app to its memory limit and the media services were reset under it (-11819 and '!con', 2026-11-30).
        autoreleasepool { gradedNow(sample) }
    }

    private let poolLock = NSLock()
    private var pool: CVPixelBufferPool?
    private var poolShape: (Int, Int, OSType) = (0, 0, 0)

    /// A buffer like `source` from a pool: the encoder hands buffers back, so a video is drawn into a few of them
    /// instead of a newly allocated one per picture.
    private func buffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        let shape = (CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source), CVPixelBufferGetPixelFormatType(source))
        poolLock.lock(); defer { poolLock.unlock() }
        if pool == nil || poolShape != shape {
            let attributes: [CFString: Any] = [kCVPixelBufferWidthKey: shape.0, kCVPixelBufferHeightKey: shape.1, kCVPixelBufferPixelFormatTypeKey: shape.2,
                                               kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made)
            pool = made; poolShape = shape
        }
        guard let pool else { return nil }
        var target: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target)
        return target
    }

    private func gradedNow(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sample) else { return nil }
        guard let target = buffer(like: source) else { return nil }
        // the same colour tags, so the new buffer is read and written exactly as the frame was (HDR stays HDR)
        if let tags = CVBufferCopyAttachments(source, .shouldPropagate) { CVBufferSetAttachments(target, tags, .shouldPropagate) }
        let destination = CIRenderDestination(pixelBuffer: target)
        guard let task = try? context.startTask(toRender: graded(CIImage(cvPixelBuffer: source)), to: destination), (try? task.waitUntilCompleted()) != nil else { return nil }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: target, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo()
        CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
        var result: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: target, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result)
        return result
    }
}

/// Makes the clip a cut with a look plays: its range of the footage re-encoded with the look on every picture, sound as
/// it was. Like a timelapse (`TimelapseBaker`) the clip is made once, kept in a cache under a name made of the footage,
/// the range and the look, and used by the preview and by every export; the export then treats it as ordinary footage,
/// so cuts without a look stay lossless copies and nothing else in the engine knows about colour.
public enum LookBaker {
    public static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BOKKI-look", isDirectory: true)
    }

    /// Bytes written so far to the clips being made (`making-*.mov`): a bake in progress grows it, a stalled one does not.
    public static func bytesBeingMade() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("making-") }
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    public static func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
        indexLock.withLock { index = nil }
    }

    public static func cacheURL(source: SourceRef, range: CMTimeRange, look: CutLook) -> URL {
        func t(_ x: CMTime) -> String { "\(x.value)/\(x.timescale)" }
        let key = "\(source.id)|\(t(range.start))|\(t(range.end))|\(look.id)|\(Int((look.intensity * 1000).rounded()))|\(source.adjust.map { "\($0)" } ?? "")|v1"
        var hash: UInt64 = 0xcbf29ce484222325                    // FNV-1a: stable across launches
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return cacheDirectory.appendingPathComponent(String(format: "look-%016llx.mov", hash))
    }

    /// Makes (or finds in the cache) `range` of `asset` with `look`. The made clip starts at zero and is as long as the range.
    public static func bake(asset: AVAsset, source: SourceRef, range: CMTimeRange, look: CutLook, table: Look? = nil) async throws -> URL {
        let url = cacheURL(source: source, range: range, look: look)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let table = table ?? LookLibrary.look(id: look.id) else {
            throw CoreError(tr("The filter \"\(look.id)\" is not in this version of the app.", "필터 \"\(look.id)\"이(가) 이 버전의 앱에 없습니다."))
        }
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let temp = cacheDirectory.appendingPathComponent("making-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        let grader = LookGrader(look: table, intensity: look.intensity)
        // a little more bitrate than a plain re-encode: the made clip may be encoded once more (speed, a transition)
        let plain = CutSegment(source: SourceRef(id: source.id, url: source.url), start: RationalTime(range.start), end: RationalTime(range.end))
        _ = try await Renderer.renderSegment(asset: asset, segment: plain, to: temp, bitrateScale: 1.25, transformVideo: { grader.graded($0) })
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
        note(url, source: source, range: range, look: look)
        return url
    }

    /// `plan` with every segment that has a look replaced by its made clip. Speed, volume, fades and transitions stay on
    /// the segment: they apply to the made clip as they would to the footage.
    public static func substitute(_ plan: EditPlan, provider: SourceAssetProvider = FileSourceProvider()) async throws -> EditPlan {
        guard plan.segments.contains(where: { $0.look != nil }) else { return plan }
        var result = plan
        for i in result.segments.indices {
            var segment = result.segments[i]
            guard let look = segment.look, !segment.filler else { continue }
            try Task.checkCancellation()
            // a piece of a cut whose clip is made already (the cut was split or shortened after the filter) plays from it
            let made: MadeLook
            if let found = find(source: segment.source, range: segment.range, look: look) { made = found } else {
                let asset = try await provider.asset(for: segment.source)
                made = MadeLook(url: try await bake(asset: asset, source: segment.source, range: segment.range, look: look), offset: .zero)
            }
            var ref = SourceRef(url: made.url)
            ref.fill = segment.source.fill
            ref.adjust = segment.source.adjust
            let length = segment.sourceDuration
            segment.source = ref
            segment.start = RationalTime(made.offset)
            // The made clip's track ends on a tick of the movie's own timescale (the sound's sample rate), which can be a
            // few microseconds past the cut's end in the footage's timescale: the export then refused the cut as "not on
            // a frame boundary" (a 12288-tick clip, the simulator, 2026-11-29). An end that close to the clip's end is its end.
            var end = CMTimeAdd(made.offset, length)
            if let clipEnd = try? await AVURLAsset(url: made.url).loadTracks(withMediaType: .video).first?.load(.timeRange).end,
               abs(CMTimeSubtract(clipEnd, end).seconds) < 0.001 { end = clipEnd }
            segment.end = RationalTime(end)
            segment.look = nil
            result.segments[i] = segment
        }
        return result
    }
}

extension EditProject {
    /// The look of one cut (`nil` removes it), or of every cut that is not deleted when `allCuts` is set.
    public mutating func setLook(_ look: CutLook?, cutID: UUID, allCuts: Bool = false) throws {
        guard let index = cuts.firstIndex(where: { $0.id == cutID }) else { throw EditError.cutNotFound }
        if allCuts { for i in cuts.indices where !cuts[i].isDeleted { cuts[i].look = look } }
        else { cuts[index].look = look }
    }
}

extension LookBaker {
    /// Deletes made clips nobody has used for `days` days, except `keeping` (the cache has no other limit).
    public static func prune(keeping: Set<URL> = [], olderThan days: Double = 3) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: Array(keys)) else { return }
        let keep = Set(keeping.map(\.lastPathComponent)), limit = Date().addingTimeInterval(-days * 86_400)
        for file in files where file.pathExtension == "mov" && !keep.contains(file.lastPathComponent) {
            if let date = try? file.resourceValues(forKeys: keys).contentModificationDate, date < limit {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: file.deletingPathExtension().appendingPathExtension("json"))
                indexLock.withLock { _ = index?.removeValue(forKey: file.lastPathComponent) }
            }
        }
    }
}

/// A made look clip and where in it a cut's footage starts (zero when the clip was made for exactly that cut).
public struct MadeLook: Hashable, Sendable {
    public let url: URL
    public let offset: CMTime
    public init(url: URL, offset: CMTime) { self.url = url; self.offset = offset }
}

extension LookBaker {
    /// What a made clip holds, written beside it (`look-<hash>.json`): a cut that is split or shortened after the filter
    /// went on is found inside the clip made for the longer cut, so cutting does not make the clip again.
    struct Made: Codable, Equatable {
        var source: String, look: String, strength: Int, adjust: String
        var start: RationalTime, end: RationalTime
    }

    private static let indexLock = NSLock()
    /// Made clips by file name, read from the cache folder once.
    nonisolated(unsafe) private static var index: [String: Made]?

    private static func made(source: SourceRef, range: CMTimeRange, look: CutLook) -> Made {
        Made(source: "\(source.id)", look: look.id, strength: Int((look.intensity * 1000).rounded()), adjust: source.adjust.map { "\($0)" } ?? "",
             start: RationalTime(range.start), end: RationalTime(range.end))
    }

    private static func loaded() -> [String: Made] {
        if let index { return index }
        var result: [String: Made] = [:]
        for file in (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode(Made.self, from: data) {
                result[file.deletingPathExtension().appendingPathExtension("mov").lastPathComponent] = entry
            }
        }
        index = result
        return result
    }

    /// Tests: as after a new launch, the index is read from the folder again.
    static func forgetIndexForTesting() { indexLock.withLock { index = nil } }

    static func note(_ url: URL, source: SourceRef, range: CMTimeRange, look: CutLook) {
        let entry = made(source: source, range: range, look: look)
        try? JSONEncoder().encode(entry).write(to: url.deletingPathExtension().appendingPathExtension("json"))
        indexLock.withLock { var all = loaded(); all[url.lastPathComponent] = entry; index = all }
    }

    /// The made clip that holds `range` of `source` with `look`: the one made for exactly that range, or one made for a
    /// longer range around it. `nil` when there is none (it has to be made).
    public static func find(source: SourceRef, range: CMTimeRange, look: CutLook) -> MadeLook? {
        let exact = cacheURL(source: source, range: range, look: look)
        if FileManager.default.fileExists(atPath: exact.path) { return MadeLook(url: exact, offset: .zero) }
        let want = made(source: source, range: range, look: look)
        let all = indexLock.withLock { loaded() }
        for (name, entry) in all.sorted(by: { $0.key < $1.key }) {
            guard entry.source == want.source, entry.look == want.look, entry.strength == want.strength, entry.adjust == want.adjust,
                  CMTimeCompare(entry.start.cmTime, range.start) <= 0, CMTimeCompare(entry.end.cmTime, range.end) >= 0 else { continue }
            let url = cacheDirectory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            // used today: `prune` goes by this date
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return MadeLook(url: url, offset: CMTimeSubtract(range.start, entry.start.cmTime))
        }
        return nil
    }
}
