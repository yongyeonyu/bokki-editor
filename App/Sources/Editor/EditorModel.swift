import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

/// Limit both directions independently. Count timeline elements without walking
/// large arrays on every gesture. Always keep the most recent step.
struct EditorHistory {
    private(set) var entries: [EditProject] = []
    private var pages: [EditorPage?] = []
    var lastPage: EditorPage? { pages.last ?? nil }
    private var elements = 0
    var last: EditProject? { entries.last }
    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }

    private func cost(_ p: EditProject) -> Int {
        let layers = (p.overlays?.count ?? 0) + (p.audioClips?.count ?? 0)
        return p.cuts.count + p.clips.count + (p.subtitles?.count ?? 0) + layers
    }

    mutating func append(_ project: EditProject, page: EditorPage? = nil) {
        pages.append(page)
        entries.append(project)
        elements += cost(project)
        var drop = 0
        while count - drop > 1 && (count - drop > 100 || elements > 12_000) {
            elements -= cost(entries[drop])
            drop += 1
        }
        if drop > 0 { entries.removeFirst(drop); pages.removeFirst(drop) }
    }

    mutating func popLast() -> EditProject? {
        guard let item = entries.popLast() else { return nil }
        pages.removeLast()
        elements -= cost(item)
        return item
    }

    mutating func removeAll() { self = EditorHistory() }
}

struct ThumbnailSet {
    var times: [CMTime]
    var images: [UIImage?]
}

@MainActor @Observable
final class EditorModel {
    enum LoadState: Equatable { case loading, ready, failed(String) }
    enum ExportStage: Equatable {
        case idle
        case exporting(Double)
        case verifying(Double)
        case saving
        case done(notes: [String])
        case failed(String)
    }

    var page: EditorPage = .cuts
    var sceneNotes: [UUID: String] = [:]
    var recognizedCaptions: [SubtitleSegment] = []
    var guideFormat: GuideFormat = .off
    // The source rail changes only when its tiles, order or deletion badges change.
    struct SourceRail: Equatable {
        var clips: [ClipRef] = []
        var order: [UUID] = []
        var kept: Set<UUID> = []
    }
    private(set) var sourceRail = SourceRail()
    private(set) var hasExtraTracks = false
    private func updateSourceRail() {
        let layered = !project.audioList.isEmpty || !project.overlayList.isEmpty || !project.subtitleList.isEmpty
        if layered != hasExtraTracks { hasExtraTracks = layered }
        let summary = stripClips
        let next = SourceRail(clips: project.clips, order: summary.order, kept: summary.kept)
        if next != sourceRail { sourceRail = next }
    }

    var project: EditProject {
        didSet {
            if project.clips.count > oldValue.clips.count { trimThumbnails() }
            cachedIndex = nil
            cachedPlayback = nil
            plainVisibilityEdit = false
            intactPlayback = nil
            cachedCaptions = nil
            cachedDuration = nil
            cachedMapping = nil
            cachedStarts = nil
            cachedStrip = nil
            cachedRulerRanges = nil
            cachedScrubIndex = nil
            cachedKeptRanges = nil
            cachedBaseDuration = nil
            cachedClips = nil
            cachedLaneItems.removeAll(keepingCapacity: true)
            cachedDeletedRanges = nil
            cachedEditDuration = nil
            cachedSpots = nil
            updateSourceRail()
        }
    }
    @ObservationIgnored private var cachedMapping: (compressed: Bool, value: TimelineMapping)?
    @ObservationIgnored private var cachedStarts: [CMTime]?
    @ObservationIgnored private var cachedCaptions: (rows: [ResolvedSubtitle], ends: [CMTime])?

