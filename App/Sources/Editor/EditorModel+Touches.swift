import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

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
        touch.begin(x: x, geometry: geometry, project: project, selected: selectedCutID, armedEdge: armedHandle)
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
        // a handle picked up by holding it stays selected, like a tapped one
        if case .trim(_, let edge, _) = touch.mode, let id = selectedCutID { selectedHandle = (id, edge) }
        // the cuts can change during the hold (an undo, an insert finishing): an index from the start may be gone
        if case .reorder(let i) = touch.mode, project.cuts.indices.contains(i) { selectedCutID = project.cuts[i].id }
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
            guard touch.isTap else { break }
            // a tap on a handle of the selected cut selects that handle: the next drag from it trims at once
            if let edge = touch.touchedHandle, let id = selectedCutID {
                if selectedHandle?.cutID == id, selectedHandle?.edge == edge { selectedHandle = nil }   // a second tap lets go
                else { selectedHandle = (id, edge); UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                break
            }
            selectedHandle = nil
            selectCut(atTimeline: CMTime(seconds: geometry.seconds(forX: x), preferredTimescale: 600))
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

    /// Adds videos, either after the last cut or at the playhead (splitting the cut under it). `atEnd` (the + at the end of
    /// the film) puts them after the last cut through the same path and moves the playhead to the first one added.
    func insertClips(_ assets: [PHAsset], atPlayhead: Bool, atEnd: Bool = false) async {
        guard atPlayhead else { await addClips(assets); return }
        defer { addProgress = nil }
        do {
            let added = try await makeClips(assets)
            _ = try await insertPrepared(added, atEnd: atEnd)
        } catch is CancellationError {
            flash(tr("Adding videos cancelled", "영상 추가를 취소했습니다"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func insertPrepared(_ added: [(ClipRef, AVURLAsset)], atEnd: Bool, frozenFrom: Cut? = nil) async throws -> Bool {
        guard !added.isEmpty else { return false }
        let currentID = project.id, currentCuts = project.cuts
        let firstAt = atEnd ? project.timelineDuration : time
        let mainIDs = Set(currentCuts.map(\.clipID))
        let existing = project.clips.filter { mainIDs.contains($0.id) }.compactMap { videos[$0.id]?.url }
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
        try Task.checkCancellation()
        guard project.id == currentID, project.cuts == currentCuts else {
            throw PhotoError.unsupported(tr("Choose the scene again. The timeline changed.", "편집 내용이 바뀌었어요. 장면을 다시 선택해 주세요."))
        }
        let follows = AppSettings.followInsertedScene
        var at = firstAt
        let inserted = perform { p in
            for (clip, _) in added {
                let id = try p.insertClip(clip, atTimeline: at, moveLayers: follows, snap: { c, t in self.grids[c.id]?.nearest(t) ?? t })
                if let original = frozenFrom {
                    let adjust = p.clipAdjusts?[original.clipID], fill = p.clipFills?[original.clipID]
                    p.setClipAdjust(clipID: clip.id, adjust: adjust)
                    p.setClipFill(clipID: clip.id, fill: fill)
                    if let look = original.look { try p.setLook(look, cutID: id) }
                }
                if let i = p.cuts.firstIndex(where: { $0.id == id }) { at = p.timelineStart(ofCutAt: i) + p.cuts[i].timelineDuration }
            }
        }
        guard inserted else { return false }
        for (clip, _) in added { startThumbnails(for: clip); startWaveform(for: clip) }
        await updateDissolveFrame()
        lastAddedClipID = added.last?.0.id
        let addedID = added.last?.0.id
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if lastAddedClipID == addedID { lastAddedClipID = nil } }
        if atEnd {
            // the end may be off screen (the + then waits at the right edge): show the first video that went in
            if isPlaying { pause() }
            time = snapped(firstAt)
            seekFull(time)
            flash(tr("Added \(added.count) video\(added.count == 1 ? "" : "s") at the end", "끝에 영상 \(added.count)개를 추가했습니다"))
        } else {
            if added.contains(where: { $0.0.isImage }) {
                flash(tr("Added \(added.count) scene\(added.count == 1 ? "" : "s") at the playhead", "현재 위치에 장면 \(added.count)개를 추가했어요."))
            } else {
                flash(tr("Added \(added.count) video\(added.count == 1 ? "" : "s") at the playhead", "재생헤드 위치에 영상 \(added.count)개를 추가했습니다"))
            }
        }
        if added.contains(where: { captureInfo[$0.0.id] != nil }) {
            if project.captureOrder(cameraIDs: cameraIDs) != nil {
                hint("camOrder", tr("More → BOKKI shooting details can arrange your shots by time.", "더보기 → BOKKI 촬영 정보에서 촬영 순서대로 정리할 수 있어요."))
            } else {
                hint("camDetails", tr("See color and shooting settings under More → BOKKI shooting details.", "더보기 → BOKKI 촬영 정보에서 색보정과 촬영 설정을 확인하세요."))
            }
        }
        return true
    }

    /// Insert the actual source frame as a silent photo scene, without saving
    /// a duplicate to Photos. The main track and the moved layers undo together.
    func freezeFrame() {
        pause()
        guard addProgress == nil, let loc = project.location(atTimeline: time),
              !project.cuts[loc.index].isDeleted else {
            flash(tr("Choose a frame in a kept scene.", "남긴 장면에서 멈출 위치를 골라 주세요."))
            return
        }
        let cut = project.cuts[loc.index]
        guard let video = videos[cut.clipID], let grid = grids[cut.clipID],
              let last = grid.times.last(where: { $0 < cut.end.cmTime }) else { return }
        let frame = min(grid.nearest(loc.sourceTime), last)
        let edit = project.id, cuts = project.cuts, at = time
        addProgress = AddProgress(done: 0, total: 1, download: nil)
        addTask = Task {
            defer { addProgress = nil }
            do {
                let generator = AVAssetImageGenerator(asset: video)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 4096, height: 4096)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let image = try await generator.image(at: frame).image
                try Task.checkCancellation()
                let file = try await StillMovie.makeScene(from: image, seconds: 3)
                let url = StillMovie.folder.appendingPathComponent(file)
                var inserted = false
                defer { if !inserted { try? FileManager.default.removeItem(at: url) } }
                try Task.checkCancellation()
                guard project.id == edit, project.cuts == cuts, time == at else {
                    throw PhotoError.unsupported(tr("Select the frame again.", "멈출 위치를 다시 골라 주세요."))
                }
                let ref = ClipRef(assetIdentifier: ClipRef.imagePrefix + file, filename: tr("Freeze frame", "정지 화면"),
                                  creationDate: nil, pixelWidth: image.width, pixelHeight: image.height,
                                  duration: RationalTime(value: 3, timescale: 1))
                inserted = try await insertPrepared([(ref, AVURLAsset(url: url))], atEnd: false, frozenFrom: cut)
                if inserted {
                    flash(tr("Added a 3-second freeze frame. Undo removes it.", "정지 화면을 3초 넣었어요. 되돌리기로 취소할 수 있어요."))
                }
            } catch is CancellationError {
                flash(tr("Freeze cancelled", "정지 화면 추가를 취소했어요."))
            } catch { errorMessage = error.localizedDescription }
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
