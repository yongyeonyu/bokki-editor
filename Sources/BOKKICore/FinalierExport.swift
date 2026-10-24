import FinalierProjectFormatKit
import Foundation

/// Writes a BOKKI edit as a FINALiER `.finalier` project package (the layout and hashing of the format kit's
/// `FinalierProjectFormatKit`: `package.json`, one immutable generation with `timeline/subtitles/settings/translations/media.json`,
/// originals copied into `Media/<id>/`). Only the kept cuts become timeline clips, in order, in frames. What FINALiER's clip
/// record cannot hold (speed, volume, fades, dissolves) is not exported and is listed in `Result.notes`.
///
/// The package mechanics — names, hashing, the generation ledger, the manifest — are the kit's, not this file's. What
/// stays here is the edit model: which cuts are kept, what a clip record looks like, how subtitles land on the timeline.
public enum FinalierExport {
    public static let appBuildPrefix = "bokki-"

    /// One source video as FINALiER describes it. `fileName` is the file the caller copied to `Builder.mediaURL`.
    public struct Source: Sendable {
        public var clipID: UUID
        public var fileName: String
        public var fpsNumerator: Int
        public var fpsDenominator: Int
        public var frameCount: Int
        public var width: Int
        public var height: Int
        public init(clipID: UUID, fileName: String, fpsNumerator: Int, fpsDenominator: Int, frameCount: Int, width: Int, height: Int) {
            self.clipID = clipID; self.fileName = fileName; self.fpsNumerator = fpsNumerator; self.fpsDenominator = fpsDenominator
            self.frameCount = frameCount; self.width = width; self.height = height
        }
        var fps: Double { Double(fpsNumerator) / Double(fpsDenominator) }
    }

    public struct Result: Sendable {
        public var packageURL: URL
        public var clipCount: Int
        public var totalFrames: Int
        public var notes: [String]
    }

    public enum ExportError: LocalizedError {
        case nothingToExport
        case missingMedia(String)
        public var errorDescription: String? {
            switch self {
            case .nothingToExport: "No kept cuts to export."
            case .missingMedia(let name): "The video file is missing: \(name)"
            }
        }
    }

    /// The common frame rates as exact fractions (29.97 is 30000/1001), anything else as thousandths.
    public static func rational(fromFPS fps: Double) -> (numerator: Int, denominator: Int) {
        guard fps.isFinite, fps > 0 else { return (30, 1) }
        let known: [(Int, Int)] = [(24000, 1001), (24, 1), (25, 1), (30000, 1001), (30, 1), (48, 1), (50, 1), (60000, 1001), (60, 1), (120, 1), (240, 1)]
        // phone footage reports averages like 29.90 or 59.97: the nearest standard rate within half a percent
        if let match = known.min(by: { abs(Double($0.0) / Double($0.1) - fps) < abs(Double($1.0) / Double($1.1) - fps) }),
           abs(Double(match.0) / Double(match.1) - fps) / fps < 0.005 { return (match.0, match.1) }
        return (Int((fps * 1000).rounded()), 1000)
    }

