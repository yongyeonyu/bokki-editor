import AVFoundation
import BOKKICore
import EditorAgent
import Speech
import SwiftUI

private struct SpeechLine: Sendable {
    let range: CMTimeRange
    let text: String
}

@available(iOS 26.0, *)
private enum LocalSpeech {
    static func read(_ url: URL, language: String) async throws -> [SpeechLine] {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw PhotoError.unsupported(tr("Speech recognition is unavailable for this device or language.",
                                            "이 기기 또는 언어에서는 음성을 인식할 수 없어요."))
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedTranscriptionWithAlternatives)
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }
        try Task.checkCancellation()
        let engine = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            let file = try AVAudioFile(forReading: url)
            try await engine.start(inputAudioFile: file, finishAfterFile: true)
            var lines = [SpeechLine]()
            for try await result in transcriber.results where result.isFinal {
                try Task.checkCancellation()
                let text = result.text
                let count = lines.count
                for run in text.runs {
                    guard let timing = run.audioTimeRange, timing.duration > .zero else { continue }
                    lines.append(SpeechLine(range: timing, text: String(text[run.range].characters)))
                }
                if count == lines.count { lines.append(SpeechLine(range: result.range, text: String(text.characters))) }
            }
            return lines
        } onCancel: { Task { await engine.cancelAndFinishNow() } }
    }
}

struct CaptionAssistant: View {
    let model: EditorModel
    let panel: PagePanel
    @Environment(\.editorAgentSession) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = "ko"
    @State private var target = "ja"
    @State private var status = ""
    @State private var job: Task<Void, Never>?
    @State private var approval: CheckedContinuation<Bool, Never>?
    @State private var quote = ""
    @State private var preview: [String] = []
    @State private var snapshot: [Row] = []
    @State private var requestID = UUID()
    @State private var submitted: CaptionRequest?
    @State private var declined = false
    @State private var omissions = Set<UUID>()
    @State private var pauses = IndexSet()
    @State private var confirmCut = false
    @State private var suggestSpeakers = false
    @State private var shortRuns = false
    @State private var speakers = [UUID: String]()

    private struct Row: Equatable, Identifiable {
        let id: UUID
        let text: String
    }
    private var speechDraft: [SubtitleSegment] {
        let playback = model.playbackIndex
        return model.recognizedCaptions.filter {
            playback.keptTime(forTimeline: $0.end.cmTime) > playback.keptTime(forTimeline: $0.start.cmTime)
        }.sorted { $0.start < $1.start }
    }

    private var rows: [Row] {
        if panel == .transcript {
            return speechDraft.map { Row(id: $0.id, text: $0.text) }
        }
        if panel == .analyze {
            return model.project.cuts.compactMap { cut in
                guard !cut.isDeleted, let text = model.sceneNotes[cut.id] else { return nil }
                return Row(id: cut.id, text: text)
            }
        }
        let playback = model.playbackIndex
        return model.project.resolvedSubtitles().compactMap { cue in
            guard !cue.segment.isGap, !cue.segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  playback.keptTime(forTimeline: cue.end) > playback.keptTime(forTimeline: cue.start) else { return nil }
            return Row(id: cue.id, text: cue.segment.text)
        }
    }
    private var title: String {
        switch panel {
        case .analyze: tr("AI cut draft", "AI 컷 편집 초안 잡기")
        case .transcript: tr("Captions from speech", "대사로 자막 만들기")
        case .proofread: tr("Proofread", "자막 맞춤법 검사")
        default: tr("Translate captions", "번역 자막")
        }
    }
    private var task: CaptionTask {
        switch panel {
        case .analyze: .summarize
        case .proofread: .proofread
        default: .translate(target)
        }
    }

