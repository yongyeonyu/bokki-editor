import BOKKICore
import Photos
import SwiftUI

/// Shown by the Export button (docs/UX-MODEL.md, "저장"): three ways to save that a first-time editor can choose between,
/// and under "More settings" the shape of the frame and the size, quality and format of the file.
/// "Same as the original" keeps the lossless-first export.
struct OutputSheet: View {
    @Bindable var model: EditorModel
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showAdvanced: Bool

    init(model: EditorModel, start: @escaping () -> Void) {
        self.model = model
        self.start = start
        // settings that are none of the three choices were made by hand: they open unfolded
        _showAdvanced = State(initialValue: OutputSheet.quick(of: model) == nil)
    }

    /// The three choices. Each one is a full set of the settings below, so picking one never leaves a half-set mix.
    enum Quick: String, CaseIterable {
        case original, tv, small

        var title: String {
            switch self {
            case .original: tr("Same as the original (recommended)", "원본 그대로 (추천)")
            case .tv: tr("For a TV or another device", "TV·다른 기기용")
            case .small: tr("Small file", "작은 용량")
            }
        }
        var caption: String {
            switch self {
            case .original: tr("Unchanged footage is copied exactly. The fastest, and best on iPhone, iPad and Mac.",
                               "바뀌지 않은 부분은 원본을 그대로 복사합니다. 가장 빠르고, 아이폰·아이패드·맥에서 보기 좋습니다.")
            case .tv: tr("An MP4 file. It also plays on TVs, Windows and Android.", "MP4 파일로 저장합니다. TV, 윈도우, 안드로이드에서도 재생됩니다.")
            case .small: tr("Easier to send in a message. The picture is made smaller, so the quality is a little lower.",
                            "메신저로 보내기 좋게 줄입니다. 화질은 조금 낮아집니다.")
            }
        }
    }

    static func quick(of model: EditorModel) -> Quick? {
        guard model.outputCanvas == .original, model.outputFrameRate == nil else { return nil }
        switch (model.outputPreset, model.outputContainer) {
        case (.original, .mov): return .original
        case (.original, .mp4): return .tv
        case (.small, .mp4): return .small
        default: return nil
        }
    }

