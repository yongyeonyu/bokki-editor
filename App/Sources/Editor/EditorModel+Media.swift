import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

/// Thumbnails and waveforms for the timeline, built in the background per clip.
extension EditorModel {
    // MARK: - Thumbnails and waveform

    private func startMediaTask(_ work: @escaping @Sendable () async -> Void) {
        // Don't start a decoder and an audio reader for every imported clip at once.
        guard mediaTasks.count < 2 else { waitingMedia.append(work); return }
        let token = UUID()
        mediaTasks[token] = Task.detached(priority: .utility) { [weak self] in
            await work()
            await self?.finishMediaTask(token)
        }
    }

    private func finishMediaTask(_ token: UUID) {
        mediaTasks[token] = nil
        if let next = waitingMedia.popFirst() {
            // Release consumed closures, including the assets they captured.
            if waitingMedia.isEmpty { waitingMedia = [] }
            startMediaTask(next)
        }
    }

    private var thumbnailLimit: Int {
        max(1, min(100, thumbnailBudget / max(1, max(project.clips.count, thumbnails.count))))
    }

    // Leave the time slots intact. The strip already uses the nearest available
    // picture. Late decoder callbacks must obey the reduced limit too.
    private func spacing(for count: Int) -> Int {
        var step = 1
        let limit = thumbnailLimit
        while (count + step - 1) / step > limit { step *= 2 }
        return step
    }

    func trimThumbnails(pressure: Bool = false) {
        if pressure { thumbnailBudget = 128 }
        var updated = thumbnails
        var changed = false
        for (id, var set) in thumbnails where set.images.count > thumbnailLimit {
            let step = spacing(for: set.images.count)
            var pruned = false
            for i in set.images.indices where i % step != 0 && set.images[i] != nil {
                set.images[i] = nil
                pruned = true
            }
            if pruned { updated[id] = set; changed = true }
        }
        if changed { thumbnails = updated }
    }

    func startThumbnails(for clip: ClipRef) {
        guard let video = videos[clip.id] else { return }
        if let picture = stillPictures[clip.id] {
            thumbnails[clip.id] = ThumbnailSet(times: [.zero], images: [picture])
            return
        }
        let seconds = clip.duration.seconds
        let count = min(thumbnailLimit, max(8, Int(min(100, seconds / 0.5))))
        let times = (0..<count).map { CMTime(seconds: seconds * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        thumbnails[clip.id] = ThumbnailSet(times: times, images: Array(repeating: nil, count: count))
        let id = clip.id
        startMediaTask { [weak self] in
            guard !Task.isCancelled else { return }
            AppLog.shared.crumb("thumbnails: start (\(count))")
            let generator = AVAssetImageGenerator(asset: video)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 140, height: 140)
            let slack = CMTime(seconds: 0.4, preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = slack
            generator.requestedTimeToleranceAfter = slack
            var batch: [(Int, UIImage)] = []
            for await result in generator.images(for: times) {
                if Task.isCancelled {
                    generator.cancelAllCGImageGeneration()
                    return
                }
                guard case .success(let requested, let image, _) = result,
                      let index = times.firstIndex(where: { CMTimeCompare($0, requested) == 0 }) else { continue }
                batch.append((index, UIImage(cgImage: image)))
                if batch.count >= 6 {
                    let chunk = batch; batch = []
                    await self?.applyThumbnails(chunk, clipID: id)
                }
            }
            let rest = batch
            guard !rest.isEmpty, !Task.isCancelled else { return }
            AppLog.shared.crumb("thumbnails: done")
            await self?.applyThumbnails(rest, clipID: id)
        }
    }

    private func applyThumbnails(_ batch: [(Int, UIImage)], clipID: UUID) {
        guard var set = thumbnails[clipID] else { return }
        let step = spacing(for: set.images.count)
        var changed = false
        for (i, image) in batch where set.images.indices.contains(i) && i % step == 0 {
            set.images[i] = image
            changed = true
        }
        if changed { thumbnails[clipID] = set }
    }

    func startWaveform(for clip: ClipRef) {
        guard !clip.isImage, let video = videos[clip.id] else { return }
        let id = clip.id
        startMediaTask { [weak self] in
            AppLog.shared.crumb("waveform: start")
            let result = await Waveform.peaks(of: video)
            guard !Task.isCancelled else { return }
            AppLog.shared.crumb("waveform: done")
            await MainActor.run { [weak self] in self?.peaks[id] = result }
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
        scheduleAutosave()
    }

    /// Takes a video (with all its cuts) out of the edit. Undoable; the last video stays.
    func removeClip(_ id: UUID) {
        guard project.clips.count > 1 else { return }
        guard perform({ try $0.excludeScenes(from: id) }) else { return }
        flash(tr("Open Removed scenes to restore it.", "지운 장면에서 다시 보거나 복원할 수 있어요."))
    }

    /// Adds videos (at the playhead or after the last cut) as a task the progress card can cancel.
    func startAdding(_ assets: [PHAsset], atPlayhead: Bool, atEnd: Bool = false) {
        guard !assets.isEmpty, addProgress == nil else { return }
        addProgress = AddProgress(done: 0, total: assets.count, download: nil)
        addTask = Task { await insertClips(assets, atPlayhead: atPlayhead, atEnd: atEnd) }
    }

    func cancelAdding() { addTask?.cancel() }

    /// Reads each picked video (downloading it from iCloud when needed), keeping the progress card up to date.
    func makeClips(_ assets: [PHAsset]) async throws -> [(ClipRef, AVURLAsset)] {
        var added: [(ClipRef, AVURLAsset)] = []
        for (n, asset) in assets.enumerated() {
            try Task.checkCancellation()
            addProgress = AddProgress(done: n, total: assets.count, download: nil)
            if asset.mediaType == .image {
                let options = PHImageRequestOptions()
                options.deliveryMode = .highQualityFormat
                options.isNetworkAccessAllowed = true
                let request = PhotosRequest()
                let bytes: Data? = await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        let once = Once()
                        request.started(PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                            once.run { continuation.resume(returning: data) }
                        })
                    }
                } onCancel: { request.cancel() }
                try Task.checkCancellation()
                guard let bytes, let image = StillMovie.image(from: bytes, maxSide: 4096) else { throw PhotoError.notFound }
                let file = try await StillMovie.makeScene(from: image, seconds: 3)
                let movie = AVURLAsset(url: StillMovie.folder.appendingPathComponent(file))
                var ref = ClipRef(assetIdentifier: ClipRef.imagePrefix + file, filename: tr("Photo", "사진"),
                                  creationDate: asset.creationDate, pixelWidth: image.width, pixelHeight: image.height,
                                  duration: RationalTime(value: 3, timescale: 1))
                // Photos edits can change the pixels while leaving original EXIF intact.
                if !asset.mediaSubtypes.contains(.photoLive),
                   !PHAssetResource.assetResources(for: asset).contains(where: { $0.type == .adjustmentData }) {
                    ref.photoLook = BokkiCapture.photoLook(in: bytes)
                }
                added.append((ref, movie))
                continue
            }
            let requestID = UUID()
            downloadID = requestID
            defer { downloadID = nil }
            added.append(try await library.makeClip(for: asset, progress: { [weak self] f in
                Task { @MainActor in
                    guard let self, self.downloadID == requestID else { return }
                    self.addProgress?.download = f
                }
            }))
        }
        addProgress = AddProgress(done: assets.count, total: assets.count, download: nil)
        try Task.checkCancellation()
        return added
    }

