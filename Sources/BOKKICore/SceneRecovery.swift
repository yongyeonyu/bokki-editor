import AVFoundation
import CryptoKit

extension EditProject {
    /// Reject a stale selection before mutating any cut. Return the first restored timeline index.
    @discardableResult
    public mutating func restoreScenes(_ ids: Set<UUID>) throws -> Int {
        let matches = cuts.indices.filter { ids.contains(cuts[$0].id) && cuts[$0].isDeleted }
        guard let first = matches.first, matches.count == ids.count else { throw EditError.cutNotFound }
        for i in matches { cuts[i].isDeleted = false }
        touchModified()
        return first
    }

    /// Inspect a proposed restoration on a copy. Source anchors that are still in
    /// a deleted part must not appear in the count, even if the cue was long.
    public func layersForRestoration(_ id: UUID, in range: CMTimeRange) -> (pictures: Int, sounds: Int, captions: Int) {
        guard overlays != nil || audioClips != nil || subtitles != nil else { return (0, 0, 0) }
        var preview = self
        guard (try? preview.restoreScene(id, in: range)) != nil,
              let index = preview.cuts.firstIndex(where: { $0.id == id }) else { return (0, 0, 0) }
        let scene = preview.timelineRange(ofCutAt: index)
        func overlaps(_ start: CMTime, _ end: CMTime) -> Bool {
            CMTimeMinimum(end, scene.end) > CMTimeMaximum(start, scene.start)
        }
        let pictures = preview.overlayList.filter { $0.style.opacity > 0 && overlaps($0.timelineStart.cmTime, $0.timelineEnd) }
        let sounds = preview.audioList.filter { $0.volume > 0 && overlaps($0.timelineStart.cmTime, $0.timelineEnd) }
        let captions = preview.resolvedSubtitles().filter { !$0.segment.isGap && !$0.segment.text.isEmpty && overlaps($0.start, $0.end) }
        return (pictures.count, sounds.count, captions.count)
    }

    /// Leave the source and individual cut settings intact. The separate removeClip
    /// operation is reserved for actually detaching media from a project.
    public mutating func excludeScenes(from clipID: UUID) throws {
        guard cuts.contains(where: { $0.clipID == clipID && !$0.isDeleted }) else { throw EditError.cutNotFound }
        for i in cuts.indices where cuts[i].clipID == clipID { cuts[i].isDeleted = true }
        touchModified()
    }

    /// Use source times, even when the UI timeline has collapsed the deleted cut.
    /// Validate both boundaries before replacing anything, so undo needs one snapshot.
    @discardableResult
    public mutating func restoreScene(_ id: UUID, in range: CMTimeRange? = nil) throws -> UUID {
        guard let i = cuts.firstIndex(where: { $0.id == id && $0.isDeleted }) else { throw EditError.cutNotFound }
        let old = cuts[i]
        let start = range?.start ?? old.start.cmTime
        let end = range?.end ?? old.end.cmTime
        guard start.isNumeric, end.isNumeric, start >= old.start.cmTime, end <= old.end.cmTime, start < end else {
            throw EditError.onBoundary
        }
        if start == old.start.cmTime && end == old.end.cmTime {
            try setDeleted(false, cutID: id)
            return id
        }
        guard old.timelapse == nil, old.speedGroup == nil else { throw EditError.onBoundary }
        var parts = [Cut]()
        func part(_ a: CMTime, _ b: CMTime, deleted: Bool) -> Cut {
            var cut = old
            if deleted { cut.id = UUID() }
            cut.isDeleted = deleted
            cut.start = RationalTime(a)
            cut.end = RationalTime(b)
            if a != old.start.cmTime { cut.fadeIn = 0; cut.gapBefore = nil }
            if b != old.end.cmTime { cut.fadeOut = 0; cut.transitionOut = nil; cut.transitionStyle = nil }
            return cut
        }
        if start > old.start.cmTime { parts.append(part(old.start.cmTime, start, deleted: true)) }
        parts.append(part(start, end, deleted: false))
        if end < old.end.cmTime { parts.append(part(end, old.end.cmTime, deleted: true)) }
        cuts.replaceSubrange(i...i, with: parts)
        touchModified()
        return id
    }
}

