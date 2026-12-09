import AVFoundation
import BOKKICore
import SwiftUI

// MARK: - Colour looks (filters)

/// The looks the app ships (`Resources/Looks/*.cubebin`) with the names shown on screen, in the order shown.
enum LookCatalog {
    static let all: [(id: String, name: String)] = [
        ("summer_platform", "Seoul"),
        ("santorini_airy", "Santorini"),
        ("copenhagen_blossom", "Copenhagen"),
        ("night_glow", "Bangkok"),
        ("golden_years_film", "Rome"),
        ("pirate_gold", "Paris"),
        ("faded_memories", "Havana"),
        ("marrakech_desert", "Marrakech"),
        ("hero_cinema", "Los Angeles"),
        ("prague_dusk", "Prague"),
        ("tokyo_street", "Tokyo"),
        ("hanoi_90s", "Hanoi"),
        ("barcelona_kodachrome", "Barcelona"),
        ("budapest_bleach", "Budapest"),
        ("bali_infrared", "Bali"),
        ("sydney_print", "Sydney"),
        ("maldives_vivid", "Maldives"),
        ("oslo_fjord", "Oslo"),
        ("helsinki_blue", "Helsinki"),
        ("stockholm_night", "Stockholm"),
        ("berlin_gray", "Berlin"),
        ("dublin_green", "Dublin"),
        ("vienna_duotone", "Vienna"),
        ("istanbul_sepia", "Istanbul"),
        ("reykjavik_mono", "Reykjavik"),
        ("singapore_neon", "Singapore"),
        ("amsterdam_cross", "Amsterdam"),
        ("dubai_cyber", "Dubai")
    ]
    static func name(_ id: String) -> String { all.first { $0.id == id }?.name ?? id }
    /// Called once at launch: the engine reads the tables from the app bundle.
    static func install() { LookLibrary.folder = Bundle.main.resourceURL }
}

/// What the editor keeps about made look clips (`LookBaker`): the feature's own state, outside `EditorModel`'s fields.
@MainActor @Observable final class LookState {
    /// Made clips by cache file, opened once; the preview plays them in place of the footage.
    @ObservationIgnored var tracks: [URL: AVAssetTrack] = [:]
    @ObservationIgnored var task: Task<Void, Never>?
    /// Which run `task` is: a run that was cancelled and ends late clears `task` only while it is still its own, not the
    /// run started after it (a save waits on `task`, `EditorModel.export`).
    @ObservationIgnored var run = 0
    /// Clips that failed or were stopped this session: not tried again on every rebuild.
    @ObservationIgnored var failed: Set<URL> = []
    /// True while a clip is being made.
    var making = false
    /// Bumped when a made clip is opened (the `cutlist` probe redraws on it).
    var ready = 0
}

extension EditorModel {
    /// UI tests start without the clips an earlier run made (evaluated once per launch).
    static let uiTestLookCacheCleared: Void = LookBaker.clearCache()

