import CoreMedia
import FinalierPackageIO
import FinalierProjectFormatKit
import Foundation

/// Reads a FINALiER `.finalier` project package: the newest generation that validates, its video clips in order, and the
/// media files that sit inside the package (managed media). Subtitles, speech analysis and settings are ignored for now.
/// Media that FINALiER only references (external bookmarks) cannot be read here and is reported.
///
/// Which generation is the truth — and whether its ledger, file hashes and blobs check out — is decided by the format
/// kit's `FinalierPackage.open()`, not here. This file only turns the resulting documents into BOKKI's edit model.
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
        /// The package was written by a newer schema. Reported apart from "damaged" because the fix is to update the app.
        case newerVersion(found: Int, supported: Int)
        /// Files that have not downloaded yet (an iCloud folder). Retriable: nothing was changed.
        case incomplete([String])
        case noVideoClips
        /// Every clip the project holds is a tombstone. Reported apart from
        /// "no video clips" because that would blame the file for something the
        /// person did on purpose in the other app.
        case allClipsDeleted(Int)
        public var errorDescription: String? {
            switch self {
            case .notAPackage: "This is not a FINALiER project (package.json is missing)."
            case .noValidGeneration: "The project has no complete saved version."
            case .newerVersion(let found, let supported):
                "The project was saved by a newer version of FINALiER (format \(found); this app reads \(supported))."
            case .incomplete(let names):
                "The project is still downloading. Try again once \(names.joined(separator: ", ")) is available."
            case .noVideoClips: "The project has no video clips."
            case .allClipsDeleted(let count):
                count == 1
                    ? "The project's only clip was deleted in FINALiER, and this app cannot restore it."
                    : "All \(count) of the project's clips were deleted in FINALiER, and this app cannot restore them."
            }
        }
    }

    public static func read(_ url: URL) throws -> Package {
        let opened: FinalierOpenResult
        do {
            opened = try FinalierPackage(url: url).open()
        } catch FinalierPackageError.notAPackage {
            throw ImportError.notAPackage
        } catch FinalierPackageError.newerFormat(let found, let supported) {
            throw ImportError.newerVersion(found: found, supported: supported)
        } catch FinalierPackageError.unavailable(let names) {
            throw ImportError.incomplete(names)
        } catch {
            throw ImportError.noValidGeneration
        }
        return try package(url: url, projectID: opened.manifest.projectID, document: opened.head.document)
    }

    private static func package(url: URL, projectID: UUID, document: TaptionFinalierDocument) throws -> Package {
        var notes: [String] = []
        let timeline = document.timeline

        // media.json is typed by the kit, so this is a copy rather than a parse
        var media: [UUID: Media] = [:]
        var unavailable: [String] = []
        for record in document.media.records {
            var file: URL?
            if record.mode == .managed, let relative = record.relativePath,
               TaptionFinalierPackageLayout.isSafeRelativePath(relative),
               FileManager.default.fileExists(atPath: url.appendingPathComponent(relative).path) {
                file = url.appendingPathComponent(relative)
            }
            if file == nil { unavailable.append(record.fileName) }
            media[record.mediaID] = Media(
                mediaID: record.mediaID, fileName: record.fileName, fileURL: file,
                width: record.width ?? 0, height: record.height ?? 0,
                durationFrames: record.durationFrames ?? 0,
                fpsNumerator: record.fpsNumerator ?? 30, fpsDenominator: record.fpsDenominator ?? 1,
                byteSize: record.fingerprint.byteSize,
                headSHA256: record.fingerprint.headSHA256,
                tailSHA256: record.fingerprint.tailSHA256
            )
        }

        // Clips are typed by the kit now: the key set has one owner, so a rename
        // in either app fails a build instead of silently dropping a clip here.
        // Decoding stays element-wise so one unreadable record cannot take the
        // whole timeline with it, and a record that cannot be read joins the
        // clips this importer already skips.
        struct Raw { var order: Int; var start: Int; var clip: TimelineClip }
        var raw: [Raw] = []
        var skipped = 0
        var tombstones = 0
        for element in timeline["clips"]?.array ?? [] {
            guard let data = try? TaptionFinalierCodec.encode(element),
                  let clip = try? JSONDecoder().decode(TaptionFinalierTimelineClipRecord.self, from: data),
                  clip.kind == "video" || clip.trackType == "video",
                  let ref = clip.sourceRef.flatMap(UUID.init(uuidString:)), media[ref] != nil,
                  clip.sourceEndFrame > clip.sourceStartFrame,
                  clip.sourceFPS.numerator > 0, clip.sourceFPS.denominator > 0 else { skipped += 1; continue }
            // A tombstone is not footage. FINALiER keeps a deleted clip in the
            // file so the delete stays reversible; this editor has no restore, so
            // importing the record would put back what the person removed — the
            // opposite of what the flag means. Counted apart from `skipped`
            // because "not video" would be a false explanation for it.
            if clip.isDeleted { tombstones += 1; continue }
            raw.append(Raw(
                order: clip.order,
                start: clip.timelineStartFrame,
                clip: TimelineClip(
                    id: clip.id,
                    mediaID: ref,
                    sourceStartFrame: clip.sourceStartFrame,
                    sourceEndFrame: clip.sourceEndFrame,
                    fpsNumerator: clip.sourceFPS.numerator,
                    fpsDenominator: clip.sourceFPS.denominator
                )
            ))
        }
        if skipped > 0 { notes.append("\(skipped) clips that are not video were skipped.") }
        if tombstones > 0 {
            // Neither app is named: this editor writes the same flag now, so a
            // package can be one it saved itself, and "deleted in FINALiER"
            // would be a false account of who removed the cut.
            notes.append("\(tombstones) deleted clips were not imported; this editor cannot restore them.")
        }
        guard !raw.isEmpty else {
            // A project can legitimately hold nothing but tombstones. Saying
            // "no video clips" there describes a damaged file, not a person who
            // deleted everything.
            if tombstones > 0 { throw ImportError.allClipsDeleted(tombstones) }
            throw ImportError.noVideoClips
        }
        raw.sort { ($0.order, $0.start) < ($1.order, $1.start) }
        let name = url.deletingPathExtension().lastPathComponent
        var subtitles: [Subtitle] = []
        for record in document.subtitles["records"]?.array ?? [] {
            guard let start = record["start_frame"]?.int, let end = record["end_frame"]?.int, end > start,
                  let text = record["text"]?.string else { continue }
            subtitles.append(Subtitle(id: (record["id"]?.string).flatMap(UUID.init(uuidString:)) ?? UUID(), startFrame: start, endFrame: end,
                                      text: text, speaker: record["speaker"]?.string, isGap: record["is_gap"]?.bool ?? false))
        }
        var transitions: [Transition] = []
        var otherKinds = 0
        for transition in timeline["clip_transitions"]?.array ?? [] {
            guard let left = transition["leftClipID"]?.string, let right = transition["rightClipID"]?.string,
                  let frames = transition["durationFrames"]?.int, frames > 0 else { continue }
            if transition["kind"]?.string == "dissolve" { transitions.append(Transition(leftClipID: left, rightClipID: right, frames: frames)) } else { otherKinds += 1 }
        }
        if otherKinds > 0 { notes.append("\(otherKinds) transitions other than dissolve were skipped.") }
        notes.append("Analysis and settings are not imported.")
        return Package(fpsNumerator: timeline["fps"]?["numerator"]?.int ?? 30, fpsDenominator: timeline["fps"]?["denominator"]?.int ?? 1,
                       subtitles: subtitles, transitions: transitions,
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
