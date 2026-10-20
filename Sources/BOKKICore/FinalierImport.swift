import CoreMedia
import Foundation

/// Reads a FINALiER `.finalier` project package: the newest generation that validates (its files hashed against the ledger),
/// its video clips in order, and the media files that sit inside the package (managed media). Subtitles, speech analysis and
/// settings are ignored for now. Media that FINALiER only references (external bookmarks) cannot be read here and is reported.
public enum FinalierImport {
    public struct Media: Sendable {
        public var mediaID: UUID
        public var fileName: String
        /// The file inside the package, or nil for media FINALiER only links to.
        public var fileURL: URL?
        public var width: Int
        public var height: Int
        public var durationFrames: Int
        public var fpsNumerator: Int
        public var fpsDenominator: Int
        /// FINALiER's fingerprint of the file (byte size, SHA-256 of the first and last megabyte), used to recognise a relinked video.
        public var byteSize: Int64
        public var headSHA256: String
        public var tailSHA256: String
    }

    public struct Transition: Sendable {
        public var leftClipID: String
        public var rightClipID: String
        public var frames: Int
    }

    public struct TimelineClip: Sendable {
        /// FINALiER's id of this clip record (transitions refer to it).
        public var id: String
        public var mediaID: UUID
        public var sourceStartFrame: Int
        public var sourceEndFrame: Int
        public var fpsNumerator: Int
        public var fpsDenominator: Int
    }

    public struct Subtitle: Sendable {
        public var id: UUID
        public var startFrame: Int
        public var endFrame: Int
        public var text: String
        public var speaker: String?
        public var isGap: Bool
    }

    public struct Package: Sendable {
        /// Timeline frame rate (the rate of `subtitles`' frames).
        public var fpsNumerator: Int
        public var fpsDenominator: Int
        public var subtitles: [Subtitle]
        /// Dissolves between neighbouring clips (other transition kinds are skipped and noted).
        public var transitions: [Transition]
        public var name: String
        public var projectID: UUID
        public var media: [Media]
        public var clips: [TimelineClip]
        public var notes: [String]
        /// Names of videos that are not inside the package.
        public var unavailable: [String]
    }

    public enum ImportError: LocalizedError {
        case notAPackage
        case noValidGeneration
        case noVideoClips
        public var errorDescription: String? {
            switch self {
            case .notAPackage: "This is not a FINALiER project (package.json is missing)."
            case .noValidGeneration: "The project has no complete saved version."
            case .noVideoClips: "The project has no video clips."
            }
        }
    }

    public static func read(_ url: URL) throws -> Package {
        let fm = FileManager.default
        guard let manifestData = fm.contents(atPath: url.appendingPathComponent("package.json").path),
              let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              manifest["format"] as? String == "finalier.project",
              let projectID = (manifest["projectID"] as? String).flatMap(UUID.init(uuidString:)) else { throw ImportError.notAPackage }
        let directories = ((try? fm.contentsOfDirectory(atPath: url.appendingPathComponent("Generations").path)) ?? [])
            .compactMap { name -> (Int, String)? in
                guard let dash = name.firstIndex(of: "-"), let sequence = Int(name[..<dash]) else { return nil }
                return (sequence, name)
            }
            .sorted { $0.0 > $1.0 }
        for (_, name) in directories {
            let directory = url.appendingPathComponent("Generations/\(name)")
            guard let documents = try? validGeneration(at: directory) else { continue }
            return try package(url: url, projectID: projectID, documents: documents)
        }
        throw ImportError.noValidGeneration
    }

