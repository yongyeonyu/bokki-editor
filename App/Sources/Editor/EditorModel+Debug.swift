import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

// MARK: - Debug scripting (launch arguments), used to capture UI states without touch input

extension EditorModel {
    #if DEBUG
    /// Synthetic capture flags only for the bundled, local sample lesson. No Photos writes.
    static func cameraTestTags(for clip: ClipRef) -> [AVMetadataItem]? {
        guard CommandLine.arguments.contains("-ui-test"), CommandLine.arguments.contains("-camera-fixture"),
              SampleVideos.url(for: clip.assetIdentifier) != nil else { return nil }
        func tag(_ name: String, _ text: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: "mdta/" + name)
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.value = text as NSString
            return item
        }
        let n = clip.assetIdentifier.split(separator: ":").last
        let role = n == "2" || n == "4" ? "processed" : "original"
        let look = n == "6" ? "future_look" : "golden_years_film"
        let flag = n == "2" ? "1" : "0"
        let value = #"{"lutRecipeVersion":"1","lutIdentifier":"shotguide-\#(look)","lutIntensity":"0.8","lutScope":"full_frame","lutApplied":"\#(flag)","outputRole":"\#(role)"}"#
        var items = [tag("com.taption.shotguide.capture", value)]
        if n == "3" { items.append(tag("com.bokki.look.applied", "1")) }
        return items
    }
    #endif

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
    /// (export test of every layer at once, with the subtitles burned in). `-layers=sub|pip|music|look|sfx`, or a comma list of them,
    /// adds only those (`look` and `sfx` only when named).
    func addDemoLayers(library: PhotoLibrary) async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        let initialPage = page
        defer { switchPage(to: initialPage) }
        let spec = CommandLine.arguments.first { $0.hasPrefix("-layers=") }.map { String($0.dropFirst("-layers=".count)) } ?? "all"
        let which = spec == "all" ? ["pip", "music", "sub"] : spec.split(separator: ",").map(String.init)
        let d = duration.seconds
        func at(_ f: Double) -> CMTime { CMTime(seconds: d * f, preferredTimescale: 600) }
        let own = Set(project.clips.map(\.assetIdentifier))
        var others: [PHAsset] = []
        // UI tests trim these layers: a long video first, so that a short one in the library does not make a piece too small to grab
        for least in CommandLine.arguments.contains("-ui-test") ? [10.0, 3] : [3] where others.count < 2 {
            others = []
            library.videos.enumerateObjects { a, _, stop in if !own.contains(a.localIdentifier), a.duration >= least { others.append(a) }; if others.count >= 2 { stop.pointee = true } }
        }
        if which.contains("pip"), let pip = others.first {
            switchPage(to: .finish)
            scrub(to: at(0.4))
            // the demo overlay is cut at the end of the picture: one that runs past it makes the movie longer (see
            // `editPlan`), which is its own case and not what a demo of "every layer at once" is for
            pendingEmptySeconds = max(0, d - d * 0.4)
            await addOverlays([pip])
        }
        if which.contains("music"), others.count > 1 {
            switchPage(to: .sound)
            scrub(to: at(0.1))
            await addVideoSounds([others[1]])
        }
        if which.contains("sub") {
            switchPage(to: .captions)
            scrub(to: at(0.2))
            // `-subtitle=...` puts the text on it (store screenshots); the default names what the run is for
            let text = CommandLine.arguments.first { $0.hasPrefix("-subtitle=") }.map { String($0.dropFirst("-subtitle=".count)) } ?? "BOKKI 자막 burn-in test"
            if let id = addSubtitle() { perform { try $0.setSubtitleText(id: id, text: text) } }
            burnSubtitles = true
        }
        // `look` (or `look:<id>`, default hanoi_90s) puts a filter on the first kept cut; `sfx` a built-in sound effect at 30 %:
        // the device checks of a filtered save and of an effect in the saved sound (test.md K2–K4) without touching the screen
        if let item = which.first(where: { $0 == "look" || $0.hasPrefix("look:") }), let first = project.cuts.first(where: { !$0.isDeleted }) {
            switchPage(to: .color)
            selectedCutID = first.id
            applyLook(CutLook(id: item.hasPrefix("look:") ? String(item.dropFirst(5)) : "hanoi_90s"), allCuts: false)
        }
        if which.contains("sfx"), let sound = BuiltInSound.all.first, let url = sound.url {
            switchPage(to: .sound)
            scrub(to: at(0.3))
            await addMusic(from: url, kind: .effect, named: sound.name)
        }
        selectLayer(nil)
        AppLog.shared.log("demo layers (\(spec)): overlays \(project.overlayList.count), sounds \(project.audioList.count), subtitles \(project.subtitleList.count)")
    }

    /// `-speed2`: first kept cut at 2x, the last kept cut at half volume (export test of the re-encode path).
    func applyDemoAdjustments() {
        let kept = project.cuts.filter { !$0.isDeleted }
        guard let first = kept.first, let last = kept.last else { return }
        let initialPage = page
        defer { switchPage(to: initialPage) }
        switchPage(to: .cuts)
        selectedCutID = first.id
        adjustTarget(speed: 2, keepCurve: true, volume: 1, muted: false)
        switchPage(to: .sound)
        selectedCutID = last.id
        adjustTarget(speed: 1, keepCurve: true, volume: 0.5, muted: false)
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
        _ = touchLogVersion
        _ = timelapseReady
        _ = looks.ready
        // looks: id@strength per cut ("-" for none), and whether their made clips are open in the preview
        let renderIDs = Set(project.clips.lazy.filter { $0.assetIdentifier.hasPrefix("bokki-render:") }.map(\.id))
        let rendered = project.cuts.lazy.filter { renderIDs.contains($0.clipID) }.count
        let lookList = project.cuts.map { $0.look.map { "\($0.id)@\(Int(($0.intensity * 100).rounded()))" } ?? "-" }.joined(separator: ",")
        let looksMade = project.cuts.filter { $0.look != nil && $0.timelapse == nil && !$0.isDeleted }.allSatisfy { lookTrack(for: $0) != nil }
        let cuts = project.cuts.map { String(format: "%.3f-%.3f%@", $0.start.seconds, $0.end.seconds, $0.isDeleted ? "x" : "") }.joined(separator: ",")
        // timelapse cuts: interval/fps per cut ("-" for a plain one), and whether their made clips are open in the preview
        let timelapses = project.cuts.map { $0.timelapse.map { String(format: "%g/%d", $0.interval.seconds, $0.fps) } ?? "-" }.joined(separator: ",")
        let made = project.cuts.filter { $0.timelapse != nil }.allSatisfy { cut in timelapseURL(for: cut).map { timelapseTracks[$0] != nil } ?? false }
        let clipIndex = cutAtPlayhead.flatMap { clipOrder.firstIndex(of: $0.clipID) } ?? -1
        let dissolves = project.cuts.compactMap(\.transitionOut).map { String(format: "%.1f", $0) }.joined(separator: ",")
        // which video is where, by the start of its id: the lengths alone cannot tell two videos of the same length apart
        let order = clipOrder.map { String($0.uuidString.prefix(6)) }.joined(separator: ",")
        // layers on the timeline: subtitles start-end, overlays and sounds start+length (a timelapse moves and shrinks them)
        let subs = project.subtitleList.map { String(format: "%.3f-%.3f", $0.start.seconds, $0.end.seconds) }.joined(separator: ",")
        let stills = drawsStillLayers ? project.overlayList.filter { time >= $0.timelineStart.cmTime && time < $0.timelineEnd }.count : 0
        let ovs = project.overlayList.map { String(format: "%.3f+%.3f", $0.timelineStart.seconds, $0.end.seconds - $0.start.seconds) }.joined(separator: ",")
        let audioSources = project.audioList.map { $0.clipID == nil ? "file" : "clip" }.joined(separator: ",")
        let aus = project.audioList.map { String(format: "%.3f+%.3f", $0.timelineStart.seconds, $0.end.seconds - $0.start.seconds) }.joined(separator: ",")
        // the size of the picture the preview shows, its rotation applied (a portrait video lying on its side is wider than tall)
        let frame: CGSize = {
            guard let item = fullItem else { return .zero }
            if layerFraming, let size = canvasDisplaySize { return size }
            if let layout = item.videoComposition { return layout.renderSize }
            guard let track = item.asset.tracks(withMediaType: .video).first else { return .zero }
            let rect = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
            return CGSize(width: abs(rect.width), height: abs(rect.height))
        }()
        // `said`: the last toast, kept after it fades (a UI test that looks for the toast itself can miss its 2.2 s)
        let picture = targetClipAdjust
        let framing = String(format: ";framing=%.4f,%.4f,%.4f,%.4f;", picture.offsetX, picture.offsetY, picture.zoom, picture.angle)
        return String(format: "pps=%.4f;playhead=%.4f;total=%.4f;clip=%d;mode=%@;sel=%@;order=%@;touches=%@;dissolves=%@;tl=%@;tlready=%@;look=%@;lookready=%@;subs=%@;ovs=%@;aus=%@;frame=%@;cuts=%@", pointsPerSecond, time.seconds, project.timelineDuration.seconds, clipIndex, String(describing: dragMode), selectionKind, order, touchLog.joined(separator: " "), dissolves, timelapses, made ? "Y" : "N", lookList, looksMade ? "Y" : "N", subs, ovs, aus, String(format: "%.0fx%.0f", frame.width, frame.height), cuts) + ";stills=\(stills);rendered=\(rendered);preview=\(uiTestPreview);audioSources=\(audioSources);out=" + (project.output.map { "\($0.canvas)/\($0.preset)/\($0.fit)" } ?? "-") + ";page=\(page.rawValue)" + framing + "said=" + lastSaid.replacingOccurrences(of: ";", with: ",") + ";name=" + project.name.replacingOccurrences(of: ";", with: ",")
    }
}

