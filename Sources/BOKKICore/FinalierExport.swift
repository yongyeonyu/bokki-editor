import FinalierProjectFormatKit
import Foundation

/// Writes a BOKKI edit as a FINALiER `.finalier` project package (the layout and hashing of the format kit's
/// `FinalierProjectFormatKit`: `package.json`, one immutable generation with `timeline/subtitles/settings/translations/media.json`,
/// originals copied into `Media/<id>/`). Every cut becomes a timeline clip in order, in frames, and the package describes the
/// timeline the editor holds: a deleted cut keeps its frames and is written with `is_deleted`, so the sibling app can show the
/// same film and still undo the delete. What FINALiER's clip record cannot hold (speed, volume, fades) is not exported and is
/// listed in `Result.notes`.
///
/// The package mechanics — names, hashing, the generation ledger, the manifest — are the kit's, not this file's. What
/// stays here is the edit model: which cuts are kept, what a clip record looks like, how subtitles land on the timeline.
public enum FinalierExport {
    public static let appBuildPrefix = "bokki-"

    /// The full main-track files travel even when trimmed, muted or deleted.
    /// Use the same selection when copying media and when building the manifest.
    public static func sourcesForPackage(_ project: EditProject) -> [ClipRef] {
        let used = Set(project.cuts.map(\.clipID))
        return project.clips.filter { used.contains($0.id) }
    }

