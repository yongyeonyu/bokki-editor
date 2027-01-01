import AVFoundation
import BOKKICore
import SwiftUI

struct AudioStudy: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var peak: Double?
    @State private var marks = [Double]()
    @State private var done = false
    @State private var rms = 0.0
    @State private var bpm: Double?
    @State private var reduce = true
    @State private var clarity = true
    @State private var cleaning = false
    @State private var failed = false

    var body: some View {
        List {
            if let peak, let clip = model.selectedAudio {
                Section {
                    LabeledContent(tr("Sample peak", "샘플 피크"), value: String(format: "%.2f dBFS", 20 * log10(peak)))
                    LabeledContent("RMS", value: String(format: "%.2f dBFS", 20 * log10(max(1e-10, rms))))
                    if let bpm { LabeledContent("BPM", value: String(format: "%.1f", bpm)) }
                }
                Section(tr("Voice cleanup", "목소리 정리")) {
                    Toggle(tr("Reduce background noise", "배경 잡음 줄이기"), isOn: $reduce)
                    Toggle(tr("Voice clarity", "목소리 선명하게"), isOn: $clarity)
                    if cleaning { ProgressView() }
                    else {
                        Button(tr("Apply to selected audio", "선택한 소리에 적용")) { cleaning = true }
                            .disabled(!reduce && !clarity)
                    }
                    if failed { Text(tr("Audio unchanged. Check the source.", "원본 소리를 확인하세요. 변경하지 않았습니다.")) }
                }.disabled(cleaning)
                let gain = min(Cut.volumeRange.upperBound, 0.89 / peak)
                Section {
                    Button(String(format: tr("Set volume to %.0f%%", "음량 %.0f%%로 맞추기"), gain * 100)) {
                        if model.page == .sound && model.perform({ p in
                            try p.setAudioLook(audioID: clip.id, volume: gain, fadeIn: clip.fadeIn, fadeOut: clip.fadeOut)
                        }) { dismiss() }
                    }
                } footer: {
                    Text(tr("Stereo sample peak before mixing. Listen to the final mix.",
                            "믹싱 전 스테레오 샘플 피크 기준입니다. 여러 트랙을 합친 소리는 직접 들어 보세요."))
                }
                Section(tr("Beat candidates", "박자 후보")) {
                    if marks.isEmpty { Text(tr("No strong beats", "뚜렷한 박자가 없어요")) }
                    ForEach(marks, id: \.self) { at in
                        Button(String(format: "%.2f s", at)) {
                            model.scrub(to: CMTime(seconds: at, preferredTimescale: 60000))
                            dismiss()
                        }
                    }
                }
            } else if done { Text(tr("No measurable audio", "측정할 수 있는 소리가 없어요")) }
            else { ProgressView() }
        }
        .disabled(cleaning)
        .navigationTitle(tr("Audio analysis", "소리 분석"))
        .task {
            defer { done = true }
            guard let clip = model.selectedAudio, let asset = clip.clipID.flatMap({ model.videos[$0] }) ?? model.musicAssets[clip.id] else { return }
            guard let report = try? await SoundLab.process(asset.url, range: CMTimeRange(start: clip.start.cmTime, end: clip.end.cmTime)),
                  !Task.isCancelled, model.selectedAudio == clip, report.peak > 0.0001 else { return }
            peak = report.peak
            rms = report.rms
            bpm = StudioAnalysis.tempo(report.hits)
            marks = report.hits.map { clip.timelineStart.seconds + Double($0) / 100 }
        }
        .task(id: cleaning) {
            guard cleaning, let clip = model.selectedAudio, let asset = clip.clipID.flatMap({ model.videos[$0] }) ?? model.musicAssets[clip.id] else { return }
            let url = EditorModel.audioFolder.appendingPathComponent("\(UUID()).caf")
            let id = UUID()
            defer { cleaning = false }
            do {
                _ = try await SoundLab.process(asset.url, range: CMTimeRange(start: clip.start.cmTime, end: clip.end.cmTime),
                                               to: url, reduce: reduce, clarity: clarity)
                let result = AVURLAsset(url: url)
                guard let track = try await result.loadTracks(withMediaType: .audio).first,
                      try await track.load(.timeRange).duration.seconds >= clip.duration.seconds - 0.00003,
                      !Task.isCancelled, model.page == .sound, model.selectedAudio == clip,
                      let index = model.project.audioList.firstIndex(of: clip) else { throw PhotoError.notFound }
                var copy = clip
                copy.id = id
                copy.clipID = nil
                copy.fileName = url.lastPathComponent
                copy.kind = clip.resolvedKind
                copy.start = RationalTime(.zero)
                copy.end = RationalTime(clip.duration)
                model.musicAssets[id] = result
                model.musicTracks[id] = track
                guard model.perform(followLayers: false, { p in
                    p.audioClips?[index] = copy
                    p.touchNow()
                }) else { throw PhotoError.notFound }
                model.selectedAudioID = id
                dismiss()
            } catch {
                model.musicAssets[id] = nil
                model.musicTracks[id] = nil
                try? FileManager.default.removeItem(at: url)
                failed = true
            }
        }
    }
}