    private func choose(_ quick: Quick) {
        model.outputCanvas = .original
        model.outputFrameRate = nil
        switch quick {
        case .original: model.outputPreset = .original; model.outputContainer = .mov
        case .tv: model.outputPreset = .original; model.outputContainer = .mp4
        case .small: model.outputPreset = .small; model.outputContainer = .mp4
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let current = Self.quick(of: model)
                    ForEach(Quick.allCases, id: \.self) { quick in
                        choiceRow(title: quick.title, caption: quick.caption, selected: current == quick) { choose(quick) }
                            .accessibilityIdentifier("exportChoice-\(quick.rawValue)")
                    }
                    if current == nil {
                        // set by hand under "More settings" (or when the edit was started): shown as what is chosen now
                        choiceRow(title: tr("Your own settings", "직접 정한 설정"),
                                  caption: tr("As set under More settings below.", "아래 자세한 설정에서 정한 대로 저장합니다."), selected: true) {}
                            .accessibilityIdentifier("exportChoice-custom")
                    }
                } header: {
                    Text(tr("How should it be saved?", "어떻게 저장할까요?"))
                } footer: {
                    Text(tr("A new video is added to your library. Your original stays as it is.", "새 영상이 앨범에 추가됩니다. 원본은 그대로 남습니다."))
                }
                Section {
                    LabeledContent(tr("Length of the saved video", "저장될 길이"), value: formatDuration(model.project.keptDuration.seconds))
                    if model.duration.seconds - model.project.keptDuration.seconds > 0.05 {
                        LabeledContent(tr("Before deleting", "지우기 전 길이"), value: formatDuration(model.duration.seconds))
                    }
                    if model.outputSpec != nil {
                        LabeledContent(tr("Size, about", "예상 용량"), value: ByteCountFormatter.string(fromByteCount: model.outputEstimateBytes, countStyle: .file))
                    }
                }
                .font(.subheadline)
                if model.hasSubtitles {
                    Section(tr("Subtitles", "자막")) {
                        Toggle(tr("Burn into the video", "영상에 입히기"), isOn: $model.burnSubtitles)
                            .onChange(of: model.burnSubtitles) { _, _ in model.burnSubtitlesChosen = true }
                        if let srt = model.srtFileURL() { ShareLink(item: srt) { Label(tr("Share .srt file", "SRT 파일 공유"), systemImage: "square.and.arrow.up") } }
                    }
                }
                Section {
                    Button { withAnimation { showAdvanced.toggle() } } label: {
                        HStack {
                            Text(tr("More settings", "자세한 설정")).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showAdvanced ? tr("Open", "펼침") : tr("Closed", "접힘"))
                    .accessibilityIdentifier("exportAdvanced")
                } footer: {
                    if !showAdvanced { Text(tr("Frame shape, size and quality, file format.", "화면 비율, 크기·화질, 파일 형식.")) }
                }
                if showAdvanced { advanced }
            }
            .navigationTitle(tr("Export", "내보내기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(action: start) { Text(tr("Export", "내보내기")).fontWeight(.semibold).foregroundStyle(.white) }.buttonStyle(.borderedProminent).accessibilityIdentifier("startExport") }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// One way to save: a title, what it means in a sentence, and the mark of the one that is chosen.
    private func choiceRow(title: String, caption: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? AnyShapeStyle(BKColor.brand) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(caption)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// The technical settings, as they were before the three choices stood in front of them.
    @ViewBuilder private var advanced: some View {
        Section(tr("Frame shape", "화면 비율")) {
            Picker(tr("Frame shape", "화면 비율"), selection: $model.outputCanvas) {
                Text(tr("Original", "원본")).tag(OutputSpec.Canvas.original)
                Text(tr("Portrait", "세로")).tag(OutputSpec.Canvas.portrait)
                Text("1:1").tag(OutputSpec.Canvas.square)
                Text(tr("Landscape", "가로")).tag(OutputSpec.Canvas.landscape)
            }
            .pickerStyle(.segmented)
            Text(model.outputCanvas == .original
                 ? tr("The video's own shape, as it was filmed.", "촬영한 그대로의 모양입니다.")
                 : tr("Portrait 9:16 · Landscape 16:9", "세로 9:16 · 가로 16:9"))
                .font(.caption).foregroundStyle(.secondary)
            if model.outputCanvas != .original {
                Picker(tr("Picture", "화면 채우기"), selection: $model.outputFit) {
                    Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(OutputSpec.Fit.fit)
                    Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(OutputSpec.Fit.fill)
                }
                .pickerStyle(.segmented)
            }
        }
        Section(tr("Size and quality", "크기·화질")) {
            Picker(tr("Frame rate", "프레임"), selection: $model.outputFrameRate) {
                Text(tr("Original", "원본")).tag(Double?.none)
                ForEach(model.frameRateChoices, id: \.self) { Text(EditorModel.frameRateLabel($0)).tag(Double?.some($0)) }
            }
            .pickerStyle(.menu)
            Picker(tr("Size and quality", "크기·화질"), selection: $model.outputPreset) {
                Text(tr("Original", "원본 그대로")).tag(OutputSpec.Preset.original)
                Text("1080p").tag(OutputSpec.Preset.hd1080)
                Text("720p").tag(OutputSpec.Preset.hd720)
                Text(tr("Small file", "작은 용량")).tag(OutputSpec.Preset.small)
            }
            .pickerStyle(.segmented)
        }
        Section(tr("File", "파일 형식")) {
            Picker(tr("File", "파일 형식"), selection: $model.outputContainer) {
                Text("MOV").tag(OutputContainer.mov)
                Text("MP4").tag(OutputContainer.mp4)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("outputContainer")
            Text(model.outputContainer == .mp4
                 ? tr("MP4 plays on TVs and other devices. The picture and sound are the same, but some iPhone-only details such as the place it was filmed are left out.", "MP4는 TV나 다른 기기에서 재생하기 좋습니다. 화면과 소리는 같지만, 촬영 위치 같은 아이폰 전용 정보 일부는 담기지 않습니다.")
                 : tr("MOV keeps everything the iPhone recorded. Choose MP4 to watch on a TV.", "MOV는 아이폰이 기록한 정보를 모두 유지합니다. TV에서 보려면 MP4를 고르세요."))
                .font(.caption).foregroundStyle(.secondary)
        }
        if let out = model.outputSummary {
            Section(tr("Output file", "내보낼 파일")) {
                LabeledContent(tr("Resolution", "해상도"), value: out.resolution)
                LabeledContent(tr("Frame rate", "프레임"), value: out.frameRate)
                LabeledContent(tr("Quality", "화질"), value: out.quality)
                LabeledContent(tr("Bit rate", "비트레이트"), value: out.bitRate)
                LabeledContent(tr("Audio", "오디오"), value: out.audio)
            }
            .font(.subheadline)
        }
        Section {
            if let spec = model.outputSpec {
                Label(tr("\(spec.width)×\(spec.height) · every cut is re-encoded and verified", "\(spec.width)×\(spec.height) · 모든 컷을 재인코딩하고 검증합니다"), systemImage: "arrow.triangle.2.circlepath")
            } else {
                Label(tr("Unchanged picture is copied exactly; only what must change is re-encoded.", "바뀌지 않는 영상은 그대로 복사하고, 바꿔야 하는 부분만 재인코딩합니다."), systemImage: "checkmark.seal")
                    .font(.footnote)
                // what the line under each cut on the timeline means
                HStack(spacing: 10) {
                    legend(Color(red: 0.0, green: 0.74, blue: 0.3), tr("copied", "그대로 복사"))
                    legend(.blue, tr("sound re-encoded", "소리만 재인코딩"))
                    legend(.orange, tr("re-encoded", "재인코딩"))
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// Shown when a new edit starts: match the first video (default) or choose the frame's shape and size. It sets the export defaults, which the Export sheet can still change.
struct CanvasStartSheet: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var matchFirst: Bool

    init(model: EditorModel) {
        self.model = model
        _matchFirst = State(initialValue: model.isOutputOriginal)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(tr("Match the first video", "첫 영상에 맞춤"), isOn: $matchFirst)
                }
                if !matchFirst {
                    Section(tr("Frame shape", "화면 비율")) {
                        Picker(tr("Frame shape", "화면 비율"), selection: $model.outputCanvas) {
                            Text(tr("Vertical 9:16", "세로 9:16")).tag(OutputSpec.Canvas.portrait)
                            Text(tr("Square 1:1", "정사각 1:1")).tag(OutputSpec.Canvas.square)
                            Text(tr("Horizontal 16:9", "가로 16:9")).tag(OutputSpec.Canvas.landscape)
                        }
                        .pickerStyle(.segmented)
                        Picker(tr("Picture", "화면 채우기"), selection: $model.outputFit) {
                            Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(OutputSpec.Fit.fit)
                            Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(OutputSpec.Fit.fill)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section(tr("Frame rate", "프레임")) {
                        Picker(tr("Frame rate", "프레임"), selection: $model.outputFrameRate) {
                        Text(tr("Same as first video", "첫 영상과 같게")).tag(Double?.none)
                        ForEach(model.frameRateChoices, id: \.self) { Text(EditorModel.frameRateLabel($0)).tag(Double?.some($0)) }
                    }
                    .pickerStyle(.menu)
                    }
                    Section(tr("Resolution", "해상도")) {
                        Picker(tr("Resolution", "해상도"), selection: $model.outputPreset) {
                            Text("1080p").tag(OutputSpec.Preset.hd1080)
                            Text("720p").tag(OutputSpec.Preset.hd720)
                            Text(tr("Small file", "작은 용량")).tag(OutputSpec.Preset.small)
                        }
                        .pickerStyle(.segmented)
                    }
                    Text(tr("Everything is re-encoded into this frame on export. You can still change it in the Export sheet.", "내보낼 때 이 프레임으로 재인코딩합니다. 내보내기 시트에서 다시 바꿀 수 있습니다.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(tr("The video keeps the first video's shape and size, and unchanged footage is copied exactly.", "첫 영상의 비율과 크기를 그대로 쓰고, 바뀌지 않는 영상은 그대로 복사합니다.")).font(.footnote).foregroundStyle(.secondary)
                }
                Section(tr("File", "파일 형식")) {
                    Picker(tr("File", "파일 형식"), selection: $model.outputContainer) {
                        Text("MOV").tag(OutputContainer.mov)
                        Text("MP4").tag(OutputContainer.mp4)
                    }
                    .pickerStyle(.segmented)
                    Text(tr("MOV keeps everything the iPhone recorded. Choose MP4 to watch on a TV.", "MOV는 아이폰이 기록한 정보를 모두 유지합니다. TV에서 보려면 MP4를 고르세요."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(tr("New edit", "새 편집"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Start", "시작")) {
                        if matchFirst { model.outputCanvas = .original; model.outputPreset = .original; model.outputFrameRate = nil }
                        else {
                            if model.outputCanvas == .original { model.outputCanvas = .portrait }
                            if model.outputPreset == .original { model.outputPreset = .hd1080 }
                        }
                        dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private func legend(_ color: Color, _ text: String) -> some View {
    HStack(spacing: 4) { Capsule().fill(color).frame(width: 14, height: 3); Text(text) }
}

struct ExportSheet: View {
    let model: EditorModel
    /// The saved video, copied out of Photos for the share sheet; its folder is deleted when the sheet closes.
    @State private var shareURL: URL?
    @State private var preparingShare = false
    @State private var shareError: String?

    var body: some View {
        VStack(spacing: 18) {
            switch model.exportStage {
            case .idle:
                EmptyView()
            case .exporting(let p):
                step(1, tr("Making the video", "영상을 만드는 중"),
                     detail: model.looks.making && p == 0 ? tr("Applying the filter first", "먼저 필터를 입히는 중입니다")
                        : model.exportPreview?.isFullyLossless == false
                        ? tr("Copying, and re-encoding only where needed", "그대로 복사하고, 필요한 부분만 재인코딩합니다")
                        : tr("Copying without re-encoding", "재인코딩 없이 그대로 복사합니다"), progress: p)
                estimateLine(progress: p)
                keepOpenLine
                cancelButton
            case .verifying(let p):
                step(2, tr("Checking it against the original", "원본과 비교해 확인하는 중"),
                     detail: tr("Every frame and every sample is compared", "한 프레임, 한 샘플까지 같은지 봅니다"), progress: p)
                keepOpenLine
                cancelButton
            case .saving:
                step(3, tr("Saving to your library", "앨범에 저장하는 중"), detail: nil, progress: nil)
            case .done(let notes):
                Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(.green)
                Text(tr("Saved to your library", "앨범에 저장했습니다")).font(.title3).fontWeight(.semibold)
                // a filter or a timelapse is made into a new clip before the export plan is read, so the plan alone would
                // call such a film lossless
                let remade = model.project.cuts.contains { !$0.isDeleted && ($0.look != nil || $0.timelapse != nil) }
                if model.exportPreview?.isFullyLossless == true, !remade, model.project.lastExport?.verified == true {
                    Text(tr("Lossless · every frame matches the original", "무손실 · 원본과 프레임 단위로 일치")).font(.subheadline).fontWeight(.semibold).foregroundStyle(.green)
                }
                Text(tr("It is in the Photos app as a new video. Your original is untouched.", "사진 앱에 새 영상으로 들어갔습니다. 원본은 그대로입니다."))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .accessibilityIdentifier("exportWhere")
                Text(doneFacts).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("exportFacts")
                // the technical report (seconds copied and re-encoded, what the file format leaves out, how the tracks
                // were put together) is for whoever asks: folded away under "Details", so the done screen says only
                // what a beginner needs
                let reencoded = remade || (model.exportPreview.map { !$0.isFullyLossless } ?? false)
                if !notes.isEmpty || reencoded {
                    DisclosureGroup(tr("Details", "자세히")) {
                        ScrollView {
                            VStack(spacing: 6) {
                                if reencoded, let preview = model.exportPreview { report(preview) }
                                ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                            }
                        }
                        .frame(maxHeight: 110)
                    }
                    .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("exportNotes")
                }
                shareButton
                Button(tr("OK", "확인")) { model.exportStage = .idle }.buttonStyle(.borderedProminent)
            case .failed(let message):
                Image(systemName: "xmark.octagon.fill").font(.system(size: 48)).foregroundStyle(.red)
                Text(tr("Export failed", "내보내지 못했습니다")).font(.title3).fontWeight(.semibold)
                ScrollView { Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }.frame(maxHeight: 130)
                if model.canFallBack {
                    Text(tr("A re-encode at the original quality settings can be tried instead. It is verified the same way, but it is not a lossless copy.", "원본과 같은 화질 설정의 재인코딩으로 다시 시도할 수 있습니다. 같은 방식으로 검증하지만 무손실 복사는 아닙니다."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(tr("Re-encode instead", "재인코딩으로 다시 시도")) { model.startExport(fallback: true) }.buttonStyle(.borderedProminent)
                }
                if model.canSaveUnverified {
                    Text(tr("The video was made; only its check failed. It can be saved as it is, marked as not verified.", "영상은 만들어졌고 검증만 실패했습니다. 검증하지 않은 것으로 표시하고 그대로 저장할 수 있습니다."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(tr("Save without verifying", "검증 없이 저장")) { model.saveUnverifiedExport() }.buttonStyle(.bordered)
                }
                HStack {
                    SendLogButton().buttonStyle(.bordered)
                    Button(tr("Close", "닫기")) { model.dismissExport() }.buttonStyle(.bordered)
                }
            }
        }
        .padding(28)
        .bkSheetHeight(isDone ? 440 : 380)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { closeShare() } })) {
            if let shareURL { ActivityView(url: shareURL).presentationDetents([.medium, .large]) }
        }
        .onDisappear { closeShare() }
        .analyticsScreen(.export, back: .editor)
    }

    private var isDone: Bool { if case .done = model.exportStage { true } else { false } }

    /// The share sheet is gone: the copy made for it goes too.
    private func closeShare() {
        guard let url = shareURL else { return }
        shareURL = nil
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// "About 85 MB · about 2 min left" (the time is the elapsed time scaled by the progress, shown once there is enough to go on).
    private func estimateLine(progress p: Double) -> some View {
        var parts: [String] = []
        if model.estimatedExportBytes > 0 {
            parts.append(tr("About ", "예상 용량 약 ") + ByteCountFormatter.string(fromByteCount: model.estimatedExportBytes, countStyle: .file))
        }
        if let start = model.exportStartedAt, p > 0.03, p < 1 {
            let remaining = Date().timeIntervalSince(start) * (1 - p) / p
            parts.append(remaining < 60 ? tr("about \(Int(remaining.rounded(.up))) s left", "약 \(Int(remaining.rounded(.up)))초 남음")
                                         : tr("about \(Int((remaining / 60).rounded(.up))) min left", "약 \(Int((remaining / 60).rounded(.up)))분 남음"))
        }
        return Text(parts.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
    }

    private var cancelButton: some View {
        Button(tr("Cancel export", "내보내기 취소")) { model.cancelExport() }.buttonStyle(.bordered)
    }

    /// "12.3 s exact copy, 1.0 s re-encoded"
    /// The file that was saved and how long the export took.
    private var doneFacts: String {
        let file = model.exportedContainer == .mp4 ? "MP4" : "MOV"
        guard let seconds = model.exportElapsed else { return file }
        let took = seconds < 60 ? tr(String(format: "%.0f s", seconds), String(format: "%.0f초", seconds))
                                : tr(String(format: "%d min %02d s", Int(seconds) / 60, Int(seconds) % 60), String(format: "%d분 %02d초", Int(seconds) / 60, Int(seconds) % 60))
        return file + " · " + tr("took \(took)", "\(took) 걸림")
    }

    private func report(_ preview: ExportPreview) -> some View {
        let video = preview.reencodedVideoSeconds, audio = preview.reencodedAudioSeconds
        let text: String
        if preview.isFullyLossless {
            text = tr("Verified lossless. Your original is untouched.", "검증을 통과한 무손실 영상입니다. 원본은 그대로 남아 있어요.")
        } else {
            text = tr(String(format: "Exact copy: %.1f s · Re-encoded picture: %.1f s · Re-encoded sound: %.1f s (%.0f%% of the video). Verified; the original is untouched.", preview.copiedSeconds, video, audio, preview.reencodedFraction * 100),
                      String(format: "그대로 복사 %.1f초 · 재인코딩 영상 %.1f초 · 재인코딩 소리 %.1f초 (전체의 %.0f%%). 검증을 통과했고 원본은 그대로입니다.", preview.copiedSeconds, video, audio, preview.reencodedFraction * 100))
        }
        return Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func describe(_ item: ExportPreview.Item) -> String {
        let s = String(format: "%.1f", item.seconds)
        switch item.reason {
        case .privacyCut: return tr("\(s) s at a cut start re-encoded so deleted footage isn't left in the file", "컷 시작 \(s)초를 재인코딩해 지운 장면이 파일에 남지 않게 합니다")
        case .speed: return tr("\(s) s re-encoded for the speed change", "속도 변경으로 \(s)초를 재인코딩합니다")
        case .volume: return tr("\(s) s: sound re-encoded for the volume change (picture is copied)", "볼륨 변경으로 \(s)초의 소리를 재인코딩합니다 (영상은 복사)")
        case .fallback: return tr("\(s) s re-encoded (fallback)", "\(s)초를 재인코딩합니다 (대체 경로)")
        case .join: return tr("\(s) s of a video in another format is re-encoded to match the rest", "형식이 다른 영상 \(s)초를 나머지에 맞춰 재인코딩합니다")
        case .dissolve: return tr("\(s) s of dissolves re-encoded (the cuts around them are copied)", "디졸브 \(s)초를 재인코딩합니다 (주변 컷은 복사)")
        case .gap: return tr("\(s) s of empty timeline rendered as black and silence", "빈 구간 \(s)초를 검은 화면과 무음으로 만듭니다")
        }
    }

    private var keepOpenLine: some View {
        Text(tr("Keep BOKKI open until it is saved.", "저장이 끝날 때까지 앱을 열어 두세요.")).font(.footnote).foregroundStyle(.secondary)
    }

    /// One of the three steps of saving (make, check, save), with what it does in technical words underneath.
    private func step(_ number: Int, _ title: String, detail: String?, progress: Double?) -> some View {
        VStack(spacing: 14) {
            Text(tr("Step \(number) of 3", "\(number) / 3")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityIdentifier("exportStep")
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if let progress { ProgressView(value: progress).padding(.horizontal, 20); Text("\(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary) }
            else { ProgressView() }
        }
    }
}

extension ExportSheet {
    /// Send the new video on (Messages, AirDrop, Files…): copied out of Photos first, so a long video shows "Preparing…".
    @ViewBuilder fileprivate var shareButton: some View {
        if let id = model.project.lastExport?.assetIdentifier {
            Button {
                preparingShare = true
                shareError = nil
                Task {
                    defer { preparingShare = false }
                    do { shareURL = try await model.library.shareableCopy(of: id) }
                    catch { shareError = error.localizedDescription }
                }
            } label: {
                HStack(spacing: 6) {
                    if preparingShare { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                    Text(preparingShare ? tr("Preparing…", "준비하는 중…") : tr("Share", "공유"))
                }
            }
            .buttonStyle(.bordered)
            .disabled(preparingShare)
            .accessibilityIdentifier("exportShare")
            if let shareError { Text(shareError).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center) }
        }
    }
}
