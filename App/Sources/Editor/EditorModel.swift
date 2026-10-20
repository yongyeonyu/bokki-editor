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
    var pointsPerSecond: Double = 80
    var thumbnails: [UUID: ThumbnailSet] = [:]
    var peaks: [UUID: [Float]] = [:]
    var exportStage: ExportStage = .idle { didSet { if case .failed(let m) = exportStage { AppLog.shared.log("export stage failed: \(m)") } } }
    /// What the pending (or just finished) export copies and re-encodes; shown before and after.
    var exportPreview: ExportPreview?
    /// The last export failed verification as a plain copy; a render fallback may still work.
    var canFallBack = false
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    var toast: String?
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
    /// The info of the video under the playhead (the first video when the timeline is empty or the playhead is past the end).
    var currentInfo: ClipInfo? {
        if let cut = cutAtPlayhead, let info = clipInfo[cut.clipID] { return info }
        return project.clips.first.flatMap { clipInfo[$0.id] }
    }
    @ObservationIgnored private var clipTransforms: [UUID: CGAffineTransform] = [:]
    @ObservationIgnored private var undoStack: [EditProject] = []
    @ObservationIgnored private var redoStack: [EditProject] = []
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
    @ObservationIgnored private var audioTouch: (id: UUID, startX: Double, originStart: Double, moved: Bool, mode: Int)?
    @ObservationIgnored private var overlayTouch: (id: UUID, startX: Double, originStart: Double, moved: Bool, mode: OverlayTouchMode)?
    private enum OverlayTouchMode { case move, trimStart, trimEnd }
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    /// The system long-press recognizer has fired for the touch that is down. On a real screen the drag gesture only reports a touch
    /// once the finger moves, so the hold can already be over when the drag begins.
    var longPressArmed = false
    /// The most recently added video, so the clip strip can bring it into view.
    var lastAddedClipID: UUID?
    /// What the timeline touch handlers saw, for UI tests only.
    @ObservationIgnored var touchLog: [String] = []
    @ObservationIgnored private let touchClock = Date()
    func touchLogMark(_ s: String) { logTouch(s) }
    func noteLongPress(_ armed: Bool) { longPressArmed = armed; logTouch(armed ? "LP" : "LPend") }
    private func logTouch(_ s: String) { if touchLog.count < 14 { touchLog.append(String(format: "%@@%.2f", s, Date().timeIntervalSince(touchClock))) } }
    @ObservationIgnored private let exportOptions: @MainActor () -> ExportOptions
    @ObservationIgnored private let isPro: @MainActor () -> Bool
    /// Set when a Pro feature was used without Pro; the editor shows the paywall for it.
    var paywall: ProStore.Feature?

    init(project: EditProject, isNew: Bool, library: PhotoLibrary, store: ProjectStore, prefetched: [UUID: AVURLAsset] = [:],
         exportOptions: @escaping @MainActor () -> ExportOptions = { ExportOptions() },
         isPro: @escaping @MainActor () -> Bool = { true }) {
        self.project = project
        self.exportOptions = exportOptions
        self.isPro = isPro
        self.isNewProject = isNew
        self.library = library
        self.store = store
        self.videos = prefetched
        self.hasUnsavedChanges = isNew
        if let playhead = project.playhead { self.time = playhead.cmTime }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var duration: CMTime { project.timelineDuration }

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
                    guard let asset = library.asset(id: clip.assetIdentifier) else { throw PhotoError.notFound }
                    videos[clip.id] = try await library.localVideo(for: asset)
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
            let skip = headSkip[cut.id] ?? .zero
            if explicit { cursor = CMTimeAdd(kept ? project.keptTime(forTimeline: places[index].start) : places[index].start, skip) }
            let range = CMTimeRange(start: CMTimeAdd(cut.start.cmTime, skip), end: cut.end.cmTime)
            if let source = videoTracks[cut.clipID] { try? video.insertTimeRange(range, of: source, at: cursor) }
            if let source = audioTracks[cut.clipID] { try? audio?.insertTimeRange(range, of: source, at: cursor) }
            if cut.speed != 1 {   // the preview retimes the piece the same way the export does
                let placed = CMTimeRange(start: cursor, duration: range.duration)
                video.scaleTimeRange(placed, toDuration: cut.timelineDuration)
                audio?.scaleTimeRange(placed, toDuration: cut.timelineDuration)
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
                    let head = CMTimeRange(start: project.cuts[next].start.cmTime, duration: length)
                    if (try? overlay?.insertTimeRange(head, of: nextSource, at: at)) != nil {
                        dissolves.append((CMTimeRange(start: at, duration: length), true))
                    }
                }
            }
        }
        // videos drawn over the picture (the second track): each on its own composition track at its place on the timeline
        var overlayWindows: [OverlayWindow] = []
        var overlayGains: [AVMutableAudioMixInputParameters] = []
        for ov in project.overlayList {
            guard let source = videoTracks[ov.clipID], let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let at = kept ? project.keptTime(forTimeline: ov.timelineStart.cmTime) : ov.timelineStart.cmTime
            let range = CMTimeRange(start: ov.start.cmTime, end: ov.end.cmTime)
            guard (try? track.insertTimeRange(range, of: source, at: at)) != nil else { composition.removeTrack(track); continue }
            overlayWindows.append(OverlayWindow(range: CMTimeRange(start: at, duration: range.duration), track: track, overlay: ov))
            if !ov.isMuted, let sound = audioTracks[ov.clipID], let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
               (try? audioTrack.insertTimeRange(range, of: sound, at: at)) != nil {
                let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
                parameters.setVolume(Float(ov.effectiveVolume), at: .zero)
                overlayGains.append(parameters)
            }
        }
        // the audio track: music and videos' sound, each on its own track at its place
        for clip in project.audioList {
            let source: AVAssetTrack? = clip.clipID.flatMap { audioTracks[$0] } ?? musicTracks[clip.id]
            guard let source, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let at = kept ? project.keptTime(forTimeline: clip.timelineStart.cmTime) : clip.timelineStart.cmTime
            guard (try? track.insertTimeRange(CMTimeRange(start: clip.start.cmTime, end: clip.end.cmTime), of: source, at: at)) != nil else { composition.removeTrack(track); continue }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            let level = Float(clip.volume)
            let length = clip.duration.seconds
            let fadeIn = min(clip.fadeIn, length / 2), fadeOut = min(clip.fadeOut, length / 2)
            if fadeIn > 0 { parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: CMTimeRange(start: at, duration: CMTime(seconds: fadeIn, preferredTimescale: 600))) } else { parameters.setVolume(level, at: at) }
            if fadeOut > 0 {
                let from = CMTimeAdd(at, CMTime(seconds: length - fadeOut, preferredTimescale: 600))
                parameters.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: CMTimeRange(start: from, duration: CMTime(seconds: fadeOut, preferredTimescale: 600)))
            }
            overlayGains.append(parameters)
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
        guard differs || !dissolves.isEmpty || placed != nil || !overlayWindows.isEmpty else { return nil }
        func placement(_ clipID: UUID) -> CGAffineTransform? {
            guard let size = naturalSizes[clipID], let t = clipTransforms[clipID] else { return nil }
            // the layout is expressed in the first clip's stored pixels; the preview renders in display space, so rotate it forward again
            return JoinLayout.transform(naturalSize: size, preferredTransform: t, targetNaturalSize: refSize, targetTransform: refTransform).concatenating(refTransform)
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
                var layers: [AVVideoCompositionLayerInstruction] = [layer]
                if blended, let overlay, let next = shown.dropFirst(index + 1).first(where: { !$0.isDeleted }) {
                    let top = AVMutableVideoCompositionLayerInstruction(assetTrack: overlay)
                    if let t = placement(next.clipID) { top.setTransform(t, at: part.start) }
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
            let drawn = JoinLayout.overlayTransform(naturalSize: size, preferredTransform: t, canvasNaturalSize: refSize, canvasTransform: refTransform,
                                                    style: window.overlay.style).concatenating(refTransform)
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
                        top.setOpacity(Float(window.overlay.style.opacity), at: range.start)
                        layers.insert(top, at: 0)
                    }
                    part.layerInstructions = layers
                    layered.append(part)
                }
            }
            instructions = layered
        }
        let layout = AVMutableVideoComposition()
        // the composition shows the first clip's display orientation, so the render size is the display size
        let display = CGRect(origin: .zero, size: refSize).applying(refTransform)
        layout.renderSize = CGSize(width: abs(display.width), height: abs(display.height))
        layout.frameDuration = CMTime(value: 1, timescale: 60)
        layout.instructions = instructions
        return layout
    }

    @ObservationIgnored private var itemObservers: [NSKeyValueObservation] = []

    private func rebuildItems() {
        fullItem = makeItem(kept: false)
        keptItem = makeItem(kept: true)
        // a preview that cannot be built says so instead of staying blank
        itemObservers = [fullItem, keptItem].compactMap { $0 }.map { item in
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let message = item.error.map { "\($0.localizedDescription) \(($0 as NSError).code)" } ?? "?"
                NSLog("BOKKI preview failed: \(message) \(String(describing: item.error))")
                AppLog.shared.log("preview failed: \(message) \(String(describing: item.error))")
                Task { @MainActor in self?.flash(tr("The preview couldn't be built: ", "미리보기를 만들지 못했습니다: ") + message) }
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
        let seconds = max(duration.seconds, 0.1)
        pointsPerSecond = min(max(Double(width) / seconds, 8), 900)
    }

    /// Fits again once the length is known (the first fit can run before the videos have loaded, when the timeline is still empty
    /// and would be fitted to a fraction of a second, which is extremely zoomed in). Does nothing after a manual zoom.
    private func refitIfNotZoomed() {
        guard !userZoomed, let width = fitWidth, duration.seconds > 0 else { return }
        pointsPerSecond = min(max(Double(width) / duration.seconds, 8), 900)
    }

    func zoom(to pps: Double) { userZoomed = true; pointsPerSecond = min(max(pps, 8), 900) }

    // MARK: - Playback

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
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

    func split() {
        let at = time
        perform { p in
            try p.split(atTimeline: at, snap: { clip, t in self.grids[clip.id]?.nearest(t) ?? t })
        }
        if let loc = project.location(atTimeline: time) { selectedCutID = project.cuts[loc.index].id }
    }

    /// Sets speed, volume and mute of the selected (or playhead) cut as one undo step.
    func adjustTarget(speed: Double, volume: Double, muted: Bool, fadeIn: Double? = nil, fadeOut: Double? = nil) {
        guard let id = targetCut?.id else { return }
        let fades = (fadeIn ?? targetCut?.fadeIn ?? 0) > 0 || (fadeOut ?? targetCut?.fadeOut ?? 0) > 0
        if (speed != 1 || volume != 1 || muted || fades) && !isPro() { paywall = .speedVolume; return }
        perform { p in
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
        if !isPro() { paywall = .speedVolume; return }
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
        if seconds != nil, !isPro() { paywall = .reencode; return }
        perform { try $0.setTransition(seconds, afterCutID: id) }
    }

    /// Where a dissolve can go: the timeline position of each eligible boundary (the middle of a deleted gap when
    /// one lies between the two cuts), with the cut it belongs to and its current length.
    struct DissolveSpot: Identifiable { let id: UUID; let cutID: UUID; let seconds: Double; let active: Double? }
    var dissolveSpots: [DissolveSpot] {
        let p = displayProject
        var spots: [DissolveSpot] = []
        for i in p.cuts.indices where p.canDissolve(afterCutAt: i) {
            guard let next = p.nextKeptIndex(after: i) else { continue }
            let from = p.timelineRange(ofCutAt: i).end.seconds, to = p.timelineStart(ofCutAt: next).seconds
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
        selectedOverlayID = nil
        selectedAudioID = nil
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
    }

    /// Adds an empty stretch (black, silent) of `seconds` at the playhead; what follows moves later. Pro (timeline editing).
    func addGap(seconds: Double) {
        guard isPro() else { paywall = .multitrack; return }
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
        guard isPro() else { paywall = .multitrack; return }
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

    private func perform(_ edit: (inout EditProject) throws -> Void) {
        if isPlaying { pause() }
        var copy = project
        do { try edit(&copy) } catch {
            flash(error.localizedDescription)
            return
        }
        undoStack.append(project)
        redoStack.removeAll()
        apply(copy)
    }

    /// Applies a project change that already has its undo entry.
    fileprivate func commit(_ newProject: EditProject) { apply(newProject) }

    private func apply(_ newProject: EditProject) {
        project = newProject
        hasUnsavedChanges = true
        scheduleAutosave()
        scheduleKinds()
        if let id = selectedCutID, !project.cuts.contains(where: { $0.id == id }) { selectedCutID = nil }
        time = snapped(time)
        rebuildItems()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func flash(_ text: String) {
        toast = text
        AppLog.shared.log("message: \(text)")
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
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

    var outputCanvas: OutputSpec.Canvas = .original { didSet { outputChanged() } }
    var outputPreset: OutputSpec.Preset = .original { didSet { outputChanged() } }
    var outputFit: OutputSpec.Fit = .fit { didSet { outputChanged() } }
    var showOutputOptions = false
    /// Display size of the reference clip (the picture size the export has without a choice), filled in by `refreshOutput`.
    private(set) var referenceSize: CGSize?
    /// What the current choice gives: the frame and the estimated file size (nil spec = the export stays as it is).
    private(set) var outputSpec: OutputSpec?
    private(set) var outputEstimateBytes: Int64 = 0
    var isOutputOriginal: Bool { outputCanvas == .original && outputPreset == .original }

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
        outputSpec = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size)
        outputEstimateBytes = estimateExportBytes(spec: outputSpec)
    }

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
        return OutputSummary(resolution: size, frameRate: info.frameRate, quality: quality, bitRate: bits > 0 ? "≈ " + rate : info.bitRate, audio: info.audio)
    }

    /// The export options for `plan`: the settings' options plus the chosen canvas and preset.
    func options(for plan: EditPlan) async -> ExportOptions {
        var options = exportOptions()
        if !isOutputOriginal, let size = try? await CutExporter.referenceDisplaySize(plan: plan) {
            options.output = OutputSpec.make(canvas: outputCanvas, preset: outputPreset, fit: outputFit, reference: size)
        }
        return options
    }

    /// The Export button: opens the output sheet (canvas, size), where the export is started.
    func openOutputOptions() async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        await refreshOutput()
        showOutputOptions = true
    }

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
        if let locked = lockedFeatureInProject() { paywall = locked; return }
        if !isOutputOriginal && !isPro() { paywall = .reencode; return }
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
        exportTask = Task { await export(fallback: fallback) }
    }

    /// Stops a running export; nothing is saved to the library.
    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        exportStage = .idle
    }

    /// A Pro feature that is in the project but not unlocked (for example a project made with Pro on another device).
    private func lockedFeatureInProject() -> ProStore.Feature? {
        guard !isPro() else { return nil }
        if Set(project.cuts.filter { !$0.isDeleted }.map(\.clipID)).count > 1 { return .joins }
        if project.cuts.contains(where: { !$0.isDeleted && $0.needsRender }) { return .speedVolume }
        if project.cuts.indices.contains(where: { project.cuts[$0].transitionOut != nil && project.canDissolve(afterCutAt: $0) }) { return .reencode }
        return nil
    }

    func export(fallback: Bool = false) async {
        if fallback && !isPro() { exportStage = .idle; paywall = .reencode; return }
        if let locked = lockedFeatureInProject() { paywall = locked; return }
        if !isOutputOriginal && !isPro() { paywall = .reencode; return }
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        exportStage = .exporting(0)
        canFallBack = false
        exportStartedAt = Date()
        beginExportCare()
        defer { endExportCare() }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            // dissolves are rendered first, as short clips the rest of the export copies like any other footage
            let wanted = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportOptions().joinFade,
                                              audioFile: { self.musicURL(for: $0).map { SourceRef(url: $0) } })
            var options = await options(for: wanted)
            estimatedExportBytes = estimateExportBytes(spec: options.output)
            let prepared = try await DissolvePlan.prepare(wanted, output: options.output)
            defer { prepared.cleanup() }
            let plan = prepared.plan
            if fallback { options.forceRender = Set(plan.segments.indices.filter { !plan.segments[$0].prerendered }) }
            exportPreview = try await CutExporter.preview(plan: plan, options: options)
            // Copy what can be copied exactly, verify, and re-encode only the cuts that fail (instead of failing the export):
            // the cuts that verified stay exact copies.
            let (exportNotes, report, _) = try await CutExporter.exportVerified(
                plan: plan, destination: temp, container: .mov, options: options,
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
                throw PhotoError.unsupported(tr("Verification failed, so nothing was saved to your library.\n", "검증에 실패해 앨범에 저장하지 않았습니다.\n") + report.failures.joined(separator: "\n"))
            }
            try Task.checkCancellation()
            // sound laid over the picture (music, a video's sound): mixed into a copy of the verified export and checked again
            var saved = temp
            var mixNotes: [String] = []
            if !plan.audio.isEmpty {
                exportStage = .verifying(0)
                let mixedURL = FileManager.default.temporaryDirectory.appendingPathComponent("export-mixed-\(UUID().uuidString).mov")
                mixedFiles.append(mixedURL)
                mixNotes = try await AudioMix.apply(exported: temp, audio: plan.audio, to: mixedURL)
                let mixReport = try await AudioMix.verify(original: temp, mixed: mixedURL, audio: plan.audio)
                guard mixReport.ok else {
                    throw PhotoError.unsupported(tr("The mixed sound didn't verify, so nothing was saved to your library.\n", "섞은 소리가 검증을 통과하지 못해 앨범에 저장하지 않았습니다.\n") + mixReport.failures.joined(separator: "\n"))
                }
                mixNotes += mixReport.details
                saved = mixedURL
            }
            defer { for url in mixedFiles { try? FileManager.default.removeItem(at: url) } }
            try Task.checkCancellation()
            exportStage = .saving
            let firstClipID = project.cuts.first(where: { !$0.isDeleted })?.clipID
            let original = project.clip(firstClipID ?? UUID()).flatMap { library.asset(id: $0.assetIdentifier) }
            let id = try await library.saveVideo(at: saved, like: original)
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
        guard isPro() else { paywall = .joins; return }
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
            perform { p in clips.forEach { p.addClip($0) } }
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
        guard isPro() else { paywall = .multitrack; return }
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
        guard isPro() else { paywall = .multitrack; return }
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
            var at = time
            perform { p in
                for (clip, _) in added {
                    let id = try p.addVideoSound(clip: clip, atTimeline: at)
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
        guard isPro() else { paywall = .multitrack; return }
        guard let id = targetCut?.id else { return }
        var newID: UUID?
        perform { newID = try $0.detachSound(cutID: id) }
        if let newID { selectedAudioID = newID; selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil; flash(tr("Sound moved to the audio track", "소리를 오디오 트랙으로 옮겼습니다")) }
    }

    func applyAudioLook(volume: Double, fadeIn: Double, fadeOut: Double) {
        guard let id = selectedAudioID else { return }
        perform { try $0.setAudioLook(audioID: id, volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) }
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

    // MARK: Dragging on the sound lane

    func audioLaneHit(x: Double) -> AudioClip? {
        let seconds = geometry.seconds(forX: x)
        return displayProject.audioList.last { seconds >= $0.timelineStart.seconds && seconds <= $0.timelineEnd.seconds }
    }

    func audioTouchBegan(x: Double) {
        if isPlaying { pause() }
        audioTouch = nil
        if let selected = selectedAudio {
            let left = geometry.x(forSeconds: selected.timelineStart.seconds), right = geometry.x(forSeconds: selected.timelineEnd.seconds)
            if abs(x - left) <= 18, abs(x - left) <= abs(x - right) { audioTouch = (selected.id, x, selected.timelineStart.seconds, false, 1); return }
            if abs(x - right) <= 18 { audioTouch = (selected.id, x, selected.timelineStart.seconds, false, 2); return }
        }
        guard let hit = audioLaneHit(x: x) else { selectedAudioID = nil; return }
        selectedAudioID = hit.id
        selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil
        audioTouch = (hit.id, x, hit.timelineStart.seconds, false, 0)
    }

    func audioTouchMoved(x: Double) {
        guard var touch = audioTouch, let clip = project.audioList.first(where: { $0.id == touch.id }) else { return }
        if !touch.moved, abs(x - touch.startX) <= TimelineInteraction.dragThreshold { return }
        touch.moved = true
        audioTouch = touch
        var copy = project
        let delta = (x - touch.startX) / pointsPerSecond
        switch touch.mode {
        case 0:
            let proposed = max(touch.originStart + delta, 0)
            try? copy.moveAudio(audioID: clip.id, toTimeline: CMTime(seconds: snappedOverlayStart(proposed, duration: clip.duration.seconds), preferredTimescale: 600))
        default:
            try? copy.trimAudioEdge(audioID: clip.id, edge: touch.mode == 1 ? .start : .end, bySeconds: delta, sourceDuration: audioSourceDuration(clip))
        }
        previewProject = copy
    }

    func audioTouchEnded() {
        defer { audioTouch = nil; previewProject = nil }
        guard let touch = audioTouch else { return }
        if touch.moved, let preview = previewProject, preview != project {
            undoStack.append(project)
            redoStack.removeAll()
            commit(preview)
        }
    }
}

// MARK: - Overlays (the second video track)

extension EditorModel {
    var selectedOverlay: OverlayClip? { selectedOverlayID.flatMap { id in project.overlayList.first { $0.id == id } } }

    /// Adds videos on the overlay track, one after another from the playhead. No format check: the export re-encodes what is under them.
    func addOverlays(_ assets: [PHAsset]) async {
        guard isPro() else { paywall = .multitrack; return }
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
            var at = time
            perform { p in
                for (clip, _) in added {
                    let id = try p.addOverlay(clip, atTimeline: at)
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
        guard isPro() else { paywall = .multitrack; return }
        guard let id = targetCut?.id else { return }
        var newID: UUID?
        perform { newID = try $0.moveCutToOverlay(cutID: id) }
        if let newID { selectedOverlayID = newID; selectedCutID = nil; selectedGapCutID = nil; flash(tr("Moved to the overlay track", "오버레이 트랙으로 옮겼습니다")) }
    }

    /// The picture frame everything is drawn in: the first base video's display size (its natural size with its rotation).
    var canvasDisplaySize: CGSize? {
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
        perform { p in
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

    // MARK: Dragging an overlay on its lane

    func overlayLaneHit(x: Double) -> OverlayClip? {
        let seconds = geometry.seconds(forX: x)
        return displayProject.overlayList.last { seconds >= $0.timelineStart.seconds && seconds <= $0.timelineEnd.seconds }
    }

    func overlayTouchBegan(x: Double) {
        if isPlaying { pause() }
        overlayTouch = nil
        // the handles of the selected overlay come first: a touch within a few points of an end trims it
        if let selected = selectedOverlay {
            let left = geometry.x(forSeconds: selected.timelineStart.seconds), right = geometry.x(forSeconds: selected.timelineEnd.seconds)
            if abs(x - left) <= 18, abs(x - left) <= abs(x - right) { overlayTouch = (selected.id, x, selected.timelineStart.seconds, false, .trimStart); return }
            if abs(x - right) <= 18 { overlayTouch = (selected.id, x, selected.timelineStart.seconds, false, .trimEnd); return }
        }
        guard let hit = overlayLaneHit(x: x) else { selectedOverlayID = nil; return }
        selectedOverlayID = hit.id
        selectedCutID = nil; selectedGapCutID = nil; selectedAudioID = nil
        overlayTouch = (hit.id, x, hit.timelineStart.seconds, false, .move)
    }

    func overlayTouchMoved(x: Double) {
        guard var touch = overlayTouch, let overlay = project.overlayList.first(where: { $0.id == touch.id }) else { return }
        if !touch.moved, abs(x - touch.startX) <= TimelineInteraction.dragThreshold { return }
        touch.moved = true
        overlayTouch = touch
        var copy = project
        switch touch.mode {
        case .move:
            let proposed = max(touch.originStart + (x - touch.startX) / pointsPerSecond, 0)
            let snapped = snappedOverlayStart(proposed, duration: overlay.duration.seconds)
            try? copy.moveOverlay(overlayID: overlay.id, toTimeline: CMTime(seconds: snapped, preferredTimescale: 600))
        case .trimStart, .trimEnd:
            guard let clip = project.clip(overlay.clipID) else { return }
            try? copy.trimOverlayEdge(overlayID: overlay.id, edge: touch.mode == .trimStart ? .start : .end, bySeconds: (x - touch.startX) / pointsPerSecond, clipDuration: clip.duration.cmTime)
        }
        previewProject = copy
    }

    func overlayTouchEnded() {
        defer { overlayTouch = nil; previewProject = nil }
        guard let touch = overlayTouch else { return }
        if touch.moved, let preview = previewProject, preview != project {
            undoStack.append(project)
            redoStack.removeAll()
            commit(preview)
        }
    }

    /// The overlay's start (or end) sticks to the playhead, the start of the timeline and the cut boundaries when it comes within a few points.
    fileprivate func snappedOverlayStart(_ proposed: Double, duration: Double) -> Double {
        var targets: [Double] = [0, time.seconds]
        for place in project.placements() { targets.append(place.start.seconds); targets.append(place.end.seconds) }
        let reach = 8 / pointsPerSecond
        var best: (distance: Double, value: Double)?
        for target in targets {
            for candidate in [target, target - duration] where abs(candidate - proposed) <= reach {      // start at the target, or end at it
                if best == nil || abs(candidate - proposed) < best!.distance { best = (abs(candidate - proposed), candidate) }
            }
        }
        if let best, best.value >= 0 {
            if abs(best.value - proposed) > 0.0005 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            return best.value
        }
        return proposed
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

    var geometry: TimelineGeometry {
        TimelineGeometry(pointsPerSecond: pointsPerSecond, viewportWidth: viewportWidth, playhead: time.seconds)
    }

    func touchBegan(x: Double) {
        logTouch("B\(Int(x))")
        if isPlaying { pause() }
        touch = TimelineInteraction()
        touch.begin(x: x, geometry: geometry, project: project, selected: selectedCutID)
        dragMode = touch.mode
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self?.touchHeld()
        }
        if longPressArmed { touchHeld() }
    }

    private func touchHeld() {
        logTouch("H")
        guard touch.longPress() else { logTouch("Hfail"); return }
        dragMode = touch.mode
        if case .reorder(let i) = touch.mode { selectedCutID = project.cuts[i].id }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func touchMoved(x: Double) {
        if touchLog.last?.hasPrefix("M") != true { logTouch("M\(Int(x))") }
        if touch.update(x: x) { holdTask?.cancel() }
        guard touch.moved || { if case .reorder = touch.mode { return true }; return false }() else { return }
        switch touch.mode {
        case .scrub:
            if let seconds = touch.scrubbedPlayhead(x: x, pointsPerSecond: pointsPerSecond) {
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
        guard isPro() else { paywall = firstOnly ? .trialEnded : .joins; return }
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
            for (clip, _) in added { startThumbnails(for: clip); startWaveform(for: clip) }
            await updateDissolveFrame()
            lastAddedClipID = added.last?.0.id
            let addedID = added.last?.0.id
            Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if lastAddedClipID == addedID { lastAddedClipID = nil } }
            flash(tr("Added \(added.count) video\(added.count == 1 ? "" : "s") at the playhead", "재생헤드 위치에 영상 \(added.count)개를 추가했습니다"))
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
    /// "pps=48.3;playhead=2.07;cuts=0.000-2.052,2.052-4.252x" — x marks a deleted cut. For UI tests only.
    var uiTestState: String {
        let cuts = project.cuts.map { String(format: "%.3f-%.3f%@", $0.start.seconds, $0.end.seconds, $0.isDeleted ? "x" : "") }.joined(separator: ",")
        let clipIndex = cutAtPlayhead.flatMap { clipOrder.firstIndex(of: $0.clipID) } ?? -1
        let dissolves = project.cuts.compactMap(\.transitionOut).map { String(format: "%.1f", $0) }.joined(separator: ",")
        return String(format: "pps=%.4f;playhead=%.4f;total=%.4f;clip=%d;mode=%@;touches=%@;dissolves=%@;cuts=%@", pointsPerSecond, time.seconds, project.timelineDuration.seconds, clipIndex, String(describing: dragMode), touchLog.joined(separator: " "), dissolves, cuts)
    }
}
