import AVFoundation
import UserNotifications
import BOKKIVerifyKit
import BOKKICore
import Observation
import Photos
import UIKit

/// Starting, cancelling and finishing an export: the verified export, the unverified save, the sound mix, the save to Photos.
extension EditorModel {
    /// Inspect the file after any audio remux, before the handoff to Photos.
    private func checkCameraOutput(_ url: URL, container: OutputContainer, strict: Bool) async throws -> [String] {
        var notes: [String] = []
        if (hasMixedPicture || container == .mp4) && bokkiSources.contains(where: { captureInfo[$0.id]?.capture.qrProcessed == true }) {
            notes.append(tr("Filter may read a QR again in this file. Trim the opening chart before importing it back into Filter.",
                            "Filter에서 QR을 다시 읽을 수 있어요. 다시 가져오기 전에 영상 앞에 남은 차트를 잘라 주세요."))
        }
        guard !hasMixedPicture, let clip = bokkiSources.first, !clip.isImage, let source = videos[clip.id],
              let recorded = captureInfo[clip.id]?.capture else { return notes }
        let result = AVURLAsset(url: url)
        if container == .mov {
            let written = await BokkiCapture.read((try? await result.load(.metadata)) ?? [])
            let removedUnusedLens = recorded.calibrationApplied == false && written.calibrationApplied == nil &&
                project.cuts.contains { !$0.isDeleted && $0.look != nil }
            if recorded.qrProcessed != written.qrProcessed || (recorded.calibrationApplied != written.calibrationApplied && !removedUnusedLens) {
                notes.append(tr("Color processing details changed. Check the look before using Filter again.",
                                "색보정 표시가 달라졌어요. Filter로 다시 가져올 때 룩을 확인하세요."))
            } else if removedUnusedLens {
                notes.append(tr("The look is saved in the picture. Use the CAM original for lens correction in Filter.",
                                "룩을 영상에 적용했어요. Filter에서 렌즈 색보정을 하려면 CAM 원본을 사용하세요."))
            } else if recorded.lookApplied == false && written.lookApplied == nil {
                notes.append(tr("Keep the original to adjust the CAM look in Filter.", "Filter에서 촬영 룩을 조절하려면 CAM 원본을 사용하세요."))
            } else if recorded.fromCamera && !written.fromCamera {
                notes.append(tr("The camera identification was lost.", "촬영 앱 정보가 유지되지 않았어요."))
            }
        }
        if let a = try? await FormatSignature.read(source), let b = try? await FormatSignature.read(result) {
            if a.primaries != b.primaries || a.matrix != b.matrix || a.transfer != b.transfer ||
                a.dolbyVisionProfile != b.dolbyVisionProfile || a.fullRange != b.fullRange {
                let message = tr("The output color tags differ from the recording.", "저장할 영상의 색 공간 또는 HDR 정보가 촬영본과 달라요.")
                if strict { throw PhotoError.unsupported(message) }
                notes.append(message)
            }
            if strict && (a.transform != b.transform || a.width != b.width || a.height != b.height || a.codec != b.codec) {
                throw PhotoError.unsupported(tr("Camera format or rotation changed. Nothing was saved.", "촬영 형식 또는 회전이 달라 저장하지 않았어요."))
            }
        } else if strict {
            throw PhotoError.unsupported(tr("Could not verify camera settings.", "촬영 설정을 확인하지 못해 저장하지 않았어요."))
        }
        return notes
    }

    // A single recording may keep its Photos location. Never label the whole
    // montage with the location of whichever scene happens to come first.
    private var exportOriginal: PHAsset? {
        guard !hasMixedPicture, let cut = project.cuts.first(where: { !$0.isDeleted }),
              let clip = project.clip(cut.clipID), !clip.isImage else { return nil }
        return library.asset(id: clip.assetIdentifier)
    }

    // MARK: - Export (lossless, verified before it reaches the album)