    /// A prefix maximum keeps the earliest active subtitle when cues overlap.
    func caption(at t: CMTime) -> ResolvedSubtitle? {
        _ = project.subtitles
        if cachedCaptions == nil {
            let rows = project.resolvedSubtitles()
            var latest = CMTime.negativeInfinity
            let ends = rows.map { item -> CMTime in
                latest = max(latest, item.end)
                return latest
            }
            cachedCaptions = (rows, ends)
        }
        guard let cache = cachedCaptions else { return nil }
        var lo = 0, hi = cache.rows.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if cache.ends[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        guard lo < cache.rows.count, cache.rows[lo].start <= t else { return nil }
        return cache.rows[lo]
    }
    @ObservationIgnored private var cachedSpots: [DissolveSpot]?

    var timelineMapping: TimelineMapping {
        let snapshot = project
        let compressed = !showDeletedCuts
        if let cachedMapping, cachedMapping.compressed == compressed { return cachedMapping.value }
        let value = snapshot.timelineMapping(compressDeleted: compressed)
        cachedMapping = (compressed, value)
        return value
    }

    @ObservationIgnored private var cachedStrip: StripGeometry?
    @ObservationIgnored private var cachedRulerRanges: [ClosedRange<Double>]?

    var stripGeometry: StripGeometry {
        let snapshot = project
        if let cachedStrip { return cachedStrip }
        let value = StripGeometry(snapshot, starts: timelineStarts)
        cachedStrip = value
        return value
    }

    @ObservationIgnored private var cachedScrubIndex: EditProject.ScrubIndex?
    @ObservationIgnored private var plainVisibilityEdit = false
    @ObservationIgnored private var intactPlayback: EditProject.PlaybackIndex?
    @ObservationIgnored private var cachedKeptRanges: [CMTimeRange]?

    // The empty overlay, sound and subtitle rows share the base timeline
    // (not the extended duration of any overhanging layer).
    @ObservationIgnored private var cachedBaseDuration: CMTime?
    var baseTimelineDuration: CMTime {
        let snapshot = project
        if let cachedBaseDuration { return cachedBaseDuration }
        let length = snapshot.timelineDuration
        cachedBaseDuration = length
        return length
    }

    private func nearestSnap(to seconds: Double) -> Double? {
        if cachedScrubIndex == nil { cachedScrubIndex = EditProject.ScrubIndex(project) }
        return cachedScrubIndex?.nearest(to: seconds)
    }

    // Plain cuts occupy the same source spans when only the deletion flags
    // change. Merge by run boundaries instead of adding every CMTime again.
    private static func visibleRuns(_ cuts: [Cut], starts: [CMTime], end: CMTime) -> [CMTimeRange] {
        var runs = [CMTimeRange]()
        var start: CMTime?
        for i in cuts.indices {
            if cuts[i].isDeleted {
                if let lower = start {
                    runs.append(CMTimeRange(start: lower, end: starts[i]))
                    start = nil
                }
            } else if start == nil {
                start = starts[i]
            }
        }
        if let start { runs.append(CMTimeRange(start: start, end: end)) }
        return runs
    }

    private var keptRanges: [CMTimeRange] {
        let snapshot = project
        if let cachedKeptRanges { return cachedKeptRanges }
        let ranges: [CMTimeRange]
        if plainVisibilityEdit, let starts = cachedStarts, starts.count == snapshot.cuts.count,
           let end = cachedBaseDuration, end.isNumeric {
            ranges = Self.visibleRuns(snapshot.cuts, starts: starts, end: end)
        } else {
            ranges = snapshot.keptTimelineRanges()
        }
        cachedKeptRanges = ranges
        return ranges
    }

    func nextPlayableTime(from time: CMTime) -> CMTime? {
        let ranges = keptRanges
        var lo = 0, hi = ranges.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ranges[mid].end <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo == ranges.count ? nil : CMTimeMaximum(time, ranges[lo].start)
    }

    var rulerRanges: [ClosedRange<Double>] {
        _ = project // Observe edits even when the cache is warm.
        if let cachedRulerRanges { return cachedRulerRanges }
        let ranges = keptRanges.compactMap { range -> ClosedRange<Double>? in
            let start = range.start.seconds, end = range.end.seconds
            guard start.isFinite, end.isFinite, end >= start else { return nil }
            return start...end
        }
        cachedRulerRanges = ranges
        return ranges
    }

    var timelineStarts: [CMTime] {
        let snapshot = project
        if let cachedStarts { return cachedStarts }
        let starts = snapshot.timelineStarts()
        cachedStarts = starts
        return starts
    }

    @ObservationIgnored private var cachedIndex: EditProject.TimelineIndex?
    @ObservationIgnored private var cachedPlayback: EditProject.PlaybackIndex?
    var playbackIndex: EditProject.PlaybackIndex {
        let snapshot = project
        if let cachedPlayback { return cachedPlayback }
        let result = EditProject.PlaybackIndex(snapshot)
        cachedPlayback = result
        return result
    }
    @ObservationIgnored private var cachedEditDuration: CMTime?
    var editDuration: CMTime {
        let snapshot = project
        if let cachedEditDuration { return cachedEditDuration }
        // For plain cuts, the transport index already contains the exact
        // output end. Build it only when a clock actually needs it.
        let length = plainVisibilityEdit ? playbackIndex.keptTime(forTimeline: baseTimelineDuration) : snapshot.keptDuration
        cachedEditDuration = length
        return length
    }
    @ObservationIgnored private var cachedDuration: CMTime?
    private var playheadIndex: EditProject.TimelineIndex {
        let snapshot = project // Track the project even when an observation reads a warm cache.
        if let cachedIndex { return cachedIndex }
        let result = EditProject.TimelineIndex(snapshot)
        cachedIndex = result
        return result
    }
    var loadState: LoadState = .loading { didSet { if case .failed(let m) = loadState { AppLog.shared.log("load failed: \(m)") } } }
    /// Videos being added: how many are ready, of how many, and how far an iCloud download of the current one is.
    struct AddProgress: Equatable {
        enum Phase { case reading, checking, frames, preview }
        var done: Int
        var total: Int
        var download: Double?
        var phase: Phase = .reading
    }
    var addProgress: AddProgress?
    @ObservationIgnored var addTask: Task<Void, Never>?
    @ObservationIgnored var downloadID: UUID?
    /// Opening the edit: which video is being read and how far its iCloud download is (nil when it is already here).
    var loadProgress: AddProgress?
    /// Playhead on the full timeline (deleted cuts included). Always sits on a frame boundary.
    var time: CMTime = .zero
    var isPlaying = false
    var isMuted = false { didSet { player.isMuted = isMuted } }
    var selectedCutID: UUID?
    /// A trim handle of the selected cut that was tapped: a drag that starts on it trims at once (no hold). It belongs to
    /// the cut it was tapped on, so selecting another cut lets go of it (`armedHandle`).
    var selectedHandle: (cutID: UUID, edge: EditProject.Edge)?
    var armedHandle: EditProject.Edge? { selectedHandle.flatMap { $0.cutID == selectedCutID ? $0.edge : nil } }
    /// The empty stretch that is selected: the cut it precedes.
    var selectedGapCutID: UUID?
    /// The overlay (second video track) that is selected.
    var selectedOverlayID: UUID?
    /// The piece of sound on the audio track that is selected.
    var selectedAudioID: UUID?
    /// The subtitle that is selected.
    var selectedSubtitleID: UUID?
    /// A line on the timeline (seconds) while something being dragged sticks to a point.
    var snapIndicator: Double?
    /// The point the magnet last held during the current drag (nil when it is holding none): the buzz comes once per point.
    @ObservationIgnored var lastSnap: Double?
    /// The grid over the preview, kept on the device.
    var grid: GridKind = GridKind(rawValue: UserDefaults.standard.string(forKey: "previewGrid") ?? "") ?? .off {
        didSet { UserDefaults.standard.set(grid.rawValue, forKey: "previewGrid") }
    }
    var pointsPerSecond: Double = 80
    /// Whether the timeline keeps the deleted cuts in place (dimmed) instead of closing up over them. Off by
    /// default: the timeline is what plays. The editor keeps this in step with the setting of the same name.
    var showDeletedCuts = true
    /// Set while the album picker is open for an empty segment: the picked video fills it (its length and where it starts).
    var pendingEmptySeconds: Double?
    /// An SRT file waiting for the owner to say what happens to the subtitles it runs into: (text, how many).
    var pendingSRT: (text: String, overlaps: Int)?
    /// The preview shows the selected clip uncropped with a crop box on it (EditorModel+Picture).
    var pictureCropMode = false
    @ObservationIgnored var cropOriginal: ClipAdjust?
    var pendingEmptyStart: Double?
    /// Which album picker an empty segment's + asked for (the view opens it and clears this).
    var showAlbumForEmpty: LaneKind?
    var thumbnails: [UUID: ThumbnailSet] = [:]
    @ObservationIgnored var waitingMedia: ArraySlice<@Sendable () async -> Void> = []
    @ObservationIgnored var thumbnailBudget = 512
    @ObservationIgnored var mediaTasks: [UUID: Task<Void, Never>] = [:]
    // One decoded picture replaces repeated decoding of the same image by the player.
    var stillPictures: [UUID: UIImage] = [:]
    var drawsStillLayers: Bool {
        let layers = project.overlayList
        guard !layers.isEmpty else { return false }
        let end = project.timelineDuration
        return layers.allSatisfy { stillPictures[$0.clipID] != nil && $0.timelineEnd <= end && audioTracks[$0.clipID] == nil }
    }
    var peaks: [UUID: [Float]] = [:]
    var exportStage: ExportStage = .idle { didSet { if case .failed(let m) = exportStage { AppLog.shared.log("export stage failed: \(m)") } } }
    /// What the pending (or just finished) export copies and re-encodes; shown before and after.
    var exportPreview: ExportPreview?
    /// The last export failed verification as a plain copy; a render fallback may still work.
    var canFallBack = false
    /// An export that failed verification, kept so the user can save it anyway (the file, what to mix into it, what was wrong).
    struct UnverifiedExport { var url: URL; var notes: [String]; var failures: [String]; var audio: [AudioSegment] }
    var unverifiedExport: UnverifiedExport? { didSet { if let old = oldValue, old.url != unverifiedExport?.url { try? FileManager.default.removeItem(at: old.url) } } }
    var canSaveUnverified: Bool { unverifiedExport != nil }
    @ObservationIgnored var exportTask: Task<Void, Never>?
    var toast: String?
    /// The last toast's text, kept after it fades (the `cutlist` probe's `said`).
    var lastSaid = ""
    /// The toast is a problem (a refused edit), not a confirmation: drawn as a warning and kept longer.
    var toastIsError = false
    var errorMessage: String? { didSet { if let errorMessage { AppLog.shared.log("error shown: \(errorMessage)") } } }
    /// While a trim or reorder is being dragged, the project as it would look if released now.
    @ObservationIgnored var cachedLaneItems: [LaneKind: LaneSnapshot] = [:]
    @ObservationIgnored var cachedDeletedRanges: [(start: Double, end: Double)]?
    var previewProject: EditProject? {
        didSet {
            cachedLaneItems.removeAll(keepingCapacity: true)
            cachedDeletedRanges = nil
        }
    }
    /// What the current touch is doing (for highlighting handles and the lifted cut).
    var dragMode: TimelineInteraction.Mode = .idle
    var viewportWidth: Double = 0
    var hasUnsavedChanges = false
    /// True once the user actually changed something (a fresh, untouched video is "unsaved" but has no edits worth keeping).
    var hasEdits: Bool { !undoStack.isEmpty || (!isNewProject && hasUnsavedChanges) }

    let player = AVPlayer()
    @ObservationIgnored let library: PhotoLibrary
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored var videos: [UUID: AVURLAsset] = [:]
    @ObservationIgnored var grids: [UUID: FrameGrid] = [:]
    @ObservationIgnored private(set) var previewFiles: [UUID: PreviewFile] = [:]
    #if DEBUG
    var uiTestPreview = "pending"
    #else
    var uiTestPreview: String { "unavailable" }
    #endif
    @ObservationIgnored var videoTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored var audioTracks: [UUID: AVAssetTrack] = [:]
    /// Made timelapse clips (`TimelapseBaker`) by cache file, opened once; the preview plays them in place of the footage.
    @ObservationIgnored var timelapseTracks: [URL: AVAssetTrack] = [:]
    @ObservationIgnored var timelapseTask: Task<Void, Never>?
    @ObservationIgnored var timelapseRun = 0
    /// Made clips that failed or were stopped this session: not tried again on every rebuild. Applying the timelapse again
    /// (or "Try again") clears it.
    @ObservationIgnored var timelapseFailed: Set<URL> = []
    /// The last timelapse failure, shown with "Try again" and "Send the log" until dismissed.
    var timelapseFailure: String?
    /// How far the timelapse being made is (0…1), nil when none is being made.
    var timelapseProgress: Double?
    /// Bumped when a made timelapse clip is opened (the `cutlist` probe redraws on it).
    var timelapseReady = 0
    /// Colour looks: made clips and their progress (`EditorModel+Look`).
    let looks = LookState()
    @ObservationIgnored var naturalSizes: [UUID: CGSize] = [:]
    /// What the info line shows for a video: its name, size, frame rate, sound and bit rate.
    struct ClipInfo { var name: String; var size: String; var frameRate: String; var audio: String; var bitRate: String; var bitsPerSecond: Double = 0 }
    @ObservationIgnored private var sdrClips = Set<UUID>()
    var offersSharingEncode: Bool {
        hasMixedFrames && project.cuts.allSatisfy { $0.isDeleted || sdrClips.contains($0.clipID) }
    }
    private(set) var clipInfo: [UUID: ClipInfo] = [:]
    struct CaptureInfo {
        let capture: BokkiCapture
        let color: String
        let codec: String
    }
    private(set) var captureInfo: [UUID: CaptureInfo] = [:]
    var cameraIDs: Set<UUID> { Set(captureInfo.compactMap { $0.value.capture.fromCamera ? $0.key : nil }) }
    var bokkiSources: [ClipRef] {
        var seen: Set<String> = []
        return project.cuts.compactMap { cut in
            guard !cut.isDeleted, captureInfo[cut.clipID] != nil, let clip = project.clip(cut.clipID),
                  seen.insert(clip.assetIdentifier).inserted else { return nil }
            return clip
        }
    }
    var hasMixedPicture: Bool {
        let ids = project.cuts.compactMap { $0.isDeleted ? nil : project.clip($0.clipID)?.assetIdentifier }
        return Set(ids).count > 1 || !project.overlayList.isEmpty
    }
    private(set) var clipFPS: [UUID: Double] = [:]
    /// The info of the video under the playhead (the first video when the timeline is empty or the playhead is past the end).
    var currentInfo: ClipInfo? {
        if let cut = cutAtPlayhead, let info = clipInfo[cut.clipID] { return info }
        return project.clips.first.flatMap { clipInfo[$0.id] }
    }
    @ObservationIgnored var clipTransforms: [UUID: CGAffineTransform] = [:]
    // Observed: the Undo and Redo buttons follow the stacks even when nothing else changes (a sheet's Done only adds an undo entry).
    var undoStack = EditorHistory()
    var redoStack = EditorHistory()
    @ObservationIgnored private(set) var fullItem: AVPlayerItem?
    @ObservationIgnored private var keptItem: AVPlayerItem?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var seekTarget: CMTime?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var isNewProject: Bool
    @ObservationIgnored var touch = TimelineInteraction()
    @ObservationIgnored var musicAssets: [UUID: AVURLAsset] = [:]
    @ObservationIgnored var musicTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored var laneTouch: (kind: LaneKind, id: UUID, startX: Double, originStart: Double, moved: Bool, mode: Int)?
    /// A touch on a lane (or the ruler) that is not on the selected piece scrubs the whole timeline, like the strip.
    @ObservationIgnored var laneScrub: (startX: Double, origin: Double, moved: Bool)?
    /// The piece under a lane touch that was not selected yet: selected if the touch ends as a tap.
    @ObservationIgnored var pendingLaneTap: (kind: LaneKind, id: UUID)?
    /// The piece a dragged subtitle or sound last traded places with (one buzz per swap).
    @ObservationIgnored var lastSwap: UUID?
    /// The last tap that landed on a lane piece: a second tap on the same piece within `doubleTapWindow` opens it.
    @ObservationIgnored var lastLaneTap: (kind: LaneKind, id: UUID, at: Date)?
    /// How close two taps on the same lane piece must be to count as a double tap (the system's own is 0.3–0.5 s).
    static let doubleTapWindow: TimeInterval = 0.4
    @ObservationIgnored var holdTask: Task<Void, Never>?
    /// The system long-press recognizer has fired for the touch that is down. On a real screen the drag gesture only reports a touch
    /// once the finger moves, so the hold can already be over when the drag begins.
    var longPressArmed = false
    /// The empty stretch of a lane that was tapped once (its + pill): the next tap on it opens the picker or the text sheet.
    /// It only counts while nothing else is selected (`selectedEmpty`), so every other selection replaces it without
    /// having to know about it.
    var tappedEmpty: (kind: LaneKind, start: Double)?
    var selectedEmpty: (kind: LaneKind, start: Double)? {
        selectedCutID == nil && selectedGapCutID == nil && selectedLayer == nil ? tappedEmpty : nil
    }
    /// The most recently added video, so the clip strip can bring it into view.
    var lastAddedClipID: UUID?
    /// What the timeline touch handlers saw, for UI tests only.
    @ObservationIgnored var touchLog: [String] = []
    @ObservationIgnored private let touchClock = Date()
    func touchLogMark(_ s: String) { logTouch(s) }
    func noteLongPress(_ armed: Bool) { longPressArmed = armed; logTouch(armed ? "LP" : "LPend") }
    /// A finger has just landed (anywhere). A long press belongs to the touch it fired in: a press that ended without
    /// moving never reaches `touchEnded` (on a device the strip's drag starts only with movement), and a quick swipe can
    /// end its own long-press recognizer before it reports a new press, so the old arm stayed and the next swipe picked
    /// the selected cut up (drawn blue) instead of moving the film.
    func fingerDown() {
        longPressArmed = false
        if CommandLine.arguments.contains("-ui-test") { touchLog.removeAll(); touchLogMark("D") }
    }
    func logTouch(_ s: String) {
        guard touchLog.count < 14 else { return }
        touchLog.append(String(format: "%@@%.2f", s, Date().timeIntervalSince(touchClock)))
        // Bumped on the next turn of the main loop, never inside the touch delivery that logged it: `fingerDown` runs in
        // the window probe's `touchesBegan`, and a view update there (the `cutlist` probe redrawing) made SwiftUI's lane
        // gestures miss whole drags in UI tests (test.md 2-13: `touches=D` only; LayerTrim 6/15 failed, 0/15 once deferred).
        if CommandLine.arguments.contains("-ui-test"), !touchLogBumpPending {
            touchLogBumpPending = true
            DispatchQueue.main.async { [weak self] in self?.touchLogBumpPending = false; self?.touchLogVersion &+= 1 }
        }
    }
    @ObservationIgnored private var touchLogBumpPending = false
    /// Bumped with every logged touch in UI tests, so the "cutlist" probe redraws even when a touch changed nothing else.
    var touchLogVersion = 0
    @ObservationIgnored let exportOptions: @MainActor () -> ExportOptions

    init(project: EditProject, isNew: Bool, library: PhotoLibrary, store: ProjectStore, prefetched: [UUID: AVURLAsset] = [:],
         exportOptions: @escaping @MainActor () -> ExportOptions = { ExportOptions() }) {
        self.project = project
        self.exportOptions = exportOptions
        self.isNewProject = isNew
        self.library = library
        self.store = store
        self.videos = prefetched
        self.hasUnsavedChanges = isNew
        updateSourceRail()
        // UI tests make each timelapse afresh, not from a clip an earlier run left
        // (once per launch: an editor made again during the run must not delete a clip being made)
        if CommandLine.arguments.contains("-ui-test") { _ = Self.uiTestTimelapseCacheCleared; _ = Self.uiTestLookCacheCleared }
        // opened from the album with its videos already in: ask for the frame right away
        if let playhead = project.playhead { self.time = playhead.cmTime }
        // the frame this edit was given (no `didSet` runs here; `load` works the frame out once the videos are in)
        if let choice = project.output {
            outputCanvas = OutputSpec.Canvas(rawValue: choice.canvas) ?? .original
            outputPreset = OutputSpec.Preset(rawValue: choice.preset) ?? .original
            outputFit = outputCanvas == .original ? .fit : (OutputSpec.Fit(rawValue: choice.fit) ?? .fit)
            outputFrameRate = choice.frameRate
        }
    }

    deinit {
        for task in mediaTasks.values { task.cancel() }
        timelapseTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    /// Undo stops at the first videos: one step further is the empty start screen, which has no Redo, so every edit
    /// made since would be out of reach.
    var canUndo: Bool {
        guard let previous = undoStack.last, allowsHistory(undoStack) else { return false }
        return !(previous.clips.isEmpty && !project.clips.isEmpty)
    }
    var canRedo: Bool { allowsHistory(redoStack) }
    /// How far the editor can be explored: the end of the base and of every overlay, sound and subtitle (they may run past the picture).
    var duration: CMTime {
        let snapshot = project
        if let cachedDuration { return cachedDuration }
        let result = snapshot.extendedDuration
        cachedDuration = result
        return result
    }

    var cutAtPlayhead: Cut? {
        guard let loc = playheadIndex.location(atTimeline: time) else { return nil }
        return project.cuts[loc.index]
    }

    /// The cut a delete/restore acts on: the selected one, otherwise the one under the playhead.
    var targetCut: Cut? {
        if let id = selectedCutID, let cut = project.cuts.first(where: { $0.id == id }) { return cut }
        return cutAtPlayhead
    }

    // MARK: - Loading

    /// Size and rotation of a clip, for placing clips of different formats in one preview frame.
    @ObservationIgnored private var continuousMedia: [UUID: (video: ObjectIdentifier, audio: ObjectIdentifier?, span: CMTimeRange)] = [:]

    func recordGeometry(of clip: ClipRef) async throws {
        guard let track = videoTracks[clip.id] else { return }
        naturalSizes[clip.id] = try await track.load(.naturalSize)
        clipTransforms[clip.id] = try await track.load(.preferredTransform)
        continuousMedia[clip.id] = nil
        // Batch insertion is safe only inside a continuous run of media on both tracks.
        let sound = audioTracks[clip.id]
        guard let segments = try? await track.load(.segments), segments.count == 1,
              !segments[0].isEmpty else { return }
        var span = segments[0].timeMapping.target
        if let sound {
            guard let parts = try? await sound.load(.segments), parts.count == 1,
                  !parts[0].isEmpty else { return }
            span = CMTimeRangeGetIntersection(span, otherRange: parts[0].timeMapping.target)
        }
        guard videoTracks[clip.id] === track, audioTracks[clip.id] === sound else { return }
        continuousMedia[clip.id] = (ObjectIdentifier(track), sound.map { ObjectIdentifier($0) }, span)
    }

    /// Dissolves are measured in whole frames of the video the join is matched to (the one with the most pixels), as the
    /// export renders them. `clips`: the videos the edit is about to have (adding videos measures before the preview is built).
    func updateDissolveFrame(clips: [ClipRef]? = nil) async {
        guard let reference = (clips ?? project.clips).enumerated().max(by: { a, b in
            let pa = a.element.pixelWidth * a.element.pixelHeight, pb = b.element.pixelWidth * b.element.pixelHeight
            return pa != pb ? pa < pb : a.offset > b.offset          // equal pixels: the earlier clip
        })?.element, let video = videos[reference.id],
              let frame = try? await BOKKICore.dissolveFrameDuration(for: AVURLAsset(url: video.url)) else { return }
        if DissolveFrame.duration != frame {
            DissolveFrame.duration = frame
            cachedIndex = nil
            cachedPlayback = nil
            plainVisibilityEdit = false
            intactPlayback = nil
            cachedCaptions = nil
            cachedDuration = nil
            cachedMapping = nil
            cachedStarts = nil
            cachedStrip = nil
            cachedRulerRanges = nil
            cachedScrubIndex = nil
            cachedKeptRanges = nil
            cachedBaseDuration = nil
            cachedEditDuration = nil
            cachedSpots = nil
        }
    }

    /// Reads the figures the info line shows (from the file's tracks, so they are the video's own, not the album's).
    func recordInfo(of clip: ClipRef) async {
        guard let video = videoTracks[clip.id] else { return }
        let natural = (try? await video.load(.naturalSize)) ?? .zero
        let transform = (try? await video.load(.preferredTransform)) ?? .identity
        let shown = natural.applying(transform)
        let fps = Double((try? await video.load(.nominalFrameRate)) ?? 0)
        clipFPS[clip.id] = fps
        if let formats = try? await video.load(.formatDescriptions), !formats.isEmpty,
           !formats.contains(where: Reencoder.needsTenBit) {
            sdrClips.insert(clip.id)
        } else {
            sdrClips.remove(clip.id)
        }
        let videoRate = Double((try? await video.load(.estimatedDataRate)) ?? 0)
        var audio = tr("no sound", "소리 없음"), audioRate = 0.0
        if let track = audioTracks[clip.id] {
            audioRate = Double((try? await track.load(.estimatedDataRate)) ?? 0)
            if let format = try? await track.load(.formatDescriptions).first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                let codec: String
                switch asbd.mFormatID {
                case kAudioFormatMPEG4AAC: codec = "AAC"
                case kAudioFormatLinearPCM: codec = "PCM"
                case kAudioFormatAC3: codec = "AC-3"
                case kAudioFormatEnhancedAC3: codec = "E-AC-3"
                case kAudioFormatAppleLossless: codec = "ALAC"
                default: codec = "audio"
                }
                let channels = asbd.mChannelsPerFrame == 1 ? tr("mono", "모노") : asbd.mChannelsPerFrame == 2 ? tr("stereo", "스테레오") : "\(asbd.mChannelsPerFrame)ch"
                let khz = asbd.mSampleRate / 1000
                audio = "\(codec) \(String(format: khz == khz.rounded() ? "%.0f" : "%.1f", khz)) kHz \(channels)"
            }
        }
        func rate(_ bps: Double) -> String { bps >= 1_000_000 ? String(format: "%.1f Mbps", bps / 1_000_000) : String(format: "%.0f kbps", bps / 1000) }
        let bit = videoRate + audioRate > 0 ? rate(videoRate + audioRate) : ""        // picture and sound together
        clipInfo[clip.id] = ClipInfo(
            name: clip.filename, size: "\(Int(abs(shown.width)))×\(Int(abs(shown.height)))",
            frameRate: fps > 0 ? String(format: "%.2f fps", fps).replacingOccurrences(of: ".00 fps", with: " fps") : "— fps",
            audio: audio, bitRate: bit.isEmpty ? "—" : bit, bitsPerSecond: videoRate + audioRate)
        if clip.isImage {
            if let look = clip.photoLook {
                captureInfo[clip.id] = CaptureInfo(capture: look.capture, color: "—", codec: "—")
            }
            return
        }
        guard let asset = videos[clip.id], let items = try? await asset.load(.metadata) else { return }
        #if DEBUG
        let capture = await BokkiCapture.read(Self.cameraTestTags(for: clip) ?? items)
        #else
        let capture = await BokkiCapture.read(items)
        #endif
        guard capture.recognized else { return }
        let signature = try? await FormatSignature.read(asset)
        let color = signature?.colorDescription ?? "—"
        captureInfo[clip.id] = CaptureInfo(capture: capture, color: color, codec: signature?.codec ?? "—")
    }

    func load() async {
        loadState = .loading
        AppLog.shared.crumb("load: start, \(project.clips.count) clips, \(project.cuts.count) cuts")
        do {
            for (n, clip) in project.clips.enumerated() {
                try Task.checkCancellation()
                if videos[clip.id] == nil {
                    if let photoID = clip.creatorPhotoID {
                        guard let photo = library.asset(id: photoID) else { throw PhotoError.notFound }
                        videos[clip.id] = try await library.creatorStill(photo, clipID: clip.id)
                    } else if let url = clip.editorFile {
                        guard FileManager.default.fileExists(atPath: url.path) else { throw PhotoError.notFound }
                        videos[clip.id] = AVURLAsset(url: url)
                    } else {
                        guard let asset = library.asset(id: clip.assetIdentifier) else { throw PhotoError.notFound }
                        loadProgress = AddProgress(done: n, total: project.clips.count, download: nil)
                        videos[clip.id] = try await library.localVideo(for: asset, progress: { [weak self] f in
                            Task { @MainActor in self?.loadProgress?.download = f }
                        })
                        loadProgress = nil
                    }
                }
                let video = videos[clip.id]!
                AppLog.shared.crumb("load: clip \(n + 1) file ready (\(clip.pixelWidth)×\(clip.pixelHeight), \(Int(clip.duration.seconds)) s)")
                grids[clip.id] = try await SampleVideos.grid(for: clip, video: video)
                AppLog.shared.crumb("load: clip \(n + 1) frame grid")
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                if clip.isImage, project.overlayList.contains(where: { $0.clipID == clip.id }) {
                    let generator = AVAssetImageGenerator(asset: video)
                    generator.maximumSize = CGSize(width: 768, height: 768)
                    generator.appliesPreferredTrackTransform = true
                    if let frame = try? await generator.image(at: .zero).image {
                        stillPictures[clip.id] = UIImage(cgImage: frame)
                    }
                }
                await recordInfo(of: clip)
                AppLog.shared.crumb("load: clip \(n + 1) tracks and info")
            }
            await updateDissolveFrame()
            await loadMusicTracks()
            if !isNewProject, undoStack.isEmpty, redoStack.isEmpty, let previous = store.history(for: project) {
                for step in previous.undo { undoStack.append(step) }
                for step in previous.redo { redoStack.append(step) }
            }
            if !isOutputOriginal || hasMixedFrames { await refreshOutput() }
            try Task.checkCancellation()
            AppLog.shared.crumb("load: before preview items")
            scheduleKinds()
            rebuildItems()
            AppLog.shared.crumb("load: preview items built")
            time = snapped(time.clamped(.zero, duration))
            // an edit whose first cut was deleted opens on the footage that plays, not inside the deleted part
            keepPlayheadInKept()
            player.isMuted = isMuted
            installObservers()
            loadState = .ready
            refitIfNotZoomed()
            seekFull(time)
            AppLog.shared.crumb("load: ready, starting thumbnails and waveform")
            for clip in project.clips { startThumbnails(for: clip); startWaveform(for: clip) }
        } catch {
            loadProgress = nil
            loadState = .failed(error.localizedDescription)
        }
    }

    private func installObservers() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] playerTime in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, !self.isStartingPlayback else { return }
                self.time = self.playbackIndex.timelineTime(forKept: playerTime).clamped(.zero, self.duration)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            // only this editor's own player: another player item ending (full screen, a skim) must not stop it
            let item = note.object as AnyObject?
            MainActor.assumeIsolated {
                guard let self, item == nil || item === self.player.currentItem else { return }
                self.playbackReachedEnd()
            }
        }
    }

    @ObservationIgnored private var isStartingPlayback = false

    // MARK: - Player items

    /// Use the playback timing and fades, but omit additional layers unless explicitly selected.
    func writeCaptionAudio(_ url: URL, includeLayers: Bool) async throws {
        let silent = PhotoError.unsupported(tr("No sound found. Check the volume or include added audio.",
                                               "소리가 없어요. 영상의 음량을 확인하거나 추가한 소리도 포함해 주세요."))
        guard project.hasKeptCuts, let item = makeComposition(kept: true, includeLayers: includeLayers, forPlayback: false) else { throw silent }
        do {
            try await CaptionAudio.write(asset: item.asset, mix: item.audioMix, duration: project.keptDuration, to: url)
        } catch CaptionAudio.Failure.noAudio { throw silent }
        catch CaptionAudio.Failure.invalidDuration {
            throw PhotoError.unsupported(tr("The sound and picture lengths differ. No audio was sent.",
                                            "소리와 영상의 길이가 달라 전송하지 않았어요."))
        }
    }

    // A single track needs only a player layer for straight cuts. Keep the
    // compositor for effects, where more than one picture can be visible.
    private(set) var layerFraming = false
    // Transient control points are observed only by the video surface. Never
    // invalidate the timeline or autosave while a finger is moving.
    var gestureFrame: (cutID: UUID, adjust: ClipAdjust)?
    var canDragFrameDirectly: Bool {
        guard let cut = cutAtPlayhead, cut.id == targetCut?.id,
              let item = player.currentItem, item.videoComposition == nil,
              canvasDisplaySize != nil, naturalSizes[cut.clipID] != nil,
              clipTransforms[cut.clipID] != nil else { return false }
        return !targetClipAdjust.isCropped
    }

    private var canFrameOnLayer: Bool {
        guard previewFiles.isEmpty, !project.hasExplicitPlacement, project.overlayList.isEmpty || drawsStillLayers,
              let reference = referenceClipID, let rotation = clipTransforms[reference] else { return false }
        var needsLayout = outputSpec != nil
        for cut in project.cuts {
            guard cut.transitionOut == nil, project.pictureAdjust(for: cut)?.isCropped != true,
                  let t = clipTransforms[cut.clipID], let size = naturalSizes[cut.clipID],
                  size.width > 0, size.height > 0 else { return false }
            if t != rotation || size != naturalSizes[reference] || project.pictureAdjust(for: cut) != nil { needsLayout = true }
        }
        return needsLayout
    }

    private func makeItem(kept: Bool) -> AVPlayerItem? {
        guard let media = makeComposition(kept: kept, includeLayers: true, forPlayback: true) else { return nil }
        let item = AVPlayerItem(asset: media.asset)
        if let layout = media.layout { item.videoComposition = layout }
        item.audioTimePitchAlgorithm = .spectral
        if let mix = media.audioMix { item.audioMix = mix }
        return item
    }

    private struct PreviewMedia {
        let asset: AVMutableComposition
        var audioMix: AVAudioMix?
        var layout: AVVideoComposition?
    }

    private func makeComposition(kept: Bool, includeLayers: Bool, forPlayback: Bool, batch: Bool = true) -> PreviewMedia? {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        let gain = audio.map { AVMutableAudioMixInputParameters(track: $0) }
        // Dissolves in the preview: over the last part of a cut that dissolves, the next kept cut's first frames play on a
        // second track and fade in. The timeline keeps its full length (the export is shorter by the dissolve), so the
        // playhead and the strip stay in step; what the user sees at the boundary is the blend.
        var overlay: AVMutableCompositionTrack?
        var overlayAudio: AVMutableCompositionTrack?
        var overlayAudioGain: AVMutableAudioMixInputParameters?
        var dissolves: [(range: CMTimeRange, layerIsNext: Bool)] = []
        // A cut that follows a dissolve starts after the dissolve's length: the dissolve already shows its first part
        // (exactly as the export does), so the picture must not start over at its beginning.
        var headSkip: [UUID: CMTime] = [:]
        for index in project.cuts.indices where project.cuts[index].transitionOut != nil && project.canDissolve(afterCutAt: index) {
            if let next = project.nextKeptIndex(after: index) { headSkip[project.cuts[next].id] = project.dissolveLength(afterCutAt: index) }
        }
        // With explicit placement (gaps, free positions) every cut goes where the timeline puts it; empty stretches stay empty
        // (picture black, sound silent). Otherwise the cuts follow one another, as they always did.
        let explicit = project.hasExplicitPlacement
        var proxyCuts: [UUID: PreviewFile] = [:]
        let allowProxy = forPlayback && !previewFiles.isEmpty && !project.cuts.contains { $0.transitionOut != nil }
        var placedRanges: [UUID: CMTimeRange] = [:]
        let places = explicit ? project.placements() : []
        let order = explicit
            ? project.cuts.indices.filter { !(kept && project.cuts[$0].isDeleted) }.sorted { CMTimeCompare(places[$0].start, places[$1].start) < 0 }
            : project.cuts.indices.filter { !(kept && project.cuts[$0].isDeleted) }
        // Keep the original item layout, transforms and audio mix. Avoid one AVFoundation
        // edit per track per cut for sequential, unmodified footage.
        var batched = false
        if batch, forPlayback, !explicit, !allowProxy, order.count >= 12,
           project.overlayList.isEmpty, project.audioList.isEmpty, headSkip.isEmpty {
            var pictures = [AVAssetTrack](), sounds = [AVAssetTrack](), ranges = [NSValue]()
            var length = CMTime.zero
            for index in order {
                let cut = project.cuts[index]
                let id = cut.clipID
                let sound = audioTracks[id]
                guard cut.speed == 1, cut.timelapse == nil, cut.transitionOut == nil, cut.look == nil,
                      cut.effectiveVolume == 1, cut.fadeIn == 0, cut.fadeOut == 0,
                      let picture = videoTracks[id], let media = continuousMedia[id],
                      media.video == ObjectIdentifier(picture),
                      media.audio == sound.map({ ObjectIdentifier($0) }) else { break }
                let range = CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime)
                guard range.duration > .zero, range.duration == cut.timelineDuration,
                      media.span.start <= range.start, range.end <= media.span.end else { break }
                ranges.append(NSValue(timeRange: range))
                pictures.append(picture)
                if let sound { sounds.append(sound) }
                length = length + range.duration
            }
            if ranges.count == order.count, sounds.isEmpty || (sounds.count == order.count && audio != nil) {
                do {
                    try video.insertTimeRanges(ranges, of: pictures, at: .zero)
                    if !sounds.isEmpty { try audio?.insertTimeRanges(ranges, of: sounds, at: .zero) }
                    if video.timeRange.duration == length && (sounds.isEmpty || audio?.timeRange.duration == length) {
                        cursor = length
                        gain?.setVolume(1, at: .zero)
                        batched = true
                    }
                } catch { /* Never reuse a partially inserted composition. */ }
                if !batched {
                    return makeComposition(kept: kept, includeLayers: includeLayers, forPlayback: forPlayback, batch: false)
                }
            }
        }
        for index in order where !batched {
            let cut = project.cuts[index]
            let skip = headSkip[cut.id] ?? .zero            // in output seconds
            // a sped-up cut skips the same output time, which is more source footage than `skip` itself
            let sourceSkip = cut.speed == 1 ? skip : CMTimeMultiplyByFloat64(skip, multiplier: cut.speed)
            if explicit { cursor = CMTimeAdd(kept ? project.keptTime(forTimeline: places[index].start) : places[index].start, skip) }
            let range = CMTimeRange(start: CMTimeAdd(cut.start.cmTime, sourceSkip), end: cut.end.cmTime)
            if cut.timelapse != nil {
                // the made clip, as long as the cut is on the timeline; until it is made, the footage's start at its own speed
                let length = cut.timelineDuration
                if let made = timelapseURL(for: cut).flatMap({ timelapseTracks[$0] }) {
                    try? video.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: made, at: cursor)
                } else if let source = videoTracks[cut.clipID] {
                    try? video.insertTimeRange(CMTimeRange(start: cut.start.cmTime, duration: CMTimeMinimum(length, cut.duration)), of: source, at: cursor)
                }
            } else {
                // a cut with a look plays its made clip (which starts at the cut's start); until it is made, the footage
                if let made = lookTrack(for: cut), (try? video.insertTimeRange(CMTimeRange(start: CMTimeAdd(made.offset, sourceSkip), duration: range.duration), of: made.track, at: cursor)) != nil {
                } else if allowProxy, let file = previewFiles[cut.clipID], file.range.start <= range.start, file.range.end >= range.end,
                          (try? video.insertTimeRange(range, of: file.track, at: cursor)) != nil {
                    proxyCuts[cut.id] = file
                } else if let source = videoTracks[cut.clipID] { try? video.insertTimeRange(range, of: source, at: cursor) }
                if let source = audioTracks[cut.clipID] { try? audio?.insertTimeRange(range, of: source, at: cursor) }
            }
            if cut.speed != 1, cut.timelapse == nil {   // the preview retimes the piece the same way the export does
                let placed = CMTimeRange(start: cursor, duration: range.duration)
                let outputLength = CMTimeSubtract(cut.timelineDuration, skip)
                video.scaleTimeRange(placed, toDuration: outputLength)
                audio?.scaleTimeRange(placed, toDuration: outputLength)
            }
            // the preview plays the cut's sound like the export (`DissolvePlan`): one fade envelope over the whole cut, of which
            // this part plays the slice after the dissolve that brought it in; under a dissolve out of it, that envelope is
            // also faded out across the dissolve while the next cut's head fades in on the second sound track
            if let gain {
                let level = Float(cut.effectiveVolume), whole = cut.timelineDuration.seconds
                let envelope = FadeEnvelope.points(fadeIn: cut.fadeIn, fadeOut: cut.fadeOut, duration: whole)
                let out = cut.transitionOut != nil && project.canDissolve(afterCutAt: index)
                    ? min(project.dissolveLength(afterCutAt: index).seconds, whole - skip.seconds) : 0
                let tailStart = whole - out
                FadeEnvelope.apply(FadeEnvelope.slice(envelope, from: skip.seconds, to: tailStart), volume: level, to: gain,
                                   at: cursor, length: tailStart - skip.seconds)
                if out > 0 {
                    FadeEnvelope.apply(FadeEnvelope.slice(envelope, from: tailStart, to: whole), volume: level, to: gain,
                                       at: CMTimeAdd(cursor, CMTime(seconds: tailStart - skip.seconds, preferredTimescale: 96_000)),   // where the first part's last ramp ends
                                       length: out, extra: { t in 1 - t / out })
                }
            }
            placedRanges[cut.id] = CMTimeRange(start: cursor, duration: CMTimeSubtract(cut.timelineDuration, skip))
            cursor = cursor + CMTimeSubtract(cut.timelineDuration, skip)
            if cut.transitionOut != nil, project.canDissolve(afterCutAt: index), let next = project.nextKeptIndex(after: index),
               let nextSource = videoTracks[project.cuts[next].clipID] {
                let length = project.dissolveLength(afterCutAt: index)   // the same length the timeline and the export use
                if CMTimeCompare(length, .zero) > 0 {
                    if overlay == nil { overlay = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
                    // `cursor` is already at the end of this cut: the dissolve sits over the last `length` seconds of it
                    let at = CMTimeSubtract(cursor, length)
                    let nextCut = project.cuts[next]
                    // a sped-up next cut's first part is more source footage, squeezed into the same output length
                    let headDuration = nextCut.speed == 1 ? length : CMTimeMultiplyByFloat64(length, multiplier: nextCut.speed)
                    let head = CMTimeRange(start: nextCut.start.cmTime, duration: headDuration)
                    // the next cut's look shows in the dissolve too, from the cut's start in its made clip
                    let nextLook = lookTrack(for: nextCut)
                    if (try? overlay?.insertTimeRange(nextLook.map { CMTimeRange(start: $0.offset, duration: headDuration) } ?? head, of: nextLook?.track ?? nextSource, at: at)) != nil {
                        if nextCut.speed != 1 { overlay?.scaleTimeRange(CMTimeRange(start: at, duration: headDuration), toDuration: length) }
                        dissolves.append((CMTimeRange(start: at, duration: length), true))
                    }
                    // the next cut's sound comes in under the dissolve: its own fades times a rise across it
                    if let nextAudio = audioTracks[nextCut.clipID] {
                        if overlayAudio == nil, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                            overlayAudio = track; overlayAudioGain = AVMutableAudioMixInputParameters(track: track)
                            if at > .zero { overlayAudioGain?.setVolumeRamp(fromStartVolume: 0, toEndVolume: 0, timeRange: CMTimeRange(start: .zero, duration: at)) } else { overlayAudioGain?.setVolume(0, at: .zero) }
                        }
                        if let track = overlayAudio, let headGain = overlayAudioGain, (try? track.insertTimeRange(head, of: nextAudio, at: at)) != nil {
                            if nextCut.speed != 1 { track.scaleTimeRange(CMTimeRange(start: at, duration: headDuration), toDuration: length) }
                            let seconds = length.seconds
                            let envelope = FadeEnvelope.points(fadeIn: nextCut.fadeIn, fadeOut: nextCut.fadeOut, duration: nextCut.timelineDuration.seconds)
                            FadeEnvelope.apply(FadeEnvelope.slice(envelope, from: 0, to: seconds), volume: Float(nextCut.effectiveVolume), to: headGain,
                                               at: at, length: seconds, extra: { t in t / seconds })
                            headGain.setVolume(0, at: CMTimeAdd(at, length))
                        }
                    }
                }
            }
        }
        // videos drawn over the picture (the second track): each on its own composition track at its place on the timeline
        var overlayWindows: [OverlayWindow] = []
        var overlayGains: [AVMutableAudioMixInputParameters] = []
        let composeOverlays = includeLayers && !drawsStillLayers
        for ov in project.overlayList where composeOverlays {
            guard let source = videoTracks[ov.clipID] else { continue }
            // in the kept preview the overlay is in parts around deleted footage, as the export has it
            let pieces: [(timeline: CMTimeRange, outputStart: CMTime)] = kept
                ? project.keptPieces(ofTimeline: CMTimeRange(start: ov.timelineStart.cmTime, end: ov.timelineEnd))
                : [(CMTimeRange(start: ov.timelineStart.cmTime, end: ov.timelineEnd), ov.timelineStart.cmTime)]
            for piece in pieces {
                guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                let at = piece.outputStart
                let offset = CMTimeSubtract(piece.timeline.start, ov.timelineStart.cmTime)
                let range = CMTimeRange(start: CMTimeAdd(ov.start.cmTime, offset), duration: piece.timeline.duration)
                guard (try? track.insertTimeRange(range, of: source, at: at)) != nil else { composition.removeTrack(track); continue }
                overlayWindows.append(OverlayWindow(range: CMTimeRange(start: at, duration: range.duration), track: track, overlay: ov, sourceStart: range.start))
                if !ov.isMuted, let sound = audioTracks[ov.clipID], let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                   (try? audioTrack.insertTimeRange(range, of: sound, at: at)) != nil {
                    let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
                    parameters.setVolume(Float(ov.effectiveVolume), at: .zero)
                    overlayGains.append(parameters)
                }
            }
        }
        // the audio track: music and videos' sound, each on its own track at its place
        for clip in project.audioList where includeLayers {
            let source: AVAssetTrack? = clip.clipID.flatMap { audioTracks[$0] } ?? musicTracks[clip.id]
            guard let source else { continue }
            // in the kept preview the sound is in parts around deleted footage, as the export has it
            let pieces: [(timeline: CMTimeRange, outputStart: CMTime)] = kept
                ? project.keptPieces(ofTimeline: CMTimeRange(start: clip.timelineStart.cmTime, end: clip.timelineEnd))
                : [(CMTimeRange(start: clip.timelineStart.cmTime, end: clip.timelineEnd), clip.timelineStart.cmTime)]
            for (k, piece) in pieces.enumerated() {
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                let at = piece.outputStart
                let offset = CMTimeSubtract(piece.timeline.start, clip.timelineStart.cmTime)
                let range = CMTimeRange(start: CMTimeAdd(clip.start.cmTime, offset), duration: piece.timeline.duration)
                guard (try? track.insertTimeRange(range, of: source, at: at)) != nil else { composition.removeTrack(track); continue }
                let parameters = AVMutableAudioMixInputParameters(track: track)
                let level = Float(clip.volume)
                let length = range.duration.seconds
                let fadeIn = k == 0 ? min(clip.fadeIn, length / 2) : 0, fadeOut = k == pieces.count - 1 ? min(clip.fadeOut, length / 2) : 0
                let envelope = project.dialogueGain(for: clip, timeline: piece.timeline, fadeIn: fadeIn, fadeOut: fadeOut)
                    ?? FadeEnvelope.points(fadeIn: fadeIn, fadeOut: fadeOut, duration: length)
                FadeEnvelope.apply(envelope, volume: level, to: parameters, at: at, length: length)
                overlayGains.append(parameters)
            }
        }
        guard (explicit || !overlayWindows.isEmpty || !project.audioList.isEmpty ? composition.duration : cursor) > .zero else { return nil }
        var media = PreviewMedia(asset: composition)
        let parameters = [gain, overlayAudioGain].compactMap { $0 } + overlayGains
        if !parameters.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = parameters
            media.audioMix = mix
        }
        // Captions need the same timeline (including silent gaps), but no player or visual instructions.
        guard forPlayback else { return media }
        // the rotation of the videos shown, read at every build: kept from `load`, it was missing for a video added to an empty
        // edit, and a portrait phone video lay on its side (with a layout below, each cut is placed by its own rotation)
        let reference = referenceClipID ?? project.cuts.first?.clipID
        let transform = layerFraming ? .identity : (reference.flatMap { clipTransforms[$0] } ?? .identity)
        video.preferredTransform = transform
        overlay?.preferredTransform = transform
        if !layerFraming, let layout = previewLayout(composition: composition, track: video, overlay: overlay, dissolves: dissolves.map(\.range), kept: kept, placed: explicit ? placedRanges : nil, overlayWindows: overlayWindows, proxies: proxyCuts) {
            media.layout = layout
        }
        return media
    }

    #if DEBUG
    /// The preview item exactly as playback builds it, for `-mixcheck`.
    func previewItemForCheck(kept: Bool) -> AVPlayerItem? { makeItem(kept: kept) }
    #endif

    /// A one-line description of what a preview item was built from, for the log when one of them fails to load.
    private func signature(of item: AVPlayerItem, kept: Bool) -> String {
        let ranges = (item.videoComposition?.instructions ?? []).map { String(format: "%.3f-%.3f", $0.timeRange.start.seconds, $0.timeRange.end.seconds) }
        let composition = item.asset
        return String(format: "item %@: %.3fs, video %d audio %d, %d instructions [%@], mix %d, render %.0f×%.0f",
                      kept ? "kept" : "full", composition.duration.seconds,
                      composition.tracks(withMediaType: .video).count, composition.tracks(withMediaType: .audio).count,
                      ranges.count, ranges.joined(separator: " "), item.audioMix?.inputParameters.count ?? 0,
                      item.videoComposition?.renderSize.width ?? 0, item.videoComposition?.renderSize.height ?? 0)
    }

    /// One overlay as it sits in a preview composition.
    private struct OverlayWindow {
        var range: CMTimeRange
        var track: AVMutableCompositionTrack
        var overlay: OverlayClip
        var sourceStart: CMTime
    }

    /// When the clips differ in size or rotation, each cut is placed in the first clip's frame the way the export will place it.
    private func previewLayout(composition: AVMutableComposition, track: AVMutableCompositionTrack, overlay: AVMutableCompositionTrack?,
                               dissolves: [CMTimeRange], kept: Bool, placed: [UUID: CMTimeRange]?, overlayWindows: [OverlayWindow], proxies: [UUID: PreviewFile]) -> AVVideoComposition? {
        var shown = project.cuts.filter { !(kept && $0.isDeleted) }
        // explicit placement: in timeline order, with a plain (black) instruction over every empty stretch
        if let placed { shown.sort { CMTimeCompare(placed[$0.id]?.start ?? .zero, placed[$1.id]?.start ?? .zero) < 0 } }
        guard let reference = referenceClipID ?? shown.first?.clipID,
              let refSize = naturalSizes[reference], let refTransform = clipTransforms[reference] else { return nil }
        let differs = shown.contains { cut in
            // A same-size proxy with the same orientation can play directly.
            // Only require the compositor when the actual source geometry changes.
            guard let size = proxies[cut.id]?.size ?? naturalSizes[cut.clipID],
                  let t = proxies[cut.id]?.transform ?? clipTransforms[cut.clipID] else { return false }
            guard t == refTransform else { return true }
            if size == refSize { return false }
            // A full-frame still of the same shape only needs the player's
            // aspect-fit scaling. Avoid an extra compositor for that case.
            let sameShape = size.height > 0 && refSize.height > 0 && size.width * refSize.height == refSize.width * size.height
            return !(sameShape && t.isIdentity && project.clip(cut.clipID)?.isImage == true)
        }
        // a chosen canvas: the preview shows the frame the export will have (every picture placed in it, fit or fill)
        var layoutSize = refSize, layoutTransform = refTransform
        if let spec = outputSpec { layoutSize = spec.size; layoutTransform = .identity }
        let outputFills = outputSpec?.fit == .fill
        let adjusted = shown.contains { project.pictureAdjust(for: $0) != nil }
        guard differs || adjusted || outputSpec != nil || !dissolves.isEmpty || placed != nil || !overlayWindows.isEmpty else { return nil }
        // Scale every destination transform together. Crop rectangles remain in source pixels.
        // The playback composition is never used for export, frame extraction or source timing.
        let display = CGRect(origin: .zero, size: layoutSize).applying(layoutTransform)
        let half = max(display.width, display.height) >= 3840 &&
            display.width.truncatingRemainder(dividingBy: 4) == 0 &&
            display.height.truncatingRemainder(dividingBy: 4) == 0
        let factor: CGFloat = half ? 0.5 : 1
        let previewScale = CGAffineTransform(scaleX: factor, y: factor)
        let previewSize = CGSize(width: display.width * factor, height: display.height * factor)
        func placement(_ cut: Cut) -> CGAffineTransform? {
            let clipID = cut.clipID
            guard let size = proxies[cut.id]?.size ?? naturalSizes[clipID],
                  let t = proxies[cut.id]?.transform ?? clipTransforms[clipID] else { return nil }
            // the layout is expressed in the first clip's stored pixels; the preview renders in display space, so rotate it forward again
            let fill = project.pictureFill(for: cut) ?? outputFills
            return JoinLayout.transform(naturalSize: size, preferredTransform: t, targetNaturalSize: layoutSize, targetTransform: layoutTransform, fill: fill, adjust: project.pictureAdjust(for: cut)).concatenating(layoutTransform).concatenating(previewScale)
        }
        // a cropped clip shows only its kept part, in the preview as in the export
        func crop(_ cut: Cut) -> CGRect? {
            let clipID = cut.clipID
            guard let size = proxies[cut.id]?.size ?? naturalSizes[clipID],
                  let t = proxies[cut.id]?.transform ?? clipTransforms[clipID] else { return nil }
            return JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, adjust: project.pictureAdjust(for: cut))
        }
        var cursor = CMTime.zero
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        for (index, cut) in shown.enumerated() {
            var range = CMTimeRange(start: cursor, duration: cut.timelineDuration)
            if let placed, let own = placed[cut.id] {
                if CMTimeCompare(own.start, cursor) > 0 {
                    let gap = AVMutableVideoCompositionInstruction()
                    gap.timeRange = CMTimeRange(start: cursor, end: own.start)
                    gap.backgroundColor = CGColor(gray: 0, alpha: 1)
                    gap.layerInstructions = []
                    instructions.append(gap)
                }
                range = own
                cursor = own.end
            } else {
                cursor = cursor + cut.timelineDuration
            }
            // a dissolve at the end of this cut splits its instruction: plain part, then the blended part
            let dissolve = dissolves.first { CMTimeCompare($0.end, range.end) == 0 && CMTimeCompare($0.start, range.start) > 0 }
            let plain = dissolve.map { CMTimeRange(start: range.start, end: $0.start) } ?? range
            for (part, blended) in [(plain, false), (dissolve, true)] {
                guard let part, CMTimeCompare(part.duration, .zero) > 0 else { continue }
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                if let t = placement(cut) { layer.setTransform(t, at: part.start) }
                if let kept = crop(cut) { layer.setCropRectangle(kept, at: part.start) }
                var layers: [AVVideoCompositionLayerInstruction] = [layer]
                let style = blended ? (cut.transitionStyle ?? .dissolve) : .dissolve
                if blended, let overlay, let next = shown.dropFirst(index + 1).first(where: { !$0.isDeleted }) {
                    // the same look as the export: this cut on top goes away (fade, push, zoom, wipe) over the next one
                    let under = AVMutableVideoCompositionLayerInstruction(assetTrack: overlay)
                    let placeB = placement(next) ?? .identity
                    under.setTransform(placeB, at: part.start)
                    if let kept = crop(next) { under.setCropRectangle(kept, at: part.start) }
                    TransitionRender.apply(style, a: layer, b: under, placeA: placement(cut) ?? .identity, placeB: placeB,
                                           cropA: crop(cut), naturalA: proxies[cut.id]?.size ?? naturalSizes[cut.clipID] ?? .zero,
                                           size: previewSize, whole: part)
                    layers = [layer, under]
                }
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = part
                instruction.backgroundColor = (style == .fadeWhite ? CGColor(red: 1, green: 1, blue: 1, alpha: 1) : CGColor(gray: 0, alpha: 1))
                instruction.layerInstructions = layers
                instructions.append(instruction)
            }
        }
        if placed != nil || !overlayWindows.isEmpty, CMTimeCompare(cursor, composition.duration) < 0 {      // an empty stretch at the end (or overlay past the base)
            let tail = AVMutableVideoCompositionInstruction()
            tail.timeRange = CMTimeRange(start: cursor, end: composition.duration)
            tail.backgroundColor = CGColor(gray: 0, alpha: 1)
            tail.layerInstructions = []
            instructions.append(tail)
        }
        // overlays: every base instruction is split at the overlay windows, and inside a window the overlay's layer goes on top
        for window in overlayWindows {
            guard let size = naturalSizes[window.overlay.clipID], let t = clipTransforms[window.overlay.clipID] else { continue }
            func place(_ top: AVMutableVideoCompositionLayerInstruction, _ range: CMTimeRange) {
                window.overlay.style.animate(top, range: range, sourceStart: window.sourceStart + (range.start - window.range.start)) { pose in
                    JoinLayout.overlayTransform(naturalSize: size, preferredTransform: t, canvasNaturalSize: layoutSize,
                                                canvasTransform: layoutTransform, style: pose)
                        .concatenating(layoutTransform).concatenating(previewScale)
                }
            }
            var layered: [AVVideoCompositionInstructionProtocol] = []
            for case let base as AVMutableVideoCompositionInstruction in instructions {
                let overlap = base.timeRange.intersection(window.range)
                if overlap.isEmpty { layered.append(base); continue }
                var pieces: [(CMTimeRange, Bool)] = []
                if CMTimeCompare(overlap.start, base.timeRange.start) > 0 { pieces.append((CMTimeRange(start: base.timeRange.start, end: overlap.start), false)) }
                pieces.append((overlap, true))
                if CMTimeCompare(overlap.end, base.timeRange.end) < 0 { pieces.append((CMTimeRange(start: overlap.end, end: base.timeRange.end), false)) }
                for (range, drawsOverlay) in pieces {
                    let part = AVMutableVideoCompositionInstruction()
                    part.timeRange = range
                    part.backgroundColor = CGColor(gray: 0, alpha: 1)
                    var layers = (base.layerInstructions as? [AVVideoCompositionLayerInstruction])?.compactMap { ($0 as? AVMutableVideoCompositionLayerInstruction)?.mutableCopy() as? AVMutableVideoCompositionLayerInstruction } ?? []
                    if drawsOverlay {
                        let top = AVMutableVideoCompositionLayerInstruction(assetTrack: window.track)
                        place(top, range)
                        if let crop = JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, style: window.overlay.style) { top.setCropRectangle(crop, at: range.start) }
                        layers.insert(top, at: 0)
                    }
                    part.layerInstructions = layers
                    layered.append(part)
                }
            }
            instructions = layered
            // An overlay longer than what is left of the picture (a 4 s video dropped at 1.6 s of a 4 s timeline) puts video
            // on a stretch no instruction covers, and a video composition has to cover its own duration. The export lays
            // black under that tail (`editPlan` ends with a gap segment), so the preview draws the same black here.
            // (The overlay preview fails in the simulator for a different reason — `docs/TESTING.md`, "오버레이 미리보기 실패".)
            if let covered = instructions.map(\.timeRange.end).max(), CMTimeCompare(window.range.end, covered) > 0 {
                let tail = AVMutableVideoCompositionInstruction()
                tail.timeRange = CMTimeRange(start: covered, end: window.range.end)
                tail.backgroundColor = CGColor(gray: 0, alpha: 1)
                let top = AVMutableVideoCompositionLayerInstruction(assetTrack: window.track)
                place(top, tail.timeRange)
                if let crop = JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, style: window.overlay.style) { top.setCropRectangle(crop, at: covered) }
                tail.layerInstructions = [top]
                instructions.append(tail)
            }
        }
        let layout = AVMutableVideoComposition()
        // the composition shows the first clip's display orientation, so the render size is the display size
        layout.renderSize = previewSize
        layout.frameDuration = CMTime(value: 1, timescale: 60)
        layout.instructions = instructions
        return layout
    }

    @ObservationIgnored private var itemObservers: [NSKeyValueObservation] = []

    func setPreviewFile(_ file: PreviewFile?, for source: UUID) {
        // A composition stores URLs. PreviewFile deletes its movie on deinit.
        // Detach the playing item before releasing the previous source.
        pause()
        let previous = previewFiles[source]
        previewFiles[source] = file
        withExtendedLifetime(previous) { rebuildItems() }
    }

    func rebuildItems() {
        #if DEBUG
        uiTestPreview = "pending"
        #endif
        ensureTimelapses()
        ensureLooks()
        layerFraming = canFrameOnLayer
        fullItem = makeItem(kept: false)
        keptItem = canSharePreview ? fullItem : makeItem(kept: true)
        observePreviewItems()
        if !isPlaying {
            player.replaceCurrentItem(with: fullItem)
            seekFull(time)
        }
    }

    private var canSharePreview: Bool {
        project.overlayList.isEmpty && project.audioList.isEmpty && !project.hasExplicitPlacement
            && !project.cuts.contains { $0.isDeleted || $0.transitionOut != nil }
    }

    private func observePreviewItems() {
        // a preview that cannot be built says so instead of staying blank — but only the item in the player is on screen,
        // so a failure of the other one (the kept-cuts copy) is logged, not shown: a message about a picture nobody sees
        // is worse than no message at all.
        let watched: [(String, AVPlayerItem?)] = [("full", fullItem), ("kept", keptItem === fullItem ? nil : keptItem)]
        itemObservers = watched.compactMap { name, item in
            item.map { item in
                item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    #if DEBUG
                    if name == "full", item.status == .readyToPlay, CommandLine.arguments.contains("-ui-test") {
                        Task { @MainActor in
                            guard let self, self.fullItem === item else { return }
                            let urls = Set(self.previewFiles.values.map(\.url))
                            let usesProxy = !urls.isEmpty && item.asset.tracks(withMediaType: .video).contains { track in
                                track.segments.contains { segment in
                                    guard let url = (segment as? AVCompositionTrackSegment)?.sourceURL else { return false }
                                    return urls.contains(url)
                                }
                            }
                            self.uiTestPreview = usesProxy ? "proxy" : "original"
                        }
                    }
                    #endif
                    guard item.status == .failed else { return }
                    let message = item.error.map { "\($0.localizedDescription) \(($0 as NSError).code)" } ?? "?"
                    // what was built, and what the player itself says about it: the log is the only way to tell a broken
                    // composition from a picture that simply lost a race (see `signature`)
                    let events = item.errorLog()?.events.map { "\($0.errorStatusCode)/\($0.errorDomain): \($0.errorComment ?? "-")" } ?? []
                    let current = self.map { $0.player.currentItem === item } ?? false
                    NSLog("BOKKI preview failed (\(name)): \(message) \(String(describing: item.error))")
                    let cause = (item.error as NSError?)?.userInfo[NSUnderlyingErrorKey] as? NSError
                    let reason = cause.map { "\($0.domain)/\($0.code)" } ?? "-"
                    AppLog.shared.log("preview failed (\(name)) current=\(current ? "Y" : "N"): \(message) [\(self?.signature(of: item, kept: name == "kept") ?? "-")] cause=\(reason) errorLog: \(events)")
                    Task { @MainActor in
                        guard let self, self.player.currentItem === item else { return }
                        self.flash(tr("The preview couldn't be built: ", "미리보기를 만들지 못했습니다: ") + message)
                    }
                }
            }
        }
    }

    /// Frame-accurate seeks; only the newest request is kept while one is in flight.
    func seekFull(_ t: CMTime) {
        seekTarget = t
        guard !isSeeking else { return }
        chaseSeek()
    }

    private func chaseSeek() {
        guard let target = seekTarget else { return }
        seekTarget = nil
        isSeeking = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.seekTarget != nil { self.chaseSeek() }
            }
        }
    }

    // MARK: - Time and frames

    /// Moves a timeline position onto the nearest frame boundary of the cut it falls in.
    func snapped(_ t: CMTime) -> CMTime {
        let t = t.clamped(.zero, duration)
        guard t < duration, let loc = playheadIndex.location(atTimeline: t) else { return t }
        let cut = project.cuts[loc.index]
        guard let grid = grids[cut.clipID] else { return t }
        var source = grid.nearest(loc.sourceTime)
        if source >= cut.end.cmTime { source = grid.floor(cut.end.cmTime - CMTime(value: 1, timescale: cut.end.timescale)) }
        if source < cut.start.cmTime { source = cut.start.cmTime }
        return playheadIndex.timelineTime(cutIndex: loc.index, sourceTime: source)
    }

    func scrub(to t: CMTime) {
        if isPlaying { pause() }
        time = snapped(t)
        // the playhead sticks to the end of any segment (clip, overlay, sound, subtitle)
        let reach = snapReach
        if let point = nearestSnap(to: t.seconds),
           abs(point - t.seconds) <= reach || (lastSnap == point && abs(point - t.seconds) <= reach * Self.releaseFactor) {
            // the buzz comes once when the playhead takes hold of a point; it holds the point until the finger is well away
            if lastSnap != point { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            lastSnap = point
            time = CMTime(seconds: point, preferredTimescale: 600).clamped(.zero, duration)
        } else {
            lastSnap = nil
        }
        // the compressed timeline has no room for deleted footage: a snap must not park the playhead inside one
        keepPlayheadInKept()
        seekFull(time)
    }

    func stepFrame(_ delta: Int) {
        if isPlaying { pause() }
        guard let loc = playheadIndex.location(atTimeline: time) else { return }
        let cut = project.cuts[loc.index]
        guard let grid = grids[cut.clipID], !grid.times.isEmpty else { return }
        var lo = 0, hi = grid.times.count
        while lo < hi { let mid = (lo + hi) / 2; if grid.times[mid] < loc.sourceTime { lo = mid + 1 } else { hi = mid } }
        let i = max(0, min(grid.times.count - 1, lo + delta))
        let target = project.timelineTime(cutIndex: loc.index, sourceTime: grid.times[i])
        time = snapped(target)
        seekFull(time)
    }

    /// The width the whole timeline is fitted to, and whether the person has zoomed by hand since (then fitting stays out of the way).
    @ObservationIgnored private var fitWidth: CGFloat?
    @ObservationIgnored private var userZoomed = false

    func fit(width: CGFloat) {
        fitWidth = width
        userZoomed = false
        // the fit is to the drawn timeline: what plays, when the deleted cuts are closed up
        let seconds = max(timelineMapping.displayDuration, 0.1)
        pointsPerSecond = min(max(Double(width) / seconds, 8), 900)
    }

    /// Fits again once the length is known (the first fit can run before the videos have loaded, when the timeline is still empty
    /// and would be fitted to a fraction of a second, which is extremely zoomed in). Does nothing after a manual zoom.
    func refitIfNotZoomed() {
        guard !userZoomed, let width = fitWidth, duration.seconds > 0 else { return }
        pointsPerSecond = min(max(Double(width) / max(timelineMapping.displayDuration, 0.1), 8), 900)
    }

    func zoom(to pps: Double) { userZoomed = true; pointsPerSecond = min(max(pps, 8), 900) }

    // MARK: - Playback

    func togglePlay() { isPlaying ? pause() : play() }

    // Simple removal-only changes can reuse the composition's track segments.
    // Remove whole holes backwards so later edits never move earlier ranges.
    // Timed instructions, volume ramps and mixed layers need the normal builder.
    private func trimmedPlaybackItem() -> AVPlayerItem? {
        guard let fullItem, fullItem.videoComposition == nil,
              project.overlayList.isEmpty, project.audioList.isEmpty, !project.hasExplicitPlacement,
              project.cuts.allSatisfy({ $0.speed == 1 && $0.transitionOut == nil &&
                  $0.timelapse == nil && $0.look == nil && $0.effectiveVolume == 1 &&
                  $0.fadeIn == 0 && $0.fadeOut == 0 }),
              let source = fullItem.asset as? AVComposition,
              source.duration == baseTimelineDuration else { return nil }
        let ranges = keptRanges
        guard !ranges.isEmpty, ranges.count <= 16,
              let copy = source.mutableCopy() as? AVMutableComposition else { return nil }
        var end = source.duration
        for range in ranges.reversed() {
            if range.end < end { copy.removeTimeRange(CMTimeRange(start: range.end, end: end)) }
            end = range.start
        }
        if end > .zero { copy.removeTimeRange(CMTimeRange(start: .zero, end: end)) }
        guard copy.duration == project.keptDuration else { return nil }
        let item = AVPlayerItem(asset: copy)
        item.audioTimePitchAlgorithm = .spectral
        return item
    }

    func play() {
        if keptItem?.status == .failed { rebuildItems() }
        if keptItem == nil, project.hasKeptCuts {
            keptItem = trimmedPlaybackItem() ?? makeItem(kept: true)
            observePreviewItems()
        }
        guard project.hasKeptCuts, let kept = keptItem else { flash(tr("No cuts to play", "재생할 컷이 없습니다")); return }
        let start = nextPlayableTime(from: time) ?? keptRanges.first?.start ?? .zero
        time = snapped(start)
        isStartingPlayback = true
        isPlaying = true
        seekTarget = nil
        if player.currentItem !== kept { player.replaceCurrentItem(with: kept) }
        player.seek(to: project.keptTime(forTimeline: time), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.isStartingPlayback = false
                self.player.play()
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        let keptTime = player.currentTime()
        player.pause()
        isPlaying = false
        isStartingPlayback = false
        time = snapped(playbackIndex.timelineTime(forKept: keptTime))
        if player.currentItem !== fullItem { player.replaceCurrentItem(with: fullItem) }
        seekFull(time)
    }

    private func playbackReachedEnd() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        isStartingPlayback = false
        time = project.keptTimelineRanges().last?.end ?? duration
        if player.currentItem !== fullItem { player.replaceCurrentItem(with: fullItem) }
        seekFull(snapped(time))
    }

    // MARK: - Editing

    /// Cuts at the playhead: the selected layer only, or (nothing selected) the base cut and every overlay, sound and subtitle under it.
    /// Whether the selected cut's clip fills the chosen canvas (cropped) rather than fitting it (black bars).
    var targetClipFills: Bool? {
        guard let cut = targetCut else { return nil }
        return project.pictureFill(for: cut) ?? (outputSpec?.fit == .fill)
    }

    func toggleTargetClipFill() {
        guard let id = targetCut?.id, let current = targetClipFills else { return }
        let adjust = targetClipAdjust
        liveEdit { $0.setFrame(cutID: id, adjust: adjust, fill: !current) }
    }

    var targetClipAdjust: ClipAdjust {
        targetCut.flatMap { project.pictureAdjust(for: $0) } ?? ClipAdjust()
    }

    func setTargetClipAdjust(_ adjust: ClipAdjust) {
        guard let id = targetCut?.id, adjust != targetClipAdjust else { return }
        perform { $0.setFrame(cutID: id, adjust: adjust) }
    }

    /// Whether the cut boundary at the playhead can be joined (both sides are the same file, in one run).
    var canJoinAtPlayhead: Bool {
        guard let k = project.boundary(nearTimeline: time, tolerance: max(snapReach, 0.25)) else { return false }
        return project.canJoin(boundary: k)
    }

    /// Joins the two cuts at the playhead when they are the same file in one run (the join undoes a split).
    func joinAtPlayhead() {
        guard let k = project.boundary(nearTimeline: time, tolerance: max(snapReach, 0.25)) else {
            flash(tr("Put the playhead on a cut boundary to join", "재생 헤드를 컷 경계에 놓아야 합칠 수 있습니다"))
            return
        }
        guard project.canJoin(boundary: k) else {
            flash(tr("These cuts are not the same file in one run, so they can't be joined", "같은 파일의 이어진 컷이 아니라서 합칠 수 없습니다"))
            return
        }
        guard perform({ p in try p.joinWithNext(cutID: p.cuts[k].id) }) else { return }
        EditorAnalytics.feature("join", "apply")
        flash(tr("Joined the cuts", "컷을 합쳤습니다"))
    }

    func split() {
        guard page == .cuts || selectedLayer != nil else { return }
        let at = time
        let snap: (ClipRef, CMTime) -> CMTime = { clip, t in self.grids[clip.id]?.nearest(t) ?? t }
        if let layer = selectedLayer {
            perform { p in
                switch layer.kind {
                case .overlay: try p.splitOverlay(overlayID: layer.id, atTimeline: at)
                case .audio: try p.splitAudio(audioID: layer.id, atTimeline: at)
                case .subtitle: try p.splitSubtitle(id: layer.id, atTimeline: at)
                }
            }
            return
        }
        let didSplit = perform { p in
            // A page-one split changes only the filmstrip. Attached tracks
            // split later only if the source pieces actually move apart.
            try p.split(atTimeline: at, snap: snap)
        }
        if didSplit { EditorAnalytics.feature("cut", "split") }
        if let loc = playheadIndex.location(atTimeline: time) { selectedCutID = project.cuts[loc.index].id }
    }

    /// Moves the playhead to the start of the previous / next cut (the « and » buttons).
    func jumpCut(_ direction: Int) {
        if isPlaying { pause() }
        // every segment boundary: clips, overlays, pictures, sound, subtitles
        let starts = Array(Set(project.snapPoints().map { ($0 * 600).rounded() / 600 })).sorted()
        let now = time.seconds
        let target: Double? = direction < 0 ? starts.last(where: { $0 < now - 0.05 }) ?? (now > 0.05 ? 0 : nil) : starts.first(where: { $0 > now + 0.05 }) ?? (now < duration.seconds - 0.05 ? duration.seconds : nil)
        guard let target else { return }
        time = CMTime(seconds: target, preferredTimescale: 600).clamped(.zero, duration)
        keepPlayheadInKept()
        seekFull(time)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Sets speed, volume and mute of the selected (or playhead) cut as one undo step.
    /// The clip panel's settings for the target cut, or its whole curve-speed run. `curve` nil with a run selected takes
    /// the curve off (the run becomes one cut at `speed`); `keepCurve` leaves a curve as it is (the Debug presets).
    func adjustTarget(speed: Double, curve: [SpeedPoint]? = nil, keepCurve: Bool = false, volume: Double, muted: Bool,
                      fadeIn: Double? = nil, fadeOut: Double? = nil) {
        guard let id = targetCut?.id, let run = project.speedGroupRange(ofCut: id) else { return }
        let grids = self.grids
        let keepSelection = selectedCutID != nil
        var first = id
        liveEdit { p in
            first = try p.setClipSettings(speed: speed, curve: keepCurve ? p.speedCurve(ofCut: id) : curve, volume: volume, muted: muted,
                                          fadeIn: fadeIn ?? p.cuts[run.lowerBound].fadeIn, fadeOut: fadeOut ?? p.cuts[run.upperBound].fadeOut,
                                          cutID: id, snap: { grids[$0.id]?.nearest($1) ?? $1 })
        }
        // a rebuilt curve gives its pieces new ids: keep the run selected through its first piece
        if keepSelection, !project.cuts.contains(where: { $0.id == selectedCutID }) { selectedCutID = first }
    }

    /// The curve of the target cut's run, nil for a constant-speed cut.
    var targetSpeedCurve: [SpeedPoint]? { targetCut.flatMap { project.speedCurve(ofCut: $0.id) } }

    /// One undo step that puts every clip back to its full, untouched length.
    func revertToOriginal() {
        selectedCutID = nil
        perform { $0.resetToOriginal() }
        flash(tr("Back to the original cuts", "원본 상태로 되돌렸습니다"))
    }

    // MARK: - Speed lane

    /// The speeds the lane snaps to, slowest to fastest.
    static let speedSteps: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16]
    @ObservationIgnored private var speedDrag: (cutID: UUID, startStep: Int)?
    /// Shown next to the finger while a speed is being dragged.
    var speedDragLabel: String?

    /// A vertical drag on the speed lane starts over the cut at timeline position `t`.
    func speedDragBegan(atTimeline t: CMTime) {
        guard let loc = playheadIndex.location(atTimeline: t.clamped(.zero, duration)) else { return }
        let cut = project.cuts[loc.index]
        guard !cut.isDeleted, cut.timelapse == nil else { return }
        if isPlaying { pause() }
        selectedCutID = cut.id
        let step = Self.speedSteps.firstIndex(of: cut.speed) ?? Self.speedSteps.indices.min { abs(Self.speedSteps[$0] - cut.speed) < abs(Self.speedSteps[$1] - cut.speed) }!
        speedDrag = (cut.id, step)
        speedDragLabel = Self.speedLabel(cut.speed)
    }

    /// `dy` points moved since the drag began (up = faster): one step every 18 points.
    func speedDragMoved(dy: Double) {
        guard let drag = speedDrag else { return }
        let step = min(max(drag.startStep - Int((dy / 18).rounded()), 0), Self.speedSteps.count - 1)
        let speed = Self.speedSteps[step]
        var copy = project
        guard (try? copy.setSpeed(speed, cutID: drag.cutID)) != nil else { return }
        previewProject = copy
        speedDragLabel = Self.speedLabel(speed)
    }

    func speedDragEnded() {
        defer { speedDrag = nil; speedDragLabel = nil; previewProject = nil }
        guard let drag = speedDrag, let preview = previewProject,
              let speed = preview.cuts.first(where: { $0.id == drag.cutID })?.speed,
              speed != project.cuts.first(where: { $0.id == drag.cutID })?.speed else { return }
        perform { try $0.setSpeed(speed, cutID: drag.cutID) }
    }

    static func speedLabel(_ speed: Double) -> String { String(format: speed == speed.rounded() ? "%.0f×" : "%.2g×", speed) }

    /// Sets the transition after a cut (nil seconds: none), or at every boundary that can take one (`everywhere`).
    /// One undo step either way.
    func setTransition(_ style: TransitionStyle, seconds: Double?, afterCutID id: UUID, everywhere: Bool) {
        let ids = everywhere ? dissolveSpots.map(\.cutID) : [id]
        let done = perform { p in
            for cut in ids {
                try p.setTransition(seconds, afterCutID: cut)
                try p.setTransitionStyle(style, afterCutID: cut)
            }
        }
        if done { EditorAnalytics.feature("transition", seconds == nil ? "remove" : "add", seconds == nil ? [:] : ["transition_kind": style.rawValue]) }
        if everywhere { flash(tr("Transition set at \(ids.count) cuts", "\(ids.count)곳에 전환을 넣었습니다")) }
    }

    /// Where a dissolve can go: the timeline position of each eligible boundary (the middle of a deleted gap when
    /// one lies between the two cuts), with the cut it belongs to and its current length.
    struct DissolveSpot: Identifiable { let id: UUID; let cutID: UUID; let seconds: Double; let active: Double?; var style: TransitionStyle? = nil }
    var dissolveSpots: [DissolveSpot] {
        let p = displayProject
        let stable = previewProject == nil
        if stable, let cachedSpots { return cachedSpots }
        let starts = stable ? timelineStarts : p.timelineStarts()
        var spots: [DissolveSpot] = []
        for i in p.cuts.indices where p.canDissolve(afterCutAt: i) {
            guard let next = p.nextKeptIndex(after: i) else { continue }
            // the pieces of one curve-speed run are one clip on screen: no transition between them
            if let group = p.cuts[i].speedGroup, p.cuts[next].speedGroup == group { continue }
            let from = starts[i].seconds + p.cuts[i].timelineDuration.seconds, to = starts[next].seconds
            spots.append(DissolveSpot(id: p.cuts[i].id, cutID: p.cuts[i].id, seconds: (from + to) / 2, active: p.cuts[i].transitionOut, style: p.cuts[i].transitionStyle))
        }
        if stable { cachedSpots = spots }
        return spots
    }

    /// Keep each removed side independent, even when another deleted piece touches it.
    var canRemoveSide: Bool {
        guard let cut = targetCut, !cut.isDeleted, cut.speedGroup == nil, cut.timelapse == nil,
              let hit = playheadIndex.location(atTimeline: time), project.cuts[hit.index].id == cut.id,
              let frame = grids[cut.clipID]?.nearest(hit.sourceTime) else { return false }
        return frame > cut.start.cmTime && frame < cut.end.cmTime
    }

    func removeSide(before: Bool) {
        guard canRemoveSide, let cut = targetCut, let grid = grids[cut.clipID] else { return }
        let at = time
        var removed: UUID?
        guard perform({ edit in
            let parts = try edit.split(atTimeline: at) { _, source in grid.nearest(source) }
            let id = before ? parts.left : parts.right
            try edit.setDeleted(true, cutID: id)
            removed = id
        }) else { return }
        selectedCutID = removed
        flash(tr("Tap Review to check the removed part.", "‘보고 복원’에서 지운 부분을 확인하세요."))
    }

    func toggleDeleteOfTarget() {
        guard page == .cuts else { return }
        guard let cut = targetCut else { return }
        selectedCutID = cut.id
        let deleting = !cut.isDeleted
        guard perform({ try $0.setDeleted(deleting, cutID: cut.id) }) else { return }
        if deleting { EditorAnalytics.feature("cut", "delete") }
        flash(deleting ? tr("Cut deleted. Tap Review to choose what to keep.", "지웠어요. ‘보고 복원’에서 필요한 부분만 살릴 수 있어요") : tr("Cut restored", "컷을 복원했습니다"))
    }

    /// Whether the cut the tools act on can be copied (`EditProject.canDuplicate`).
    var canDuplicateTarget: Bool { targetCut.map { project.canDuplicate(cutID: $0.id) } ?? false }

    /// Puts a copy of the target cut right after it, selects the copy and moves the playhead to its start.
    func duplicateTargetCut() {
        guard page == .cuts else { return }
        guard let cut = targetCut else { return }
        var copyID: UUID?
        guard perform({ copyID = try $0.duplicateCut(cutID: cut.id) }), let copyID,
              let index = project.cuts.firstIndex(where: { $0.id == copyID }) else { return }
        selectedCutID = copyID
        time = snapped(project.timelineStart(ofCutAt: index))
        seekFull(time)
        flash(tr("Cut duplicated", "컷을 복제했습니다"))
    }

    /// A split clip stays available until its last visible cut is removed.
    /// Compute this once per edit, independent of the playhead and tile count.
    @ObservationIgnored private var cachedClips: (order: [UUID], kept: Set<UUID>, removed: Int)?
    var stripClips: (order: [UUID], kept: Set<UUID>, removed: Int) {
        let snapshot = project
        if let cachedClips { return cachedClips }
        var seen = Set<UUID>(), kept = Set<UUID>(), order: [UUID] = []
        var removed = 0
        for cut in snapshot.cuts {
            if cut.isDeleted { removed += 1 }
            if seen.insert(cut.clipID).inserted { order.append(cut.clipID) }
            if !cut.isDeleted { kept.insert(cut.clipID) }
        }
        cachedClips = (order, kept, removed)
        return (order, kept, removed)
    }
    var clipOrder: [UUID] { stripClips.order }

    /// Swipe paging in the preview: the next (+1) or previous (-1) video. The timeline follows because its playhead moves.
    /// Returns false when there is no such video.
    @discardableResult
    func stepClip(_ delta: Int) -> Bool {
        let order = clipOrder
        guard order.count > 1, let current = cutAtPlayhead?.clipID, let index = order.firstIndex(of: current) else { return false }
        let target = index + delta
        guard order.indices.contains(target) else { return false }
        // A swipe pages through footage. Selecting a cut here would turn the next swipe into a pan.
        jumpToClip(order[target], selectCut: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }

    /// Moves the playhead to the start of a video's first cut (tapping its tile in the clip strip).
    func jumpToClip(_ id: UUID, selectCut: Bool = true) {
        guard let index = project.cuts.firstIndex(where: { $0.clipID == id }) else { return }
        if isPlaying { pause() }
        clearSelection()
        if selectCut && page == .cuts { selectedCutID = project.cuts[index].id }
        time = snapped(project.timelineStart(ofCutAt: index))
        seekFull(time)
    }

    func selectCut(atTimeline t: CMTime) {
        guard page == .cuts else { clearSelection(); scrub(to: t); return }
        tappedEmpty = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedSubtitleID = nil
        let at = t.clamped(.zero, duration)
        // a tap on an empty stretch selects it (to be deleted)
        if playheadIndex.location(atTimeline: at) == nil, let gap = project.gap(atTimeline: at) {
            let id = project.cuts[gap.cutIndex].id
            selectedGapCutID = (selectedGapCutID == id) ? nil : id
            selectedCutID = nil
            return
        }
        guard let loc = playheadIndex.location(atTimeline: at) else { return }
        let id = project.cuts[loc.index].id
        selectedGapCutID = nil
        selectedCutID = (selectedCutID == id) ? nil : id
        if selectedCutID != nil {
            hint("reorder", tr("Tap a trim handle, then drag it to trim. Hold the cut to move it. Drag the speed row up or down to change its speed.", "길이 조절 핸들을 탭한 뒤 끌면 길이가 바뀝니다. 컷을 길게 누르면 옮길 수 있고, 속도 줄을 위아래로 끌면 속도가 바뀝니다."))
        }
    }

    /// Adds an empty stretch (black, silent) of `seconds` at the playhead; what follows moves later.
    func addGap(seconds: Double) {
        let length = CMTime(seconds: seconds, preferredTimescale: 600)
        var newID: UUID?
        perform { p in newID = try p.insertGap(atTimeline: time, length: length, snap: { c, t in self.grids[c.id]?.nearest(t) ?? t }) }
        if let newID { selectedGapCutID = newID; selectedCutID = nil; flash(tr("Added \(String(format: "%.1f", seconds)) s of empty space", "빈 구간 \(String(format: "%.1f", seconds))초를 추가했습니다")) }
    }

    /// Closes the selected empty stretch.
    func removeSelectedGap() {
        guard let id = selectedGapCutID else { return }
        guard perform({ try $0.removeGap(beforeCutID: id) }) else { return }
        selectedGapCutID = nil
        flash(tr("Empty space removed", "빈 구간을 삭제했습니다"))
    }

    /// Moves a whole video (all its cuts) before another video, or to the end.
    func moveClip(_ clipID: UUID, before target: UUID?) {
        perform { try $0.moveClipCuts(clipID: clipID, before: target) }
    }

    func undo() {
        guard canUndo, let previous = undoStack.popLast() else { return }
        redoStack.append(project, page: page)
        apply(previous)
        EditorAnalytics.feature("undo", "undo")
    }

    func redo() {
        guard canRedo, let next = redoStack.popLast() else { return }
        undoStack.append(project, page: page)
        apply(next)
        EditorAnalytics.feature("undo", "redo")
    }

    /// Makes one undoable edit. Returns false (after showing why) when the edit threw and nothing changed, so a
    /// caller never carries on with ids from the discarded copy.
    @discardableResult
    func perform(rebuild: Bool = true, followLayers: Bool = true, _ edit: (inout EditProject) throws -> Void) -> Bool {
        var copy = project
        do { try edit(&copy) } catch {
            flash(error.localizedDescription, error: true)
            return false
        }
        guard allowsEdit(copy) else { return false }
        if followLayers { copy.followSourceLayers(from: project) }
        // a properties sheet is open: its visit becomes one undo step when it closes, so an edit made meanwhile
        // (a drag on the preview) joins that visit instead of stacking under the sheet's snapshot
        if sheetSnapshot != nil {
            apply(copy, rebuild: rebuild)
            return true
        }
        undoStack.append(project, page: page)
        redoStack.removeAll()
        apply(copy, rebuild: rebuild)
        return true
    }

    /// Applies a project change that already has its undo entry.
    func commit(_ newProject: EditProject) {
        guard allowsEdit(newProject) else { return }
        var next = newProject
        next.followSourceLayers(from: project)
        apply(next)
    }

    // With plain cuts the full strip includes the deleted footage. Changing
    // visibility only affects the kept playback item, not its source tracks.
    private func keepsFullPreview(_ next: EditProject) -> Bool {
        let project = self.project
        guard let fullItem, fullItem.status == .readyToPlay, player.currentItem === fullItem,
              project.cuts.count == next.cuts.count, project.overlayList.isEmpty,
              project.audioList.isEmpty, !project.hasExplicitPlacement,
              let reference = referenceClipID else { return false }
        var comparable = next
        comparable.modifiedAt = project.modifiedAt
        comparable.playhead = project.playhead
        var changed = false
        for i in project.cuts.indices {
            let cut = project.cuts[i]
            guard cut.transitionOut == nil, cut.look == nil, cut.timelapse == nil else { return false }
            if cut.isDeleted != comparable.cuts[i].isDeleted {
                comparable.cuts[i].isDeleted = cut.isDeleted
                changed = true
            }
        }
        return changed && comparable == project && next.cuts.contains { !$0.isDeleted && $0.clipID == reference }
    }

    @ObservationIgnored private lazy var editFeedback = UIImpactFeedbackGenerator(style: .light)

    private func apply(_ newProject: EditProject, rebuild: Bool = true, haptic: Bool = true) {
        // every change (an edit, undo, redo) stops playback: the playing item is only replaced while paused, and an
        // old item playing under a new project maps its time through the wrong cuts
        if isPlaying { pause() }
        let wasEmpty = project.clips.isEmpty
        // the frame is the edit's setting, not a step: an undo does not take it back (the sheet's pickers would disagree)
        var newProject = newProject
        newProject.output = project.output
        // A split gives the right half a new ID but it still reads the same
        // file. Keep the preview audible immediately, including after undo.
        if newProject.audioClips != project.audioClips {
            for piece in newProject.audioList where musicTracks[piece.id] == nil {
                guard let file = piece.fileName,
                      let source = project.audioList.first(where: { $0.fileName == file && musicTracks[$0.id] != nil }) else { continue }
                musicTracks[piece.id] = musicTracks[source.id]
                musicAssets[piece.id] = musicAssets[source.id]
            }
        }
        let reuseFull = rebuild && keepsFullPreview(newProject)
        let previousReference = reuseFull ? referenceClipID : nil
        let previousTime = time
        let previousBase = cachedBaseDuration
        let previousStrip = cachedStrip
        let previousStarts = cachedStarts
        let previousIndex = cachedIndex
        let previousDuration = cachedDuration
        let previousMapping = cachedMapping
        let previousSnap = cachedScrubIndex
        if project.id != newProject.id {
            recognizedCaptions = []
            sceneNotes = [:]
        } else if !recognizedCaptions.isEmpty && (project.cuts.count != newProject.cuts.count ||
            zip(project.cuts, newProject.cuts).contains(where: { a, b in
                a.id != b.id || a.clipID != b.clipID || a.start != b.start || a.end != b.end ||
                a.speed != b.speed || a.timelapse != b.timelapse || a.gapBefore != b.gapBefore
            })) {
            // Keep local speech drafts separate from user-authored captions.
            var before = project, after = newProject
            before.audioClips = nil
            before.overlays = nil
            before.subtitles = recognizedCaptions
            after.audioClips = nil
            after.overlays = nil
            after.subtitles = recognizedCaptions
            after.followSourceLayers(from: before)
            recognizedCaptions = after.subtitleList.sorted { $0.start < $1.start }
            let previous = sceneNotes
            var firstCue = 0
            var lastStart = CMTime.zero
            var notes = [UUID: String]()
            let starts = newProject.timelineStarts()
            for (i, cut) in newProject.cuts.enumerated() {
                if let text = previous[cut.id] { notes[cut.id] = text; continue }
                let end = starts[i] + cut.timelineDuration
                if starts[i] < lastStart { firstCue = 0 }
                lastStart = starts[i]
                while firstCue < recognizedCaptions.count && recognizedCaptions[firstCue].end.cmTime <= starts[i] {
                    firstCue += 1
                }
                let text = recognizedCaptions[firstCue...].prefix { $0.start.cmTime < end }
                    .filter { $0.end.cmTime > starts[i] }.map(\.text).joined(separator: " ")
                if !text.isEmpty { notes[cut.id] = text }
            }
            sceneNotes = notes
        }
        // Keep one all-visible clock only across verified visibility-only
        // edits. Undo and explicit restoration can return to it in one step.
        let intact = reuseFull && stripClips.removed == 0 ? cachedPlayback : intactPlayback
        project = newProject
        if reuseFull {
            intactPlayback = intact
            if stripClips.removed == 0 { cachedPlayback = intact }
            cachedStarts = previousStarts
            cachedStrip = previousStrip
            cachedBaseDuration = previousBase
            plainVisibilityEdit = true
            // Plain visibility changes preserve source offsets. Anchored
            // captions and compressed display ranges can still change.
            cachedIndex = previousIndex
            if newProject.subtitleList.isEmpty {
                cachedDuration = previousDuration
                cachedScrubIndex = previousSnap
                if previousMapping?.compressed == false { cachedMapping = previousMapping }
            }
        }
        // the app starts on an empty editor, fitted to an empty timeline (the most zoomed in): whatever puts the
        // first videos in (the + flows, the samples, an undo) fits it again, or the timeline opens on a tenth of a second
        if wasEmpty && !project.clips.isEmpty { refitIfNotZoomed() }
        hasUnsavedChanges = true
        scheduleAutosave()
        scheduleKinds()
        // a selection whose piece is gone (deleted, or undone away) would leave its tool row acting on nothing
        if let id = selectedCutID, !project.cuts.contains(where: { $0.id == id }) { selectedCutID = nil }
        if let id = selectedGapCutID, !project.cuts.contains(where: { $0.id == id && $0.gapBefore != nil }) { selectedGapCutID = nil }
        if let id = selectedOverlayID, !project.overlayList.contains(where: { $0.id == id }) { selectedOverlayID = nil }
        if let id = selectedAudioID, !project.audioList.contains(where: { $0.id == id }) { selectedAudioID = nil }
        if let id = selectedSubtitleID, !project.subtitleList.contains(where: { $0.id == id }) { selectedSubtitleID = nil }
        let aligned = snapped(time)
        if aligned != time { time = aligned }
        // a cut deleted under the playhead leaves it in footage the compressed timeline does not show
        keepPlayheadInKept()
        if reuseFull && referenceClipID == previousReference {
            let wasSeparate = keptItem != nil && keptItem !== fullItem
            keptItem = canSharePreview ? fullItem : nil
            if wasSeparate { observePreviewItems() }
            if time != previousTime { seekFull(time) }
        } else if rebuild {
            rebuildItems()
        }
        if haptic { editFeedback.impactOccurred() }
    }

    // MARK: - Properties sheets: changes show as they are made

    /// The project as it was when a properties sheet opened: Cancel puts it back, Done turns the whole visit into one undo step.
    @ObservationIgnored private var sheetSnapshot: EditProject?

    func beginSheetEdit() {
        if isPlaying { pause() }
        if sheetSnapshot == nil { sheetSnapshot = project }
    }

    /// A change made in an open sheet: applied at once, with no undo entry of its own.
    func liveEdit(rebuild: Bool = true, _ edit: (inout EditProject) throws -> Void) {
        guard sheetSnapshot != nil else { perform(edit); return }
        var copy = project
        do { try edit(&copy) } catch { flash(error.localizedDescription, error: true); return }
        guard copy != project, allowsEdit(copy) else { return }
        copy.followSourceLayers(from: project)
        apply(copy, rebuild: rebuild, haptic: false)
    }

    func endSheetEdit(keep: Bool) {
        guard let snapshot = sheetSnapshot else { return }
        sheetSnapshot = nil
        guard snapshot != project else { return }
        if keep {
            undoStack.append(snapshot, page: page)
            redoStack.removeAll()
            hasUnsavedChanges = true
            scheduleAutosave()
        } else {
            apply(snapshot)
        }
    }

    /// Set when a lane piece is double tapped: the view opens that piece's properties (overlay, subtitle or sound).
    var propertiesRequest: LaneKind?

    func flash(_ text: String, error: Bool = false) {
        toast = text
        lastSaid = text
        toastIsError = error
        AppLog.shared.log("message: \(text)")
        if error { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: error ? 3_500_000_000 : 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    /// Hints shown once each, at the moment the gesture becomes useful (long press to reorder, swipe the preview, the Insert menu).
    private static let hintsKey = "shownHints"
    func hint(_ key: String, _ text: String) {
        var shown = UserDefaults.standard.stringArray(forKey: Self.hintsKey) ?? []
        guard UserDefaults.standard.object(forKey: "BOKKI.showHints") as? Bool != false, !shown.contains(key), !CommandLine.arguments.contains("-ui-test") else { return }
        shown.append(key)
        UserDefaults.standard.set(shown, forKey: Self.hintsKey)
        flash(text)
    }

    // MARK: - What the export will copy and what it will re-encode

    /// Per kept cut: copied as is, copied with the start re-encoded, sound re-encoded, or re-encoded whole. Computed a moment
    /// after each edit from the same planner the export uses, so the timeline shows what will happen before it does.
    private(set) var cutKinds: [UUID: CutExporter.SegmentKind] = [:]
    @ObservationIgnored private var kindsTask: Task<Void, Never>?

    private func scheduleKinds() {
        kindsTask?.cancel()
        kindsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { await self?.refreshKinds() }
        }
    }

    /// Match the source keys built by editPlanWithMap. Rendered transitions and effects have
    /// different URLs, so the planner will read those files even if the clip ID is unchanged.
    var previewGrids: [SourceRef: FrameGrid] {
        var known: [SourceRef: FrameGrid] = [:]
        for cut in project.cuts {
            guard let clip = project.clip(cut.clipID), let video = videos[clip.id], let grid = grids[clip.id] else { continue }
            var source = SourceRef(id: clip.assetIdentifier, url: video.url)
            source.fill = project.pictureFill(for: cut)
            source.adjust = project.pictureAdjust(for: cut)
            known[source] = grid
        }
        return known
    }

    private func refreshKinds() async {
        guard project.hasKeptCuts, project.clips.allSatisfy({ videos[$0.id] != nil && grids[$0.id] != nil }) else { cutKinds = [:]; return }
        let measured = project
        // The first kept cut may be a photo, a smaller movie or in another
        // orientation. Re-evaluate the encoder's reference after edits.
        if referenceCuts != project.cuts && (hasMixedFrames || referenceSize != referenceClipID.flatMap({ displaySize(of: $0) })) {
            await refreshOutput()
            guard !Task.isCancelled, measured == project else { return }
        }
        do {
            let (plan, segmentOfCut) = try project.editPlanWithMap(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportJoinFade)
            let known = previewGrids
            let kinds = try await CutExporter.segmentKinds(plan: plan, options: await options(for: plan), grids: known)
            // an edit landed while this ran: its own refresh follows, and these kinds belong to the old cut list
            guard !Task.isCancelled, measured == project else { return }
            var result: [UUID: CutExporter.SegmentKind] = [:]
            for (index, cut) in project.cuts.enumerated() {
                guard let segment = segmentOfCut[index], kinds.indices.contains(segment) else { continue }
                var kind = kinds[segment]
                // a dissolve re-encodes a short stretch of this cut even when the rest is copied
                if case .exact = kind, cut.transitionOut != nil, project.canDissolve(afterCutAt: index) {
                    kind = .partial(seconds: project.dissolveLength(afterCutAt: index).seconds)
                }
                // a filter or a timelapse is made into a new clip: the whole cut is re-encoded, whatever the copy plan says
                if cut.look != nil || cut.timelapse != nil { kind = .render }
                result[cut.id] = kind
            }
            cutKinds = result
        } catch {
            cutKinds = [:]
        }
    }

    // MARK: - Export care (awake, background time, notification, estimates)

    /// When the running export started, and about how big the file will be (the kept footage at its own bit rates).
    var exportStartedAt: Date?
    var estimatedExportBytes: Int64 = 0
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// Counts export runs (see `export()`).
    @ObservationIgnored var exportRun = 0

    func estimateExportBytes(spec: OutputSpec? = nil) -> Int64 {
        let kept = project.cuts.filter { !$0.isDeleted }
        var bits = kept.reduce(0.0) { sum, cut in sum + cut.timelineDuration.seconds * (clipInfo[cut.clipID]?.bitsPerSecond ?? 0) }
        if let spec {
            // a chosen canvas or preset sets the bit rate by picture size (see VideoEncoderConfig)
            let seconds = kept.reduce(0.0) { $0 + $1.timelineDuration.seconds }
            let pixels = Double(spec.width * spec.height)
            if let bpp = spec.bitsPerPixel { bits = seconds * pixels * 30 * bpp }
            else if let reference = referenceSize, reference.width > 0 { bits = bits * pixels / Double(reference.width * reference.height) }
        }
        return Int64(bits / 8)
    }

    // MARK: - Output (canvas and size presets)

    var copyOnly = false { didSet { scheduleKinds() } }
    var exportJoinFade: Double { copyOnly ? 0 : exportOptions().joinFade }
    /// Draw the subtitles into the picture on export (otherwise they are only offered as an .srt file).
    var burnSubtitles = false
    var hasSubtitles: Bool { !(project.subtitles ?? []).isEmpty }
    /// The subtitles as an .srt file in the temporary folder (nil without subtitles).
    func srtFileURL() -> URL? {
        guard hasSubtitles else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(project.name.isEmpty ? "BOKKI" : project.name).srt")
        do { try project.srt().write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
    var outputCodec: OutputSpec.Codec = .source { didSet { outputChanged() } }
    var outputCanvas: OutputSpec.Canvas = .original { didSet { outputChanged() } }
    var outputPreset: OutputSpec.Preset = .original { didSet { outputChanged() } }
    var outputFit: OutputSpec.Fit = .fit { didSet { outputChanged() } }
    private static let containerKey = "BOKKI.outputContainer"
    /// The file the export writes: MOV keeps everything the camera wrote; MP4 is the one a TV or another device plays.
    /// The export itself writes that container, so the verification reads the very file that is saved. (Re-wrapping a
    /// finished MOV as MP4 afterwards was tried first and moved a sound packet by 23 ms on a cut file — MP4OutputTests.)
    /// The choice is the person's, not the project's, so it is remembered across edits.
    var outputContainer = UserDefaults.standard.string(forKey: EditorModel.containerKey).flatMap(OutputContainer.init(rawValue:)) ?? .mov {
        didSet { UserDefaults.standard.set(outputContainer.rawValue, forKey: Self.containerKey) }
    }
    /// How long the last finished export took, and the file it saved, for the done screen.
    var exportElapsed: TimeInterval?
    var exportedContainer: OutputContainer = .mov

    var showOutputOptions = false
    /// Start in the original frame. The chip in the editor opens the canvas on demand.
    var showStartCanvas = false
    /// Display size of the reference clip (the picture size the export has without a choice), filled in by `refreshOutput`.
    private(set) var referenceSize: CGSize?
    /// What the current choice gives: the frame and the estimated file size (nil spec = the export stays as it is).
    private(set) var outputSpec: OutputSpec?
    private(set) var outputEstimateBytes: Int64 = 0
    /// nil keeps the reference clip's frame rate; otherwise every cut is re-encoded at this rate.
    var outputFrameRate: Double? = nil { didSet { outputChanged() } }
    private var outputReference: UUID?
    @ObservationIgnored private var referenceCuts: [Cut] = []
    var referenceClipID: UUID? {
        let snapshot = project
        if let id = outputReference, stripClips.kept.contains(id) { return id }
        var first: UUID?
        for cut in snapshot.cuts where !cut.isDeleted {
            if first == nil { first = cut.clipID }
            if snapshot.clip(cut.clipID)?.isImage == false { return cut.clipID }
        }
        return first
    }
    /// The usual frame rates up to that of the footage selected by the encoder.
    var frameRateChoices: [Double] {
        let reference = referenceClipID.flatMap { clipFPS[$0] } ?? 30
        return [24, 25, 29.97, 30, 50, 59.94, 60, 119.88, 120, 240].filter { $0 <= reference + 0.1 }
    }
    static func frameRateLabel(_ fps: Double) -> String { fps == fps.rounded() ? "\(Int(fps)) fps" : String(format: "%.2f fps", fps) }
    var isOutputOriginal: Bool { outputCodec == .source && outputCanvas == .original && outputPreset == .original && outputFrameRate == nil }

    private var hasMixedFrames: Bool {
        guard let id = referenceClipID, let size = displaySize(of: id) else { return false }
        return project.cuts.contains { !$0.isDeleted && displaySize(of: $0.clipID) != size }
    }

    // The canvas sheet holds a draft. Committing several pickers together
    // should only scan the sources once, with the final values.
    @ObservationIgnored private var applyingFrame = false
    func applyFrame(canvas: OutputSpec.Canvas, preset: OutputSpec.Preset, fit: OutputSpec.Fit,
                    fps: Double?, codec: OutputSpec.Codec, container: OutputContainer, overrides: [UUID: Bool]) {
        applyingFrame = true
        outputCanvas = canvas
        outputPreset = preset
        outputFit = fit
        outputFrameRate = fps
        outputCodec = codec
        outputContainer = container
        applyingFrame = false
        if overrides != project.frameOverrides {
            perform { $0.applyFrameOverrides(overrides) }
        }
        outputChanged()
    }

    private func outputChanged() {
        guard !applyingFrame else { return }
        if outputCanvas == .original && outputFit == .fill {
            applyingFrame = true
            outputFit = .fit
            applyingFrame = false
        }
        // kept with the edit: without this a 9:16 edit opened again in the first video's frame
        // "Small file" in the first video's own frame is the export sheet's "send in a message": it is for that one file, and
        // kept it would open the edit small next time. With a shape chosen it is part of that frame and is kept.
        let preset: OutputSpec.Preset = outputCanvas == .original && outputPreset == .small ? .original : outputPreset
        // In automatic mode, only per-source overrides can crop a mismatched picture.
        let choice = outputCanvas == .original && preset == .original && outputFrameRate == nil ? nil
            : OutputChoice(canvas: outputCanvas, preset: preset, fit: outputFit, frameRate: outputFrameRate)
        if project.output != choice { project.output = choice; hasUnsavedChanges = true; scheduleAutosave() }
        Task { await refreshOutput() }
        scheduleKinds()
    }

    /// Recomputes the frame and size estimate for the choice made in the output sheet.
    func refreshOutput() async {
        let cuts = project.cuts
        let previousReference = referenceClipID
        guard project.hasKeptCuts, project.clips.allSatisfy({ videos[$0.id] != nil }),
              let plan = try? project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }),
              let picture = try? await CutExporter.referencePicture(plan: plan) else {
            guard !Task.isCancelled, project.cuts == cuts else { return }
            outputSpec = nil
            previewSpec = nil
            referenceCuts = []
            outputReference = nil
            referenceSize = nil
            outputEstimateBytes = 0
            return
        }
        guard !Task.isCancelled, project.cuts == cuts else { return }
        referenceCuts = cuts
        outputReference = cuts.first { !$0.isDeleted && project.clip($0.clipID)?.assetIdentifier == picture.source.id }?.clipID
        let size = picture.size
        referenceSize = size
        outputSpec = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size, frameRate: outputFrameRate, codec: outputCodec)
        outputEstimateBytes = estimateExportBytes(spec: outputSpec)
        if outputSpec != previewSpec || referenceClipID != previousReference {
            previewSpec = outputSpec
            if loadState == .ready { rebuildItems() }
        }
    }
    @ObservationIgnored private var previewSpec: OutputSpec?

    /// What the exported file will be like, shown in the output sheet: picture size, frame rate, quality, bit rate and sound.
    /// With nothing changed it is the reference clip's own (copied exactly where possible); otherwise the chosen frame.
    struct OutputSummary { var resolution: String; var frameRate: String; var quality: String; var bitRate: String; var audio: String }

    var outputSummary: OutputSummary? {
        let kept = project.cuts.filter { !$0.isDeleted }
        guard let id = referenceClipID, let info = clipInfo[id] else { return nil }
        let seconds = kept.reduce(0.0) { $0 + $1.timelineDuration.seconds }
        let quality: String
        switch outputPreset {
        case .original: quality = outputSpec == nil ? tr("Original quality", "원본 화질") : tr("Original-based", "원본 기준")
        case .uhd2160: quality = "4K"
        case .hd1080: quality = "1080p"
        case .hd720: quality = "720p"
        case .small: quality = tr("Small file", "작은 용량")
        }
        let bits = seconds > 0 ? Double(outputEstimateBytes > 0 ? outputEstimateBytes : estimateExportBytes(spec: outputSpec)) * 8 / seconds : 0
        let rate = bits >= 1_000_000 ? String(format: "%.1f Mbps", bits / 1_000_000) : bits > 0 ? String(format: "%.0f kbps", bits / 1000) : "—"
        let size = outputSpec.map { "\($0.width)×\($0.height)" } ?? info.size
        return OutputSummary(resolution: size, frameRate: outputFrameRate.map(Self.frameRateLabel) ?? info.frameRate, quality: quality, bitRate: bits > 0 ? "≈ " + rate : info.bitRate, audio: info.audio)
    }

    /// The export options for `plan`: the settings' options plus the chosen canvas and preset.
    func options(for plan: EditPlan) async -> ExportOptions {
        var options = exportOptions()
        options.copyOnly = copyOnly
        options.joinFade = exportJoinFade
        if !isOutputOriginal, let size = try? await CutExporter.referenceDisplaySize(plan: plan) {
            options.output = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size, frameRate: outputFrameRate, codec: outputCodec)
        }
        return options
    }

    /// Settings independent of the source scan. Only subtitles that survive the cuts can change the picture.
    var copyBlocker: String? {
        if !isOutputOriginal { return tr("Changing codec, size or frame rate requires encoding.", "코덱, 크기나 프레임을 바꾸면 영상 전체를 다시 만들어요.") }
        if hasSubtitles && burnSubtitles && !project.keptSubtitleCues.isEmpty {
            return tr("To copy the video, turn off Burn into the video and share captions as SRT.",
                      "무인코딩으로 저장하려면 ‘영상에 입히기’를 끄고 자막을 SRT로 공유하세요.")
        }
        return nil
    }

    /// Evaluate the strict path even when the switch is off. The optional automatic join fades are disabled on that path.
    func checkOriginalCopy() async throws -> String? {
        var sources: [UUID: SourceRef] = [:]
        for clip in project.clips {
            guard let url = videos[clip.id]?.url else { throw PhotoError.notFound }
            let source = SourceRef(id: clip.assetIdentifier, url: url)
            sources[clip.id] = source
        }
        guard project.cuts.allSatisfy({ sources[$0.clipID] != nil }) else { throw PhotoError.notFound }
        let plan = try project.editPlan(source: { sources[$0.id]! }, joinFade: 0,
                                        audioFile: { self.musicURL(for: $0).map { SourceRef(url: $0) } })
        var options = exportOptions()
        options.copyOnly = true
        options.joinFade = 0
        return try await CutExporter.copyObstacle(plan: plan, options: options, grids: previewGrids)
    }

    /// The Export button: opens the output sheet (canvas, size), where the export is started.
    func openOutputOptions() async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        // subtitles go into the picture unless the sheet is told otherwise (an SRT file can still be shared from there)
        if hasSubtitles, !burnSubtitlesChosen { burnSubtitles = true }
        await refreshOutput()
        showOutputOptions = true
    }

    /// True once the user has set the burn toggle on the sheet; before that it follows the subtitles (on when there are any).
    var burnSubtitlesChosen = false

    /// The screen stays on while the export runs, and the app asks the system for the extra minutes a backgrounded app gets.
    func beginExportCare() {
        endExportCare()                     // never leave an earlier export's background task running unended
        UIApplication.shared.isIdleTimerDisabled = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "bokki.export") { [weak self] in
            // out of background time: the encoder is stopped by the system; say so instead of staying silent
            self?.notifyIfAway(title: tr("Export paused", "내보내기가 멈췄습니다"), body: tr("Open BOKKI to continue; keep it open until the export is done.", "BOKKI를 열어 이어서 진행하세요. 끝날 때까지 앱을 열어 두세요."))
            self?.endExportCare()
        }
    }

    func endExportCare() {
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    /// A local notification, only when the app is not on screen.
    func notifyIfAway(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: - Saving

    /// UserDefaults key of the project the app reopens on launch (the edit in progress).
    static let restoreKey = "bokki.restoreProjectID"
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?

    /// Every edit is saved a moment later (and when the app leaves the screen): nothing is lost if the app is closed.
    // A background transition can save during a live property edit. Persist
    // the committed project and its matching history until Done is pressed.
    private func saveCommittedProject() -> Bool {
        if let snapshot = sheetSnapshot {
            return store.save(snapshot, undo: undoStack.entries, redo: redoStack.entries)
        }
        project.playhead = RationalTime(time)
        return store.save(project, undo: undoStack.entries, redo: redoStack.entries)
    }

    func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { self?.autosaveNow() }
        }
    }

    /// Writes the edit now (no pause, no toast). An empty project is never written.
    func autosaveNow() {
        autosaveTask?.cancel()
        // Opening Settings or dismissing a failed load must not replace saved undo
        // history with the empty stacks present before media loading completes.
        guard loadState == .ready, !project.clips.isEmpty else { return }
        guard saveCommittedProject() else { return }
        hasUnsavedChanges = false
        isNewProject = false
        UserDefaults.standard.set(project.id.uuidString, forKey: Self.restoreKey)
    }


    /// Writes the edit data (JSON) into the app. The Photos original is untouched.
    @discardableResult
    func save() -> Bool {
        guard loadState == .ready else { return false }
        if isPlaying { pause() }
        guard saveCommittedProject() else { flash(tr("Couldn't save", "저장하지 못했습니다")); return false }
        hasUnsavedChanges = false
        isNewProject = false
        return true
    }
}