// MARK: - Debug: the files of a mix that failed its check

extension EditorModel {
    /// `-export` only: a mix that failed its check leaves its export, its mixed copy and its layers' source files in
    /// Documents/mixfail (with the layers' placement in mixfail.txt), so the Mac can pull them and run `AudioMix.verify` on
    /// exactly what the device made.
    func keepFailedMix(base: URL, mixed: URL, audio: [AudioSegment], failures: [String]) {
        guard let docs = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return }
        let dir = docs.appendingPathComponent("mixfail", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: base, to: dir.appendingPathComponent("base." + base.pathExtension))
        try? FileManager.default.copyItem(at: mixed, to: dir.appendingPathComponent("mixed." + mixed.pathExtension))
        var lines = failures
        for (n, segment) in audio.enumerated() {
            let file = segment.source.url
            let name = "layer\(n)." + (file?.pathExtension ?? "none")
            if let file { try? FileManager.default.copyItem(at: file, to: dir.appendingPathComponent(name)) }
            lines.append("\(name): start \(segment.start.cmTime.value)/\(segment.start.cmTime.timescale) end \(segment.end.cmTime.value)/\(segment.end.cmTime.timescale) "
                         + "at \(segment.outputStart.cmTime.value)/\(segment.outputStart.cmTime.timescale) volume \(segment.volume) fade \(segment.fadeIn)/\(segment.fadeOut) from \(file?.lastPathComponent ?? segment.source.id)")
        }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("mixfail.txt"), atomically: true, encoding: .utf8)
        AppLog.shared.log("mix check failed: files kept in Documents/mixfail")
    }
}

