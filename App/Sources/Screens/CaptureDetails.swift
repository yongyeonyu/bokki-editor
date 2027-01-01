import SwiftUI
import AVFoundation
import BOKKICore

struct CaptureDetails: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    private var eligible: [Cut] {
        guard model.page == .color else { return [] }
        return model.project.lookTargets(captures: model.captureInfo.mapValues(\.capture),
                                  supported: CameraLookCatalog.supported)
    }

    var body: some View {
        NavigationStack {
            List {
                if !eligible.isEmpty {
                    Section {
                        let count = model.project.cuts.filter { !$0.isDeleted }.count
                        Label(tr("Match color on \(eligible.count) of \(count) cuts",
                                 "남긴 \(count)개 컷 중 \(eligible.count)개에 색감을 맞출 수 있어요"),
                              systemImage: "camera.filters")
                            .accessibilityIdentifier("cameraMatchCount")
                        Text(tr("Choose a camera look below. You can compare it with the original before applying it.",
                                "아래에서 촬영 룩을 고르고 원본과 비교한 뒤 적용하세요."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if model.page != .color && model.bokkiSources.contains(where: { model.captureInfo[$0.id]?.capture.recipe != nil }) {
                    Text(tr("Open shooting details in Color to match camera looks.",
                            "촬영 룩을 맞추려면 색감에서 촬영 정보를 열어 주세요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if model.page == .cuts, model.project.captureOrder(cameraIDs: model.cameraIDs) != nil {
                    Section {
                        Button {
                            let ids = model.cameraIDs
                            if model.perform({ $0.orderCaptures(cameraIDs: ids) }) {
                                model.clearSelection()
                                model.seekFull(.zero)
                                model.time = .zero
                                dismiss()
                                model.flash(tr("Arranged by shooting time", "촬영 시간순으로 정리했어요."))
                            }
                        } label: {
                            Label(tr("Arrange in shooting order", "촬영 시간순으로 정리"), systemImage: "clock.arrow.circlepath")
                        }
                        .accessibilityIdentifier("orderCameraTakes")
                    } footer: {
                        Text(tr("Uses the dates in Photos. Undo restores the previous order.",
                                "사진 앱의 촬영 시각을 기준으로 정리해요. 되돌리기로 이전 순서를 복원할 수 있어요."))
                    }
                }
                ForEach(model.bokkiSources) { clip in
                    if let info = model.clipInfo[clip.id], let details = model.captureInfo[clip.id] {
                        Section {
                            Text(info.name).lineLimit(2)
                            if let date = clip.creationDate {
                                Text(date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
                            }
                            if clip.isImage {
                                Text(tr("Photo", "사진") + " · " + info.size)
                            } else {
                                Text("\(info.size) · \(info.frameRate) · \(details.codec)")
                                LabeledContent(tr("Color", "영상 색상"), value: details.color)
                                Text(info.audio).foregroundStyle(.secondary)
                            }
                            colorNotes(details.capture)
                            if let recipe = details.capture.recipe, let first = eligible.firstIndex(where: { $0.clipID == clip.id }) {
                                NavigationLink {
                                    MatchCameraLook(model: model, targets: eligible, recipe: recipe, initial: first) { dismiss() }
                                } label: {
                                    Label(tr("Preview and match this look", "이 룩으로 색감 맞추기"), systemImage: "camera.filters")
                                }
                                .accessibilityIdentifier("previewCameraLook")
                            }
                        } header: {
                            Text(details.capture.fromCamera ? "BOKKI CAM" : tr("BOKKI color data", "BOKKI 색상 정보"))
                        }
                    }
                }
            }
            .navigationTitle(tr("Shooting details", "촬영 정보"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Done", "완료")) { dismiss() } }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func colorNotes(_ capture: BokkiCapture) -> some View {
        if let look = capture.lookName {
            let percent = capture.lookIntensity.map { " · " + $0.formatted(.percent.precision(.fractionLength(0...2))) } ?? ""
            LabeledContent(tr("Selected look", "촬영 시 선택한 룩"), value: look + percent)
            if capture.lookApplied == true {
                Text(tr("CAM already applied this look.", "CAM에서 이미 이 룩을 적용했어요."))
            } else if capture.lookApplied == false {
                if let id = capture.lookID, CameraLookCatalog.supported.contains(id) {
                    Text(tr("CAM stored the look settings separately.", "CAM에서 촬영할 때 색감 설정을 따로 기록했어요."))
                } else {
                    Text(tr("This look is unavailable here. Edit the original in Filter to use it.",
                            "이 룩은 Editor에서 지원하지 않아요. Filter에서 원본을 열어 확인하세요."))
                }
            }
        }
        if capture.ambiguousLook {
            Label(tr("Look information is inconsistent. This clip is excluded from matching.",
                     "룩 정보가 서로 맞지 않아 색감 맞추기에서 제외했어요."), systemImage: "exclamationmark.triangle")
        }
        if let applied = capture.calibrationApplied {
            Text(applied ? tr("Lens calibration already applied.", "렌즈 색보정이 이미 적용됐어요.")
                         : tr("Lens calibration data only. Editor leaves the colors as recorded.", "렌즈 보정값만 기록됐어요. Editor는 촬영된 색을 그대로 둡니다."))
        }
        if capture.qrProcessed {
            Label(tr("Filter has already processed the look QR.", "Filter에서 룩 QR을 이미 처리했어요."), systemImage: "checkmark.circle")
        }
    }
}

private struct MatchCameraLook: View {
    let model: EditorModel
    let targets: [Cut]
    let recipe: CutLook
    let finish: () -> Void
    @State private var index: Int
    @State private var strength: Double
    @State private var original: CGImage?
    @State private var originalID: UUID?
    @State private var graded: CGImage?
    @State private var gradedStrength: Double?
    private var ready: Bool {
        targets.indices.contains(index) && targets[index].id == originalID &&
            gradedStrength == strength && graded != nil && !failed
    }
    @State private var showOriginal = false
    @State private var failed = false

    init(model: EditorModel, targets: [Cut], recipe: CutLook, initial: Int, finish: @escaping () -> Void) {
        self.model = model
        self.targets = targets
        self.recipe = recipe
        self.finish = finish
        _index = State(initialValue: initial)
        _strength = State(initialValue: recipe.intensity)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if targets.indices.contains(index) {
                    preview(targets[index])
                    HStack {
                        Text(tr("Strength", "강도"))
                        Slider(value: $strength, in: min(0.001, recipe.intensity)...1, step: 0.001)
                            .accessibilityLabel(tr("Look strength", "룩 강도"))
                            .accessibilityIdentifier("cameraLookStrength")
                        Text(strength, format: .percent.precision(.fractionLength(0...2))).monospacedDigit()
                    }
                    let recorded = recipe.intensity.formatted(.percent.precision(.fractionLength(0...2)))
                    Button {
                        strength = recipe.intensity
                        showOriginal = false
                    } label: {
                        Label(tr("Reset to recorded strength (\(recorded))", "촬영 강도 \(recorded)로 되돌리기"),
                              systemImage: "arrow.counterclockwise")
                    }
                    .font(.callout)
                    .disabled(strength == recipe.intensity && !showOriginal)
                    .accessibilityIdentifier("resetCameraLook")
                    Text(tr("Only ungraded CAM originals are eligible. This replaces their suggested look. Edited, deleted and already processed shots are skipped. Matching requires encoding.",
                            "아직 룩을 입히지 않은 CAM 원본에만 적용해요. 기존 필터가 있거나 이미 처리한 장면, 지운 장면은 제외해요. 적용한 컷은 저장할 때 인코딩됩니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(tr("Match \(targets.count) cuts", "\(targets.count)개 컷의 색감 맞추기")) { apply(targets) }
                        .buttonStyle(.borderedProminent).disabled(!ready)
                        .accessibilityIdentifier("matchCameraLook")
                    if targets.count > 1 {
                        Button(tr("Only this cut", "지금 보는 컷만 적용")) { apply([targets[index]]) }
                            .disabled(!ready)
                            .accessibilityIdentifier("matchOneCameraLook")
                    }
                }
            }.padding()
        }
        .navigationTitle(LookCatalog.name(recipe.id))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func preview(_ cut: Cut) -> some View {
        VStack {
            ZStack {
                Color.black
                if failed { Text(tr("Preview unavailable", "미리보기를 불러오지 못했어요.")) }
                else if originalID == cut.id, let image = showOriginal ? original : graded {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else { ProgressView() }
            }.frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Button { index -= 1 } label: { Image(systemName: "chevron.left") }.disabled(index == 0)
                    .accessibilityLabel(tr("Previous cut", "이전 컷"))
                Spacer()
                Text("\(index + 1) / \(targets.count)").monospacedDigit()
                Spacer()
                Button { index += 1 } label: { Image(systemName: "chevron.right") }.disabled(index + 1 == targets.count)
                    .accessibilityLabel(tr("Next cut", "다음 컷"))
            }
            .buttonStyle(.bordered)
            Picker(tr("Compare", "비교"), selection: $showOriginal) {
                Text(tr("Original", "원본")).tag(true)
                Text(tr("With look", "적용 후")).tag(false)
            }.pickerStyle(.segmented)
        }
        .task(id: cut.id) {
            originalID = nil
            original = nil
            graded = nil
            gradedStrength = nil
            failed = false
            guard let asset = model.videos[cut.clipID] else { failed = true; return }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 860, height: 860)
            let midpoint = cut.start.cmTime + CMTimeMultiplyByFloat64(cut.duration, multiplier: 0.5)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let time = model.grids[cut.clipID]?.nearest(midpoint) ?? cut.start.cmTime
            let frame = try? await generator.image(at: time < cut.end.cmTime ? time : cut.start.cmTime).image
            guard !Task.isCancelled else { return }
            original = frame
            originalID = frame == nil ? nil : cut.id
            failed = frame == nil
        }
        .task(id: "\(cut.id)-\(strength)-\(originalID?.uuidString ?? "")") {
            guard originalID == cut.id, let original else { return }
            let value = strength, id = recipe.id
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let frame = await Task.detached(priority: .userInitiated) {
                LookLibrary.look(id: id).flatMap { LookGrader(look: $0, intensity: value).graded(original) }
            }.value
            if !Task.isCancelled && originalID == cut.id && value == strength {
                graded = frame
                gradedStrength = value
                failed = frame == nil
            }
        }
    }

    private func apply(_ cuts: [Cut]) {
        let current = model.project.lookTargets(captures: model.captureInfo.mapValues(\.capture),
                                                supported: CameraLookCatalog.supported)
        guard ready, current == targets else {
            finish()
            model.flash(tr("The edit changed. Check the eligible shots again.", "편집 내용이 바뀌었어요. 적용할 컷을 다시 확인하세요."))
            return
        }
        let look = CutLook(id: recipe.id, intensity: strength)
        model.looks.failed.removeAll()
        guard model.perform({ project in
            for cut in cuts { try project.setLook(look, cutID: cut.id) }
        }) else { return }
        finish()
        model.flash(tr("Matched \(cuts.count) shots", "\(cuts.count)개 컷에 룩을 적용했어요."))
    }
}