    var body: some View {
        let current = rows
        List {
            if panel == .analyze || panel == .transcript {
                Section {
                    languages(tr("Speech", "음성 언어"), $language)
                    if panel == .transcript {
                        Toggle(tr("Suggest speakers by pitch · review A–D", "음높이로 화자 추정 · A~D 확인 필요"), isOn: $suggestSpeakers)
                            .disabled(job != nil)
                        Toggle(tr("Short time-coded captions", "짧은 단위로 인식"), isOn: $shortRuns)
                            .disabled(job != nil)
                    }
                    Button(tr("Analyze video on device", "영상 분석 요청")) { analyze() }
                        .disabled(job != nil || !model.project.hasKeptCuts)
                        .accessibilityIdentifier("onDeviceSpeech")
                } footer: {
                    Text(tr("Apple speech recognition uses the kept scenes on this device. A language download may be needed. Notes do not change your cuts.",
                            "남긴 장면의 대사를 기기에서 인식합니다. 언어 파일을 받을 수 있어요. 각주를 만들어도 컷은 바뀌지 않습니다."))
                }
            }
            if panel == .translate {
                languages(tr("Second line", "두 번째 줄"), $target)
                    .onChange(of: target) { _, _ in preview = [] }
            }
            Section {
                if current.isEmpty {
                    Text(panel == .analyze ? tr("No scene notes yet.", "아직 장면 각주가 없어요.") :
                            tr("Add captions first.", "먼저 자막을 추가해 주세요."))
                } else {
                    ForEach(Array(current.enumerated()), id: \.element.id) { i, row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.text)
                            if panel == .transcript {
                                Picker(tr("Speaker", "화자"), selection: Binding(
                                    get: { speakers[row.id] ?? "" },
                                    set: { speakers[row.id] = $0 })) {
                                    Text(tr("None", "없음")).tag("")
                                    ForEach(["A", "B", "C", "D"], id: \.self) { name in Text(name).tag(name) }
                                }.pickerStyle(.menu)
                            }
                            if preview.indices.contains(i) { Text(preview[i]).foregroundStyle(Color.accentColor) }
                        }
                    }
                }
            } header: { Text(panel == .analyze ? tr("Scene notes", "장면 각주") : tr("Captions", "자막")) }
            if panel == .transcript {
                Section {
                    Button(tr("Insert captions", "자막으로 넣기")) { addDraft() }
                        .disabled(current.isEmpty || job != nil)
                } footer: {
                    Text(tr("Existing captions are kept. Overlapping lines are skipped.", "기존 자막은 유지하고 겹치는 대사는 건너뜁니다."))
                }
            } else {
                if panel == .analyze && !speechDraft.isEmpty { speechEditor }
                byoaSection(current)
            }
            if job != nil && approval == nil { ProgressView() }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle(title)
        .onDisappear { job?.cancel(); decide(false) }
    }

    private var speechEditor: some View {
        let lines = speechDraft
        let gaps = zip(lines, lines.dropFirst()).compactMap { a, b -> CMTimeRange? in
            guard b.start.seconds - a.end.seconds >= 1.0 else { return nil }
            let pad = CMTime(value: 12, timescale: 100)
            return CMTimeRange(start: a.end.cmTime + pad, end: b.start.cmTime - pad)
        }
        let ranges = lines.filter { omissions.contains($0.id) }.map { CMTimeRange(start: $0.start.cmTime, end: $0.end.cmTime) }
            + gaps.indices.filter { pauses.contains($0) }.map { gaps[$0] }
        return Section {
            DisclosureGroup(tr("Cut by dialogue", "대사로 컷 편집")) {
                ForEach(lines) { line in
                    Toggle(line.text, isOn: Binding(get: { omissions.contains(line.id) }, set: { selected in
                        if selected { omissions.insert(line.id) } else { omissions.remove(line.id) }
                    }))
                }
            }
            if !gaps.isEmpty {
                DisclosureGroup(tr("Speech gaps over 1 s", "1초 이상 대사 공백")) {
                    ForEach(gaps.indices, id: \.self) { i in
                        let gap = gaps[i]
                        Toggle(String(format: "%.2f – %.2f s", gap.start.seconds, gap.end.seconds), isOn: Binding(
                            get: { pauses.contains(i) }, set: { on in
                                if on { pauses.insert(i) } else { pauses.remove(i) }
                            }))
                    }
                }
            }
            Button(tr("Remove selected ranges", "선택 구간 지우기")) { confirmCut = true }
                .disabled(ranges.isEmpty || job != nil)
                .confirmationDialog(tr("Remove selected ranges?", "선택한 구간을 지울까요?"), isPresented: $confirmCut, titleVisibility: .visible) {
                    Button(tr("Remove", "지우기"), role: .destructive) {
                        guard model.page == .cuts else { return }
                        if model.perform({ project in
                            try project.hideReviewedSpeech(ranges) { clip, time in model.grids[clip.id]?.nearest(time) ?? time }
                        }) { dismiss() } else {
                            status = tr("Keep at least one scene. Use a continuous timeline without transitions or time-lapse.",
                                        "한 장면 이상 남겨 주세요. 전환·빈 구간·타임랩스가 없는 타임라인에서 사용할 수 있어요.")
                        }
                    }
                }
        } footer: {
            Text(tr("Speech gaps may contain music or ambient sound. Review each choice. Removed scenes can be restored.",
                    "대사 공백에도 음악이나 주변 소리가 남아 있을 수 있어요. 확인한 구간만 선택하세요. 지운 장면은 복원할 수 있어요."))
        }
    }

    private func byoaSection(_ current: [Row]) -> some View {
            Section {
                if session == nil {
                    Text(tr("Connect a verified BYOA account to use AI.", "AI를 쓰려면 인증된 BYOA 연결이 필요해요."))
                } else if approval != nil {
                    Text(quote)
                    Button(tr("Approve and send text", "승인하고 글만 보내기")) { decide(true) }
                    Button(tr("Cancel", "취소"), role: .cancel) { decide(false) }
                } else if !preview.isEmpty {
                    Button(tr("Apply preview", "검토한 내용 적용")) { apply() }
                        .disabled(current != snapshot || job != nil)
                } else {
                    Button(panel == .analyze ? tr("Summarize with BYOA", "BYOA로 각주 요약") : title) { request(current) }
                        .disabled(current.isEmpty || job != nil)
                }
            } footer: {
                Text(tr("Only the displayed text and instructions are sent after approval. No video or audio. Translation uses the whole transcript together.",
                        "승인하면 위에 표시한 글과 요청문만 전송합니다. 영상과 음성은 보내지 않아요. 번역은 전체 문맥을 한 번에 전달합니다."))
            }
    }

    private func addDraft() {
        let draft = speechDraft
        guard model.page == .captions, !draft.isEmpty else { return }
        var added = 0
        let done = model.perform(rebuild: false) { project in
            for line in draft {
                do {
                    let name = speakers[line.id] ?? ""
                    let value = name.isEmpty ? line.text : "[\(name)] " + line.text
                    let id = try project.addSubtitle(text: value, atTimeline: line.start.cmTime,
                                                     length: line.end.cmTime - line.start.cmTime)
                    if !name.isEmpty, let i = project.subtitleList.firstIndex(where: { $0.id == id }) {
                        project.subtitles?[i].speaker = name
                    }
                    added += 1
                } catch EditError.laneFull { continue }
            }
            if added == 0 { throw EditError.laneFull }
        }
        if done { dismiss() }
        else { status = tr("Captions already occupy this range.", "이미 자막이 있는 구간입니다.") }
    }

    private func languages(_ label: String, _ selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("한국어").tag("ko")
            Text("English").tag("en")
            Text("日本語").tag("ja")
            Text("简体中文").tag("zh-Hans")
            Text("Español").tag("es")
        }.disabled(job != nil)
    }

    private func analyze() {
        guard #available(iOS 26.0, *) else {
            status = tr("On-device analysis requires iOS 26.", "기기 내 분석에는 iOS 26 이상이 필요합니다.")
            return
        }
        let project = model.project
        preview = []
        status = tr("Listening to the kept scenes…", "남긴 장면의 음성을 인식하고 있어요…")
        job = Task {
            defer { job = nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                try await model.writeCaptionAudio(url, includeLayers: false)
                let lines = try await LocalSpeech.read(url, language: language)
                try Task.checkCancellation()
                guard project == model.project else { throw EditError.cutNotFound }
                let starts = project.timelineStarts(), playback = model.playbackIndex
                var notes = [UUID: String]()
                var draft = [SubtitleSegment]()
                var first = 0
                for (i, cut) in project.cuts.enumerated() where !cut.isDeleted {
                    let start = playback.keptTime(forTimeline: starts[i])
                    let end = playback.keptTime(forTimeline: starts[i] + cut.timelineDuration)
                    while first < lines.count && lines[first].range.end <= start { first += 1 }
                    var index = first, value = ""
                    while index < lines.count && lines[index].range.start < end {
                        let begin = max(start, lines[index].range.start)
                        var finish = begin
                        var phrase = ""
                        repeat {
                            let word = lines[index]
                            phrase += word.text
                            finish = min(end, word.range.end)
                            index += 1
                        } while !shortRuns && index < lines.count && lines[index].range.start < end &&
                                (lines[index].range.start - finish).seconds < 0.55 &&
                                (finish - begin).seconds < 3 && phrase.count < 36
                        let line = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !line.isEmpty && finish > begin {
                            let lo = starts[i] + (begin - start)
                            let hi = starts[i] + (finish - start)
                            draft.append(SubtitleSegment(start: RationalTime(lo), end: RationalTime(hi), text: line))
                            value += phrase + " "
                        }
                    }
                    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { notes[cut.id] = text }
                }
                var suggested = [UUID: String]()
                if suggestSpeakers && panel == .transcript {
                    let ranges = draft.map { CMTimeRange(start: playback.keptTime(forTimeline: $0.start.cmTime),
                                                        end: playback.keptTime(forTimeline: $0.end.cmTime)) }
                    let labels = (try? await SoundLab.speakers(url: url, ranges: ranges)) ?? []
                    try Task.checkCancellation()
                    guard project == model.project else { throw EditError.cutNotFound }
                    for (cue, label) in zip(draft, labels) where !label.isEmpty { suggested[cue.id] = label }
                }
                speakers = suggested
                omissions.removeAll()
                pauses.removeAll()
                model.sceneNotes = notes
                model.recognizedCaptions = draft
                status = notes.isEmpty ? tr("No speech detected.", "인식된 대사가 없어요.") : panel == .transcript ? tr("Review the lines before inserting.", "대사를 확인하고 자막으로 넣어 주세요.") :
                    tr("Tap a note on the timeline to jump to its scene.", "타임라인에서 각주를 누르면 해당 장면으로 이동해요.")
            } catch { status = error.localizedDescription }
        }
    }

    private func decide(_ allow: Bool) {
        let pending = approval
        approval = nil
        declined = !allow
        pending?.resume(returning: allow)
    }

    private func request(_ current: [Row]) {
        guard let session else { return }
        status = ""
        snapshot = current
        declined = false
        job = Task {
            defer { job = nil }
            do {
                let request = try CaptionRequest(task, lines: current.map(\.text))
                if submitted?.task != request.task || submitted?.lines != request.lines {
                    requestID = UUID()
                    submitted = request
                }
                let result = try await session.captions(request, id: requestID) { provider, name, price in
                    guard !Task.isCancelled else { return false }
                    quote = provider + " · " + name + " · " + tr("Up to ", "최대 ") +
                        String(format: "USD %.6f", Double(price) / 1_000_000)
                    return await withCheckedContinuation { approval = $0 }
                }
                try Task.checkCancellation()
                guard current == rows else { throw CaptionFailure.invalid }
                preview = result
            } catch CaptionFailure.tooLong {
                status = tr("The full text exceeds the BYOA limit. Nothing was sent.", "전체 글이 BYOA 한도를 넘어 전송하지 않았어요.")
            } catch CaptionFailure.pending {
                status = tr("Still processing. Check again here with the same request.", "처리 중입니다. 이 화면에서 같은 요청을 다시 확인해 주세요.")
            } catch {
                status = declined ? "" : tr("Could not verify the response. Nothing changed.", "응답을 확인할 수 없어 변경하지 않았어요.")
            }
        }
    }

    private func apply() {
        guard !preview.isEmpty, snapshot == rows, snapshot.count == preview.count else { return }
        if panel == .analyze {
            for (row, text) in zip(snapshot, preview) { model.sceneNotes[row.id] = text }
        } else {
            guard model.page == .captions, model.perform(rebuild: false, { p in
                for (row, text) in zip(snapshot, preview) {
                    let value = panel == .translate ? row.text + "\n" + text : text
                    try p.setSubtitleText(id: row.id, text: value)
                }
            }) else { return }
        }
        dismiss()
    }
}

struct SceneNoteStrip: View {
    let model: EditorModel
    var body: some View {
        let project = model.project
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(project.cuts.enumerated()), id: \.element.id) { i, cut in
                    if let note = model.sceneNotes[cut.id] {
                        Button {
                            model.pause()
                            model.scrub(to: project.timelineStart(ofCutAt: i))
                            model.selectCut(atTimeline: project.timelineStart(ofCutAt: i))
                        } label: {
                            Text("\(i+1) · " + note).lineLimit(1).frame(maxWidth: 200).strikethrough(cut.isDeleted)
                        }.font(.caption).buttonStyle(.bordered)
                    }
                }
            }.padding(.horizontal, 8)
        }
    }
}