// MARK: - Debug: the platform's sample-rate conversion on its own

enum SampleRateCheck {
    /// `-srccheck <name> <rate>`: reads Documents/<name>'s sound through `AVAssetReaderTrackOutput` at <rate> Hz, stereo float
    /// (the way `AudioMix.convert` and the mix check read a layer), and writes the samples to Documents/srccheck.raw for the
    /// Mac to compare with its own reading of the same file.
    static func run(name: String, rate: Double) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let asset = AVURLAsset(url: docs.appendingPathComponent(name))
        do {
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { AppLog.shared.log("srccheck: no sound"); return }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            reader.add(output)
            reader.startReading()
            var data = Data()
            var buffers = 0
            var log: [String] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let count = CMSampleBufferGetNumSamples(sample)
                if buffers < 40 { log.append("buffer \(buffers): pts \(pts.value)/\(pts.timescale) frames \(count) at byte \(data.count / 8)") }
                buffers += 1
                var length = 0
                var pointer: UnsafeMutablePointer<CChar>?
                if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == kCMBlockBufferNoErr, let pointer {
                    data.append(UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self), count: length)
                }
            }
            try data.write(to: docs.appendingPathComponent("srccheck.raw"))
            try log.joined(separator: "\n").write(to: docs.appendingPathComponent("srccheck.txt"), atomically: true, encoding: .utf8)
            AppLog.shared.log("srccheck: \(name) at \(Int(rate)) Hz: \(data.count / 8) frames in \(buffers) buffers, status \(reader.status.rawValue)")
        } catch {
            AppLog.shared.log("srccheck: failed: \(error.localizedDescription)")
        }
    }
}