struct QuietRanges: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var ranges = [CMTimeRange]()
    @State private var selected = IndexSet()
    @State private var ready = false
    @State private var failed = false
    var body: some View {
        List {
            Section {
                if !ready { ProgressView() }
                else if ranges.isEmpty { Text(tr("No quiet ranges found in available waveforms.", "분석된 파형에서 조용한 구간을 찾지 못했어요.")) }
                ForEach(ranges.indices, id: \.self) { index in
                    let span = ranges[index]
                    Toggle(String(format: "%.2f – %.2f s", span.start.seconds, span.end.seconds),
                           isOn: Binding(get: { selected.contains(index) }, set: { enabled in
                               if enabled { selected.insert(index) } else { selected.remove(index) }
                           }))
                }
            } footer: {
                Text(tr("Original audio below −40 dB for at least 0.8 s. Keeps 0.12 s at each edge. Music and effects are excluded.",
                        "원본 소리가 0.8초 이상 −40dB 미만인 구간입니다. 양끝 0.12초는 남깁니다. 음악과 효과음은 검사에서 제외합니다."))
            }
            Button(tr("Remove selected ranges", "선택 구간 지우기")) {
                guard model.page == .cuts else { return }
                if model.perform({ p in
                    try p.hideReviewedSpeech(selected.map { ranges[$0] }) { clip, t in model.grids[clip.id]?.nearest(t) ?? t }
                }) { dismiss() } else { failed = true }
            }.disabled(selected.isEmpty)
            if failed { Text(tr("Check timeline gaps, transitions or time-lapse.", "빈 구간, 전환, 타임랩스 여부를 확인하세요.")) }
        }
        .navigationTitle(tr("Detect silence", "무음 찾기"))
        .task {
            let p = model.project, levels = model.peaks
            ranges = await Task.detached(priority: .utility) {
                let starts = p.timelineStarts()
                var list = [CMTimeRange]()
                for (i, cut) in p.cuts.enumerated() where !cut.isDeleted && cut.speed == 1 && cut.timelapse == nil {
                    guard let samples = levels[cut.clipID] else { continue }
                    let first = Int(max(0, min(Double(samples.count), ceil(cut.start.seconds * 100))))
                    let last = Int(max(0, min(Double(samples.count), floor(cut.end.seconds * 100))))
                    guard last > first else { continue }
                    var start = first
                    for k in first...last {
                        if k < last && samples[k] < 0.01 { continue }
                        if k - start >= 80 {
                            let origin = starts[i] - cut.start.cmTime
                            list.append(CMTimeRange(start: origin + CMTime(value: Int64(start + 12), timescale: 100),
                                                    end: origin + CMTime(value: Int64(k - 12), timescale: 100)))
                        }
                        start = k + 1
                    }
                }
                return list
            }.value
            ready = true
        }
    }
}