    /// The five documents of a generation whose ledger and file hashes check out.
    private static func validGeneration(at directory: URL) throws -> [String: Data] {
        let data = try Data(contentsOf: directory.appendingPathComponent("generation.json"))
        guard let ledger = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              ledger["format"] as? String == "finalier.generation",
              let projectID = (ledger["projectID"] as? String).flatMap(UUID.init(uuidString:)),
              let generationID = (ledger["generationID"] as? String).flatMap(UUID.init(uuidString:)),
              let sequence = ledger["sequence"] as? Int, let saved = ledger["savedAtMilliseconds"] as? Int64 ?? (ledger["savedAtMilliseconds"] as? Int).map(Int64.init),
              let build = ledger["appBuild"] as? String, let files = ledger["files"] as? [[String: Any]],
              let rootHash = ledger["rootHash"] as? String else { throw ImportError.noValidGeneration }
        let parents = (ledger["parentGenerationIDs"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
        guard FinalierExport.rootHash(projectID: projectID, sequence: sequence, generationID: generationID, parents: parents,
                                      savedAt: saved, appBuild: build, files: files) == rootHash else { throw ImportError.noValidGeneration }
        var documents: [String: Data] = [:]
        for file in files {
            guard let name = file["name"] as? String, let size = file["byteSize"] as? Int, let hash = file["sha256"] as? String,
                  !name.contains("/") else { throw ImportError.noValidGeneration }
            let content = try Data(contentsOf: directory.appendingPathComponent(name))
            guard content.count == size, FinalierExport.sha256(content) == hash else { throw ImportError.noValidGeneration }
            documents[name] = content
        }
        guard documents["timeline.json"] != nil, documents["media.json"] != nil else { throw ImportError.noValidGeneration }
        return documents
    }

    private static func package(url: URL, projectID: UUID, documents: [String: Data]) throws -> Package {
        var notes: [String] = []
        let timeline = (try JSONSerialization.jsonObject(with: documents["timeline.json"]!) as? [String: Any]) ?? [:]
        let mediaDocument = (try JSONSerialization.jsonObject(with: documents["media.json"]!) as? [String: Any]) ?? [:]

        var media: [UUID: Media] = [:]
        var unavailable: [String] = []
        for record in mediaDocument["records"] as? [[String: Any]] ?? [] {
            guard let id = (record["mediaID"] as? String).flatMap(UUID.init(uuidString:)), let fileName = record["fileName"] as? String else { continue }
            var file: URL?
            if record["mode"] as? String == "managed", let relative = record["relativePath"] as? String,
               !relative.hasPrefix("/"), !relative.contains(".."), FileManager.default.fileExists(atPath: url.appendingPathComponent(relative).path) {
                file = url.appendingPathComponent(relative)
            }
            if file == nil { unavailable.append(fileName) }
            media[id] = Media(mediaID: id, fileName: fileName, fileURL: file, width: record["width"] as? Int ?? 0, height: record["height"] as? Int ?? 0,
                              durationFrames: record["durationFrames"] as? Int ?? 0, fpsNumerator: record["fpsNumerator"] as? Int ?? 30, fpsDenominator: record["fpsDenominator"] as? Int ?? 1,
                              byteSize: (record["byteSize"] as? NSNumber)?.int64Value ?? 0,
                              headSHA256: (record["fingerprint"] as? [String: Any])?["headSHA256"] as? String ?? "",
                              tailSHA256: (record["fingerprint"] as? [String: Any])?["tailSHA256"] as? String ?? "")
        }

        struct Raw { var order: Int; var start: Int; var clip: TimelineClip }
        var raw: [Raw] = []
        var skipped = 0
        for clip in timeline["clips"] as? [[String: Any]] ?? [] {
            guard clip["kind"] as? String == "video" || clip["track_type"] as? String == "video",
                  let ref = (clip["source_ref"] as? String).flatMap(UUID.init(uuidString:)), media[ref] != nil,
                  let sourceStart = clip["source_start_frame"] as? Int, let sourceEnd = clip["source_end_frame"] as? Int, sourceEnd > sourceStart,
                  let rate = clip["source_fps"] as? [String: Any], let numerator = rate["numerator"] as? Int, let denominator = rate["denominator"] as? Int,
                  numerator > 0, denominator > 0 else { skipped += 1; continue }
            raw.append(Raw(order: clip["order"] as? Int ?? 0, start: clip["timeline_start_frame"] as? Int ?? 0,
                           clip: TimelineClip(id: clip["id"] as? String ?? UUID().uuidString, mediaID: ref, sourceStartFrame: sourceStart, sourceEndFrame: sourceEnd, fpsNumerator: numerator, fpsDenominator: denominator)))
        }
        if skipped > 0 { notes.append("\(skipped) clips that are not video were skipped.") }
        guard !raw.isEmpty else { throw ImportError.noVideoClips }
        raw.sort { ($0.order, $0.start) < ($1.order, $1.start) }
        let name = url.deletingPathExtension().lastPathComponent
        let rate = timeline["fps"] as? [String: Any]
        var subtitles: [Subtitle] = []
        let subtitleDocument = documents["subtitles.json"].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        for record in subtitleDocument?["records"] as? [[String: Any]] ?? [] {
            guard let start = record["start_frame"] as? Int, let end = record["end_frame"] as? Int, end > start,
                  let text = record["text"] as? String else { continue }
            subtitles.append(Subtitle(id: (record["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID(), startFrame: start, endFrame: end,
                                      text: text, speaker: record["speaker"] as? String, isGap: record["is_gap"] as? Bool ?? false))
        }
        var transitions: [Transition] = []
        var otherKinds = 0
        for transition in timeline["clip_transitions"] as? [[String: Any]] ?? [] {
            guard let left = transition["leftClipID"] as? String, let right = transition["rightClipID"] as? String,
                  let frames = transition["durationFrames"] as? Int, frames > 0 else { continue }
            if transition["kind"] as? String == "dissolve" { transitions.append(Transition(leftClipID: left, rightClipID: right, frames: frames)) } else { otherKinds += 1 }
        }
        if otherKinds > 0 { notes.append("\(otherKinds) transitions other than dissolve were skipped.") }
        notes.append("Analysis and settings are not imported.")
        return Package(fpsNumerator: rate?["numerator"] as? Int ?? 30, fpsDenominator: rate?["denominator"] as? Int ?? 1, subtitles: subtitles, transitions: transitions,
                       name: name, projectID: projectID, media: Array(media.values), clips: raw.map(\.clip), notes: notes, unavailable: unavailable)
    }

    /// Points the package's missing videos at files the person chose. A file matches by FINALiER's fingerprint (size and head/tail
    /// hash); failing that by name and size. Returns the package with those videos available and the names still missing.
    public static func relink(_ package: Package, files: [URL]) -> (package: Package, stillMissing: [String]) {
        var result = package
        var missing: [String] = []
        for index in result.media.indices where result.media[index].fileURL == nil {
            let media = result.media[index]
            let match = files.first { file in
                guard let (size, head, tail) = try? FinalierExport.Builder.fingerprint(of: file) else { return false }
                if size == media.byteSize, head == media.headSHA256, tail == media.tailSHA256 { return true }
                return file.lastPathComponent == media.fileName && size == media.byteSize
            }
            if let match { result.media[index].fileURL = match } else { missing.append(media.fileName) }
        }
        result.unavailable = missing
        return (result, missing)
    }

    /// The BOKKI edit for a package. `refs` maps each `mediaID` to the clip BOKKI made for that video (its Photos item).
    /// One cut per FINALiER clip, in timeline order; a clip is added to the project once, however many cuts use it.
    public static func project(from package: Package, refs: [UUID: ClipRef], now: Date = Date()) -> EditProject {
        var project = EditProject(name: package.name, now: now)
        var cutIDByRecord: [String: UUID] = [:]
        for clip in package.clips {
            guard let ref = refs[clip.mediaID] else { continue }
            if project.clip(ref.id) == nil { project.clips.append(ref) }
            let timescale = Int32(clamping: clip.fpsNumerator)
            let limit = ref.duration.seconds
            let start = RationalTime(value: Int64(clip.sourceStartFrame * clip.fpsDenominator), timescale: timescale)
            var end = RationalTime(value: Int64(clip.sourceEndFrame * clip.fpsDenominator), timescale: timescale)
            if end.seconds > limit { end = ref.duration }
            guard end > start else { continue }
            let cut = Cut(clipID: ref.id, start: start, end: end)
            cutIDByRecord[clip.id] = cut.id
            project.cuts.append(cut)
        }
        // dissolves between neighbouring cuts (the same pair, left then right)
        for transition in package.transitions {
            guard let left = cutIDByRecord[transition.leftClipID], let right = cutIDByRecord[transition.rightClipID],
                  let i = project.cuts.firstIndex(where: { $0.id == left }), i + 1 < project.cuts.count, project.cuts[i + 1].id == right else { continue }
            _ = try? project.setTransition(Double(transition.frames * package.fpsDenominator) / Double(package.fpsNumerator), afterCutID: left)
        }
        // subtitles: frames of the package's rate become times; each attaches to the footage under its start
        let timescale = Int32(clamping: package.fpsNumerator)
        for item in package.subtitles {
            let start = CMTime(value: Int64(item.startFrame * package.fpsDenominator), timescale: timescale)
            let end = CMTime(value: Int64(item.endFrame * package.fpsDenominator), timescale: timescale)
            var segment = SubtitleSegment(id: item.id, start: RationalTime(start), end: RationalTime(end), text: item.text, speaker: item.speaker, isGap: item.isGap)
            if let found = project.footage(atTimeline: start) { segment.anchorClipID = found.clipID; segment.anchorSource = RationalTime(found.source) }
            project.subtitles = project.subtitleList + [segment]
        }
        return project
    }
}