    /// Check the join before changing the project.
    func addClips(_ assets: [PHAsset]) async {
        defer { addProgress = nil }
        do {
            let added = try await makeClips(assets)
            let existing = project.clips.compactMap { videos[$0.id]?.url }
            let join = try await JoinCheck.evaluate(existing + added.map { $0.1.url })
            try Task.checkCancellation()
            guard join.refused.isEmpty else { throw PhotoError.unsupported(JoinCheck.refusedMessage + join.refused.joined(separator: "\n")) }
            if !join.reencoded.isEmpty { flash(JoinCheck.reencodeNotice) }
            for (clip, video) in added {
                try Task.checkCancellation()
                videos[clip.id] = video
                grids[clip.id] = try await FrameGrid.load(video.url)
                videoTracks[clip.id] = try await video.loadTracks(withMediaType: .video).first
                audioTracks[clip.id] = try await video.loadTracks(withMediaType: .audio).first
                try await recordGeometry(of: clip)
                await recordInfo(of: clip)
            }
            let clips = added.map(\.0)
            let wasEmpty = project.clips.isEmpty
            // the join's reference video may be one of these: measured before `perform` builds the preview with it
            await updateDissolveFrame(clips: project.clips + clips)
            try Task.checkCancellation()
            perform { p in clips.forEach { p.addClip($0) } }
            if wasEmpty { hint("insert", tr("Insert adds overlays, pictures, music and subtitles.", "삽입 메뉴에서 오버레이·사진·음악·자막을 넣을 수 있어요.")) }
            else if project.clips.count >= 2 { hint("swipe", tr("Swipe the preview sideways to go to the next video.", "미리보기를 옆으로 쓸면 다음 영상으로 갑니다.")) }
            refitIfNotZoomed()
            for clip in clips { startThumbnails(for: clip); startWaveform(for: clip) }
            // Reveal the start of the batch so the first cut stays reachable.
            let addedID = clips.first?.id
            lastAddedClipID = addedID
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if self?.lastAddedClipID == addedID { self?.lastAddedClipID = nil }
            }
            flash(tr("Added \(clips.count) video\(clips.count == 1 ? "" : "s")", "영상 \(clips.count)개를 추가했습니다"))
            EditorAnalytics.feature("import", "from_photos", ["value_bucket": UsageEvents.countBucket(clips.count)])
        } catch is CancellationError {
            flash(tr("Adding videos cancelled", "영상 추가를 취소했습니다"))
            EditorAnalytics.feature("import", "from_photos", result: "cancel")
        } catch {
            EditorAnalytics.feature("import", "from_photos", result: "fail")
            EditorAnalytics.error(error, feature: "import")
            errorMessage = error.localizedDescription
        }
    }
}
