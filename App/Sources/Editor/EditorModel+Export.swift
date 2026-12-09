import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

/// Starting, cancelling and finishing an export: the verified export, the unverified save, the sound mix, the save to Photos.
extension EditorModel {
    // MARK: - Export (lossless, verified before it reaches the album)

    /// "Save as video" starts the export right away; what is copied and what is re-encoded is shown while it runs
    /// and in the report at the end, not as a question first.
    func requestExport() async {
        guard !isExporting else { return }          // a second tap while one runs must not start another on top of it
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
        guard !isExporting else { return }
        exportTask?.cancel()
        unverifiedExport = nil
        exportTask = Task { await export(fallback: fallback) }
    }

    /// Stops a running export; nothing is saved to the library.
    func cancelExport() {
        // the last step hands the file to Photos, which can't be taken back: cancelling then would report a video
        // as not saved while it is in the library
        guard exportStage != .saving else { return }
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
        // a second tap while the first save runs would save the video twice
        guard let kept = unverifiedExport, exportStage != .saving else { return }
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
                AppLog.shared.log("unverified save failed: \(AppLog.describe(error))")
            }
        }
    }

    func export(fallback: Bool = false) async {
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        exportStage = .exporting(0)
        canFallBack = false
        exportStartedAt = Date()
        // each run has a number: a cancelled run that finishes late must not close or reset the sheet of the run
        // started after it, nor end that run's background time
        exportRun += 1
        let run = exportRun
        let analyticsStart = Date()
        var analytics: [String: Any] = ["duration_bucket": UsageEvents.durationBucket(seconds: project.keptDuration.seconds), "container": outputContainer.fileExtension]
        if let spec = outputSpec { analytics["resolution"] = UsageEvents.resolutionBucket(width: Int(spec.size.width), height: Int(spec.size.height)) }
        EditorAnalytics.feature("export", "start", analytics)
        beginExportCare()
        defer { if run == exportRun { endExportCare() } }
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
            // A look clip the preview is still making is waited for, not made a second time beside it: before, a save started
            // while "applying the filter" spent its first 50 s making a second copy of the same 4K clip (iPhone 11 Pro,
            // 2026-11-30). A clip that failed in the preview is still made here, alone.
            // The wait has a limit: a preview run that makes no progress (no clip finished, no byte written to the clip it
            // is making) for `lookWaitLimit` seconds is stopped and its clips are made here, so a stalled run can never
            // hold the save at 0 %, while a long clip that is still being written is waited for (the sheet says so).
            if looks.task != nil {
                AppLog.shared.log("export: waiting for the look clip the preview is making")
                var lastReady = looks.ready, lastBytes = LookBaker.bytesBeingMade(), quietSince = Date(), checked = Date()
                while looks.task != nil {
                    try await Task.sleep(nanoseconds: 200_000_000)
                    if looks.ready != lastReady { lastReady = looks.ready; quietSince = Date() }
                    if Date().timeIntervalSince(checked) >= 5 {
                        checked = Date()
                        let bytes = LookBaker.bytesBeingMade()
                        if bytes != lastBytes { lastBytes = bytes; quietSince = Date() }
                    }
                    if Date().timeIntervalSince(quietSince) > Self.lookWaitLimit {
                        AppLog.shared.log("export: the preview's look run made no progress for \(Int(Self.lookWaitLimit)) s; stopped it, the save makes the clips")
                        stopLooksForSave()
                    }
                }
                guard run == exportRun else { return }
            }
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
            // removed whatever happens next (a failed mix or check included): a mixed copy is as big as the export
            defer { for url in mixedFiles { try? FileManager.default.removeItem(at: url) } }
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
                        if CommandLine.arguments.contains("-export") { keepFailedMix(base: temp, mixed: mixedURL, audio: mixable.segments, failures: mixReport.failures) }
                        throw PhotoError.unsupported(tr("The mixed sound didn't verify, so nothing was saved to your library.\n", "섞은 소리가 검증을 통과하지 못해 앨범에 저장하지 않았습니다.\n") + mixReport.failures.joined(separator: "\n"))
                    }
                    mixNotes += mixReport.details
                    saved = mixedURL
                }
            }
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
            analytics["size_bucket"] = UsageEvents.sizeBucket(bytes: (try? saved.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init))
            EditorAnalytics.feature("export", "finish", analytics)
            EditorAnalytics.perf("export", since: analyticsStart, analytics)
            ensureLooks()   // clips the save made for cuts the preview had given up on are opened for the preview now
            AppLog.shared.log("export ok: \(project.clips.count) clips, verified \(report.ok), notes: \((notes + report.notes).joined(separator: " | "))")
            UserDefaults.standard.removeObject(forKey: Self.restoreKey)          // finished: the next launch starts empty
            notifyIfAway(title: tr("Export finished", "내보내기 완료"), body: tr("The video is in your library.", "영상을 앨범에 저장했습니다."))
            if CommandLine.arguments.contains("-export") {
                var text = "EXPORT OK verified=\(report.ok)\n" + report.details.joined(separator: "\n") + "\nsaved asset: \(id)"
                // read the saved video back from Photos and look at its content (frame numbers and tone bursts of the test clips)
                if let saved = library.asset(id: id), let url = try? await library.localVideo(for: saved).url {
                    if let result = try? await ContentAnalyzer.analyze(url) { text += "\nREAD BACK FROM PHOTOS: " + ContentAnalyzer.summary(result) }
                    // a copy the Mac can pull from the device (`devicectl device copy from`), to count frames and listen
                    if let dir = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
                        let copy = dir.appendingPathComponent("export-last.mov")
                        try? FileManager.default.removeItem(at: copy)
                        if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { text += "\ncopy: Documents/export-last.mov" }
                    }
                }
                writeDebug("export.log", text)
            }
        } catch is CancellationError {
            if run == exportRun { exportStage = .idle }
            EditorAnalytics.feature("export", "cancel", result: "cancel", analytics)
            EditorAnalytics.perf("export", since: analyticsStart, result: "cancel", analytics)
        } catch {
            guard run == exportRun else { return }
            EditorAnalytics.feature("export", "fail", result: "fail", analytics)
            EditorAnalytics.perf("export", since: analyticsStart, result: "fail", analytics)
            EditorAnalytics.error(error, feature: "export")
            exportStage = .failed(error.localizedDescription)
            AppLog.shared.log("export failed: \(AppLog.describe(error))")
            notifyIfAway(title: tr("Export failed", "내보내지 못했습니다"), body: error.localizedDescription)
            if CommandLine.arguments.contains("-export") { writeDebug("export.log", "EXPORT FAILED: \(error.localizedDescription)") }
        }
    }
}