    /// "Save as video" starts the export right away; what is copied and what is re-encoded is shown while it runs
    /// and in the report at the end, not as a question first.
    func requestExport() async {
        guard !isExporting else { return }          // a second tap while one runs must not start another on top of it
        guard project.hasKeptCuts else { flash(tr("No cuts left to export", "남아 있는 컷이 없습니다")); return }
        if isPlaying { pause() }
        if !library.hasAccess { await library.requestAccess() }
        guard library.hasAccess else {
            exportStage = .failed(tr("Allow Photos access in Settings to save a new video. Your edit is still here.",
                                     "새 영상을 저장하려면 설정에서 사진 접근을 허용해 주세요. 편집한 내용은 그대로 남아 있어요."))
            return
        }
        guard !Task.isCancelled, !isExporting else { return }
        do {
            let plan = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportJoinFade)
            // the preview is estimated without rendering the dissolves (that happens in the export itself)
            exportPreview = try await CutExporter.preview(plan: plan, options: await options(for: plan), grids: previewGrids)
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
        exportRun += 1
        endExportCare()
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
        guard let kept = unverifiedExport, !isExporting else { return }
        exportTask?.cancel()
        exportStage = .saving
        exportTask = Task {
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
                notes += try await checkCameraOutput(saved, container: kept.url.pathExtension == "mp4" ? .mp4 : .mov, strict: false)
                let id = try await library.saveVideo(at: saved, like: exportOriginal)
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
        guard !Task.isCancelled, !isExporting else { return }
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
            let wanted = try project.editPlan(source: { SourceRef(id: $0.assetIdentifier, url: self.videos[$0.id]!.url) }, joinFade: exportJoinFade,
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
            defer { if run == exportRun || exportTask == nil { CutExporter.perfTrace = nil } }
            let provider = FileSourceProvider(grids: previewGrids)
            var options = await options(for: wanted)
            try Task.checkCancellation()
            if !isOutputOriginal && options.output == nil {
                throw PhotoError.unsupported(tr("Could not read the source dimensions for this export.", "원본 영상의 크기를 확인할 수 없어 출력 설정을 적용할 수 없어요."))
            }
            if options.copyOnly {
                if let why = copyBlocker { throw PhotoError.unsupported(why) }
                if let reason = try await CutExporter.copyObstacle(plan: wanted, options: options, provider: provider) {
                    throw PhotoError.unsupported(reason)
                }
                guard !fallback else {
                    throw PhotoError.unsupported(tr("A cut or format needs encoding. Change the cut or turn off Copy only.", "자른 위치나 영상 형식 때문에 인코딩이 필요해요. 컷을 조정하거나 무인코딩만 허용을 꺼 주세요."))
                }
            }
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
            let prepared = try await DissolvePlan.prepare(wanted, output: options.output, burnSubtitles: burnSubtitles, provider: provider)
            defer { prepared.cleanup() }
            let plan = prepared.plan
            if fallback { options.forceRender = Set(plan.segments.indices.filter { !plan.segments[$0].prerendered }) }
            let preview = try await CutExporter.preview(plan: plan, options: options, provider: provider)
            try Task.checkCancellation()
            exportPreview = preview
            // Copy what can be copied exactly, verify, and re-encode only the cuts that fail (instead of failing the export):
            // the cuts that verified stay exact copies.
            let (exportNotes, report, usedOptions) = try await CutExporter.exportVerified(
                plan: plan, destination: temp, container: container, options: options, provider: provider,
                onRound: { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.exportRun == run else { return }
                        switch self.exportStage {
                        case .exporting, .verifying: self.exportStage = .exporting(0)
                        default: break
                        }
                    }
                },
                progress: { [weak self] p in
                    Task { @MainActor in
                        guard let self, self.exportRun == run, case .exporting = self.exportStage else { return }
                        self.exportStage = .exporting(p)
                    }
                },
                verifyProgress: { [weak self] p in
                    Task { @MainActor in
                        guard let self, self.exportRun == run else { return }
                        switch self.exportStage {
                        case .exporting, .verifying: self.exportStage = .verifying(p)
                        default: break
                        }
                    }
                })
            if usedOptions != options, run == exportRun {
                let actual = try? await CutExporter.preview(plan: plan, options: usedOptions, provider: provider)
                if run == exportRun { exportPreview = actual }
            }
            var notes = prepared.notes + exportNotes
            var mixedFiles: [URL] = []
            // removed whatever happens next (a failed mix or check included): a mixed copy is as big as the export
            defer { for url in mixedFiles { try? FileManager.default.removeItem(at: url) } }
            try Task.checkCancellation()
            guard report.ok else {
                let segments = await AudioMix.mixable(plan.audio).segments
                try Task.checkCancellation()
                canFallBack = !fallback
                // the file stays (the export's own temp file is removed on the way out) so the user can save it unverified
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("export-unverified-\(UUID().uuidString).\(container.fileExtension)")
                try? FileManager.default.removeItem(at: keep)
                if (try? FileManager.default.copyItem(at: temp, to: keep)) != nil {
                    unverifiedExport = UnverifiedExport(url: keep, notes: notes + report.notes, failures: report.failures, audio: segments)
                }
                throw PhotoError.unsupported(tr("Verification failed, so nothing was saved to your library.\n", "검증에 실패해 앨범에 저장하지 않았습니다.\n") + report.failures.joined(separator: "\n"))
            }
            try Task.checkCancellation()
            // sound laid over the picture (music, a video's sound): mixed into a copy of the verified export and checked again
            var saved = temp
            var mixNotes: [String] = []
            let mixable = await AudioMix.mixable(plan.audio)
            try Task.checkCancellation()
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
            notes += try await checkCameraOutput(saved, container: container, strict: options.copyOnly)
            try Task.checkCancellation()
            exportStage = .saving
            let id = try await library.saveVideo(at: saved, like: exportOriginal)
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