    /// Builds the package in a hidden folder next to its final place; `finish` renames it, so a half-written package never shows.
    public final class Builder {
        let parent: URL
        let finalName: String
        let staging: URL
        public init(parent: URL, name: String) throws {
            self.parent = parent
            let safe = name.map { "/\\:\0".contains($0) ? "-" : $0 }.map(String.init).joined().trimmingCharacters(in: .whitespaces)
            self.finalName = (safe.isEmpty ? "BOKKI" : String(safe.prefix(80)))
            self.staging = parent.appendingPathComponent(".\(UUID().uuidString).finalier.partial", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        }

        /// Where the caller writes a source's original file: `Media/<id>/<fileName>` inside the package.
        public func mediaURL(clipID: UUID, fileName: String) throws -> URL {
            let dir = staging.appendingPathComponent("Media/\(clipID.uuidString.lowercased())", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent(fileName)
        }

        public func cancel() { try? FileManager.default.removeItem(at: staging) }

        public func finish(project: EditProject, sources: [Source], appBuild: String, now: Date = Date()) throws -> Result {
            defer { try? FileManager.default.removeItem(at: staging) }     // after the rename this is a no-op
            let fm = FileManager.default
            let bySource = Dictionary(uniqueKeysWithValues: sources.map { ($0.clipID, $0) })
            let kept = project.cuts.filter { !$0.isDeleted && bySource[$0.clipID] != nil }
            guard let first = kept.first, let reference = bySource[first.clipID] else { throw ExportError.nothingToExport }
            var notes: [String] = []
            if kept.contains(where: { $0.speed != 1 }) { notes.append("Speed changes are not included (the cuts are exported at their normal speed).") }
            if !project.overlayList.isEmpty { notes.append("Overlay videos are not included (FINALiER has one video track).") }
            if !project.audioList.isEmpty { notes.append("The audio track (music, detached sound) is not included.") }
            if kept.contains(where: { $0.volume != 1 || $0.isMuted || $0.fadeIn > 0 || $0.fadeOut > 0 }) { notes.append("Volume, mute and fades are not included.") }
            if Set(kept.compactMap { bySource[$0.clipID].map { "\($0.fpsNumerator)/\($0.fpsDenominator)" } }).count > 1 {
                notes.append("The videos have different frame rates; the timeline uses the first video's (\(reference.fpsNumerator)/\(reference.fpsDenominator)).")
            }

            let projectID = project.id
            let fps = reference.fps
            // timeline frames from cumulative source seconds, so rounding never accumulates drift
            var cumulative = 0.0
            var clips: [[String: Any]] = []
            var cursorFrame = 0
            for (index, cut) in kept.enumerated() {
                let source = bySource[cut.clipID]!
                let length = max(cut.duration.seconds, 0)
                cumulative += length
                let startFrame = cursorFrame
                let endFrame = max(Int((cumulative * fps).rounded()), startFrame + 1)
                cursorFrame = endFrame
                let sourceStart = min(max(Int((cut.start.seconds * source.fps).rounded()), 0), source.frameCount)
                let sourceEnd = min(max(Int((cut.end.seconds * source.fps).rounded()), sourceStart + 1), max(source.frameCount, sourceStart + 1))
                clips.append([
                    "id": cut.id.uuidString,
                    "track_id": "video_track_0", "track_type": "video", "track_order": 0, "order": index, "kind": "video",
                    "source_instance_id": cut.clipID.uuidString,
                    "source_ref": cut.clipID.uuidString,
                    "display_name": ((project.clip(cut.clipID)?.filename ?? source.fileName) as NSString).deletingPathExtension,
                    "timeline_start_frame": startFrame, "timeline_end_frame": endFrame,
                    "source_start_frame": sourceStart, "source_end_frame": sourceEnd,
                    "source_media_frame_count": source.frameCount,
                    "source_fps": ["numerator": source.fpsNumerator, "denominator": source.fpsDenominator],
                    "source_width": source.width, "source_height": source.height,
                ])
            }
            let totalFrames = cursorFrame
            // dissolves between neighbouring kept cuts become FINALiER clip transitions (centred on the cut, length in timeline frames)
            var transitions: [[String: Any]] = []
            for (i, cut) in kept.enumerated().dropLast() {
                guard let original = project.cuts.firstIndex(where: { $0.id == cut.id }), project.canDissolve(afterCutAt: original) else { continue }
                let frames = Int((project.dissolveLength(afterCutAt: original).seconds * fps).rounded())
                if frames > 0 {
                    transitions.append(["leftClipID": cut.id.uuidString, "rightClipID": kept[i + 1].id.uuidString, "kind": "dissolve",
                                        "audioMode": "equalPower", "durationFrames": frames])
                }
            }
            // subtitles on the output timeline, as frames of the timeline rate (empty segments are dropped)
            var subtitleRecords: [[String: Any]] = []
            for item in project.resolvedSubtitles() {
                let segment = item.segment
                let startFrame = Int((project.keptTime(forTimeline: item.start).seconds * fps).rounded()), endFrame = Int((project.keptTime(forTimeline: item.end).seconds * fps).rounded())
                guard endFrame > startFrame, startFrame >= 0 else { continue }
                var record: [String: Any] = ["id": segment.id.uuidString, "index": subtitleRecords.count + 1, "start_frame": startFrame,
                                             "end_frame": endFrame, "text": segment.text, "is_gap": segment.isGap]
                if let speaker = segment.speaker { record["speaker"] = speaker }
                subtitleRecords.append(record)
            }
            let rate: [String: Any] = ["numerator": reference.fpsNumerator, "denominator": reference.fpsDenominator]

            // media.json: every source is managed media (the original copied into the package)
            var records: [TaptionFinalierMediaRecord] = []
            for source in sources where kept.contains(where: { $0.clipID == source.clipID }) {
                let relative = TaptionFinalierPackageLayout.managedMediaRelativePath(mediaID: source.clipID, fileName: source.fileName)
                let file = staging.appendingPathComponent(relative)
                guard fm.fileExists(atPath: file.path) else { throw ExportError.missingMedia(source.fileName) }
                let (size, head, tail) = try Self.fingerprint(of: file)
                let record = TaptionFinalierMediaRecord(
                    mediaID: source.clipID, mode: .managed, fileName: source.fileName, byteSize: size,
                    relativePath: relative,
                    fingerprint: TaptionFinalierMediaFingerprint(byteSize: size, headSHA256: head, tailSHA256: tail),
                    durationFrames: source.frameCount, fpsNumerator: source.fpsNumerator, fpsDenominator: source.fpsDenominator,
                    width: source.width, height: source.height
                )
                try record.validate()
                records.append(record)
            }

            // The five canonical documents. Timeline and subtitles are built as dictionaries because their shape is
            // BOKKI's to decide; they are then read back through the kit's JSON model so that every file in the package
            // is written by the format's own encoder. Settings has no such freedom — its key set is shared with
            // FINALiER — so it comes from `FinalierTemplates.settingsDocument()`.
            let timelineDocument = ["schema": "finalier.timeline.v1", "fps": rate, "total_frames": totalFrames, "clips": clips,
                                    "cut_analysis_evidence": [Any](), "cut_analysis_total_frames": totalFrames, "markers": [Any]()]
                .merging(transitions.isEmpty ? [:] : ["clip_transitions": transitions]) { a, _ in a }
            let files: [(TaptionFinalierCanonicalFile, Data)] = [
                (.timeline, try TaptionFinalierCodec.encode(try Self.canonical(timelineDocument))),
                (.subtitles, try TaptionFinalierCodec.encode(try Self.canonical(
                    ["schema": "finalier.subtitles.v1", "fps": rate, "total_frames": totalFrames, "records": subtitleRecords]))),
                (.settings, try TaptionFinalierCodec.encode(try FinalierTemplates.settingsDocument())),
                // verbatim: the payload hash inside this file is compared byte for byte by the sibling app
                (.translations, Data(FinalierTemplates.translations.utf8)),
                (.media, try TaptionFinalierCodec.encode(TaptionFinalierMediaCatalog(records: records))),
            ]
            let canonicalFiles = Dictionary(uniqueKeysWithValues: files)

            // generation 1, sealed by the kit so the ledger and its root hash have one implementation
            let generationID = UUID()
            let generation = TaptionFinalierGeneration.seal(
                projectID: projectID, sequence: 1, generationID: generationID, parentGenerationIDs: [],
                savedAt: now, appBuild: appBuild, canonicalFiles: canonicalFiles, blobs: []
            )
            try generation.validate()
            let generationURL = staging.appendingPathComponent("Generations/\(generation.directoryName)", isDirectory: true)
            try fm.createDirectory(at: generationURL, withIntermediateDirectories: true)
            for (kind, data) in files {
                try data.write(to: generationURL.appendingPathComponent(kind.fileName))
            }
            try generation.encoded().write(to: generationURL.appendingPathComponent(TaptionFinalierPackageLayout.generationFileName))
            // the directories the kit's reader expects beside the generations, so a BOKKI package and a FINALiER one
            // have the same shape (an empty `Blobs/sha256` is still a location a reader may probe)
            for name in [TaptionFinalierPackageLayout.stagingDirectoryName,
                         TaptionFinalierPackageLayout.quarantineDirectoryName,
                         "\(TaptionFinalierPackageLayout.blobsDirectoryName)/\(TaptionFinalierPackageLayout.blobAlgorithmDirectoryName)"] {
                try fm.createDirectory(at: staging.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
            }
            try TaptionFinalierPackageManifest(projectID: projectID, createdAt: project.createdAt).encoded()
                .write(to: staging.appendingPathComponent(TaptionFinalierPackageLayout.manifestFileName))

            // a name that is free: "Name.finalier", "Name 2.finalier", …
            var target = parent.appendingPathComponent("\(finalName).finalier", isDirectory: true), n = 2
            while fm.fileExists(atPath: target.path) { target = parent.appendingPathComponent("\(finalName) \(n).finalier", isDirectory: true); n += 1 }
            try fm.moveItem(at: staging, to: target)
            return Result(packageURL: target, clipCount: clips.count, totalFrames: totalFrames, notes: notes)
        }

        /// Byte size plus the SHA-256 of the first and last megabyte — the kit's fingerprint, which is what `media.json`
        /// stores and what a relink compares. Returned as a tuple because the callers (and the import path) only ever
        /// need the three values.
        static func fingerprint(of file: URL) throws -> (Int64, String, String) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let size = Int64(try handle.seekToEnd())
            let sample = TaptionFinalierMediaFingerprint.sampleLength
            try handle.seek(toOffset: 0)
            let head = try handle.read(upToCount: sample) ?? Data()
            try handle.seek(toOffset: UInt64(max(size - Int64(sample), 0)))
            let tail = try handle.read(upToCount: sample) ?? Data()
            let value = TaptionFinalierMediaFingerprint(byteSize: size, head: head, tail: tail)
            return (value.byteSize, value.headSHA256, value.tailSHA256)
        }

        static func encode(_ object: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        }

        /// A dictionary-built document, read back through the kit's JSON model so it is written by the same encoder as
        /// every other canonical file. The two encoders agree on these documents — they hold integers and strings only —
        /// but only one of them is the format's.
        static func canonical(_ object: [String: Any]) throws -> TaptionFinalierJSONValue {
            try TaptionFinalierCodec.decode(TaptionFinalierJSONValue.self, from: try encode(object))
        }
    }
}