    /// Report omissions before any files are copied. Deleted cuts can be
    /// restored in the receiving app, so count their edits as well.
    public static func editNotes(_ project: EditProject) -> [String] {
        var notes = [String]()
        let cuts = project.cuts
        let deleted = cuts.filter(\.isDeleted).count
        if deleted > 0 {
            notes.append(tr("\(deleted) deleted \(deleted == 1 ? "cut is" : "cuts are") kept for recovery.",
                            "지운 구간 \(deleted)개도 복원할 수 있어요."))
        }
        var omitted = [String]()
        let pictures = project.overlayList.count, sounds = project.audioList.count
        if pictures > 0 { omitted.append(tr("stickers and overlays (\(pictures))", "스티커·겹친 화면 \(pictures)개")) }
        if sounds > 0 { omitted.append(tr("added sounds (\(sounds))", "추가한 소리 \(sounds)개")) }
        if cuts.contains(where: { $0.isMuted || $0.volume != 1 || $0.fadeIn > 0 || $0.fadeOut > 0 }) {
            omitted.append(tr("mute, volume and fades", "음소거·음량·페이드"))
        }
        if cuts.contains(where: { $0.look != nil }) { omitted.append(tr("filters", "필터")) }
        if cuts.contains(where: { project.pictureFill(for: $0) != nil }) {
            omitted.append(tr("Fit and Fill settings", "화면 맞춤·채우기 설정"))
        }
        if cuts.contains(where: { project.pictureAdjust(for: $0) != nil }) {
            omitted.append(tr("position, size, rotation, mirror and crop", "위치·크기·회전·반전·자르기"))
        }
        if cuts.contains(where: { $0.speed != 1 || $0.timelapse != nil || $0.speedGroup != nil }) {
            omitted.append(tr("speed and timelapse", "속도·타임랩스"))
        }
        if cuts.contains(where: { ($0.gapBefore?.seconds ?? 0) > 0 }) { omitted.append(tr("gaps", "빈 구간")) }
        if !omitted.isEmpty {
            let list = omitted.joined(separator: ", ")
            notes.append(tr("The project leaves out \(list).", "프로젝트에서 제외되는 항목은 \(list)입니다."))
        }
        return notes
    }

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
        /// The cuts that make up the film. A deleted cut is written to the package but is not one of them, so a person
        /// who deleted a cut still reads the count they can see.
        public var clipCount: Int
        /// The `total_frames` written to the package — the timeline the file describes, which is the stored one.
        public var totalFrames: Int
        public var notes: [String]
    }

    public enum ExportError: LocalizedError {
        case nothingToExport
        case missingMedia(String)
        public var errorDescription: String? {
            switch self {
            case .nothingToExport: tr("No kept cuts to export.", "내보낼 장면이 없습니다.")
            case .missingMedia(let name): tr("Could not find \(name).", "\(name) 파일을 찾을 수 없습니다.")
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
            // A missing source would silently discard even the record that makes a deletion reversible.
            let records = project.cuts
            if let missing = records.first(where: { bySource[$0.clipID] == nil }) {
                throw ExportError.missingMedia(project.clip(missing.clipID)?.filename ?? missing.clipID.uuidString)
            }
            let kept = records.filter { !$0.isDeleted }
            // Nothing to export when nothing is kept: a package of nothing but
            // tombstones opens as an empty film, which is not what "save my
            // edit" means. The tombstones only travel beside kept footage.
            let firstVideo = kept.first { project.clip($0.clipID)?.isImage == false }
            guard let first = firstVideo ?? kept.first, let reference = bySource[first.clipID] else { throw ExportError.nothingToExport }
            var notes = FinalierExport.editNotes(project)
            if Set(kept.compactMap { bySource[$0.clipID].map { "\($0.fpsNumerator)/\($0.fpsDenominator)" } }).count > 1 {
                let rate = "\(reference.fpsNumerator)/\(reference.fpsDenominator)"
                notes.append(tr("Frame rates differ. The timeline uses \(rate) fps.", "영상마다 프레임 수가 달라 타임라인을 초당 \(rate)프레임으로 맞췄어요."))
            }

            let projectID = project.id
            let fps = reference.fps
            // timeline frames from cumulative source seconds, so rounding never accumulates drift. A deleted cut advances the
            // cursor like any other, because it keeps its frames: that is what lets the sibling app hide a stretch instead of
            // receiving a film with the stretch already cut out.
            var cumulative = 0.0
            var clips: [[String: Any]] = []
            var cursorFrame = 0
            for (index, cut) in records.enumerated() {
                let source = bySource[cut.clipID]!
                let length = max(cut.duration.seconds, 0)
                cumulative += length
                let startFrame = cursorFrame
                let endFrame = max(Int((cumulative * fps).rounded()), startFrame + 1)
                cursorFrame = endFrame
                let sourceStart = min(max(Int((cut.start.seconds * source.fps).rounded()), 0), source.frameCount)
                let sourceEnd = min(max(Int((cut.end.seconds * source.fps).rounded()), sourceStart + 1), max(source.frameCount, sourceStart + 1))
                var record: [String: Any] = [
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
                ]
                // Written only when true, so a project with no deletes produces the v1-shaped record it always did.
                if cut.isDeleted { record["is_deleted"] = true }
                clips.append(record)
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
            // Subtitles on the timeline the package describes, in frames of the timeline rate (empty segments are dropped).
            // These are full-timeline times, not "kept only" ones: the same rule the clips follow. The sibling app maps each
            // endpoint through its own projection, so a row over a deleted stretch is shortened or dropped there exactly as
            // this editor hides it — and the file keeps the information that made it possible.
            var subtitleRecords: [[String: Any]] = []
            for item in project.resolvedSubtitles() {
                let segment = item.segment
                let startFrame = Int((item.start.seconds * fps).rounded()), endFrame = Int((item.end.seconds * fps).rounded())
                guard endFrame > startFrame, startFrame >= 0 else { continue }
                var record: [String: Any] = ["id": segment.id.uuidString, "index": subtitleRecords.count + 1, "start_frame": startFrame,
                                             "end_frame": endFrame, "text": segment.text, "is_gap": segment.isGap]
                if let speaker = segment.speaker { record["speaker"] = speaker }
                subtitleRecords.append(record)
            }
            let rate: [String: Any] = ["numerator": reference.fpsNumerator, "denominator": reference.fpsDenominator]

            // media.json: every source is managed media (the original copied into the package). A deleted cut's video is
            // listed too: without it the record would point at a media id nothing describes, and an importer that checks
            // the reference would report the tombstone as "not video" — a false explanation for a clip someone removed.
            let usedClipIDs = Set(records.map(\.clipID))
            var mediaRecords: [TaptionFinalierMediaRecord] = []
            for source in sources where usedClipIDs.contains(source.clipID) {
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
                mediaRecords.append(record)
            }

            // The five canonical documents. Timeline and subtitles are built as dictionaries because their shape is
            // BOKKI's to decide; they are then read back through the kit's JSON model so that every file in the package
            // is written by the format's own encoder. Settings has no such freedom — its key set is shared with
            // FINALiER — so it comes from `FinalierTemplates.settingsDocument()`.
            let timelineDocument = ["schema": TaptionFinalierTimelineSchema.current, "fps": rate, "total_frames": totalFrames, "clips": clips,
                                    "cut_analysis_evidence": [Any](), "cut_analysis_total_frames": totalFrames, "markers": [Any]()]
                .merging(transitions.isEmpty ? [:] : ["clip_transitions": transitions]) { a, _ in a }
            let files: [(TaptionFinalierCanonicalFile, Data)] = [
                (.timeline, try TaptionFinalierCodec.encode(try Self.canonical(timelineDocument))),
                (.subtitles, try TaptionFinalierCodec.encode(try Self.canonical(
                    ["schema": "finalier.subtitles.v1", "fps": rate, "total_frames": totalFrames, "records": subtitleRecords]))),
                (.settings, try TaptionFinalierCodec.encode(try FinalierTemplates.settingsDocument())),
                // verbatim: the payload hash inside this file is compared byte for byte by the sibling app
                (.translations, Data(FinalierTemplates.translations.utf8)),
                (.media, try TaptionFinalierCodec.encode(TaptionFinalierMediaCatalog(records: mediaRecords))),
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
            return Result(packageURL: target, clipCount: kept.count, totalFrames: totalFrames, notes: notes)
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