    /// The made clip of a cut with a look (it may not exist yet). A timelapse cut's look is made over the timelapse
    /// clip when saving; the preview shows such a cut without its look.
    func lookURL(for cut: Cut) -> URL? {
        guard let look = cut.look, cut.timelapse == nil, let source = timelapseSource(for: cut) else { return nil }
        return LookBaker.cacheURL(source: source, range: CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime), look: look)
    }

    /// The made clip that holds a cut's footage with its look, and where in it the cut starts: the clip made for this
    /// cut, or the one made for the longer cut it was split or shortened from.
    func madeLook(for cut: Cut) -> MadeLook? {
        guard let look = cut.look, cut.timelapse == nil, let source = timelapseSource(for: cut) else { return nil }
        return LookBaker.find(source: source, range: CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime), look: look)
    }

    /// The opened made clip of a cut with a look and the cut's start in it, when it is ready.
    func lookTrack(for cut: Cut) -> (track: AVAssetTrack, offset: CMTime)? {
        guard let made = madeLook(for: cut), let track = looks.tracks[made.url] else { return nil }
        return (track, made.offset)
    }

    /// The target cut's look (`nil`: none), or every cut's with `allCuts`; one undo step. The clip is made right after.
    func applyLook(_ look: CutLook?, allCuts: Bool) {
        guard let cut = targetCut, !cut.isDeleted else { return }
        looks.failed.removeAll()
        guard perform({ try $0.setLook(look, cutID: cut.id, allCuts: allCuts) }) else { return }
        EditorAnalytics.feature("look", look == nil ? "remove" : "apply")
        if let look {
            flash(String(format: allCuts ? tr("Filter on every cut: %@", "모든 컷에 필터: %@") : tr("Filter: %@", "필터: %@"), LookCatalog.name(look.id)))
        } else {
            flash(allCuts ? tr("Filters removed from every cut", "모든 컷의 필터를 해제했습니다") : tr("Filter removed", "필터를 해제했습니다"))
        }
    }

    /// Opens the made clips that exist and makes the missing ones, one after another; the preview is rebuilt when they are ready.
    func ensureLooks() {
        guard looks.task == nil else { return }
        var missing: [(cut: Cut, url: URL, source: SourceRef)] = []
        for cut in project.cuts where cut.look != nil && !cut.isDeleted {
            // a clip given up on (failed or stopped) is tried again only once it exists: a save made it in the cache
            guard let url = lookURL(for: cut), let source = timelapseSource(for: cut), lookTrack(for: cut) == nil,
                  !looks.failed.contains(url) || madeLook(for: cut) != nil,
                  !missing.contains(where: { $0.url == url }) else { continue }
            missing.append((cut, url, source))
        }
        guard !missing.isEmpty else { return }
        let looks = looks
        looks.run += 1
        let run = looks.run
        AppLog.shared.log("look run \(run): \(missing.count) clip(s) to open or make")
        looks.task = Task { [weak self] in
            for item in missing {
                guard let self, !Task.isCancelled, let look = item.cut.look, let asset = self.videos[item.cut.clipID] else {
                    AppLog.shared.log("look run \(run): stopped before a clip (cancelled \(Task.isCancelled), video \(self?.videos[item.cut.clipID] != nil))")
                    break
                }
                let range = CMTimeRange(start: item.cut.start.cmTime, end: item.cut.end.cmTime)
                let found = LookBaker.find(source: item.source, range: range, look: look)
                let made = found != nil
                // a run that was stopped and replaced while it waited changes nothing the newer run shows
                if !made, looks.run == run { looks.making = true; AppLog.shared.log("look run \(run): making \(look.id), \(String(format: "%.1f", range.duration.seconds)) s") }
                let started = Date()
                do {
                    let url: URL
                    if let found { url = found.url } else { url = try await LookBaker.bake(asset: asset, source: item.source, range: range, look: look) }
                    if looks.tracks[url] != nil {
                        looks.ready += 1
                    } else if let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first {
                        looks.tracks[url] = track
                        looks.ready += 1
                    }
                    AppLog.shared.log("look \(look.id) \(Int(look.intensity * 100))%: \(String(format: "%.1f", range.duration.seconds)) s\(made ? " (made before)" : String(format: ", made in %.1f s", Date().timeIntervalSince(started)))")
                } catch is CancellationError {
                    break
                } catch {
                    guard looks.run == run, !Task.isCancelled else {
                        AppLog.shared.log("look run \(run): ended after it was stopped: \(AppLog.describe(error))")
                        break
                    }
                    looks.failed.insert(item.url)
                    AppLog.shared.log("LOOK FAILED \(look.id), cut \(String(format: "%.2f", item.cut.start.seconds))–\(String(format: "%.2f", item.cut.end.seconds)) s after \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(AppLog.describe(error))")
                    self.flash(tr("The filter couldn't be shown in the preview. It is made again when you save.", "필터를 미리보기에 입히지 못했습니다. 저장할 때 다시 만듭니다."), error: true)
                }
                if looks.run == run { looks.making = false }
            }
            guard looks.run == run else { return }      // stopped, and another run has started since
            looks.making = false
            looks.task = nil
            guard let self, !Task.isCancelled else { return }
            LookBaker.prune(keeping: Set(self.project.cuts.compactMap { self.madeLook(for: $0)?.url }))
            self.rebuildItems()
        }
    }

    /// The Stop button: the clips not made yet are left for the save (which makes them); the preview shows the footage.
    func stopMakingLooks() {
        stopLooksForSave()
        flash(tr("Stopped. The filter is applied when you save.", "멈췄습니다. 필터는 저장할 때 입힙니다."))
    }

    /// How long a save waits on a preview look run that makes no progress before it stops the run and makes the clips itself.
    static let lookWaitLimit: TimeInterval = 300

    /// A save stops the preview's look run without a message: the clips not made yet are made by the save.
    func stopLooksForSave() {
        for cut in project.cuts where cut.look != nil {
            if let url = lookURL(for: cut), lookTrack(for: cut) == nil { looks.failed.insert(url) }
        }
        cancelLooks()
    }

    /// Stops making look clips (the editor is closing).
    func cancelLooks() {
        looks.task?.cancel()
        looks.task = nil
        looks.making = false
    }

    /// A small still of the target cut (the frame under the playhead when it is in the cut, else the cut's first frame)
    /// for the look panel's thumbnails.
    func lookStill() async -> CGImage? {
        guard let cut = targetCut, let video = videos[cut.clipID] else { return nil }
        var at = cut.start.cmTime
        if let loc = project.location(atTimeline: time), project.cuts[loc.index].id == cut.id { at = loc.sourceTime }
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        return try? await generator.image(at: at).image
    }
}
