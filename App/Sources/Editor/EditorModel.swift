import AVFoundation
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
    var loadState: LoadState = .loading
    /// Playhead on the full timeline (deleted cuts included). Always sits on a frame boundary.
    var time: CMTime = .zero
    var isPlaying = false
    var isMuted = false { didSet { player.isMuted = isMuted } }
    var selectedCutID: UUID?
    var pointsPerSecond: Double = 80
    var thumbnails: [UUID: ThumbnailSet] = [:]
    var peaks: [UUID: [Float]] = [:]
    var exportStage: ExportStage = .idle
    var toast: String?
    var errorMessage: String?
    private(set) var hasUnsavedChanges = false

    let player = AVPlayer()
    @ObservationIgnored private let library: PhotoLibrary
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private var videos: [UUID: AVURLAsset] = [:]
    @ObservationIgnored private var grids: [UUID: FrameGrid] = [:]
    @ObservationIgnored private var videoTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored private var audioTracks: [UUID: AVAssetTrack] = [:]
    @ObservationIgnored private var transform: CGAffineTransform = .identity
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

    func load() async {
        loadState = .loading
        do {
            for clip in project.clips {
                if videos[clip.id] == nil {
                    guard let asset = library.asset(id: clip.assetIdentifier) else { throw PhotoError.notFound }
                    videos[clip.id] = try await library.localVideo(for: asset)
                }
                let video = videos[clip.id]!
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
            }
            if let first = project.clips.first, let track = videoTracks[first.id] {
                transform = try await track.load(.preferredTransform)
            }
            rebuildItems()
            time = snapped(time.clamped(.zero, duration))
            player.isMuted = isMuted
            installObservers()
            loadState = .ready
            seekFull(time)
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
        for cut in project.cuts where !(kept && cut.isDeleted) {
            let range = CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime)
            if let source = videoTracks[cut.clipID] { try? video.insertTimeRange(range, of: source, at: cursor) }
            if let source = audioTracks[cut.clipID] { try? audio?.insertTimeRange(range, of: source, at: cursor) }
            cursor = cursor + range.duration
        }
        guard cursor > .zero else { return nil }
        video.preferredTransform = transform
        return AVPlayerItem(asset: composition)
    }

    private func rebuildItems() {
        fullItem = makeItem(kept: false)
        keptItem = makeItem(kept: true)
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

    func fit(width: CGFloat) {
        let seconds = max(duration.seconds, 0.1)
        pointsPerSecond = min(max(Double(width) / seconds, 8), 900)
    }

    func zoom(to pps: Double) { pointsPerSecond = min(max(pps, 8), 900) }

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

    func toggleDeleteOfTarget() {
        guard let cut = targetCut else { return }
        selectedCutID = cut.id
        let deleting = !cut.isDeleted
        perform { try $0.setDeleted(deleting, cutID: cut.id) }
        flash(deleting ? tr("Cut deleted. Tap again to restore", "컷을 삭제했습니다. 다시 누르면 복원돼요") : tr("Cut restored", "컷을 복원했습니다"))
    }

    func selectCut(atTimeline t: CMTime) {
        guard let loc = project.location(atTimeline: t.clamped(.zero, duration)) else { return }
        let id = project.cuts[loc.index].id
        selectedCutID = (selectedCutID == id) ? nil : id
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

    private func apply(_ newProject: EditProject) {
        project = newProject
        hasUnsavedChanges = true
        if let id = selectedCutID, !project.cuts.contains(where: { $0.id == id }) { selectedCutID = nil }
        time = snapped(time)
        rebuildItems()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func flash(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // MARK: - Saving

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

    func export() async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        exportStage = .exporting(0)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            let plan = try project.editPlan { self.videos[$0.id]!.url }
            let options = exportOptions()
            let notes = try await CutExporter.export(plan: plan, destination: temp, container: .mov, options: options) { [weak self] p in
                Task { @MainActor in if case .exporting = self?.exportStage { self?.exportStage = .exporting(p) } }
            }
            exportStage = .verifying(0)
            let report = try await CutVerifier.verify(plan: plan, output: temp, options: options) { [weak self] p in
                Task { @MainActor in if case .verifying = self?.exportStage { self?.exportStage = .verifying(p) } }
            }
            guard report.ok else {
                throw PhotoError.unsupported(tr("Verification failed, so nothing was saved to your library.\n", "검증에 실패해 앨범에 저장하지 않았습니다.\n") + report.failures.joined(separator: "\n"))
            }
            exportStage = .saving
            let firstClipID = project.cuts.first(where: { !$0.isDeleted })?.clipID
            let original = project.clip(firstClipID ?? UUID()).flatMap { library.asset(id: $0.assetIdentifier) }
            let id = try await library.saveVideo(at: temp, like: original)
            project.lastExport = ExportRecord(assetIdentifier: id, date: Date(), verified: true)
            save()
            exportStage = .done(notes: notes + report.notes)
            if CommandLine.arguments.contains("-export") { writeDebug("export.log", "EXPORT OK verified=\(report.ok)\n" + report.details.joined(separator: "\n") + "\nsaved asset: \(id)") }
        } catch is CancellationError {
            exportStage = .idle
        } catch {
            exportStage = .failed(error.localizedDescription)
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
            let result = await Waveform.peaks(of: video)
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
    func addClips(_ assets: [PHAsset]) async {
        do {
            var added: [(ClipRef, AVURLAsset)] = []
            for asset in assets { added.append(try await library.makeClip(for: asset)) }
            let existing = project.clips.compactMap { videos[$0.id]?.url }
            let issues = try await Compatibility.check(existing + added.map { $0.1.url })
            guard issues.isEmpty else {
                throw PhotoError.unsupported(tr("Some videos can't be joined without re-encoding, so nothing was added.\n", "무손실로 이어붙일 수 없는 영상이 있어 추가하지 않았습니다.\n") + issues.joined(separator: "\n"))
            }
            for (clip, video) in added {
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
            }
            let clips = added.map(\.0)
            perform { p in clips.forEach { p.addClip($0) } }
            for clip in clips { startThumbnails(for: clip); startWaveform(for: clip) }
            flash(tr("Added \(clips.count) video\(clips.count == 1 ? "" : "s")", "영상 \(clips.count)개를 추가했습니다"))
        } catch {
            errorMessage = error.localizedDescription
        }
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
    /// Plays from the start and logs the playhead; a jump over the deleted cut proves playback skips it.
    func runPlayTest() async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        scrub(to: .zero)
        var lines = ["playtest: timeline \(String(format: "%.3f", duration.seconds))s kept \(String(format: "%.3f", project.keptDuration.seconds))s"]
        for (i, c) in project.cuts.enumerated() {
            lines.append(String(format: "  cut %d: %.3f..%.3f deleted=%@", i, project.timelineStart(ofCutAt: i).seconds, project.timelineStart(ofCutAt: i).seconds + c.duration.seconds, c.isDeleted ? "Y" : "N"))
        }
        play()
        var last = time.seconds, maxJump = 0.0, jumpFrom = 0.0, jumpTo = 0.0
        var inDeleted = 0, samples = 0
        for _ in 0..<130 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let t = time.seconds; samples += 1
            if t - last > maxJump { maxJump = t - last; jumpFrom = last; jumpTo = t }
            last = t
            if project.cuts.enumerated().contains(where: { i, c in c.isDeleted && t > project.timelineStart(ofCutAt: i).seconds + 0.02 && t < project.timelineStart(ofCutAt: i).seconds + c.duration.seconds - 0.02 }) { inDeleted += 1 }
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