/// Local-only undo information. It is deliberately separate from project JSON and FINALiER packages.
/// Store just the continuous run of cut edits for which all other tracks and source media still match.
public struct CutHistory: Codable, Sendable {
    private let revision: Data
    private let past: [[Cut]]
    private let future: [[Cut]]
    private static let depth = 10
    private static let maxCuts = 3000
    private static let maxBytes = 2 * 1024 * 1024

    public static func encode(for project: EditProject, savedData: Data, undo: [EditProject], redo: [EditProject]) throws -> Data? {
        func steps(_ stack: [EditProject]) -> [[Cut]] {
            var result: [[Cut]] = []
            var remaining = maxCuts
            for var previous in stack.suffix(depth).reversed() {
                let cuts = previous.cuts
                guard !cuts.isEmpty, cuts.count <= remaining else { break }
                previous.cuts = project.cuts
                previous.modifiedAt = project.modifiedAt
                previous.playhead = project.playhead
                previous.lastExport = project.lastExport
                previous.output = project.output
                previous.name = project.name
                guard previous == project else { break }
                if cuts == (result.last ?? project.cuts) { continue }
                result.append(cuts)
                remaining -= cuts.count
            }
            return result.reversed()
        }
        let past = steps(undo), future = steps(redo)
        guard !past.isEmpty || !future.isEmpty else { return nil }
        let record = CutHistory(revision: Data(SHA256.hash(data: savedData)), past: past, future: future)
        let data = try JSONEncoder().encode(record)
        return data.count <= maxBytes ? data : nil
    }

    /// A crash between the two atomic writes must never attach the old edit history to a new project.
    public static func restore(_ data: Data, for project: EditProject, savedData: Data) -> (undo: [EditProject], redo: [EditProject])? {
        guard data.count <= maxBytes, let record = try? JSONDecoder().decode(Self.self, from: data),
              record.revision == Data(SHA256.hash(data: savedData)),
              record.past.count <= depth, record.future.count <= depth,
              let saved = try? EditProject.decode(savedData), saved.id == project.id,
              saved.clips == project.clips, saved.cuts == project.cuts,
              saved.tracks == project.tracks, saved.overlays == project.overlays,
              saved.audioClips == project.audioClips, saved.subtitles == project.subtitles,
              saved.clipFills == project.clipFills, saved.clipAdjusts == project.clipAdjusts,
              saved.subtitleStyle == project.subtitleStyle else { return nil }
        let durations = Dictionary(project.clips.map { ($0.id, $0.duration) }, uniquingKeysWith: { first, _ in first })
        guard durations.count == project.clips.count else { return nil }
        func rebuild(_ stack: [[Cut]]) -> [EditProject]? {
            var result: [EditProject] = []
            var remaining = maxCuts
            for cuts in stack {
                guard !cuts.isEmpty, cuts.count <= remaining, Set(cuts.map(\.id)).count == cuts.count else { return nil }
                remaining -= cuts.count
                for cut in cuts {
                    guard let duration = durations[cut.clipID], duration.timescale > 0,
                          cut.start.timescale > 0, cut.end.timescale > 0, cut.start.value >= 0,
                          cut.end > cut.start, cut.end <= duration else { return nil }
                    if let gap = cut.gapBefore, gap.timescale <= 0 || gap.value < 0 { return nil }
                }
                var snapshot = project
                snapshot.cuts = cuts
                result.append(snapshot)
            }
            return result
        }
        guard let undo = rebuild(record.past), let redo = rebuild(record.future) else { return nil }
        return (undo, redo)
    }
}
