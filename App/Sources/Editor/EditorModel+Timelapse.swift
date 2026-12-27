import AVFoundation
import BOKKICore
import SwiftUI

// MARK: - Timelapse cuts

extension EditorModel {
    /// UI tests start without the clips an earlier run made (evaluated once per launch).
    static let uiTestTimelapseCacheCleared: Void = TimelapseBaker.clearCache()
    /// `-failtimelapse` (UI tests): the first timelapse of the launch fails, so the failure alert, "Try again" and
    /// "Send the log" can be seen; the next try is made as usual.
    static var failTimelapseOnce = CommandLine.arguments.contains("-failtimelapse")

    /// The source a cut's clip is exported from (the same one the export's plan names, so both find one cache file).
    func timelapseSource(for cut: Cut) -> SourceRef? {
        guard let clip = project.clip(cut.clipID), let video = videos[clip.id] else { return nil }
        return SourceRef(id: clip.assetIdentifier, url: video.url)
    }

    /// The made clip of a timelapse cut (it may not exist yet).
    func timelapseURL(for cut: Cut) -> URL? {
        guard let timelapse = cut.timelapse, let source = timelapseSource(for: cut) else { return nil }
        return TimelapseBaker.cacheURL(source: source, range: CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime), timelapse: timelapse)
    }

    /// The target cut as a timelapse (`nil`: back to its footage), one undo step. The clip is made right after.
    func applyTimelapse(_ timelapse: Timelapse?) {
        guard let cut = targetCut, !cut.isDeleted else { return }
        // applying again is how a failed or stopped timelapse is retried: the same settings name the same file
        timelapseFailure = nil
        timelapseFailed.removeAll()
        guard perform({ try $0.setTimelapse(timelapse, cutID: cut.id) }) else { ensureTimelapses(); return }
        flash(timelapse == nil ? tr("Timelapse removed", "타임랩스를 해제했습니다")
                               : String(format: tr("Timelapse: %@", "타임랩스: %@"), timelapse!.label))
    }

    /// Whether the target cut would be made by copying key frames (fast, lossless) with `timelapse`; nil until its frame list is known.
    func timelapseIsLossless(_ timelapse: Timelapse, for cut: Cut) -> Bool? {
        guard let grid = grids[cut.clipID] else { return nil }
        return TimelapseBaker.losslessPicks(grid: grid, range: CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime), timelapse: timelapse) != nil
    }

    /// Opens the made clips that exist and makes the missing ones, one after another; the preview is rebuilt as each is ready.
    func ensureTimelapses() {
        guard timelapseTask == nil else { return }
        var missing: [(cut: Cut, url: URL, source: SourceRef)] = []
        for cut in project.cuts where cut.timelapse != nil {
            guard let url = timelapseURL(for: cut), let source = timelapseSource(for: cut), timelapseTracks[url] == nil, !timelapseFailed.contains(url),
                  !missing.contains(where: { $0.url == url }) else { continue }
            missing.append((cut, url, source))
        }
        guard !missing.isEmpty else { return }
        timelapseRun += 1
        let run = timelapseRun
        timelapseTask = Task { [weak self] in
            for item in missing {
                guard let self, !Task.isCancelled, let timelapse = item.cut.timelapse, let asset = self.videos[item.cut.clipID] else { break }
                let made = FileManager.default.fileExists(atPath: item.url.path)
                if !made { self.timelapseProgress = 0 }
                let started = Date()
                do {
                    if Self.failTimelapseOnce {
                        Self.failTimelapseOnce = false
                        throw CoreError("Test failure (-failtimelapse).")
                    }
                    let range = CMTimeRange(start: item.cut.start.cmTime, end: item.cut.end.cmTime)
                    let result = try await TimelapseBaker.bake(asset: asset, source: item.source, range: range, timelapse: timelapse, grid: self.grids[item.cut.clipID],
                                                               progress: { p in
                        Task { @MainActor [weak self] in
                            guard let self, self.timelapseRun == run, self.timelapseProgress != nil else { return }
                            self.timelapseProgress = p
                        }
                    })
                    if let track = try await AVURLAsset(url: result.url).loadTracks(withMediaType: .video).first {
                        try Task.checkCancellation()
                        self.timelapseTracks[result.url] = track
                        self.timelapseReady += 1
                    }
                    AppLog.shared.log("timelapse \(timelapse.label): \(result.frames) pictures, \(result.lossless ? "copied key frames" : "re-encoded")\(made ? " (made before)" : String(format: ", made in %.1f s", Date().timeIntervalSince(started)))")
                    if !made { self.flash(result.lossless ? tr("Timelapse ready (key frames copied, no quality loss)", "타임랩스 완성 (키프레임 그대로, 화질 손실 없음)")
                                                          : tr("Timelapse ready", "타임랩스 완성")) }
                } catch is CancellationError {
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    self.timelapseFailed.insert(item.url)
                    let at = self.timelapseProgress.map { String(format: " at %.0f%%", $0 * 100) } ?? ""
                    AppLog.shared.log("TIMELAPSE FAILED \(timelapse.label), cut \(String(format: "%.2f", item.cut.start.seconds))–\(String(format: "%.2f", item.cut.end.seconds)) s\(at) after \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(AppLog.describe(error))")
                    self.timelapseFailure = error.localizedDescription
                }
                self.timelapseProgress = nil
            }
            guard let self, !Task.isCancelled, self.timelapseRun == run else { return }
            self.timelapseProgress = nil
            self.timelapseTask = nil
            self.rebuildItems()
        }
    }

    /// "Try again" after a failure: every timelapse that failed or was stopped is made again.
    func retryTimelapses() {
        timelapseFailure = nil
        timelapseFailed.removeAll()
        ensureTimelapses()
    }

    /// The Stop button: the clip being made is left for the save (which makes it), the preview shows the footage's start.
    func stopMakingTimelapses() {
        for cut in project.cuts where cut.timelapse != nil {
            if let url = timelapseURL(for: cut), timelapseTracks[url] == nil { timelapseFailed.insert(url) }
        }
        timelapseTask?.cancel()
        timelapseTask = nil
        timelapseProgress = nil
        flash(tr("Stopped. The timelapse is made when you save.", "멈췄습니다. 저장할 때 만듭니다."))
    }

    /// The footage's frame rate (30 when unknown).
    func frameRate(of clipID: UUID) -> Double {
        guard let grid = grids[clipID], grid.count > 1 else { return 30 }
        return Double(grid.count - 1) / max(CMTimeSubtract(grid.times[grid.count - 1], grid.times[0]).seconds, 0.001)
    }

}
