import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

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

    /// Prepare a private copy and its preview track. The caller commits it with
    /// the rest of the edit or discards it if either lane is unavailable.
    private func prepareSound(from url: URL, kind: AudioClip.Kind, named: String?, at position: CMTime) async throws -> AudioClip {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let stored = "\(UUID().uuidString)-\(url.lastPathComponent)"
        let target = Self.audioFolder.appendingPathComponent(stored)
        try FileManager.default.copyItem(at: url, to: target)
        do {
            let asset = AVURLAsset(url: target)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                throw PhotoError.unsupported(tr("That file has no sound.", "그 파일에는 소리가 없습니다."))
            }
            let length = try await asset.load(.duration)
            try Task.checkCancellation()
            let clip = AudioClip(fileName: stored, displayName: named ?? url.deletingPathExtension().lastPathComponent, start: RationalTime(.zero), end: RationalTime(length),
                                 timelineStart: RationalTime(position), kind: kind)
            musicAssets[clip.id] = asset
            musicTracks[clip.id] = track                         // before the edit: the preview it rebuilds needs the track
            return clip
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private func discardPreparedSound(_ clip: AudioClip) {
        musicTracks[clip.id] = nil
        musicAssets[clip.id] = nil
        if let url = musicURL(for: clip) { try? FileManager.default.removeItem(at: url) }
    }

    func addMusic(from url: URL, kind: AudioClip.Kind = .music, named: String? = nil) async {
        do {
            let clip = try await prepareSound(from: url, kind: kind, named: named, at: time)
            guard perform({ try $0.addAudio(clip) }) else { discardPreparedSound(clip); return }
            EditorAnalytics.feature(kind == .effect ? "sound_effect" : "music", "add")
            selectLayer(.audio, clip.id)
            flash(tr("Added \(clip.displayName). Drag it on the sound lane to move it.", "\(clip.displayName)을(를) 추가했습니다. 소리 줄에서 끌어 옮길 수 있습니다."))
        } catch is CancellationError {
            return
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
            // a failed edit keeps nothing: no selection, thumbnails or "added" message for pieces that are not there
            let addedOK = perform { p in
                for (clip, _) in added {
                    let id = try p.addVideoSound(clip: clip, atTimeline: at, range: emptyRange(for: clip))
                    ids.append(id)
                    if let audio = p.audioList.first(where: { $0.id == id }) { at = audio.timelineEnd }
                }
            }
            guard addedOK else { return }
            for (clip, _) in added { startWaveform(for: clip) }   // a video's sound shows as a waveform only: no thumbnails to decode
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
        if let newID { switchPage(to: .sound); selectedAudioID = newID; selectedCutID = nil; selectedGapCutID = nil; selectedOverlayID = nil; flash(tr("Sound moved to the audio track", "소리를 오디오 트랙으로 옮겼습니다")) }
    }

    func applyAudioLook(volume: Double, fadeIn: Double, fadeOut: Double) {
        guard let id = selectedAudioID else { return }
        liveEdit { try $0.setAudioLook(audioID: id, volume: volume, fadeIn: fadeIn, fadeOut: fadeOut) }
    }

    func removeSelectedAudio() {
        guard let id = selectedAudioID else { return }
        guard perform({ try $0.removeAudio(audioID: id) }) else { return }
        selectedAudioID = nil
        flash(tr("Sound removed", "소리를 삭제했습니다"))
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
            // a failed edit keeps nothing: no selection, thumbnails or "added" message for pieces that are not there
            let addedOK = perform { p in
                for (clip, _) in added {
                    let id = try p.addOverlay(clip, atTimeline: at, range: emptyRange(for: clip))
                    ids.append(id)
                    if let overlay = p.overlayList.first(where: { $0.id == id }) { at = overlay.timelineEnd }
                }
            }
            guard addedOK else { return }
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
        if let newID { switchPage(to: .finish); selectedOverlayID = newID; selectedCutID = nil; selectedGapCutID = nil; flash(tr("Moved to the overlay track", "오버레이 트랙으로 옮겼습니다")) }
    }

    /// The picture frame everything is drawn in: the encoder reference's display size (its natural size with its rotation).
    var canvasDisplaySize: CGSize? {
        if let spec = outputSpec { return spec.size }
        guard let reference = referenceClipID ?? project.cuts.first?.clipID else { return nil }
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
        var adjusted = style
        if let overlay = selectedOverlay, var frames = style.keyframes {
            let position = min(overlay.end.seconds, max(overlay.start.seconds, overlay.start.seconds + (time - overlay.timelineStart.cmTime).seconds))
            frames.removeAll { abs($0.time - position) < 0.001 }
            frames.append(.init(time: position, style: style))
            adjusted.setMotion(frames)
        }
        perform { try $0.setOverlayStyle(adjusted, overlayID: id) }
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

    // A mode change can move the same lanes and reveal their insertion
    // controls. Resolve their geometry once per edit or drag preview.
    struct LaneSnapshot {
        let items: [LaneItem]
        let count: Int
        var gaps: [EmptyGap]?
    }

    private func laneSnapshot(_ kind: LaneKind) -> LaneSnapshot {
        let snapshot = displayProject
        if let current = cachedLaneItems[kind] { return current }
        let items = laneItems(kind, in: snapshot)
        let count = items.reduce(0) { max($0, $1.lane + 1) }
        let value = LaneSnapshot(items: items, count: count)
        cachedLaneItems[kind] = value
        return value
    }

    /// The pieces of a kind as the timeline draws them (the drag preview included).
    func laneItems(_ kind: LaneKind) -> [LaneItem] {
        laneSnapshot(kind).items
    }

    /// All six possible rows share the same hatching. A playhead change
    /// must not rebuild the track placements or resolve every cue again.
    var deletedRanges: [(start: Double, end: Double)] {
        let snapshot = displayProject
        if let cachedDeletedRanges { return cachedDeletedRanges }
        let ranges: [(start: Double, end: Double)] = snapshot.cuts.contains(where: \.isDeleted)
            ? snapshot.placements().compactMap { place in
                let cut = snapshot.cuts[place.cutIndex]
                guard cut.isDeleted else { return nil }
                return (place.start.seconds, place.start.seconds + cut.timelineDuration.seconds)
            } : []
        cachedDeletedRanges = ranges
        return ranges
    }

    private func laneItems(_ kind: LaneKind, in p: EditProject) -> [LaneItem] {
        switch kind {
        case .overlay:
            return p.overlayList.enumerated().map { n, o in
                LaneItem(id: o.id, start: o.timelineStart.seconds, end: o.timelineEnd.seconds, lane: o.lane,
                         label: (p.clip(o.clipID).map { ($0.isImage ? "🖼 " : "") + Self.overlayName($0.filename, number: n + 1) } ?? "") + (o.isMuted ? "" : "  🔊"))
            }
        case .audio:
            return p.audioList.map { LaneItem(id: $0.id, start: $0.timelineStart.seconds, end: $0.timelineEnd.seconds, lane: $0.lane, label: $0.displayName) }
        case .subtitle:
            return p.resolvedSubtitles().map { LaneItem(id: $0.id, start: $0.start.seconds, end: $0.end.seconds, lane: 0, label: $0.segment.text) }
        }
    }

    /// The name an overlay piece shows: the file's own name (IMG_1234.MOV), or "Overlay 2" when that name is only a UUID —
    /// files saved by other apps (and the simulator's samples) are named that way, and it means nothing to a beginner
    /// (test.md 2-9 (e)).
    static func overlayName(_ filename: String, number: Int) -> String {
        let stem = (filename as NSString).deletingPathExtension
        // a UUID anywhere in it ("export-6ECFDBD7-30…" from this app's own exports, seen on the simulator 2026-11-29)
        let hasUUID = stem.range(of: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", options: .regularExpression) != nil
        let bare = stem.components(separatedBy: CharacterSet(charactersIn: "-_ ")).joined()
        let meaningless = hasUUID || (bare.count >= 24 && bare.allSatisfy(\.isHexDigit)) || stem.isEmpty
        return meaningless ? tr("Overlay \(number)", "오버레이 \(number)") : filename
    }

    func laneCount(_ kind: LaneKind) -> Int {
        laneSnapshot(kind).count
    }

    /// The row of + that shows a kind's empty stretches: one once there is footage, none before. Every kind gets one,
    /// overlays too (owner, after build 85: the overlay line should be there from the start, not only once there is one).
    func emptyRowCount(_ kind: LaneKind) -> Int { !owns(kind) || sourceRail.clips.isEmpty || laneCount(kind) > 0 ? 0 : 1 }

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
        if selectedCutID != nil { selectedCutID = nil }
        if selectedGapCutID != nil { selectedGapCutID = nil }
        if selectedOverlayID != nil { selectedOverlayID = nil }
        if selectedAudioID != nil { selectedAudioID = nil }
        if selectedSubtitleID != nil { selectedSubtitleID = nil }
        if tappedEmpty != nil { tappedEmpty = nil }
    }

    func selectLayer(_ kind: LaneKind?, _ id: UUID? = nil) {
        if let kind, !owns(kind, id: id) { return }
        selectedOverlayID = kind == .overlay ? id : nil
        selectedAudioID = kind == .audio ? id : nil
        selectedSubtitleID = kind == .subtitle ? id : nil
        if kind != nil { selectedCutID = nil; selectedGapCutID = nil; tappedEmpty = nil }
    }

    /// How far from its end a selected lane piece is grabbed by its handle.
    private static func handleGrab(width: Double) -> Double { min(28, max(width / 3, 8)) }

    /// The selected piece of a kind, and the reach of its handles (points); nil when none of that kind is selected.
    func selectedHandles(_ kind: LaneKind) -> (start: Double, end: Double, grab: Double)? {
        guard let selected = selectedLayer, selected.kind == kind, let item = laneItems(kind).first(where: { $0.id == selected.id }) else { return nil }
        return (item.start, item.end, Self.handleGrab(width: geometry.x(forSeconds: item.end) - geometry.x(forSeconds: item.start)))
    }

    func laneTouchBegan(kind: LaneKind, lane: Int, x: Double) {
        lastSnap = nil
        if isPlaying { pause() }
        laneTouch = nil
        laneScrub = nil
        let items = laneItems(kind)
        // the handles of the selected piece come first: a touch near an end trims it. The grab zone is a finger wide (28 pt,
        // a third of the piece on a short one) so a trim is not mistaken for a move; only the middle of the piece moves it.
        // It trims at once, as the middle moves at once: a wait for the finger to rest cannot work here, because on a real
        // screen the drag is only reported once the finger moves, and that move was then taken for a scrub (ENGINE.md 2026-12-03).
        if let selected = selectedLayer, selected.kind == kind, let item = items.first(where: { $0.id == selected.id }), item.lane == lane {
            let left = geometry.x(forSeconds: item.start), right = geometry.x(forSeconds: item.end)
            let grab = Self.handleGrab(width: right - left)
            if abs(x - left) <= grab, abs(x - left) <= abs(x - right) { laneTouch = (kind, item.id, x, item.start, false, 1); return }
            if abs(x - right) <= grab { laneTouch = (kind, item.id, x, item.start, false, 2); return }
        }
        let seconds = geometry.seconds(forX: x)
        let hit = items.last(where: { $0.lane == lane && seconds >= $0.start && seconds <= $0.end })
        if let hit, selectedLayer?.kind == kind, selectedLayer?.id == hit.id {
            // the selected piece: a drag moves it
            laneTouch = (kind, hit.id, x, hit.start, false, 0)
            return
        }
        // anything else: a tap selects (or clears the selection on empty space), a drag scrubs
        pendingLaneTap = hit.flatMap { owns(kind, id: $0.id) ? (kind, $0.id) : nil }
        laneScrub = (x, time.seconds, false)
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
        if var drag = laneScrub {
            if !drag.moved, abs(x - drag.startX) <= TimelineInteraction.dragThreshold { return }
            drag.moved = true
            laneScrub = drag
            scrub(to: CMTime(seconds: scrubbedTime(origin: drag.origin, delta: x - drag.startX), preferredTimescale: 600))
            return
        }
        guard var touch = laneTouch, let item = laneItems(touch.kind, in: project).first(where: { $0.id == touch.id }) else { return }
        // the preview shows the item where it would land; the real item is read from `project`, not the preview (read from
        // the preview, the length already held the drag so far: the magnet then looked twice as far as the finger)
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
            // dragged past the middle of the neighbour beside it, a subtitle or sound trades places with it (order change)
            if touch.kind != .overlay, let other = swapPartner(touch.kind, id: touch.id, proposedStart: proposed) {
                if touch.kind == .subtitle { try? copy.swapSubtitles(touch.id, other) } else { try? copy.swapAudio(touch.id, other) }
                if lastSwap != other { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); lastSwap = other }
                previewProject = copy
                return
            }
            lastSwap = nil
            let target = snapped(start: proposed, length: length, excluding: touch.id)
            apply(&copy, move: touch, to: target)
        case 1:
            let edge = snapped(edge: touch.originStart + delta, excluding: touch.id)
            apply(&copy, trim: touch, edge: .start, by: edge - touch.originStart)
            showReachedEdge(touch.kind, id: touch.id, edge: .start, in: copy, wanted: edge)
        default:
            let edge = snapped(edge: originalEnd + delta, excluding: touch.id)
            apply(&copy, trim: touch, edge: .end, by: edge - originalEnd)
            showReachedEdge(touch.kind, id: touch.id, edge: .end, in: copy, wanted: edge)
        }
        previewProject = copy
    }

    /// The neighbour on the same lane whose middle the dragged piece has passed (read from the project as it was before the
    /// drag): the one it trades places with.
    private func swapPartner(_ kind: LaneKind, id: UUID, proposedStart: Double) -> UUID? {
        let items: [LaneItem]
        switch kind {
        case .audio: items = project.audioList.map { LaneItem(id: $0.id, start: $0.timelineStart.seconds, end: $0.timelineEnd.seconds, lane: $0.lane, label: "") }
        case .subtitle: items = project.resolvedSubtitles().map { LaneItem(id: $0.id, start: $0.start.seconds, end: $0.end.seconds, lane: 0, label: "") }
        case .overlay: return nil
        }
        guard let me = items.first(where: { $0.id == id }) else { return nil }
        let middle = proposedStart + (me.end - me.start) / 2
        let lane = items.filter { $0.id != id && $0.lane == me.lane }
        if let next = lane.filter({ $0.start >= me.end - 0.0005 }).min(by: { $0.start < $1.start }), middle > (next.start + next.end) / 2 { return next.id }
        if let previous = lane.filter({ $0.end <= me.start + 0.0005 }).max(by: { $0.end < $1.end }), middle < (previous.start + previous.end) / 2 { return previous.id }
        return nil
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
        if let scrub = laneScrub {
            laneScrub = nil
            if !scrub.moved {
                // a tap: select the piece under the finger, or clear every selection on empty space
                if let tap = pendingLaneTap { logTouch("Lt"); laneTapped(tap.kind, tap.id) }
                else { logTouch("Lx"); clearSelection(); lastLaneTap = nil }
            }
            pendingLaneTap = nil
            return
        }
        defer { laneTouch = nil; previewProject = nil; snapIndicator = nil; lastSnap = nil }
        // a tap on the selected piece, its ends included
        if let touch = laneTouch, !touch.moved { laneTapped(touch.kind, touch.id); return }
        guard let touch = laneTouch, touch.moved, let preview = previewProject, preview != project else { return }
        undoStack.append(project, page: page)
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

    /// A subtitle edge stops short of the point it was snapped to (the 0.2 s minimum, a neighbour in the way) or does not move
    /// at all: the cyan line then goes where the edge really is, so it never shows a point the piece did not reach.
    private func showReachedEdge(_ kind: LaneKind, id: UUID, edge: EditProject.Edge, in project: EditProject, wanted: Double) {
        guard kind == .subtitle, snapIndicator != nil,
              let item = project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        let reached = (edge == .start ? item.start : item.end).seconds
        if abs(reached - wanted) > 0.002 { snapIndicator = reached }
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
    @discardableResult
    func addImageOverlay(data: Data, name: String) async -> Bool {
        guard let image = StillMovie.image(from: data) else {
            errorMessage = tr("That picture couldn't be read.", "그 사진을 읽을 수 없습니다.")
            return false
        }
        return await addImageOverlay(image: image, name: name, sticker: false, sound: nil)
    }

    /// Generated stickers already have a 512-pixel alpha image. Keep it through preview and export.
    func addImageOverlay(image: CGImage, name: String, sticker: Bool, sound: BuiltInSound?) async -> Bool {
        let at = time, projectID = project.id, cuts = project.cuts
        do {
            try Task.checkCancellation()
            let file = try await StillMovie.make(from: image)
            let video = AVURLAsset(url: StillMovie.folder.appendingPathComponent(file))
            let ref = ClipRef(assetIdentifier: ClipRef.imagePrefix + file, filename: name, creationDate: nil, pixelWidth: image.width, pixelHeight: image.height,
                              duration: RationalTime(value: 60, timescale: 1))
            var effect: AudioClip?
            var added = false
            defer {
                if !added {
                    if let effect { discardPreparedSound(effect) }
                    videos[ref.id] = nil
                    grids[ref.id] = nil
                    videoTracks[ref.id] = nil
                    stillPictures[ref.id] = nil
                    naturalSizes[ref.id] = nil
                    clipTransforms[ref.id] = nil
                    try? FileManager.default.removeItem(at: video.url)
                }
            }
            try Task.checkCancellation()
            if sticker, let sound {
                guard let url = sound.url else { throw PhotoError.unsupported(tr("Sound unavailable.", "효과음을 불러오지 못했어요.")) }
                effect = try await prepareSound(from: url, kind: .effect, named: sound.name, at: at)
                #if DEBUG
                // Exercise cancellation after both temporary files exist, before committing the edit.
                if CommandLine.arguments.contains("-ui-test") && CommandLine.arguments.contains("-hold-sticker") {
                    try await Task.sleep(for: .seconds(45))
                }
                #endif
            }
            try Task.checkCancellation()
            videos[ref.id] = video
            grids[ref.id] = try await FrameGrid.load(video.url)
            guard let track = try await video.loadTracks(withMediaType: .video).first else { throw EditError.cutNotFound }
            videoTracks[ref.id] = track
            audioTracks[ref.id] = nil
            try await recordGeometry(of: ref)
            try Task.checkCancellation()
            guard project.id == projectID, project.cuts == cuts else {
                throw PhotoError.unsupported(tr("The edit changed. Choose the scene again.", "편집 내용이 바뀌었어요. 장면을 다시 골라 주세요."))
            }
            if sticker { stillPictures[ref.id] = UIImage(cgImage: image) }
            var newID: UUID?
            added = perform { p in
                if sticker {
                    newID = try p.addSticker(ref, atTimeline: at, sound: effect)
                } else {
                    newID = try p.addOverlay(ref, atTimeline: at, range: CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)),
                                             style: OverlayStyle(opacity: 1, scale: 0.5, centerX: 0.5, centerY: 0.5))
                }
            }
            guard added, let newID else { return false }
            startThumbnails(for: ref)
            selectLayer(.overlay, newID)
            if effect != nil {
                flash(tr("Sticker and sound added. Undo removes both.", "스티커와 효과음을 넣었어요. 한 번에 되돌릴 수 있어요."))
            } else {
                flash(tr("Drag the ends to change how long the picture shows.", "양끝을 끌어 표시 시간을 바꿀 수 있어요."))
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
            return false
        }
    }

    var selectedSubtitle: SubtitleSegment? { selectedSubtitleID.flatMap { id in project.subtitleList.first { $0.id == id } } }

    /// The playhead in the edit: the time with the deleted footage taken out.
    var editTime: CMTime { playbackIndex.keptTime(forTimeline: time) }

    /// A stretch of a lane's timeline where no piece of that kind lies (seconds).
    struct EmptyGap: Identifiable {
        var start: Double
        var end: Double
        var id: Double { start }
        var length: Double { end - start }
    }

    /// The empty stretches of a kind, from the start of the timeline to its end: the whole timeline while the lane is empty.
    func emptyGaps(_ kind: LaneKind) -> [EmptyGap] {
        let snapshot = laneSnapshot(kind)
        if let gaps = snapshot.gaps { return gaps }
        let total = (previewProject?.timelineDuration ?? baseTimelineDuration).seconds
        guard total.isFinite, total > 0.05 else { return [] }
        var gaps: [EmptyGap] = []
        var cursor = 0.0
        for item in snapshot.items.sorted(by: { $0.start < $1.start }) {
            if item.start > cursor + 0.02 { gaps.append(EmptyGap(start: cursor, end: min(item.start, total))) }
            cursor = max(cursor, item.end)
        }
        if total > cursor + 0.02 { gaps.append(EmptyGap(start: cursor, end: total)) }
        cachedLaneItems[kind]?.gaps = gaps
        return gaps
    }

    /// The part of a picked video an empty overlay or sound takes: from its start, as long as the empty stretch (nil = the whole video).
    func emptyRange(for clip: ClipRef) -> CMTimeRange? {
        guard let seconds = pendingEmptySeconds else { return nil }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: min(seconds, clip.duration.seconds), preferredTimescale: 600))
    }

    /// A tap on an empty stretch's + pill. The first tap only selects the stretch — whatever was selected is let go, and
    /// nothing opens, so a tap that was meant to move on from a cut does not land in the album. A tap on the stretch
    /// that is already selected is the one that adds to it.
    func tapEmptySegment(_ kind: LaneKind, gap: EmptyGap) {
        guard owns(kind) else { return }
        if let chosen = selectedEmpty, chosen.kind == kind, abs(chosen.start - gap.start) < 0.0005 {
            _ = insertEmptySegment(kind, gap: gap)
            return
        }
        if isPlaying { pause() }
        clearSelection()
        tappedEmpty = (kind, gap.start)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Where a piece put into an empty stretch starts: at the playhead when it is inside the stretch (with half a second
    /// left), so it lands where the preview shows; otherwise at the stretch's start (owner, 2026-11-29, test.md 2-9 (d)).
    func emptyStart(in gap: EmptyGap) -> Double {
        let t = time.seconds
        return t >= gap.start && t <= gap.end - 0.5 ? t : gap.start
    }

    /// The + of an empty stretch: a subtitle goes in at once (its text sheet opens next); an overlay or sound asks for a
    /// video, which fills the stretch. Returns the new subtitle, if one was added.
    ///
    /// The selection is let go *here*, in the same turn as the tap, not in the view that reacts to `showAlbumForEmpty`:
    /// the piece that was being edited has to be released before the picker is asked for, or the editor behind the
    /// picker still shows its tool row. (The stretch itself travels in `pendingEmpty*`, not in the selection.)
    @discardableResult
    func insertEmptySegment(_ kind: LaneKind, gap: EmptyGap) -> UUID? {
        let start = emptyStart(in: gap)
        clearSelection()
        switch kind {
        case .subtitle:
            // as long as the Text tool's (3 s), not the whole stretch: a 35 s subtitle is not what a beginner meant (2-9 (b))
            let id = insertSubtitle(maxLength: min(3, gap.end - start), at: start)
            // the stretch was pressed to put text in it, so the text sheet follows the insert (the same request a double
            // tap on a lane piece makes); without it the cue sat there named "Subtitle" until the Subtitle tool was tapped
            if id != nil { propertiesRequest = .subtitle }
            return id
        case .overlay, .audio:
            pendingEmptySeconds = gap.end - start
            pendingEmptyStart = start
            showAlbumForEmpty = kind
            return nil
        }
    }

    /// A new subtitle at the playhead (3 s), selected. Its sheet is opened by the Subtitle tool — the empty stretch's +
    /// asks for it itself (`insertEmptySegment`), because that press already meant "put text here".
    func addSubtitle() -> UUID? { insertSubtitle(maxLength: 3, at: time.seconds) }

    /// The words a new subtitle starts with, so it shows on the timeline and the preview before anything is typed. The
    /// text sheet opens empty over it (`SubtitleSheet`), so a beginner's first letters are not mixed into it.
    static var newSubtitleText: String { tr("Subtitle", "자막") }

    /// A subtitle at `at` seconds, at most `maxLength` long (shorter before the next subtitle), with the default look.
    private func insertSubtitle(maxLength: Double, at seconds: Double) -> UUID? {
        var newID: UUID?
        let at = CMTime(seconds: seconds, preferredTimescale: 600)
        let saved = Self.savedSubtitleDefault
        perform { p in
            if p.subtitleStyle == nil, let saved { p.subtitleStyle = saved }
            newID = try p.addSubtitleFitting(text: Self.newSubtitleText, atTimeline: at, maxLength: maxLength)
        }
        if let newID { selectLayer(.subtitle, newID); EditorAnalytics.feature("text", "add") }
        return newID
    }

    func importSRT(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let text = EditProject.decodeSRT(data) else { flash(tr("Couldn't read the file", "파일을 읽지 못했습니다")); return }
        guard !EditProject.parseSRT(text).isEmpty else { flash(tr("No subtitles in this file", "이 파일에는 자막이 없습니다")); return }
        let overlaps = project.srtOverlapCount(text)
        // subtitles already in the way: the editor asks whether to keep them or put the file's in their place
        if overlaps > 0 { pendingSRT = (text, overlaps); return }
        finishSRTImport(text, overlap: .keepExisting)
    }

    func finishSRTImport(_ text: String, overlap: EditProject.SRTOverlap) {
        pendingSRT = nil
        var result = (added: 0, skipped: 0, replaced: 0)
        perform { result = $0.importSRT(text, overlap: overlap) }
        EditorAnalytics.feature("text", "add", ["value_bucket": UsageEvents.countBucket(result.added)])
        var message = tr("Imported \(result.added) subtitles", "자막 \(result.added)개를 가져왔습니다")
        if result.replaced > 0 { message += tr(", replaced \(result.replaced)", ", 기존 \(result.replaced)개를 바꿨습니다") }
        if result.skipped > 0 { message += tr(", skipped \(result.skipped) that overlap", ", 겹치는 \(result.skipped)개는 건너뛰었습니다") }
        flash(message)
    }

    func applySubtitle(text: String, style: SubtitleStyle) {
        guard let id = selectedSubtitleID else { return }
        // the position belongs to the preview (the subtitle is dragged there, also while the style sheet is open):
        // the sheet's copy of the look never moves it back
        var style = style
        if let segment = project.subtitleList.first(where: { $0.id == id }) {
            let current = project.subtitleStyle(for: segment)
            style.centerX = current.centerX; style.centerY = current.centerY; style.atTop = current.atTop
        }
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
    var activeSubtitle: (segment: SubtitleSegment, fraction: Double)? {
        let t = time
        guard let cue = caption(at: t) else { return nil }
        return (cue.segment, (t - cue.start).seconds / (cue.end - cue.start).seconds)
    }

    var subtitleAtPlayhead: SubtitleSegment? {
        activeSubtitle?.segment
    }
}
