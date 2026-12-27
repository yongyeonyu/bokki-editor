import CoreMedia
import FinalierPackageIO
import FinalierProjectFormatKit
import Foundation

/// Reads a FINALiER `.finalier` project package: the newest generation that validates, its video clips in order, subtitles, transitions and
/// media files inside the package (managed media). Speech analysis and settings are ignored.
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
        /// The clip is in the file but was deleted there. It keeps its frames,
        /// exactly as a deleted cut does in this editor, so it is imported as one
        /// instead of being dropped — dropping it is what made a delete made in
        /// the sibling app unrecoverable here.
        public var isDeleted: Bool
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
                // "This app cannot restore them" would be false now that a deleted
                // cut is imported as one. What is true is that nothing is left to
                // play, and that the way back is in the app the delete was made in.
                count == 1
                    ? "The project's only clip was deleted. Restore it in FINALiER and save again."
                    : "All \(count) of the project's clips were deleted. Restore one in FINALiER and save again."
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
            // A tombstone is a deleted cut, not a missing one. It keeps its frames
            // in the file and this editor keeps a deleted cut in the same way —
            // dimmed, skipped on playback, and restorable — so the flag is honoured
            // rather than acted on. Dropping the record here is what lost the
            // delete: by the time this app exported again there was nothing left to
            // write, so a delete made in the sibling app died on the way in.
            if clip.isDeleted { tombstones += 1 }
            raw.append(Raw(
                order: clip.order,
                start: clip.timelineStartFrame,
                clip: TimelineClip(
                    id: clip.id,
                    mediaID: ref,
                    sourceStartFrame: clip.sourceStartFrame,
                    sourceEndFrame: clip.sourceEndFrame,
                    fpsNumerator: clip.sourceFPS.numerator,
                    fpsDenominator: clip.sourceFPS.denominator,
                    isDeleted: clip.isDeleted
                )
            ))
        }
        if skipped > 0 { notes.append("\(skipped) clips that are not video were skipped.") }
        if tombstones > 0 {
            notes.append(
                "\(tombstones) deleted \(tombstones == 1 ? "clip is" : "clips are") shown as deleted cuts; "
                    + "restore one to bring it back."
            )
        }
        guard !raw.isEmpty else {
            throw ImportError.noVideoClips
        }
        // Every record is a tombstone: the file is intact and the deletes were
        // deliberate, so "no video clips" would blame the file. Nothing is playable
        // though, and a project with no playable cut is not a state this editor can
        // open — so it is refused, and the way back is named instead of implied.
        guard raw.contains(where: { !$0.clip.isDeleted }) else {
            throw ImportError.allClipsDeleted(tombstones)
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
        func ticks(_ frame: Int, denominator: Int) -> Int64? {
            guard denominator > 0, frame >= 0 else { return nil }
            let product = Int64(frame).multipliedReportingOverflow(by: Int64(denominator))
            return product.overflow ? nil : product.partialValue
        }
        var cutIDByRecord: [String: UUID] = [:]
        var seen = Set<UUID>()
        for clip in package.clips {
            guard let ref = refs[clip.mediaID], let timescale = Int32(exactly: clip.fpsNumerator), timescale > 0,
                  let a = ticks(clip.sourceStartFrame, denominator: clip.fpsDenominator),
                  let b = ticks(clip.sourceEndFrame, denominator: clip.fpsDenominator) else { continue }
            let start = RationalTime(value: a, timescale: timescale)
            let end = min(RationalTime(value: b, timescale: timescale), ref.duration)
            guard end > start else { continue }
            if seen.insert(ref.id).inserted { project.clips.append(ref) }
            // The flag travels into the cut rather than being acted on: this
            // editor draws a deleted cut dimmed, skips it on playback and export,
            // and can bring it back, which is the same thing the flag means in the
            // file. Acting on it here is what made the delete one-way.
            let cut = Cut(clipID: ref.id, start: start, end: end, isDeleted: clip.isDeleted)
            cutIDByRecord[clip.id] = cut.id
            project.cuts.append(cut)
        }
        guard let timescale = Int32(exactly: package.fpsNumerator), timescale > 0,
              package.fpsDenominator > 0 else { return project }
        // dissolves between neighbouring cuts (the same pair, left then right)
        for transition in package.transitions {
            guard let left = cutIDByRecord[transition.leftClipID],
                  let right = cutIDByRecord[transition.rightClipID],
                  let i = project.cuts.firstIndex(where: { $0.id == left }) else { continue }
            // A deleted cut between the two is the gap a dissolve bridges, so the
            // right cut is the first *kept* cut after the left one, not necessarily
            // the next record. Requiring immediate adjacency dropped every dissolve
            // that had a tombstone in the middle — which is exactly the shape this
            // editor's own export writes now that a delete keeps its frames.
            guard let j = project.cuts[(i + 1)...].firstIndex(where: { !$0.isDeleted }),
                  project.cuts[j].id == right else { continue }
            _ = try? project.setTransition(Double(transition.frames) * Double(package.fpsDenominator) / Double(timescale), afterCutID: left)
        }
        // subtitles: frames of the package's rate become times; each attaches to the footage under its start
        guard !package.subtitles.isEmpty else { return project }
        let index = EditProject.TimelineIndex(project)
        var subtitles = [SubtitleSegment]()
        subtitles.reserveCapacity(package.subtitles.count)
        for item in package.subtitles {
            guard let a = ticks(item.startFrame, denominator: package.fpsDenominator),
                  let b = ticks(item.endFrame, denominator: package.fpsDenominator), b > a else { continue }
            let start = CMTime(value: a, timescale: timescale)
            let end = CMTime(value: b, timescale: timescale)
            var segment = SubtitleSegment(id: item.id, start: RationalTime(start), end: RationalTime(end), text: item.text, speaker: item.speaker, isGap: item.isGap)
            if let location = index.location(atTimeline: start), !project.cuts[location.index].isDeleted {
                segment.anchorClipID = project.cuts[location.index].clipID
                segment.anchorSource = RationalTime(location.sourceTime)
            }
            subtitles.append(segment)
        }
        if !subtitles.isEmpty { project.subtitles = subtitles }
        return project
    }
}
