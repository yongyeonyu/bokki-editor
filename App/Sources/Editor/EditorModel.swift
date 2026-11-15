import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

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

    var project: EditProject
    var loadState: LoadState = .loading { didSet { if case .failed(let m) = loadState { AppLog.shared.log("load failed: \(m)") } } }
    /// Playhead on the full timeline (deleted cuts included). Always sits on a frame boundary.
    var time: CMTime = .zero
    var isPlaying = false
    var isMuted = false { didSet { player.isMuted = isMuted } }
    var selectedCutID: UUID?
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
    var pendingEmptyStart: Double?
    /// Which album picker an empty segment's + asked for (the view opens it and clears this).
    var showAlbumForEmpty: LaneKind?
    var thumbnails: [UUID: ThumbnailSet] = [:]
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
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    var toast: String?
    /// The toast is a problem (a refused edit), not a confirmation: drawn as a warning and kept longer.
    var toastIsError = false
    var errorMessage: String? { didSet { if let errorMessage { AppLog.shared.log("error shown: \(errorMessage)") } } }
    /// While a trim or reorder is being dragged, the project as it would look if released now.
    var previewProject: EditProject?
    /// What the current touch is doing (for highlighting handles and the lifted cut).
    var dragMode: TimelineInteraction.Mode = .idle
    var viewportWidth: Double = 0
    private(set) var hasUnsavedChanges = false
    /// True once the user actually changed something (a fresh, untouched video is "unsaved" but has no edits worth keeping).
    var hasEdits: Bool { !undoStack.isEmpty || (!isNewProject && hasUnsavedChanges) }

    let player = AVPlayer()
    @ObservationIgnored private let library: PhotoLibrary
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private var videos: [UUID: AVURLAsset] = [:]
    @ObservationIgnored private var grids: [UUID: FrameGrid] = [:]
    @ObservationIgnored private var videoTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored private var audioTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored private var transform: CGAffineTransform = .identity
    @ObservationIgnored private var naturalSizes: [UUID: CGSize] = [:]
    /// What the info line shows for a video: its name, size, frame rate, sound and bit rate.
    struct ClipInfo { var name: String; var size: String; var frameRate: String; var audio: String; var bitRate: String; var bitsPerSecond: Double = 0 }
    private(set) var clipInfo: [UUID: ClipInfo] = [:]
    private(set) var clipFPS: [UUID: Double] = [:]
    /// The info of the video under the playhead (the first video when the timeline is empty or the playhead is past the end).
    var currentInfo: ClipInfo? {
        if let cut = cutAtPlayhead, let info = clipInfo[cut.clipID] { return info }
        return project.clips.first.flatMap { clipInfo[$0.id] }
    }
    @ObservationIgnored private var clipTransforms: [UUID: CGAffineTransform] = [:]
    // Observed: the Undo and Redo buttons follow the stacks even when nothing else changes (a sheet's Done only adds an undo entry).
    private var undoStack: [EditProject] = []
    private var redoStack: [EditProject] = []
    @ObservationIgnored private var fullItem: AVPlayerItem?
    @ObservationIgnored private var keptItem: AVPlayerItem?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var seekTarget: CMTime?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var isNewProject: Bool
    @ObservationIgnored private var touch = TimelineInteraction()
    @ObservationIgnored private var musicAssets: [UUID: AVURLAsset] = [:]
    @ObservationIgnored private var musicTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored fileprivate var laneTouch: (kind: LaneKind, id: UUID, startX: Double, originStart: Double, moved: Bool, mode: Int)?
    /// A touch on a lane (or the ruler) that is not on the selected piece scrubs the whole timeline, like the strip.
    @ObservationIgnored fileprivate var laneScrub: (startX: Double, origin: Double, moved: Bool)?
    /// The piece under a lane touch that was not selected yet: selected if the touch ends as a tap.
    @ObservationIgnored fileprivate var pendingLaneTap: (kind: LaneKind, id: UUID)?
    /// The last tap that landed on a lane piece: a second tap on the same piece within `doubleTapWindow` opens it.
    @ObservationIgnored private var lastLaneTap: (kind: LaneKind, id: UUID, at: Date)?
    /// How close two taps on the same lane piece must be to count as a double tap (the system's own is 0.3–0.5 s).
    static let doubleTapWindow: TimeInterval = 0.4
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    /// A lane's handle touched and waiting for its hold (half a second) before it trims.
    @ObservationIgnored fileprivate var laneHandle: (kind: LaneKind, id: UUID, startX: Double, originStart: Double, mode: Int)?
    @ObservationIgnored private var laneHandleHold: Task<Void, Never>?
    /// The system long-press recognizer has fired for the touch that is down. On a real screen the drag gesture only reports a touch
    /// once the finger moves, so the hold can already be over when the drag begins.
    var longPressArmed = false
    /// The empty stretch of a lane that was tapped once (its + pill): the next tap on it opens the picker or the text sheet.
    /// It only counts while nothing else is selected (`selectedEmpty`), so every other selection replaces it without
    /// having to know about it.
    private var tappedEmpty: (kind: LaneKind, start: Double)?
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
    private func logTouch(_ s: String) { if touchLog.count < 14 { touchLog.append(String(format: "%@@%.2f", s, Date().timeIntervalSince(touchClock))) } }
    @ObservationIgnored private let exportOptions: @MainActor () -> ExportOptions

    init(project: EditProject, isNew: Bool, library: PhotoLibrary, store: ProjectStore, prefetched: [UUID: AVURLAsset] = [:],
         exportOptions: @escaping @MainActor () -> ExportOptions = { ExportOptions() }) {
        self.project = project
        self.exportOptions = exportOptions
        self.isNewProject = isNew
        self.library = library
        self.store = store
        self.videos = prefetched
        self.hasUnsavedChanges = isNew
        self.startCanvasPending = isNew && !CommandLine.arguments.contains("-ui-test")
        // opened from the album with its videos already in: ask for the frame right away
        if startCanvasPending, !project.clips.isEmpty { startCanvasPending = false; showStartCanvas = true }
        if let playhead = project.playhead { self.time = playhead.cmTime }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// How far the editor can be explored: the end of the base and of every overlay, sound and subtitle (they may run past the picture).
    var duration: CMTime { project.extendedDuration }

    var cutAtPlayhead: Cut? {
        guard let loc = project.location(atTimeline: time) else { return nil }
        return project.cuts[loc.index]
    }

    /// The cut a delete/restore acts on: the selected one, otherwise the one under the playhead.
    var targetCut: Cut? {
        if let id = selectedCutID, let cut = project.cuts.first(where: { $0.id == id }) { return cut }
        return cutAtPlayhead
    }

    // MARK: - Loading

    /// Size and rotation of a clip, for placing clips of different formats in one preview frame.
    private func recordGeometry(of clip: ClipRef) async throws {
        guard let track = videoTracks[clip.id] else { return }
        naturalSizes[clip.id] = try await track.load(.naturalSize)
        clipTransforms[clip.id] = try await track.load(.preferredTransform)
    }

    /// Dissolves are measured in whole frames of the video the join is matched to (the one with the most pixels), as the
    /// export renders them.
    private func updateDissolveFrame() async {
        guard let reference = project.clips.enumerated().max(by: { a, b in
            let pa = a.element.pixelWidth * a.element.pixelHeight, pb = b.element.pixelWidth * b.element.pixelHeight
            return pa != pb ? pa < pb : a.offset > b.offset          // equal pixels: the earlier clip
        })?.element, let video = videos[reference.id],
              let frame = try? await BOKKICore.dissolveFrameDuration(for: AVURLAsset(url: video.url)) else { return }
        DissolveFrame.duration = frame
    }

    /// Reads the figures the info line shows (from the file's tracks, so they are the video's own, not the album's).
    private func recordInfo(of clip: ClipRef) async {
        guard let video = videoTracks[clip.id] else { return }
        let natural = (try? await video.load(.naturalSize)) ?? .zero
        let transform = (try? await video.load(.preferredTransform)) ?? .identity
        let shown = natural.applying(transform)
        let fps = Double((try? await video.load(.nominalFrameRate)) ?? 0)
        clipFPS[clip.id] = fps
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
    }

    func load() async {
        loadState = .loading
        AppLog.shared.crumb("load: start, \(project.clips.count) clips, \(project.cuts.count) cuts")
        do {
            for (n, clip) in project.clips.enumerated() {
                if videos[clip.id] == nil {
                    if let image = clip.imageFileName {                      // a picture used as an overlay: its own little movie
                        let url = StillMovie.folder.appendingPathComponent(image)
                        guard FileManager.default.fileExists(atPath: url.path) else { throw PhotoError.notFound }
                        videos[clip.id] = AVURLAsset(url: url)
                    } else {
                        guard let asset = library.asset(id: clip.assetIdentifier) else { throw PhotoError.notFound }
                        videos[clip.id] = try await library.localVideo(for: asset)
                    }
                }
                let video = videos[clip.id]!
                AppLog.shared.crumb("load: clip \(n + 1) file ready (\(clip.pixelWidth)×\(clip.pixelHeight), \(Int(clip.duration.seconds)) s)")
                grids[clip.id] = try await FrameGrid.load(video.url)
                AppLog.shared.crumb("load: clip \(n + 1) frame grid")
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
                AppLog.shared.crumb("load: clip \(n + 1) tracks and info")
            }
            if let first = project.clips.first, let track = videoTracks[first.id] {
                transform = try await track.load(.preferredTransform)
            }
            await updateDissolveFrame()
            await loadMusicTracks()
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
            loadState = .failed(error.localizedDescription)
        }
    }

    private func installObservers() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] playerTime in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, !self.isStartingPlayback else { return }
                self.time = self.project.timelineTime(forKept: playerTime).clamped(.zero, self.duration)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playbackReachedEnd() }
        }
    }

    @ObservationIgnored private var isStartingPlayback = false

    // MARK: - Player items

    private func makeItem(kept: Bool) -> AVPlayerItem? {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        let gain = audio.map { AVMutableAudioMixInputParameters(track: $0) }
        // Dissolves in the preview: over the last part of a cut that dissolves, the next kept cut's first frames play on a
        // second track and fade in. The timeline keeps its full length (the export is shorter by the dissolve), so the
        // playhead and the strip stay in step; what the user sees at the boundary is the blend.
        var overlay: AVMutableCompositionTrack?
        var dissolves: [(range: CMTimeRange, layerIsNext: Bool)] = []
        // A cut that follows a dissolve starts after the dissolve's length: the dissolve already shows its first part
        // (exactly as the export does), so the picture must not start over at its beginning.
        var headSkip: [UUID: CMTime] = [:]
        for index in project.cuts.indices where project.canDissolve(afterCutAt: index) {
            if let next = project.nextKeptIndex(after: index) { headSkip[project.cuts[next].id] = project.dissolveLength(afterCutAt: index) }
        }
        // With explicit placement (gaps, free positions) every cut goes where the timeline puts it; empty stretches stay empty
        // (picture black, sound silent). Otherwise the cuts follow one another, as they always did.
        let explicit = project.hasExplicitPlacement
        var placedRanges: [UUID: CMTimeRange] = [:]
        let places = explicit ? project.placements() : []
        let order = explicit
            ? project.cuts.indices.filter { !(kept && project.cuts[$0].isDeleted) }.sorted { CMTimeCompare(places[$0].start, places[$1].start) < 0 }
            : project.cuts.indices.filter { !(kept && project.cuts[$0].isDeleted) }
        for index in order {
            let cut = project.cuts[index]
            let skip = headSkip[cut.id] ?? .zero            // in output seconds
            // a sped-up cut skips the same output time, which is more source footage than `skip` itself
            let sourceSkip = cut.speed == 1 ? skip : CMTimeMultiplyByFloat64(skip, multiplier: cut.speed)
            if explicit { cursor = CMTimeAdd(kept ? project.keptTime(forTimeline: places[index].start) : places[index].start, skip) }
            let range = CMTimeRange(start: CMTimeAdd(cut.start.cmTime, sourceSkip), end: cut.end.cmTime)
            if let source = videoTracks[cut.clipID] { try? video.insertTimeRange(range, of: source, at: cursor) }
            if let source = audioTracks[cut.clipID] { try? audio?.insertTimeRange(range, of: source, at: cursor) }
            if cut.speed != 1 {   // the preview retimes the piece the same way the export does
                let placed = CMTimeRange(start: cursor, duration: range.duration)
                let outputLength = CMTimeSubtract(cut.timelineDuration, skip)
                video.scaleTimeRange(placed, toDuration: outputLength)
                audio?.scaleTimeRange(placed, toDuration: outputLength)
            }
            // the preview plays the cut's sound fades like the export: ramp up over the fade in, down over the fade out
            if let gain {
                let level = Float(cut.effectiveVolume), length = cut.timelineDuration
                let fadeIn = min(cut.fadeIn, length.seconds), fadeOut = min(cut.fadeOut, length.seconds)
                if fadeIn > 0 { gain.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: CMTimeRange(start: cursor, duration: CMTime(seconds: fadeIn, preferredTimescale: 600))) }
                else { gain.setVolume(level, at: cursor) }
                if fadeOut > 0 {
                    let from = CMTimeAdd(cursor, CMTimeSubtract(length, CMTime(seconds: fadeOut, preferredTimescale: 600)))
                    gain.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: CMTimeRange(start: from, duration: CMTime(seconds: fadeOut, preferredTimescale: 600)))
                }
            }
            placedRanges[cut.id] = CMTimeRange(start: cursor, duration: CMTimeSubtract(cut.timelineDuration, skip))
            cursor = cursor + CMTimeSubtract(cut.timelineDuration, skip)
            if project.canDissolve(afterCutAt: index), let next = project.nextKeptIndex(after: index),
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
                    if (try? overlay?.insertTimeRange(head, of: nextSource, at: at)) != nil {
                        if nextCut.speed != 1 { overlay?.scaleTimeRange(CMTimeRange(start: at, duration: headDuration), toDuration: length) }
                        dissolves.append((CMTimeRange(start: at, duration: length), true))
                    }
                }
            }
        }
        // videos drawn over the picture (the second track): each on its own composition track at its place on the timeline
        var overlayWindows: [OverlayWindow] = []
        var overlayGains: [AVMutableAudioMixInputParameters] = []
        for ov in project.overlayList {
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
                overlayWindows.append(OverlayWindow(range: CMTimeRange(start: at, duration: range.duration), track: track, overlay: ov))
                if !ov.isMuted, let sound = audioTracks[ov.clipID], let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                   (try? audioTrack.insertTimeRange(range, of: sound, at: at)) != nil {
                    let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
                    parameters.setVolume(Float(ov.effectiveVolume), at: .zero)
                    overlayGains.append(parameters)
                }
            }
        }
        // the audio track: music and videos' sound, each on its own track at its place
        for clip in project.audioList {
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
                if fadeIn > 0 { parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: CMTimeRange(start: at, duration: CMTime(seconds: fadeIn, preferredTimescale: 600))) } else { parameters.setVolume(level, at: at) }
                if fadeOut > 0 {
                    let from = CMTimeAdd(at, CMTime(seconds: length - fadeOut, preferredTimescale: 600))
                    parameters.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: CMTimeRange(start: from, duration: CMTime(seconds: fadeOut, preferredTimescale: 600)))
                }
                overlayGains.append(parameters)
            }
        }
        guard (explicit || !overlayWindows.isEmpty || !project.audioList.isEmpty ? composition.duration : cursor) > .zero else { return nil }
        video.preferredTransform = transform
        overlay?.preferredTransform = transform
        let item = AVPlayerItem(asset: composition)
        if let layout = previewLayout(composition: composition, track: video, overlay: overlay, dissolves: dissolves.map(\.range), kept: kept, placed: explicit ? placedRanges : nil, overlayWindows: overlayWindows) {
            item.videoComposition = layout
        }
        item.audioTimePitchAlgorithm = .spectral
        if let gain {
            let mix = AVMutableAudioMix()
            mix.inputParameters = [gain] + overlayGains
            item.audioMix = mix
        } else if !overlayGains.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = overlayGains
            item.audioMix = mix
        }
        return item
    }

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
    }

    /// When the clips differ in size or rotation, each cut is placed in the first clip's frame the way the export will place it.
    private func previewLayout(composition: AVMutableComposition, track: AVMutableCompositionTrack, overlay: AVMutableCompositionTrack?,
                               dissolves: [CMTimeRange], kept: Bool, placed: [UUID: CMTimeRange]?, overlayWindows: [OverlayWindow]) -> AVVideoComposition? {
        var shown = project.cuts.filter { !(kept && $0.isDeleted) }
        // explicit placement: in timeline order, with a plain (black) instruction over every empty stretch
        if let placed { shown.sort { CMTimeCompare(placed[$0.id]?.start ?? .zero, placed[$1.id]?.start ?? .zero) < 0 } }
        guard let reference = shown.first(where: { !$0.isDeleted })?.clipID ?? shown.first?.clipID,
              let refSize = naturalSizes[reference], let refTransform = clipTransforms[reference] else { return nil }
        let differs = shown.contains { cut in
            guard let size = naturalSizes[cut.clipID], let t = clipTransforms[cut.clipID] else { return false }
            return size != refSize || t != refTransform
        }
        // a chosen canvas: the preview shows the frame the export will have (every picture placed in it, fit or fill)
        var layoutSize = refSize, layoutTransform = refTransform
        if let spec = outputSpec { layoutSize = spec.size; layoutTransform = .identity }
        let outputFills = outputSpec?.fit == .fill
        let adjusts = project.clipAdjusts ?? [:]
        let adjusted = shown.contains { adjusts[$0.clipID] != nil }
        guard differs || adjusted || outputSpec != nil || !dissolves.isEmpty || placed != nil || !overlayWindows.isEmpty else { return nil }
        func placement(_ clipID: UUID) -> CGAffineTransform? {
            guard let size = naturalSizes[clipID], let t = clipTransforms[clipID] else { return nil }
            // the layout is expressed in the first clip's stored pixels; the preview renders in display space, so rotate it forward again
            let fill = project.clipFills?[clipID] ?? outputFills
            return JoinLayout.transform(naturalSize: size, preferredTransform: t, targetNaturalSize: layoutSize, targetTransform: layoutTransform, fill: fill, adjust: adjusts[clipID]).concatenating(layoutTransform)
        }
        // a cropped clip shows only its kept part, in the preview as in the export
        func crop(_ clipID: UUID) -> CGRect? {
            guard let size = naturalSizes[clipID], let t = clipTransforms[clipID] else { return nil }
            return JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, adjust: adjusts[clipID])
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
                if let t = placement(cut.clipID) { layer.setTransform(t, at: part.start) }
                if let kept = crop(cut.clipID) { layer.setCropRectangle(kept, at: part.start) }
                var layers: [AVVideoCompositionLayerInstruction] = [layer]
                if blended, let overlay, let next = shown.dropFirst(index + 1).first(where: { !$0.isDeleted }) {
                    let top = AVMutableVideoCompositionLayerInstruction(assetTrack: overlay)
                    if let t = placement(next.clipID) { top.setTransform(t, at: part.start) }
                    if let kept = crop(next.clipID) { top.setCropRectangle(kept, at: part.start) }
                    top.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: part)
                    layers = [top, layer]                                           // the next cut fades in on top
                }
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = part
                instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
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
            let drawn = JoinLayout.overlayTransform(naturalSize: size, preferredTransform: t, canvasNaturalSize: layoutSize, canvasTransform: layoutTransform,
                                                    style: window.overlay.style).concatenating(layoutTransform)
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
                        top.setTransform(drawn, at: range.start)
                        if let crop = JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, style: window.overlay.style) { top.setCropRectangle(crop, at: range.start) }
                        top.setOpacity(Float(window.overlay.style.opacity), at: range.start)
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
            // (The overlay preview fails in the simulator for a different reason — `test.md`, "오버레이 미리보기 실패".)
            if let covered = instructions.map(\.timeRange.end).max(), CMTimeCompare(window.range.end, covered) > 0 {
                let tail = AVMutableVideoCompositionInstruction()
                tail.timeRange = CMTimeRange(start: covered, end: window.range.end)
                tail.backgroundColor = CGColor(gray: 0, alpha: 1)
                let top = AVMutableVideoCompositionLayerInstruction(assetTrack: window.track)
                top.setTransform(drawn, at: covered)
                if let crop = JoinLayout.cropRectangle(naturalSize: size, preferredTransform: t, style: window.overlay.style) { top.setCropRectangle(crop, at: covered) }
                top.setOpacity(Float(window.overlay.style.opacity), at: covered)
                tail.layerInstructions = [top]
                instructions.append(tail)
            }
        }
        let layout = AVMutableVideoComposition()
        // the composition shows the first clip's display orientation, so the render size is the display size
        let display = CGRect(origin: .zero, size: layoutSize).applying(layoutTransform)
        layout.renderSize = CGSize(width: abs(display.width), height: abs(display.height))
        layout.frameDuration = CMTime(value: 1, timescale: 60)
        layout.instructions = instructions
        return layout
    }

    @ObservationIgnored private var itemObservers: [NSKeyValueObservation] = []

    private func rebuildItems() {
        fullItem = makeItem(kept: false)
        keptItem = makeItem(kept: true)
        // a preview that cannot be built says so instead of staying blank — but only the item in the player is on screen,
        // so a failure of the other one (the kept-cuts copy) is logged, not shown: a message about a picture nobody sees
        // is worse than no message at all.
        let watched: [(String, AVPlayerItem?)] = [("full", fullItem), ("kept", keptItem)]
        itemObservers = watched.compactMap { name, item in
            item.map { item in
                item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    guard item.status == .failed else { return }
                    let message = item.error.map { "\($0.localizedDescription) \(($0 as NSError).code)" } ?? "?"
                    // what was built, and what the player itself says about it: the log is the only way to tell a broken
                    // composition from a picture that simply lost a race (see `signature`)
                    let events = item.errorLog()?.events.map { "\($0.errorStatusCode)/\($0.errorDomain): \($0.errorComment ?? "-")" } ?? []
                    let current = self.map { $0.player.currentItem === item } ?? false
                    NSLog("BOKKI preview failed (\(name)): \(message) \(String(describing: item.error))")
                    AppLog.shared.log("preview failed (\(name)) current=\(current ? "Y" : "N"): \(message) [\(self?.signature(of: item, kept: name == "kept") ?? "-")] errorLog: \(events)")
                    Task { @MainActor in
                        guard let self, self.player.currentItem === item else { return }
                        self.flash(tr("The preview couldn't be built: ", "미리보기를 만들지 못했습니다: ") + message)
                    }
                }
            }
        }
        if !isPlaying {
            player.replaceCurrentItem(with: fullItem)
            seekFull(time)
        }
    }

    /// Frame-accurate seeks; only the newest request is kept while one is in flight.
    private func seekFull(_ t: CMTime) {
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
        guard t < duration, let loc = project.location(atTimeline: t) else { return t }
        let cut = project.cuts[loc.index]
        guard let grid = grids[cut.clipID] else { return t }
        var source = grid.nearest(loc.sourceTime)
        if source >= cut.end.cmTime { source = grid.floor(cut.end.cmTime - CMTime(value: 1, timescale: cut.end.timescale)) }
        if source < cut.start.cmTime { source = cut.start.cmTime }
        return project.timelineTime(cutIndex: loc.index, sourceTime: source)
    }

    func scrub(to t: CMTime) {
        if isPlaying { pause() }
        time = snapped(t)
        // the playhead sticks to the end of any segment (clip, overlay, sound, subtitle)
        let reach = snapReach
        if let point = project.snapPoints().min(by: { abs($0 - t.seconds) < abs($1 - t.seconds) }),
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
        guard let loc = project.location(atTimeline: time) else { return }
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
    private func refitIfNotZoomed() {
        guard !userZoomed, let width = fitWidth, duration.seconds > 0 else { return }
        pointsPerSecond = min(max(Double(width) / max(timelineMapping.displayDuration, 0.1), 8), 900)
    }

    func zoom(to pps: Double) { userZoomed = true; pointsPerSecond = min(max(pps, 8), 900) }

    // MARK: - Playback

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        // the kept-cuts copy is built eagerly but only played here; if that one failed, build it again rather than play black
        if keptItem?.status == .failed { rebuildItems() }
        guard project.hasKeptCuts, let kept = keptItem else { flash(tr("No cuts to play", "재생할 컷이 없습니다")); return }
        let start = project.playableTime(from: time) ?? project.keptTimelineRanges().first?.start ?? .zero
        time = snapped(start)
        isStartingPlayback = true
        isPlaying = true
        player.replaceCurrentItem(with: kept)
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
        time = snapped(project.timelineTime(forKept: keptTime))
        player.replaceCurrentItem(with: fullItem)
        seekFull(time)
    }

    private func playbackReachedEnd() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        isStartingPlayback = false
        time = project.keptTimelineRanges().last?.end ?? duration
        player.replaceCurrentItem(with: fullItem)
        seekFull(snapped(time))
    }

    // MARK: - Editing

    /// Cuts at the playhead: the selected layer only, or (nothing selected) the base cut and every overlay, sound and subtitle under it.
    /// Whether the selected cut's clip fills the chosen canvas (cropped) rather than fitting it (black bars).
    var targetClipFills: Bool? {
        guard let clipID = targetCut?.clipID else { return nil }
        return project.clipFills?[clipID] ?? (outputSpec?.fit == .fill)
    }

    /// Switches the selected cut's clip between fit and fill (undoable).
    func toggleTargetClipFill() {
        guard let clipID = targetCut?.clipID, let current = targetClipFills else { return }
        perform { $0.setClipFill(clipID: clipID, fill: !current) }
    }

    /// The turn, mirror and crop of the selected cut's clip (the same for every cut of that clip).
    var targetClipAdjust: ClipAdjust {
        guard let clipID = targetCut?.clipID else { return ClipAdjust() }
        return project.clipAdjusts?[clipID] ?? ClipAdjust()
    }

    /// Sets the selected cut's clip adjustment (undoable). The clip is re-encoded on export from then on.
    func setTargetClipAdjust(_ adjust: ClipAdjust) {
        guard let clipID = targetCut?.clipID, adjust != targetClipAdjust else { return }
        perform { $0.setClipAdjust(clipID: clipID, adjust: adjust) }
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
        perform { p in try p.joinWithNext(cutID: p.cuts[k].id) }
        flash(tr("Joined the cuts", "컷을 합쳤습니다"))
    }

    func split() {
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
        perform { p in
            let under = p.layersUnder(timeline: at)
            var did = false
            if (try? p.split(atTimeline: at, snap: snap)) != nil { did = true }
            for id in under.overlays { if (try? p.splitOverlay(overlayID: id, atTimeline: at)) != nil { did = true } }
            for id in under.audio { if (try? p.splitAudio(audioID: id, atTimeline: at)) != nil { did = true } }
            for id in under.subtitles { if (try? p.splitSubtitle(id: id, atTimeline: at)) != nil { did = true } }
            if !did { throw EditError.onBoundary }
        }
        if let loc = project.location(atTimeline: time) { selectedCutID = project.cuts[loc.index].id }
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
    func adjustTarget(speed: Double, volume: Double, muted: Bool, fadeIn: Double? = nil, fadeOut: Double? = nil) {
        guard let id = targetCut?.id else { return }
        liveEdit { p in
            try p.setSpeed(speed, cutID: id)
            try p.setVolume(volume, cutID: id)
            try p.setMuted(muted, cutID: id)
            if let fadeIn, let fadeOut { try p.setFades(fadeIn: fadeIn, fadeOut: fadeOut, cutID: id) }
        }
    }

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
        guard let loc = project.location(atTimeline: t.clamped(.zero, duration)) else { return }
        let cut = project.cuts[loc.index]
        guard !cut.isDeleted else { return }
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

    /// Sets or removes (nil) the dissolve after a cut.
    func setDissolve(_ seconds: Double?, afterCutID id: UUID) {
        perform { try $0.setTransition(seconds, afterCutID: id) }
    }

    /// Where a dissolve can go: the timeline position of each eligible boundary (the middle of a deleted gap when
    /// one lies between the two cuts), with the cut it belongs to and its current length.
    struct DissolveSpot: Identifiable { let id: UUID; let cutID: UUID; let seconds: Double; let active: Double? }
    var dissolveSpots: [DissolveSpot] {
        let p = displayProject
        let starts = p.timelineStarts()
        var spots: [DissolveSpot] = []
        for i in p.cuts.indices where p.canDissolve(afterCutAt: i) {
            guard let next = p.nextKeptIndex(after: i) else { continue }
            let from = starts[i].seconds + p.cuts[i].timelineDuration.seconds, to = starts[next].seconds
            spots.append(DissolveSpot(id: p.cuts[i].id, cutID: p.cuts[i].id, seconds: (from + to) / 2, active: p.cuts[i].transitionOut))
        }
        return spots
    }

    func toggleDeleteOfTarget() {
        guard let cut = targetCut else { return }
        selectedCutID = cut.id
        let deleting = !cut.isDeleted
        perform { try $0.setDeleted(deleting, cutID: cut.id) }
        flash(deleting ? tr("Cut deleted. Tap again to restore", "컷을 삭제했습니다. 다시 누르면 복원돼요") : tr("Cut restored", "컷을 복원했습니다"))
    }

    /// Videos in the order they first appear on the timeline.
    var clipOrder: [UUID] {
        var seen = Set<UUID>(), order: [UUID] = []
        for cut in project.cuts where seen.insert(cut.clipID).inserted { order.append(cut.clipID) }
        return order
    }

    /// Swipe paging in the preview: the next (+1) or previous (-1) video. The timeline follows because its playhead moves.
    /// Returns false when there is no such video.
    @discardableResult
    func stepClip(_ delta: Int) -> Bool {
        let order = clipOrder
        guard order.count > 1, let current = cutAtPlayhead?.clipID, let index = order.firstIndex(of: current) else { return false }
        let target = index + delta
        guard order.indices.contains(target) else { return false }
        jumpToClip(order[target])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }

    /// Moves the playhead to the start of a video's first cut (tapping its tile in the clip strip).
    func jumpToClip(_ id: UUID) {
        guard let index = project.cuts.firstIndex(where: { $0.clipID == id }) else { return }
        if isPlaying { pause() }
        selectedCutID = project.cuts[index].id
        time = snapped(project.timelineStart(ofCutAt: index))
        seekFull(time)
    }

    func selectCut(atTimeline t: CMTime) {
        tappedEmpty = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedSubtitleID = nil
        let at = t.clamped(.zero, duration)
        // a tap on an empty stretch selects it (to be deleted)
        if project.location(atTimeline: at) == nil, let gap = project.gap(atTimeline: at) {
            let id = project.cuts[gap.cutIndex].id
            selectedGapCutID = (selectedGapCutID == id) ? nil : id
            selectedCutID = nil
            return
        }
        guard let loc = project.location(atTimeline: at) else { return }
        let id = project.cuts[loc.index].id
        selectedGapCutID = nil
        selectedCutID = (selectedCutID == id) ? nil : id
        if selectedCutID != nil {
            hint("reorder", tr("Hold the cut to move it. Drag the speed row up or down to change its speed.", "컷을 길게 누르면 옮길 수 있고, 속도 줄을 위아래로 끌면 속도가 바뀝니다."))
        }
    }

    /// Adds an empty stretch (black, silent) of `seconds` at the playhead; what follows moves later. Pro (timeline editing).
    func addGap(seconds: Double) {
        let length = CMTime(seconds: seconds, preferredTimescale: 600)
        var newID: UUID?
        perform { p in newID = try p.insertGap(atTimeline: time, length: length, snap: { c, t in self.grids[c.id]?.nearest(t) ?? t }) }
        if let newID { selectedGapCutID = newID; selectedCutID = nil; flash(tr("Added \(String(format: "%.1f", seconds)) s of empty space", "빈 구간 \(String(format: "%.1f", seconds))초를 추가했습니다")) }
    }

    /// Closes the selected empty stretch.
    func removeSelectedGap() {
        guard let id = selectedGapCutID else { return }
        perform { try $0.removeGap(beforeCutID: id) }
        selectedGapCutID = nil
        flash(tr("Empty space removed", "빈 구간을 삭제했습니다"))
    }

    /// Moves a whole video (all its cuts) before another video, or to the end.
    func moveClip(_ clipID: UUID, before target: UUID?) {
        perform { try $0.moveClipCuts(clipID: clipID, before: target) }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        apply(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        apply(next)
    }

    private func perform(rebuild: Bool = true, _ edit: (inout EditProject) throws -> Void) {
        if isPlaying { pause() }
        var copy = project
        do { try edit(&copy) } catch {
            flash(error.localizedDescription, error: true)
            return
        }
        undoStack.append(project)
        redoStack.removeAll()
        apply(copy, rebuild: rebuild)
    }

    /// Applies a project change that already has its undo entry.
    fileprivate func commit(_ newProject: EditProject) { apply(newProject) }

    private func apply(_ newProject: EditProject, rebuild: Bool = true, haptic: Bool = true) {
        project = newProject
        hasUnsavedChanges = true
        scheduleAutosave()
        scheduleKinds()
        if let id = selectedCutID, !project.cuts.contains(where: { $0.id == id }) { selectedCutID = nil }
        time = snapped(time)
        // a cut deleted under the playhead leaves it in footage the compressed timeline does not show
        keepPlayheadInKept()
        if rebuild { rebuildItems() }
        if haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    // MARK: - Properties sheets: changes show as they are made

    /// The project as it was when a properties sheet opened: Cancel puts it back, Done turns the whole visit into one undo step.
    @ObservationIgnored private var sheetSnapshot: EditProject?

    func beginSheetEdit() {
        if isPlaying { pause() }
        if sheetSnapshot == nil { sheetSnapshot = project }
    }

    /// A change made in an open sheet: applied at once, with no undo entry of its own.
    private func liveEdit(rebuild: Bool = true, _ edit: (inout EditProject) throws -> Void) {
        guard sheetSnapshot != nil else { perform(edit); return }
        var copy = project
        do { try edit(&copy) } catch { flash(error.localizedDescription, error: true); return }
        guard copy != project else { return }
        apply(copy, rebuild: rebuild, haptic: false)
    }

    func endSheetEdit(keep: Bool) {
        guard let snapshot = sheetSnapshot else { return }
        sheetSnapshot = nil
        guard snapshot != project else { return }
        if keep { undoStack.append(snapshot); redoStack.removeAll() } else { apply(snapshot) }
    }

    /// Set when a lane piece is double tapped: the view opens that piece's properties (overlay, subtitle or sound).
    var propertiesRequest: LaneKind?

    func flash(_ text: String, error: Bool = false) {
        toast = text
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
        guard !shown.contains(key), !CommandLine.arguments.contains("-ui-test") else { return }
        shown.append(key)
        UserDefaults.standard.set(shown, forKey: Self.hintsKey)
        flash(text)
    }

    // MARK: - What the export will copy and what it will re-encode

    /// Per kept cut: copied as is, copied with the start re-encoded, sound re-encoded, or re-encoded whole. Computed a moment
    /// after each edit from the same planner the export uses, so the timeline shows what will happen before it does.
    private(set) var cutKinds: [UUID: CutExporter.SegmentKind] = [:]
    @ObservationIgnored private var kindsTask: Task<Void, Never>?

    /// Seconds of the kept footage that stay an exact copy, and seconds that are re-encoded (picture or sound).
    var losslessSummary: (copied: Double, reencoded: Double)? {
        guard !cutKinds.isEmpty else { return nil }
        var copied = 0.0, reencoded = 0.0
        for cut in project.cuts where !cut.isDeleted {
            guard let kind = cutKinds[cut.id] else { continue }
            let seconds = cut.timelineDuration.seconds
            switch kind {
            case .exact: copied += seconds
            case .partial(let head): copied += max(seconds - head, 0); reencoded += min(head, seconds)
            case .sound, .render: reencoded += seconds
            }
        }
        return (copied, reencoded)
    }

    private func scheduleKinds() {
        kindsTask?.cancel()
        kindsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { await self?.refreshKinds() }
        }
    }

    private func refreshKinds() async {
        guard project.hasKeptCuts, project.clips.allSatisfy({ videos[$0.id] != nil && grids[$0.id] != nil }) else { cutKinds = [:]; return }
        do {
            let (plan, segmentOfCut) = try project.editPlanWithMap(source: { SourceRef(url: self.videos[$0.id]!.url) }, joinFade: exportOptions().joinFade)
            var known: [SourceRef: FrameGrid] = [:]
            for clip in project.clips { if let video = videos[clip.id], let grid = grids[clip.id] { known[SourceRef(url: video.url)] = grid } }
            let kinds = try await CutExporter.segmentKinds(plan: plan, options: await options(for: plan), grids: known)
            var result: [UUID: CutExporter.SegmentKind] = [:]
            for (index, cut) in project.cuts.enumerated() {
                guard let segment = segmentOfCut[index], kinds.indices.contains(segment) else { continue }
                var kind = kinds[segment]
                // a dissolve re-encodes a short stretch of this cut even when the rest is copied
                if case .exact = kind, project.canDissolve(afterCutAt: index), cut.transitionOut != nil {
                    kind = .partial(seconds: project.dissolveLength(afterCutAt: index).seconds)
                }
                result[cut.id] = kind
            }
            cutKinds = result
        } catch {
            cutKinds = [:]
        }
    }

    // MARK: - Export care (awake, background time, notification, estimates)

    /// When the running export started, and about how big the file will be (the kept footage at its own bit rates).
    private(set) var exportStartedAt: Date?
    private(set) var estimatedExportBytes: Int64 = 0
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private func estimateExportBytes(spec: OutputSpec? = nil) -> Int64 {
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

    /// Draw the subtitles into the picture on export (otherwise they are only offered as an .srt file).
    var burnSubtitles = false
    var hasSubtitles: Bool { !(project.subtitles ?? []).isEmpty }
    /// The subtitles as an .srt file in the temporary folder (nil without subtitles).
    func srtFileURL() -> URL? {
        guard hasSubtitles else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(project.name.isEmpty ? "BOKKI" : project.name).srt")
        do { try project.srt().write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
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
    private(set) var exportElapsed: TimeInterval?
    private(set) var exportedContainer: OutputContainer = .mov

    var showOutputOptions = false
    /// A new edit starts by asking for the frame (shape, size) or to match the first video.
    var showStartCanvas = false
    /// A new edit asks for its frame once the first videos are in (there is no first video to match before that).
    @ObservationIgnored private var startCanvasPending = false
    private func noteFirstVideos(wasEmpty: Bool) {
        guard wasEmpty, !project.clips.isEmpty, startCanvasPending else { return }
        startCanvasPending = false
        showStartCanvas = true
    }
    /// Display size of the reference clip (the picture size the export has without a choice), filled in by `refreshOutput`.
    private(set) var referenceSize: CGSize?
    /// What the current choice gives: the frame and the estimated file size (nil spec = the export stays as it is).
    private(set) var outputSpec: OutputSpec?
    private(set) var outputEstimateBytes: Int64 = 0
    /// nil keeps the reference clip's frame rate; otherwise every cut is re-encoded at this rate.
    var outputFrameRate: Double? = nil { didSet { outputChanged() } }
    /// The rates offered: the usual ones up to the first video's own (a higher rate would only repeat frames).
    var frameRateChoices: [Double] {
        let reference = project.cuts.first(where: { !$0.isDeleted }).flatMap { clipFPS[$0.clipID] } ?? 30
        return [24, 25, 29.97, 30, 50, 59.94, 60].filter { $0 <= reference + 0.1 }
    }
    static func frameRateLabel(_ fps: Double) -> String { fps == fps.rounded() ? "\(Int(fps)) fps" : String(format: "%.2f fps", fps) }
    var isOutputOriginal: Bool { outputCanvas == .original && outputPreset == .original && outputFrameRate == nil }

    private func outputChanged() {
        Task { await refreshOutput() }
        scheduleKinds()
    }

    /// Recomputes the frame and size estimate for the choice made in the output sheet.
    func refreshOutput() async {
        guard project.hasKeptCuts, project.clips.allSatisfy({ videos[$0.id] != nil }),
              let plan = try? project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }),
              let size = try? await CutExporter.referenceDisplaySize(plan: plan) else { outputSpec = nil; return }
        referenceSize = size
        outputSpec = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size, frameRate: outputFrameRate)
        outputEstimateBytes = estimateExportBytes(spec: outputSpec)
        if outputSpec != previewSpec { previewSpec = outputSpec; rebuildItems() }       // the preview shows the chosen frame
    }
    @ObservationIgnored private var previewSpec: OutputSpec?

    /// What the exported file will be like, shown in the output sheet: picture size, frame rate, quality, bit rate and sound.
    /// With nothing changed it is the reference clip's own (copied exactly where possible); otherwise the chosen frame.
    struct OutputSummary { var resolution: String; var frameRate: String; var quality: String; var bitRate: String; var audio: String }

    var outputSummary: OutputSummary? {
        let kept = project.cuts.filter { !$0.isDeleted }
        guard let first = kept.first, let info = clipInfo[first.clipID] else { return nil }
        let seconds = kept.reduce(0.0) { $0 + $1.timelineDuration.seconds }
        let quality: String
        switch outputPreset {
        case .original: quality = outputSpec == nil ? tr("Original quality", "원본 화질") : tr("Original-based", "원본 기준")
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
        if !isOutputOriginal, let size = try? await CutExporter.referenceDisplaySize(plan: plan) {
            options.output = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size, frameRate: outputFrameRate)
        }
        return options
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
    private func beginExportCare() {
        UIApplication.shared.isIdleTimerDisabled = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "bokki.export") { [weak self] in
            // out of background time: the encoder is stopped by the system; say so instead of staying silent
            self?.notifyIfAway(title: tr("Export paused", "내보내기가 멈췄습니다"), body: tr("Open BOKKI to continue; keep it open until the export is done.", "BOKKI를 열어 이어서 진행하세요. 끝날 때까지 앱을 열어 두세요."))
            self?.endExportCare()
        }
    }

    private func endExportCare() {
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    /// A local notification, only when the app is not on screen.
    private func notifyIfAway(title: String, body: String) {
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
    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { self?.autosaveNow() }
        }
    }

    /// Writes the edit now (no pause, no toast). An empty project is never written.
    func autosaveNow() {
        autosaveTask?.cancel()
        guard !project.clips.isEmpty else { return }
        project.playhead = RationalTime(time)
        guard store.save(project) else { return }
        hasUnsavedChanges = false
        isNewProject = false
        UserDefaults.standard.set(project.id.uuidString, forKey: Self.restoreKey)
    }


    /// Writes the edit data (JSON) into the app. The Photos original is untouched.
    @discardableResult
    func save() -> Bool {
        if isPlaying { pause() }
        project.playhead = RationalTime(time)
        guard store.save(project) else { flash(tr("Couldn't save", "저장하지 못했습니다")); return false }
        hasUnsavedChanges = false
        isNewProject = false
        return true
    }

    // MARK: - Export (lossless, verified before it reaches the album)

    /// "Save as video" starts the export right away; what is copied and what is re-encoded is shown while it runs
    /// and in the report at the end, not as a question first.
    func requestExport() async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        do {
            let plan = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportOptions().joinFade)
            // the preview is estimated without rendering the dissolves (that happens in the export itself)
            exportPreview = try await CutExporter.preview(plan: plan, options: await options(for: plan))
            canFallBack = false
            startExport()
        } catch {
            flash(error.localizedDescription)
        }
    }

    /// Runs the export in a task the user can cancel.
    func startExport(fallback: Bool = false) {
        exportTask?.cancel()
        unverifiedExport = nil
        exportTask = Task { await export(fallback: fallback) }
    }

    /// Stops a running export; nothing is saved to the library.
    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        unverifiedExport = nil
        exportStage = .idle
    }

    /// Closes the export sheet after a failure; a kept unverified file is thrown away.
    func dismissExport() {
        unverifiedExport = nil
        exportStage = .idle
    }

    /// Saves the export that failed verification as it is (the user's choice): the sound layers are mixed in without the
    /// mix check, the library record says it was not verified, and the result lists what the verification found.
    func saveUnverifiedExport() {
        guard let kept = unverifiedExport else { return }
        exportTask?.cancel()
        exportTask = Task {
            exportStage = .saving
            var mixedFiles: [URL] = []
            defer { for url in mixedFiles { try? FileManager.default.removeItem(at: url) } }
            do {
                var saved = kept.url
                var notes = kept.notes
                if !kept.audio.isEmpty {
                    let mixedURL = FileManager.default.temporaryDirectory.appendingPathComponent("export-mixed-\(UUID().uuidString).\(kept.url.pathExtension)")
                    mixedFiles.append(mixedURL)
                    let mix = try await AudioMix.apply(exported: kept.url, audio: kept.audio, to: mixedURL, container: kept.url.pathExtension == "mp4" ? .mp4 : .mov)
                    notes += mix.notes
                    if mix.mixed { saved = mixedURL }
                }
                let firstClipID = project.cuts.first(where: { !$0.isDeleted })?.clipID
                let original = project.clip(firstClipID ?? UUID()).flatMap { library.asset(id: $0.assetIdentifier) }
                let id = try await library.saveVideo(at: saved, like: original)
                exportElapsed = nil
                project.lastExport = ExportRecord(assetIdentifier: id, date: Date(), verified: false)
                save()
                notes.append(tr("Saved without verification. What the check found:", "검증하지 않고 저장했습니다. 검증에서 발견한 것:") + "\n" + kept.failures.joined(separator: "\n"))
                unverifiedExport = nil
                exportStage = .done(notes: notes)
                AppLog.shared.log("export saved UNVERIFIED: \(project.clips.count) clips, failures: \(kept.failures.joined(separator: " | "))")
                UserDefaults.standard.removeObject(forKey: Self.restoreKey)
                notifyIfAway(title: tr("Export saved", "내보내기 저장"), body: tr("Saved without verification.", "검증 없이 저장했습니다."))
            } catch is CancellationError {
                exportStage = .idle
            } catch {
                exportStage = .failed(error.localizedDescription)
                AppLog.shared.log("unverified save failed: \(error.localizedDescription)")
            }
        }
    }

    func export(fallback: Bool = false) async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        exportStage = .exporting(0)
        canFallBack = false
        exportStartedAt = Date()
        beginExportCare()
        defer { endExportCare() }
        let container = outputContainer
        exportedContainer = container
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString).\(container.fileExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            // dissolves are rendered first, as short clips the rest of the export copies like any other footage
            let wanted = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportOptions().joinFade,
                                              audioFile: { self.musicURL(for: $0).map { SourceRef(url: $0) } })
            // Timing of every export goes to the app log (a few lines per cut), so an uploaded log shows where a slow export
            // spent its time; the -export harness also writes them to Documents/export-perf.log.
            let started = Date()
            let perfPath = CommandLine.arguments.contains("-export")
                ? (try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))?.appendingPathComponent("export-perf.log") : nil
            if let perfPath { try? "".write(to: perfPath, atomically: true, encoding: .utf8) }
            CutExporter.perfTrace = { line in
                let stamped = String(format: "[%7.1f s] %@", Date().timeIntervalSince(started), line)
                AppLog.shared.log("perf " + stamped)
                guard let perfPath, let h = try? FileHandle(forWritingTo: perfPath) else { return }
                h.seekToEndOfFile(); h.write(Data((stamped + "\n").utf8)); try? h.close()
            }
            defer { CutExporter.perfTrace = nil }
            var options = await options(for: wanted)
            estimatedExportBytes = estimateExportBytes(spec: options.output)
            let prepared = try await DissolvePlan.prepare(wanted, output: options.output, burnSubtitles: burnSubtitles)
            defer { prepared.cleanup() }
            let plan = prepared.plan
            if fallback { options.forceRender = Set(plan.segments.indices.filter { !plan.segments[$0].prerendered }) }
            exportPreview = try await CutExporter.preview(plan: plan, options: options)
            // Copy what can be copied exactly, verify, and re-encode only the cuts that fail (instead of failing the export):
            // the cuts that verified stay exact copies.
            let (exportNotes, report, _) = try await CutExporter.exportVerified(
                plan: plan, destination: temp, container: container, options: options,
                onRound: { [weak self] _ in Task { @MainActor in if self?.exportStage != .idle { self?.exportStage = .exporting(0) } } },
                progress: { [weak self] p in
                    Task { @MainActor in if case .exporting = self?.exportStage { self?.exportStage = .exporting(p) } }
                },
                verifyProgress: { [weak self] p in
                    Task { @MainActor in if let self, self.exportStage != .idle, self.exportStage != .saving { self.exportStage = .verifying(p) } }
                })
            var notes = prepared.notes + exportNotes
            var mixedFiles: [URL] = []
            try Task.checkCancellation()
            guard report.ok else {
                canFallBack = !fallback
                // the file stays (the export's own temp file is removed on the way out) so the user can save it unverified
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("export-unverified-\(UUID().uuidString).\(container.fileExtension)")
                try? FileManager.default.removeItem(at: keep)
                if (try? FileManager.default.copyItem(at: temp, to: keep)) != nil {
                    unverifiedExport = UnverifiedExport(url: keep, notes: notes + report.notes, failures: report.failures, audio: await AudioMix.mixable(plan.audio).segments)
                }
                throw PhotoError.unsupported(tr("Verification failed, so nothing was saved to your library.\n", "검증에 실패해 앨범에 저장하지 않았습니다.\n") + report.failures.joined(separator: "\n"))
            }
            try Task.checkCancellation()
            // sound laid over the picture (music, a video's sound): mixed into a copy of the verified export and checked again
            var saved = temp
            var mixNotes: [String] = []
            let mixable = await AudioMix.mixable(plan.audio)
            mixNotes = mixable.notes
            if !mixable.segments.isEmpty {
                exportStage = .verifying(0)
                let mixedURL = FileManager.default.temporaryDirectory.appendingPathComponent("export-mixed-\(UUID().uuidString).\(container.fileExtension)")
                mixedFiles.append(mixedURL)
                let mix = try await AudioMix.apply(exported: temp, audio: mixable.segments, to: mixedURL, container: container)
                mixNotes += mix.notes
                if mix.mixed {
                    let mixReport = try await AudioMix.verify(original: temp, mixed: mixedURL, audio: mixable.segments)
                    guard mixReport.ok else {
                        throw PhotoError.unsupported(tr("The mixed sound didn't verify, so nothing was saved to your library.\n", "섞은 소리가 검증을 통과하지 못해 앨범에 저장하지 않았습니다.\n") + mixReport.failures.joined(separator: "\n"))
                    }
                    mixNotes += mixReport.details
                    saved = mixedURL
                }
            }
            defer { for url in mixedFiles { try? FileManager.default.removeItem(at: url) } }
            try Task.checkCancellation()
            exportStage = .saving
            let firstClipID = project.cuts.first(where: { !$0.isDeleted })?.clipID
            let original = project.clip(firstClipID ?? UUID()).flatMap { library.asset(id: $0.assetIdentifier) }
            let id = try await library.saveVideo(at: saved, like: original)
            exportElapsed = exportStartedAt.map { Date().timeIntervalSince($0) }
            project.lastExport = ExportRecord(assetIdentifier: id, date: Date(), verified: true)
            save()
            notes += mixNotes
            exportStage = .done(notes: notes + report.notes)
            AppLog.shared.log("export ok: \(project.clips.count) clips, verified \(report.ok), notes: \((notes + report.notes).joined(separator: " | "))")
            UserDefaults.standard.removeObject(forKey: Self.restoreKey)          // finished: the next launch starts empty
            notifyIfAway(title: tr("Export finished", "내보내기 완료"), body: tr("The video is in your library.", "영상을 앨범에 저장했습니다."))
            if CommandLine.arguments.contains("-export") {
                var text = "EXPORT OK verified=\(report.ok)\n" + report.details.joined(separator: "\n") + "\nsaved asset: \(id)"
                // read the saved video back from Photos and look at its content (frame numbers and tone bursts of the test clips)
                if let saved = library.asset(id: id), let url = try? await library.localVideo(for: saved).url, let result = try? await ContentAnalyzer.analyze(url) {
                    text += "\nREAD BACK FROM PHOTOS: " + ContentAnalyzer.summary(result)
                }
                writeDebug("export.log", text)
            }
        } catch is CancellationError {
            exportStage = .idle
        } catch {
            exportStage = .failed(error.localizedDescription)
            AppLog.shared.log("export failed: \(error.localizedDescription)")
            notifyIfAway(title: tr("Export failed", "내보내지 못했습니다"), body: error.localizedDescription)
            if CommandLine.arguments.contains("-export") { writeDebug("export.log", "EXPORT FAILED: \(error.localizedDescription)") }
        }
    }

    // MARK: - Thumbnails and waveform

    private func startThumbnails(for clip: ClipRef) {
        guard let video = videos[clip.id] else { return }
        let seconds = clip.duration.seconds
        let count = max(8, min(150, Int(seconds / 0.35)))
        let times = (0..<count).map { CMTime(seconds: seconds * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        thumbnails[clip.id] = ThumbnailSet(times: times, images: Array(repeating: nil, count: count))
        let id = clip.id
        Task.detached(priority: .utility) { [weak self] in
            AppLog.shared.crumb("thumbnails: start (\(count))")
            let generator = AVAssetImageGenerator(asset: video)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 200, height: 200)
            let slack = CMTime(seconds: 0.4, preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = slack
            generator.requestedTimeToleranceAfter = slack
            var batch: [(Int, UIImage)] = []
            for await result in generator.images(for: times) {
                guard case .success(let requested, let image, _) = result,
                      let index = times.firstIndex(where: { CMTimeCompare($0, requested) == 0 }) else { continue }
                batch.append((index, UIImage(cgImage: image)))
                if batch.count >= 6 {
                    let chunk = batch; batch = []
                    await MainActor.run { self?.applyThumbnails(chunk, clipID: id) }
                }
            }
            let rest = batch
            AppLog.shared.crumb("thumbnails: done")
            await MainActor.run { self?.applyThumbnails(rest, clipID: id) }
        }
    }

    private func applyThumbnails(_ batch: [(Int, UIImage)], clipID: UUID) {
        guard var set = thumbnails[clipID] else { return }
        for (i, image) in batch where i < set.images.count { set.images[i] = image }
        thumbnails[clipID] = set
    }

    private func startWaveform(for clip: ClipRef) {
        guard let video = videos[clip.id] else { return }
        let id = clip.id
        Task.detached(priority: .utility) { [weak self] in
            AppLog.shared.crumb("waveform: start")
            let result = await Waveform.peaks(of: video)
            AppLog.shared.crumb("waveform: done")
            await MainActor.run { self?.peaks[id] = result }
        }
    }
}

extension EditorModel {
    var isExporting: Bool {
        switch exportStage {
        case .exporting, .verifying, .saving: true
        default: false
        }
    }

    func rename(_ name: String) {
        project.name = name.trimmingCharacters(in: .whitespaces)
        hasUnsavedChanges = true
    }

    /// Appends videos to the timeline. Everything is checked first: clips that cannot be joined without
    /// re-encoding are refused with the reasons, and nothing changes.
    /// Takes a video (with all its cuts) out of the edit. Undoable; the last video stays.
    func removeClip(_ id: UUID) {
        guard project.clips.count > 1 else { return }
        perform { $0.removeClip(id) }
        flash(tr("Video removed. Undo brings it back.", "영상을 삭제했습니다. 실행 취소로 되돌릴 수 있습니다."))
    }

    func addClips(_ assets: [PHAsset]) async {
        do {
            var added: [(ClipRef, AVURLAsset)] = []
            for asset in assets { added.append(try await library.makeClip(for: asset)) }
            let existing = project.clips.compactMap { videos[$0.id]?.url }
            let join = try await JoinCheck.evaluate(existing + added.map { $0.1.url })
            guard join.refused.isEmpty else { throw PhotoError.unsupported(JoinCheck.refusedMessage + join.refused.joined(separator: "\n")) }
            if !join.reencoded.isEmpty { flash(JoinCheck.reencodeNotice) }
            for (clip, video) in added {
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
            }
            let clips = added.map(\.0)
            let wasEmpty = project.clips.isEmpty
            perform { p in clips.forEach { p.addClip($0) } }
            noteFirstVideos(wasEmpty: wasEmpty)
            if wasEmpty { hint("insert", tr("Insert adds overlays, pictures, music and subtitles.", "삽입 메뉴에서 오버레이·사진·음악·자막을 넣을 수 있어요.")) }
            else if project.clips.count >= 2 { hint("swipe", tr("Swipe the preview sideways to go to the next video.", "미리보기를 옆으로 쓸면 다음 영상으로 갑니다.")) }
            refitIfNotZoomed()
            for clip in clips { startThumbnails(for: clip); startWaveform(for: clip) }
            lastAddedClipID = clips.last?.id
            Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if lastAddedClipID == clips.last?.id { lastAddedClipID = nil } }
            flash(tr("Added \(clips.count) video\(clips.count == 1 ? "" : "s")", "영상 \(clips.count)개를 추가했습니다"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Audio track (music and sound of videos)

extension EditorModel {
    static var audioFolder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BOKKI/Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func musicURL(for clip: AudioClip) -> URL? { clip.fileName.map { Self.audioFolder.appendingPathComponent($0) } }

    var selectedAudio: AudioClip? { selectedAudioID.flatMap { id in project.audioList.first { $0.id == id } } }

    /// Reads the sound track of the music files the project uses (the preview needs them as tracks).
    func loadMusicTracks() async {
        for clip in project.audioList where clip.fileName != nil && musicTracks[clip.id] == nil {
            guard let url = musicURL(for: clip) else { continue }
            let asset = AVURLAsset(url: url)
            musicAssets[clip.id] = asset
            musicTracks[clip.id] = try? await asset.loadTracks(withMediaType: .audio).first
        }
    }

    /// Copies a music file into the app's own folder (the app never touches the original) and puts it on the audio track at the playhead.
    func addMusic(from url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let stored = "\(UUID().uuidString)-\(url.lastPathComponent)"
            let target = Self.audioFolder.appendingPathComponent(stored)
            try FileManager.default.copyItem(at: url, to: target)
            let asset = AVURLAsset(url: target)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                try? FileManager.default.removeItem(at: target)
                throw PhotoError.unsupported(tr("That file has no sound.", "그 파일에는 소리가 없습니다."))
            }
            let length = try await asset.load(.duration)
            let clip = AudioClip(fileName: stored, displayName: url.deletingPathExtension().lastPathComponent, start: RationalTime(.zero), end: RationalTime(length),
                                 timelineStart: RationalTime(time))
            musicAssets[clip.id] = asset
            musicTracks[clip.id] = track                         // before the edit: the preview it rebuilds needs the track
            perform { try $0.addAudio(clip) }
            selectedAudioID = clip.id; selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil
            flash(tr("Added \(clip.displayName). Drag it on the sound lane to move it.", "\(clip.displayName)을(를) 추가했습니다. 소리 줄에서 끌어 옮길 수 있습니다."))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Puts the sound of videos from the album on the audio track, one after another from the playhead.
    func addVideoSounds(_ assets: [PHAsset]) async {
        defer { pendingEmptySeconds = nil; pendingEmptyStart = nil }
        do {
            var added: [(ClipRef, AVURLAsset)] = []
            for asset in assets { added.append(try await library.makeClip(for: asset)) }
            for (clip, video) in added {
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
            }
            var ids: [UUID] = []
            var at = pendingEmptyStart.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? time
            perform { p in
                for (clip, _) in added {
                    let id = try p.addVideoSound(clip: clip, atTimeline: at, range: emptyRange(for: clip))
                    ids.append(id)
                    if let audio = p.audioList.first(where: { $0.id == id }) { at = audio.timelineEnd }
                }
            }
            for (clip, _) in added { startThumbnails(for: clip); startWaveform(for: clip) }
            selectedAudioID = ids.last; selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil
            flash(tr("Added the sound of \(added.count) video\(added.count == 1 ? "" : "s")", "영상 \(added.count)개의 소리를 추가했습니다"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Takes the sound off the selected (or playhead's) cut and puts it on the audio track.
    func detachTargetCutSound() {
        guard let id = targetCut?.id else { return }
        var newID: UUID?
        perform { newID = try $0.detachSound(cutID: id) }
        if let newID { selectedAudioID = newID; selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil; flash(tr("Sound moved to the audio track", "소리를 오디오 트랙으로 옮겼습니다")) }
    }

    func applyAudioLook(volume: Double, fadeIn: Double, fadeOut: Double) {
        guard let id = selectedAudioID else { return }
        liveEdit { try $0.setAudioLook(audioID: id, volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) }
    }

    func removeSelectedAudio() {
        guard let id = selectedAudioID else { return }
        perform { try $0.removeAudio(audioID: id) }
        selectedAudioID = nil
        flash(tr("Sound removed", "소리를 삭제했습니다"))
    }

    private func audioSourceDuration(_ clip: AudioClip) -> CMTime {
        if let id = clip.clipID, let video = project.clip(id) { return video.duration.cmTime }
        return musicAssets[clip.id]?.duration ?? clip.end.cmTime
    }
}

// MARK: - Overlays (the second video track)

extension EditorModel {
    var selectedOverlay: OverlayClip? { selectedOverlayID.flatMap { id in project.overlayList.first { $0.id == id } } }

    /// Adds videos on the overlay track, one after another from the playhead. No format check: the export re-encodes what is under them.
    func addOverlays(_ assets: [PHAsset]) async {
        defer { pendingEmptySeconds = nil; pendingEmptyStart = nil }
        do {
            var added: [(ClipRef, AVURLAsset)] = []
            for asset in assets { added.append(try await library.makeClip(for: asset)) }
            for (clip, video) in added {
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
            }
            var ids: [UUID] = []
            var at = pendingEmptyStart.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? time
            perform { p in
                for (clip, _) in added {
                    let id = try p.addOverlay(clip, atTimeline: at, range: emptyRange(for: clip))
                    ids.append(id)
                    if let overlay = p.overlayList.first(where: { $0.id == id }) { at = overlay.timelineEnd }
                }
            }
            for (clip, _) in added { startThumbnails(for: clip); startWaveform(for: clip) }
            selectedOverlayID = ids.last; selectedCutID = nil; selectedGapCutID = nil
            flash(tr("Added \(added.count) overlay\(added.count == 1 ? "" : "s"). Drag it on the top lane to move it.", "오버레이 \(added.count)개를 추가했습니다. 위쪽 줄에서 끌어 옮길 수 있습니다."))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Moves the selected (or playhead's) base cut to the overlay track where it is on the timeline.
    func moveTargetCutToOverlay() {
        guard let id = targetCut?.id else { return }
        var newID: UUID?
        perform { newID = try $0.moveCutToOverlay(cutID: id) }
        if let newID { selectedOverlayID = newID; selectedCutID = nil; selectedGapCutID = nil; flash(tr("Moved to the overlay track", "오버레이 트랙으로 옮겼습니다")) }
    }

    /// The picture frame everything is drawn in: the first base video's display size (its natural size with its rotation).
    var canvasDisplaySize: CGSize? {
        if let spec = outputSpec { return spec.size }
        guard let reference = project.cuts.first(where: { !$0.isDeleted })?.clipID ?? project.cuts.first?.clipID else { return nil }
        return displaySize(of: reference)
    }

    func displaySize(of clipID: UUID) -> CGSize? {
        guard let size = naturalSizes[clipID], let t = clipTransforms[clipID] else { return nil }
        let rect = CGRect(origin: .zero, size: size).applying(t)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    /// Sets only the look of the selected overlay (the preview's drag and pinch end here: one undo step).
    func applyOverlayStyle(_ style: OverlayStyle) {
        guard let id = selectedOverlayID else { return }
        perform { try $0.setOverlayStyle(style, overlayID: id) }
    }

    func applyOverlaySettings(_ style: OverlayStyle, muted: Bool, volume: Double) {
        guard let id = selectedOverlayID else { return }
        liveEdit { p in
            try p.setOverlayStyle(style, overlayID: id)
            try p.setOverlayAudio(muted: muted, volume: volume, overlayID: id)
        }
    }

    func removeSelectedOverlay() {
        guard let id = selectedOverlayID else { return }
        perform { try $0.removeOverlay(overlayID: id) }
        selectedOverlayID = nil
        flash(tr("Overlay removed", "오버레이를 삭제했습니다"))
    }
}

// MARK: - Debug scripting (launch arguments), used to capture UI states without touch input

extension EditorModel {
    func runDemo() async {
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let d = duration.seconds
        func at(_ f: Double) -> CMTime { CMTime(seconds: d * f, preferredTimescale: 600) }
        scrub(to: at(0.30)); split()
        try? await Task.sleep(nanoseconds: 300_000_000)
        scrub(to: at(0.62)); split()
        try? await Task.sleep(nanoseconds: 300_000_000)
        scrub(to: at(0.46)); selectedCutID = nil; selectCut(atTimeline: time)
        toggleDeleteOfTarget()
        try? await Task.sleep(nanoseconds: 300_000_000)
        scrub(to: at(0.50))
    }
}

extension EditorModel {
    /// `-layers`: a subtitle over the first fifth, the next library video as a PiP from 40 %, the sound of the one after from 10 %
    /// (export test of every layer at once, with the subtitles burned in). `-layers=sub|pip|music`, or a comma list of them,
    /// adds only those.
    func addDemoLayers(library: PhotoLibrary) async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        let spec = CommandLine.arguments.first { $0.hasPrefix("-layers=") }.map { String($0.dropFirst("-layers=".count)) } ?? "all"
        let which = spec == "all" ? ["pip", "music", "sub"] : spec.split(separator: ",").map(String.init)
        let d = duration.seconds
        func at(_ f: Double) -> CMTime { CMTime(seconds: d * f, preferredTimescale: 600) }
        let own = Set(project.clips.map(\.assetIdentifier))
        var others: [PHAsset] = []
        library.videos.enumerateObjects { a, _, stop in if !own.contains(a.localIdentifier), a.duration >= 3 { others.append(a) }; if others.count >= 2 { stop.pointee = true } }
        if which.contains("pip"), let pip = others.first {
            scrub(to: at(0.4))
            // the demo overlay is cut at the end of the picture: one that runs past it makes the movie longer (see
            // `editPlan`), which is its own case and not what a demo of "every layer at once" is for
            pendingEmptySeconds = max(0, d - d * 0.4)
            await addOverlays([pip])
        }
        if which.contains("music"), others.count > 1 { scrub(to: at(0.1)); await addVideoSounds([others[1]]) }
        if which.contains("sub") {
            scrub(to: at(0.2))
            // `-subtitle=...` puts the text on it (store screenshots); the default names what the run is for
            let text = CommandLine.arguments.first { $0.hasPrefix("-subtitle=") }.map { String($0.dropFirst("-subtitle=".count)) } ?? "BOKKI 자막 burn-in test"
            if let id = addSubtitle() { perform { try $0.setSubtitleText(id: id, text: text) } }
            burnSubtitles = true
        }
        selectLayer(nil)
        AppLog.shared.log("demo layers (\(spec)): overlays \(project.overlayList.count), sounds \(project.audioList.count), subtitles \(project.subtitleList.count)")
    }

    /// `-speed2`: first kept cut at 2x, the last kept cut at half volume (export test of the re-encode path).
    func applyDemoAdjustments() {
        let kept = project.cuts.filter { !$0.isDeleted }
        guard let first = kept.first, let last = kept.last else { return }
        selectedCutID = first.id
        adjustTarget(speed: 2, volume: 1, muted: false)
        selectedCutID = last.id
        adjustTarget(speed: 1, volume: 0.5, muted: false)
    }

    /// Plays from the start and logs the playhead; a jump over the deleted cut proves playback skips it.
    func runPlayTest() async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        scrub(to: .zero)
        var lines = ["playtest: timeline \(String(format: "%.3f", duration.seconds))s kept \(String(format: "%.3f", project.keptDuration.seconds))s"]
        for (i, c) in project.cuts.enumerated() {
            lines.append(String(format: "  cut %d: %.3f..%.3f deleted=%@", i, project.timelineStart(ofCutAt: i).seconds, project.timelineStart(ofCutAt: i).seconds + c.timelineDuration.seconds, c.isDeleted ? "Y" : "N"))
        }
        play()
        var last = time.seconds, maxJump = 0.0, jumpFrom = 0.0, jumpTo = 0.0
        var inDeleted = 0, samples = 0
        for _ in 0..<130 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let t = time.seconds; samples += 1
            if t - last > maxJump { maxJump = t - last; jumpFrom = last; jumpTo = t }
            last = t
            if project.cuts.enumerated().contains(where: { i, c in c.isDeleted && t > project.timelineStart(ofCutAt: i).seconds + 0.02 && t < project.timelineStart(ofCutAt: i).seconds + c.timelineDuration.seconds - 0.02 }) { inDeleted += 1 }
            if !isPlaying { break }
        }
        lines.append(String(format: "samples=%d, playhead inside a deleted cut: %d samples, biggest jump %.3fs (%.3f -> %.3f), still playing=%@, end time=%.3f", samples, inDeleted, maxJump, jumpFrom, jumpTo, isPlaying ? "Y" : "N", time.seconds))
        writeDebug("playtest.log", lines.joined(separator: "\n"))
    }

    func writeDebug(_ name: String, _ text: String) {
        guard let dir = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return }
        try? text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}


// MARK: - Timeline touches (scrub, trim, reorder, tap)

extension EditorModel {
    /// What the timeline draws: the live drag preview when there is one.
    var displayProject: EditProject { previewProject ?? project }

    /// How the timeline is drawn right now: everything, or only what plays (deleted footage closed up).
    /// It comes from the committed project, not from a drag preview, so a trim or a reorder does not make the
    /// whole timeline jump under the finger while it is being dragged.
    var timelineMapping: TimelineMapping { project.timelineMapping(compressDeleted: !showDeletedCuts) }

    var geometry: TimelineGeometry {
        TimelineGeometry(pointsPerSecond: pointsPerSecond, viewportWidth: viewportWidth, playhead: time.seconds, mapping: timelineMapping)
    }

    /// Switches the timeline between "only what plays" and "deleted cuts shown in place". The playhead stays on
    /// the same footage; when the deleted cuts come back into view it is only pushed out of one if it was sitting
    /// in one (which the compressed timeline never allows).
    func setShowDeletedCuts(_ value: Bool) {
        let changed = showDeletedCuts != value
        showDeletedCuts = value
        if changed { refitIfNotZoomed() }
        guard !value else { return }
        let before = time
        keepPlayheadInKept()
        if time != before { seekFull(time) }
    }

    /// A playhead moved by dragging `delta` points from `origin` (timeline seconds), on the drawn timeline.
    func scrubbedTime(origin: Double, delta: Double) -> Double {
        let mapping = timelineMapping
        guard mapping.isCompressed else { return origin - delta / pointsPerSecond }
        return mapping.timeline(mapping.display(origin) - delta / pointsPerSecond)
    }

    /// Keeps the playhead out of deleted footage while the timeline does not show it: a snap, a jump or a cut
    /// deleted under the playhead must not park it where nothing plays.
    func keepPlayheadInKept() {
        guard !showDeletedCuts, let playable = project.playableTime(from: time), playable != time else { return }
        time = playable
    }

    func touchBegan(x: Double) {
        lastSnap = nil
        lastLaneTap = nil
        logTouch("B\(Int(x))")
        if isPlaying { pause() }
        touch = TimelineInteraction()
        touch.begin(x: x, geometry: geometry, project: project, selected: selectedCutID)
        dragMode = touch.mode
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.touchHeld()
        }
        if longPressArmed { touchHeld() }
    }

    private func touchHeld() {
        logTouch("H")
        // with nothing selected the strip only scrubs: a cut has to be selected (tap) before it can be picked up
        guard selectedCutID != nil, touch.longPress() else { logTouch("Hfail"); return }
        dragMode = touch.mode
        if case .reorder(let i) = touch.mode { selectedCutID = project.cuts[i].id }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func touchMoved(x: Double) {
        if touchLog.last?.hasPrefix("M") != true { logTouch("M\(Int(x))") }
        if touch.update(x: x) { holdTask?.cancel(); logTouch("S\(Int(x))") }
        guard touch.moved || { if case .reorder = touch.mode { return true }; return false }() else { return }
        switch touch.mode {
        case .scrub:
            if let seconds = touch.scrubbedPlayhead(x: x, pointsPerSecond: pointsPerSecond, mapping: timelineMapping) {
                scrub(to: CMTime(seconds: seconds, preferredTimescale: 600))
            }
        case .trim(let i, let edge, _):
            guard let seconds = touch.trimmedSource(x: x, pointsPerSecond: pointsPerSecond), project.cuts.indices.contains(i) else { return }
            var copy = project
            if (try? copy.trim(cutID: project.cuts[i].id, edge: edge, to: CMTime(seconds: seconds, preferredTimescale: 600), snap: snapToGrid)) != nil { previewProject = copy }
        case .reorder(let i):
            guard project.cuts.indices.contains(i) else { return }
            let destination = project.reorderDestination(draggingIndex: i, x: x, geometry: geometry)
            var copy = project
            _ = try? copy.moveCut(cutID: project.cuts[i].id, toIndex: destination)
            previewProject = copy
        case .idle: break
        }
    }

    func touchEnded(x: Double) {
        holdTask?.cancel()
        defer { touch.end(); dragMode = .idle; previewProject = nil }
        switch touch.mode {
        case .scrub:
            if touch.isTap { selectCut(atTimeline: CMTime(seconds: geometry.seconds(forX: x), preferredTimescale: 600)) }
        case .trim, .reorder:
            if let preview = previewProject, preview != project {
                undoStack.append(project)
                redoStack.removeAll()
                commit(preview)
            }
        case .idle: break
        }
    }

    // MARK: Insert at the playhead, save frame

    /// Adds videos, either after the last cut or at the playhead (splitting the cut under it).
    func insertClips(_ assets: [PHAsset], atPlayhead: Bool) async {
        guard atPlayhead else { await addClips(assets); return }
        // the first video of an empty project is plain editing (the app starts empty), more videos are a join
        let firstOnly = project.clips.isEmpty && assets.count == 1
        do {
            var added: [(ClipRef, AVURLAsset)] = []
            for asset in assets { added.append(try await library.makeClip(for: asset)) }
            let existing = project.clips.compactMap { videos[$0.id]?.url }
            let join = try await JoinCheck.evaluate(existing + added.map { $0.1.url })
            guard join.refused.isEmpty else { throw PhotoError.unsupported(JoinCheck.refusedMessage + join.refused.joined(separator: "\n")) }
            if !join.reencoded.isEmpty { flash(JoinCheck.reencodeNotice) }
            for (clip, video) in added {
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
            }
            var at = time
            perform { p in
                for (clip, _) in added {
                    let id = try p.insertClip(clip, atTimeline: at, snap: { c, t in self.grids[c.id]?.nearest(t) ?? t })
                    if let i = p.cuts.firstIndex(where: { $0.id == id }) { at = p.timelineStart(ofCutAt: i) + p.cuts[i].timelineDuration }
                }
            }
            // the app starts on an empty editor, fitted to an empty timeline (the most zoomed in): the first videos
            // put in here must fit it again, as `addClips` does, or the timeline opens on a tenth of a second
            refitIfNotZoomed()
            for (clip, _) in added { startThumbnails(for: clip); startWaveform(for: clip) }
            await updateDissolveFrame()
            lastAddedClipID = added.last?.0.id
            let addedID = added.last?.0.id
            Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if lastAddedClipID == addedID { lastAddedClipID = nil } }
            flash(tr("Added \(added.count) video\(added.count == 1 ? "" : "s") at the playhead", "재생헤드 위치에 영상 \(added.count)개를 추가했습니다"))
            noteFirstVideos(wasEmpty: project.clips.count == added.count)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saves the frame under the playhead as a photo (exact frame of the source video).
    func saveCurrentFrame() async {
        guard let loc = project.location(atTimeline: time) else { return }
        let cut = project.cuts[loc.index]
        guard let video = videos[cut.clipID] else { return }
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            let (image, _) = try await generator.image(at: loc.sourceTime)
            let original = project.clip(cut.clipID).flatMap { library.asset(id: $0.assetIdentifier) }
            try await library.savePhoto(UIImage(cgImage: image), like: original)
            flash(tr("Frame saved to your library", "현재 프레임을 사진으로 저장했습니다"))
        } catch {
            flash(tr("Couldn't save the frame", "프레임을 저장하지 못했습니다"))
        }
    }

    var accessibilitySummary: String {
        let p = project
        let deleted = p.cuts.filter(\.isDeleted).count
        return tr("Playhead \(formatTime(time)) of \(formatTime(duration)), \(p.cuts.count) cuts, \(deleted) deleted",
                  "재생헤드 \(formatTime(time)) / \(formatTime(duration)), 컷 \(p.cuts.count)개, 삭제 \(deleted)개")
    }

    private func snapToGrid(_ clip: ClipRef, _ t: CMTime) -> CMTime { grids[clip.id]?.nearest(t) ?? t }
}


// MARK: - Debug: replay touch events through the same entry points the timeline gesture uses

extension EditorModel {
    func runTouchTest() async {
        var out: [String] = []
        func log(_ text: String) { out.append(text) }
        func edges() -> String { project.cuts.map { String(format: "%.3f-%.3f%@", $0.start.seconds, $0.end.seconds, $0.isDeleted ? "x" : "") }.joined(separator: " | ") }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let d = duration.seconds
        scrub(to: CMTime(seconds: d * 0.3, preferredTimescale: 600)); split()
        scrub(to: CMTime(seconds: d * 0.62, preferredTimescale: 600)); split()
        log("viewport \(viewportWidth) pps \(String(format: "%.1f", pointsPerSecond)) cuts: \(edges())")

        // 1) tap selects
        scrub(to: .zero)
        var spans = displayProject.cutSpans(geometry)
        let mid = (spans[1].lowerBound + spans[1].upperBound) / 2
        touchBegan(x: mid); touchEnded(x: mid)
        log("tap on cut 1 -> selected cut index \(project.cuts.firstIndex { $0.id == selectedCutID } ?? -1)")

        // 2) drag the end handle of the selected cut 60 pt to the right
        spans = displayProject.cutSpans(geometry)
        let handleX = spans[1].upperBound - 2
        let before = edges()
        touchBegan(x: handleX)
        log("touch on handle -> mode \(dragMode)")
        for step in stride(from: 10.0, through: 60.0, by: 10.0) { touchMoved(x: handleX + step); try? await Task.sleep(nanoseconds: 30_000_000) }
        let live = displayProject.cuts.map { String(format: "%.3f-%.3f", $0.start.seconds, $0.end.seconds) }.joined(separator: " | ")
        touchEnded(x: handleX + 60)
        log("trim end handle +60pt\n   before: \(before)\n   live:   \(live)\n   after:  \(edges())  total \(String(format: "%.3f", duration.seconds)) s (unchanged)")
        undo()
        log("undo -> \(edges()) (== before: \(edges() == before))")

        // 3) long press then drag the first cut to the far right = reorder
        spans = displayProject.cutSpans(geometry)
        let firstX = (spans[0].lowerBound + spans[0].upperBound) / 2
        touchBegan(x: firstX)
        try? await Task.sleep(nanoseconds: 700_000_000)
        log("held 0.7 s -> mode \(dragMode)")
        let farRight = spans[2].upperBound + 80
        touchMoved(x: firstX + 40); touchMoved(x: farRight)
        touchEnded(x: farRight)
        log("reorder first cut to the end -> \(edges())")
        undo()
        log("undo -> \(edges())")

        // 4) a plain drag scrubs
        let t0 = time.seconds
        selectedCutID = nil; touchBegan(x: 120); touchMoved(x: 70); touchMoved(x: 20); touchEnded(x: 20)
        log(String(format: "drag 100 pt left -> playhead %.3f s -> %.3f s (expected about +%.2f s)", t0, time.seconds, 100 / pointsPerSecond))
        log("accessibility value: \(accessibilitySummary)")
        writeDebug("touchtest.log", out.joined(separator: "\n"))
    }
}


extension EditorModel {
    /// What is selected, as one word: none, cut, gap, overlay, audio or subtitle. Only one lane can be selected at a
    /// time, so the order of these checks is the order of precedence, not a priority.
    var selectionKind: String {
        if selectedCutID != nil { return "cut" }
        if selectedGapCutID != nil { return "gap" }
        if selectedOverlayID != nil { return "overlay" }
        if selectedAudioID != nil { return "audio" }
        if selectedSubtitleID != nil { return "subtitle" }
        if selectedEmpty != nil { return "empty" }
        return "none"
    }

    /// "pps=48.3;playhead=2.07;sel=none;cuts=0.000-2.052,2.052-4.252x" — x marks a deleted cut. For UI tests only.
    var uiTestState: String {
        let cuts = project.cuts.map { String(format: "%.3f-%.3f%@", $0.start.seconds, $0.end.seconds, $0.isDeleted ? "x" : "") }.joined(separator: ",")
        let clipIndex = cutAtPlayhead.flatMap { clipOrder.firstIndex(of: $0.clipID) } ?? -1
        let dissolves = project.cuts.compactMap(\.transitionOut).map { String(format: "%.1f", $0) }.joined(separator: ",")
        // which video is where, by the start of its id: the lengths alone cannot tell two videos of the same length apart
        let order = clipOrder.map { String($0.uuidString.prefix(6)) }.joined(separator: ",")
        return String(format: "pps=%.4f;playhead=%.4f;total=%.4f;clip=%d;mode=%@;sel=%@;order=%@;touches=%@;dissolves=%@;cuts=%@", pointsPerSecond, time.seconds, project.timelineDuration.seconds, clipIndex, String(describing: dragMode), selectionKind, order, touchLog.joined(separator: " "), dissolves, cuts)
    }
}

// MARK: - Layer lanes (overlays and images above the clip, sound and subtitles below it)

enum LaneKind { case overlay, audio, subtitle }

extension EditorModel {
    struct LaneItem: Identifiable {
        var id: UUID
        var start: Double
        var end: Double
        var lane: Int
        var label: String
    }

    /// The pieces of a kind as the timeline draws them (the drag preview included).
    func laneItems(_ kind: LaneKind) -> [LaneItem] {
        let p = displayProject
        switch kind {
        case .overlay:
            return p.overlayList.map { LaneItem(id: $0.id, start: $0.timelineStart.seconds, end: $0.timelineEnd.seconds, lane: $0.lane,
                                                label: (p.clip($0.clipID).map { ($0.isImage ? "🖼 " : "") + $0.filename } ?? "") + ($0.isMuted ? "" : "  🔊")) }
        case .audio:
            return p.audioList.map { LaneItem(id: $0.id, start: $0.timelineStart.seconds, end: $0.timelineEnd.seconds, lane: $0.lane, label: $0.displayName) }
        case .subtitle:
            return p.resolvedSubtitles().map { LaneItem(id: $0.id, start: $0.start.seconds, end: $0.end.seconds, lane: 0, label: $0.segment.text) }
        }
    }

    func laneCount(_ kind: LaneKind) -> Int {
        (laneItems(kind).map(\.lane).max() ?? -1) + 1
    }

    /// The row of + that shows a kind's empty stretches: one once there is footage, none before. Text and music are
    /// what this editor is for, so their rows invite; an overlay is the rare case and gets a row only once there is one.
    func emptyRowCount(_ kind: LaneKind) -> Int { kind == .overlay || project.clips.isEmpty || laneCount(kind) > 0 ? 0 : 1 }

    var selectedLayer: (kind: LaneKind, id: UUID)? {
        if let id = selectedOverlayID { return (.overlay, id) }
        if let id = selectedAudioID { return (.audio, id) }
        if let id = selectedSubtitleID { return (.subtitle, id) }
        return nil
    }

    /// Lets go of every selected piece — cut, empty stretch, overlay, sound, subtitle. An add flow starts here: the
    /// piece being edited is released *before* its picker or text sheet covers the editor, so the tools row behind the
    /// sheet is the plain one and a dismissed sheet never comes back to another segment's half-finished selection.
    /// (`selectLayer(nil)` is not this: it keeps the cut selection on purpose, for the clip row's own back arrow.)
    func clearSelection() {
        selectedCutID = nil
        selectedGapCutID = nil
        selectedOverlayID = nil
        selectedAudioID = nil
        selectedSubtitleID = nil
        tappedEmpty = nil
    }

    func selectLayer(_ kind: LaneKind?, _ id: UUID? = nil) {
        selectedOverlayID = kind == .overlay ? id : nil
        selectedAudioID = kind == .audio ? id : nil
        selectedSubtitleID = kind == .subtitle ? id : nil
        if kind != nil { selectedCutID = nil; selectedGapCutID = nil; tappedEmpty = nil }
    }

    func laneTouchBegan(kind: LaneKind, lane: Int, x: Double) {
        lastSnap = nil
        laneHandle = nil; laneHandleHold?.cancel()
        if isPlaying { pause() }
        laneTouch = nil
        laneScrub = nil
        let items = laneItems(kind)
        // the handles of the selected piece come first: a touch near an end trims it. The grab zone is a finger wide (28 pt,
        // a third of the piece on a short one) so a trim is not mistaken for a move; only the middle of the piece moves it.
        if let selected = selectedLayer, selected.kind == kind, let item = items.first(where: { $0.id == selected.id }), item.lane == lane {
            let left = geometry.x(forSeconds: item.start), right = geometry.x(forSeconds: item.end)
            let grab = min(28, max((right - left) / 3, 8))
            if abs(x - left) <= grab, abs(x - left) <= abs(x - right) { armLaneHandle(kind: kind, id: item.id, x: x, start: item.start, mode: 1); return }
            if abs(x - right) <= grab { armLaneHandle(kind: kind, id: item.id, x: x, start: item.start, mode: 2); return }
        }
        let seconds = geometry.seconds(forX: x)
        let hit = items.last(where: { $0.lane == lane && seconds >= $0.start && seconds <= $0.end })
        if let hit, selectedLayer?.kind == kind, selectedLayer?.id == hit.id {
            // the selected piece: a drag moves it
            laneTouch = (kind, hit.id, x, hit.start, false, 0)
            return
        }
        // anything else: a tap selects (or clears the selection on empty space), a drag scrubs
        pendingLaneTap = hit.map { (kind, $0.id) }
        laneScrub = (x, time.seconds, false)
    }

    /// A lane handle trims once the finger has rested on it for half a second (a haptic buzz marks the moment).
    private func armLaneHandle(kind: LaneKind, id: UUID, x: Double, start: Double, mode: Int) {
        laneHandle = (kind, id, x, start, mode)
        laneHandleHold?.cancel()
        laneHandleHold = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self, let handle = self.laneHandle else { return }
            self.laneHandle = nil
            self.laneTouch = (handle.kind, handle.id, handle.startX, handle.originStart, false, handle.mode)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// Scrubbing from the ruler: the same as from an empty part of a lane.
    func rulerTouchBegan(x: Double) {
        if isPlaying { pause() }
        laneTouch = nil
        pendingLaneTap = nil
        lastLaneTap = nil
        laneScrub = (x, time.seconds, false)
    }

    func laneTouchMoved(x: Double) {
        // a handle still waiting for its hold: a move before the hold scrubs, as the strip does
        if let handle = laneHandle {
            guard abs(x - handle.startX) > TimelineInteraction.dragThreshold else { return }
            laneHandle = nil
            laneHandleHold?.cancel()
            laneScrub = (handle.startX, time.seconds, false)
        }
        if var drag = laneScrub {
            if !drag.moved, abs(x - drag.startX) <= TimelineInteraction.dragThreshold { return }
            drag.moved = true
            laneScrub = drag
            scrub(to: CMTime(seconds: scrubbedTime(origin: drag.origin, delta: x - drag.startX), preferredTimescale: 600))
            return
        }
        guard var touch = laneTouch, let item = laneItems(touch.kind).first(where: { $0.id == touch.id }) else { return }
        // the preview shows the item where it would land; the real item is read from `project`, not the preview
        let original = project
        if !touch.moved, abs(x - touch.startX) <= TimelineInteraction.dragThreshold { return }
        touch.moved = true
        laneTouch = touch
        let length = item.end - item.start
        let originalEnd = touch.originStart + length
        let delta = (x - touch.startX) / pointsPerSecond
        var copy = original
        // the magnet buzzes once when it takes hold of a point, not on every move while it holds (see `nearestStick`)
        snapIndicator = nil
        switch touch.mode {
        case 0:
            let proposed = max(touch.originStart + delta, 0)
            let target = snapped(start: proposed, length: length, excluding: touch.id)
            apply(&copy, move: touch, to: target)
        case 1:
            let edge = snapped(edge: touch.originStart + delta, excluding: touch.id)
            apply(&copy, trim: touch, edge: .start, by: edge - touch.originStart)
        default:
            let edge = snapped(edge: originalEnd + delta, excluding: touch.id)
            apply(&copy, trim: touch, edge: .end, by: edge - originalEnd)
        }
        previewProject = copy
    }

    /// A tap on a lane piece: the first one selects it, the second one within `Self.doubleTapWindow` opens its sheet.
    /// (A double tap has to be read here rather than with a `TapGesture(count: 2)`: the lane's drag gesture takes every
    /// touch, so a separate tap recognizer never sees one.)
    private func laneTapped(_ kind: LaneKind, _ id: UUID) {
        let now = Date()
        let isDouble = lastLaneTap.map { $0.kind == kind && $0.id == id && now.timeIntervalSince($0.at) <= Self.doubleTapWindow } ?? false
        lastLaneTap = isDouble ? nil : (kind: kind, id: id, at: now)
        selectLayer(kind, id)
        guard isDouble else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        propertiesRequest = kind
    }

    func laneTouchEnded() {
        let releasedHandle = laneHandle
        laneHandle = nil; laneHandleHold?.cancel()
        if let scrub = laneScrub {
            laneScrub = nil
            if !scrub.moved {
                // a tap: select the piece under the finger, or clear every selection on empty space
                if let tap = pendingLaneTap { laneTapped(tap.kind, tap.id) }
                else { clearSelection(); lastLaneTap = nil }
            }
            pendingLaneTap = nil
            return
        }
        defer { laneTouch = nil; previewProject = nil; snapIndicator = nil; lastSnap = nil }
        // a handle touched but released without a trim (the finger rested on the end of a selected piece) is still a tap
        if laneTouch == nil, let handle = releasedHandle { laneTapped(handle.kind, handle.id); return }
        if let touch = laneTouch, !touch.moved, touch.mode == 0 { laneTapped(touch.kind, touch.id); return }   // tap on the selected piece
        guard let touch = laneTouch, touch.moved, let preview = previewProject, preview != project else { return }
        undoStack.append(project)
        redoStack.removeAll()
        commit(preview)
    }

    private func apply(_ p: inout EditProject, move touch: (kind: LaneKind, id: UUID, startX: Double, originStart: Double, moved: Bool, mode: Int), to start: Double) {
        let at = CMTime(seconds: start, preferredTimescale: 600)
        switch touch.kind {
        case .overlay: try? p.moveOverlay(overlayID: touch.id, toTimeline: at)
        case .audio: try? p.moveAudio(audioID: touch.id, toTimeline: at)
        case .subtitle: try? p.moveSubtitle(id: touch.id, toTimeline: at)
        }
    }

    private func apply(_ p: inout EditProject, trim touch: (kind: LaneKind, id: UUID, startX: Double, originStart: Double, moved: Bool, mode: Int), edge: EditProject.Edge, by delta: Double) {
        switch touch.kind {
        case .overlay:
            if let overlay = p.overlayList.first(where: { $0.id == touch.id }), let clip = p.clip(overlay.clipID) {
                try? p.trimOverlayEdge(overlayID: touch.id, edge: edge, bySeconds: delta, clipDuration: clip.duration.cmTime)
            }
        case .audio:
            if let clip = p.audioList.first(where: { $0.id == touch.id }) { try? p.trimAudioEdge(audioID: touch.id, edge: edge, bySeconds: delta, sourceDuration: audioSourceLength(clip)) }
        case .subtitle:
            try? p.trimSubtitleEdge(id: touch.id, edge: edge, bySeconds: delta)
        }
    }

    /// How far a dragged edge reaches for something to stick to: ten screen points at any zoom (the same finger feel zoomed in
    /// or out), never under a tenth of a second — the magnet BOKKI Studio uses for its clip and subtitle edges.
    var snapReach: Double { max(10 / pointsPerSecond, 0.1) }

    /// The nearest sticking point (a cut boundary, the playhead, a layer's start or end, the timeline's ends) within reach of a
    /// time; `nil` when none is near. At the same distance a cut boundary wins over the playhead, the playhead over a layer.
    private func nearestStick(to seconds: Double, excluding id: UUID?, hold: Double? = nil) -> Double? {
        let reach = snapReach
        // the point the edge already holds keeps it until the finger is well outside the reach: no flicker at the edge
        if let hold, abs(hold - seconds) <= reach * Self.releaseFactor { return hold }
        var best: (distance: Double, rank: Int, value: Double)?
        for point in project.snapCandidates(excluding: id) + [(time.seconds, 2)] {
            let distance = abs(point.seconds - seconds)
            guard distance <= reach else { continue }
            if best == nil || distance < best!.distance - 0.0001 || (abs(distance - best!.distance) <= 0.0001 && point.rank > best!.rank) {
                best = (distance, point.rank, point.seconds)
            }
        }
        return best?.value
    }

    /// How far beyond its reach a held point lets go (1.6: a finger has to leave the boundary clearly to release it).
    static let releaseFactor = 1.6

    /// A moved piece sticks by its start or its end, whichever is closer to a point.
    private func snapped(start proposed: Double, length: Double, excluding id: UUID?) -> Double {
        let a = nearestStick(to: proposed, excluding: id, hold: lastSnap), b = nearestStick(to: proposed + length, excluding: id, hold: lastSnap)
        var chosen: (value: Double, point: Double)?
        if let a { chosen = (a, a) }
        if let b, chosen == nil || abs(b - (proposed + length)) < abs(a! - proposed) { chosen = (b - length, b) }
        if let chosen, chosen.value >= 0 {
            if lastSnap != chosen.point { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            snapIndicator = chosen.point; lastSnap = chosen.point
            return chosen.value
        }
        lastSnap = nil
        return proposed
    }

    private func snapped(edge proposed: Double, excluding id: UUID?) -> Double {
        if let point = nearestStick(to: proposed, excluding: id, hold: lastSnap) {
            if lastSnap != point { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            snapIndicator = point; lastSnap = point
            return point
        }
        lastSnap = nil
        return proposed
    }



    fileprivate func audioSourceLength(_ clip: AudioClip) -> CMTime {
        if let id = clip.clipID, let video = project.clip(id) { return video.duration.cmTime }
        return musicAssets[clip.id]?.duration ?? clip.end.cmTime
    }
}

// MARK: - Images and subtitles

extension EditorModel {
    /// Puts a picture on the overlay lanes at the playhead (3 s long; the ends can be dragged longer or shorter).
    func addImageOverlay(data: Data, name: String) async {
        do {
            guard let image = StillMovie.image(from: data) else { throw PhotoError.unsupported(tr("That picture couldn't be read.", "그 사진을 읽을 수 없습니다.")) }
            let file = try await StillMovie.make(from: image)
            let video = AVURLAsset(url: StillMovie.folder.appendingPathComponent(file))
            let ref = ClipRef(assetIdentifier: ClipRef.imagePrefix + file, filename: name, creationDate: nil, pixelWidth: image.width, pixelHeight: image.height,
                              duration: RationalTime(value: 60, timescale: 1))
            videos[ref.id] = video
            grids[ref.id] = try await FrameGrid.load(video.url)
            videoTracks[ref.id] = try await video.loadTracks(withMediaType: .video).first
            audioTracks[ref.id] = nil
            try await recordGeometry(of: ref)
            var newID: UUID?
            let at = time
            perform { p in
                newID = try p.addOverlay(ref, atTimeline: at, range: CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)),
                                         style: OverlayStyle(opacity: 1, scale: 0.5, centerX: 0.5, centerY: 0.5))
            }
            startThumbnails(for: ref)
            if let newID { selectLayer(.overlay, newID); flash(tr("Picture added. Drag its ends to change how long it shows.", "사진을 추가했습니다. 양끝을 끌어 표시 시간을 바꿀 수 있습니다.")) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var selectedSubtitle: SubtitleSegment? { selectedSubtitleID.flatMap { id in project.subtitleList.first { $0.id == id } } }

    /// The playhead in the edit: the time with the deleted footage taken out.
    var editTime: CMTime { project.keptTime(forTimeline: time) }
    /// The length of the edit (deleted footage and dissolve overlaps taken out).
    var editDuration: CMTime { project.keptDuration }

    /// A stretch of a lane's timeline where no piece of that kind lies (seconds).
    struct EmptyGap: Identifiable {
        var start: Double
        var end: Double
        var id: Double { start }
        var length: Double { end - start }
    }

    /// The empty stretches of a kind, from the start of the timeline to its end: the whole timeline while the lane is empty.
    func emptyGaps(_ kind: LaneKind) -> [EmptyGap] {
        let total = displayProject.timelineDuration.seconds
        guard total.isFinite, total > 0.05 else { return [] }
        var gaps: [EmptyGap] = []
        var cursor = 0.0
        for item in laneItems(kind).sorted(by: { $0.start < $1.start }) {
            if item.start > cursor + 0.02 { gaps.append(EmptyGap(start: cursor, end: min(item.start, total))) }
            cursor = max(cursor, item.end)
        }
        if total > cursor + 0.02 { gaps.append(EmptyGap(start: cursor, end: total)) }
        return gaps
    }

    /// The part of a picked video an empty overlay or sound takes: from its start, as long as the empty stretch (nil = the whole video).
    func emptyRange(for clip: ClipRef) -> CMTimeRange? {
        guard let seconds = pendingEmptySeconds else { return nil }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: min(seconds, clip.duration.seconds), preferredTimescale: 600))
    }

    /// The + of an empty stretch: a subtitle goes in at once (its text sheet opens next); an overlay or sound asks for a
    /// video, which fills the stretch. Returns the new subtitle, if one was added.
    ///
    /// The selection is let go *here*, in the same turn as the tap, not in the view that reacts to `showAlbumForEmpty`:
    /// the piece that was being edited has to be released before the picker is asked for, or the editor behind the
    /// picker still shows its tool row. (The stretch itself travels in `pendingEmpty*`, not in the selection.)
    @discardableResult
    /// A tap on an empty stretch's + pill. The first tap only selects the stretch — whatever was selected is let go, and
    /// nothing opens, so a tap that was meant to move on from a cut does not land in the album. A tap on the stretch
    /// that is already selected is the one that adds to it.
    func tapEmptySegment(_ kind: LaneKind, gap: EmptyGap) {
        if let chosen = selectedEmpty, chosen.kind == kind, abs(chosen.start - gap.start) < 0.0005 {
            _ = insertEmptySegment(kind, gap: gap)
            return
        }
        if isPlaying { pause() }
        clearSelection()
        tappedEmpty = (kind, gap.start)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func insertEmptySegment(_ kind: LaneKind, gap: EmptyGap) -> UUID? {
        clearSelection()
        switch kind {
        case .subtitle:
            let id = insertSubtitle(maxLength: gap.length, at: gap.start)
            // the stretch was pressed to put text in it, so the text sheet follows the insert (the same request a double
            // tap on a lane piece makes); without it the cue sat there named "Subtitle" until the Subtitle tool was tapped
            if id != nil { propertiesRequest = .subtitle }
            return id
        case .overlay, .audio:
            pendingEmptySeconds = gap.length
            pendingEmptyStart = gap.start
            showAlbumForEmpty = kind
            return nil
        }
    }

    /// A new subtitle at the playhead (3 s), selected. Its sheet is opened by the Subtitle tool — the empty stretch's +
    /// asks for it itself (`insertEmptySegment`), because that press already meant "put text here".
    func addSubtitle() -> UUID? { insertSubtitle(maxLength: 3, at: time.seconds) }

    /// A subtitle at `at` seconds, at most `maxLength` long (shorter before the next subtitle), with the default look.
    private func insertSubtitle(maxLength: Double, at seconds: Double) -> UUID? {
        var newID: UUID?
        let at = CMTime(seconds: seconds, preferredTimescale: 600)
        let saved = Self.savedSubtitleDefault
        perform { p in
            if p.subtitleStyle == nil, let saved { p.subtitleStyle = saved }
            newID = try p.addSubtitleFitting(text: tr("Subtitle", "자막"), atTimeline: at, maxLength: maxLength)
        }
        if let newID { selectLayer(.subtitle, newID) }
        return newID
    }

    func importSRT(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { flash(tr("Couldn't read the file", "파일을 읽지 못했습니다")); return }
        var result = (added: 0, skipped: 0)
        perform { result = $0.importSRT(text) }
        flash(tr("Imported \(result.added) subtitles, skipped \(result.skipped)", "자막 \(result.added)개를 가져왔고 \(result.skipped)개는 겹쳐서 건너뛰었습니다"))
    }

    func applySubtitle(text: String, style: SubtitleStyle) {
        guard let id = selectedSubtitleID else { return }
        // subtitles are drawn by the preview view, not the player: no player rebuild per keystroke
        liveEdit(rebuild: false) { p in
            try p.setSubtitleText(id: id, text: text)
            // a look equal to the one the subtitle already has stays unpinned, so later changes to the default still reach it
            if let segment = p.subtitleList.first(where: { $0.id == id }), style != p.subtitleStyle(for: segment) {
                try p.setSubtitleStyle(id: id, style: style)
            }
        }
    }

    /// The look of the selected subtitle after a drag or pinch on the preview (one undo step).
    func applySubtitleStyle(_ style: SubtitleStyle) {
        guard let id = selectedSubtitleID else { return }
        perform(rebuild: false) { try $0.setSubtitleStyle(id: id, style: style) }
    }

    /// The look of one subtitle: its own, or the project's default.
    func subtitleStyle(for segment: SubtitleSegment) -> SubtitleStyle { project.subtitleStyle(for: segment) }

    /// Makes `style` the default: for this project's subtitles without a look of their own, for the subtitles added later, and
    /// (kept on the device) for the next edits too.
    func saveSubtitleDefault(_ style: SubtitleStyle) {
        liveEdit(rebuild: false) { $0.setDefaultSubtitleStyle(style) }
        if let data = try? JSONEncoder().encode(style) { UserDefaults.standard.set(data, forKey: Self.subtitleDefaultKey) }
        flash(tr("Saved as the default subtitle look", "자막 기본값으로 저장했습니다"))
    }

    static let subtitleDefaultKey = "subtitleDefaultStyle"
    /// The default look kept on the device (from "save as default"), for a project that has none yet.
    static var savedSubtitleDefault: SubtitleStyle? {
        UserDefaults.standard.data(forKey: subtitleDefaultKey).flatMap { try? JSONDecoder().decode(SubtitleStyle.self, from: $0) }
    }

    /// The grid drawn over the preview (off, thirds, quarters, sixths, centre cross); the subtitle drag sticks to its lines.
    enum GridKind: String, CaseIterable { case off, thirds, quarters, sixths, cross }
    func cycleGrid() { let all = GridKind.allCases; grid = all[(all.firstIndex(of: grid)! + 1) % all.count] }
    /// The grid's lines as fractions of the canvas (x and y), for drawing and for sticking to.
    var gridLines: [Double] {
        switch grid {
        case .off: []
        case .thirds: [1.0 / 3, 2.0 / 3]
        case .quarters: [0.25, 0.5, 0.75]
        case .sixths: [1.0 / 6, 2.0 / 6, 0.5, 4.0 / 6, 5.0 / 6]
        case .cross: [0.5]
        }
    }

    func removeSelectedSubtitle() {
        guard let id = selectedSubtitleID else { return }
        perform { try $0.removeSubtitle(id: id) }
        selectedSubtitleID = nil
        flash(tr("Subtitle removed", "자막을 삭제했습니다"))
    }

    /// The subtitle shown at the playhead, if any (the preview draws it).
    var subtitleAtPlayhead: SubtitleSegment? {
        let t = time
        return project.resolvedSubtitles().first { CMTimeCompare(t, $0.start) >= 0 && CMTimeCompare(t, $0.end) < 0 }?.segment
    }
}
