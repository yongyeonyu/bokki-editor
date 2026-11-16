import BOKKICore
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// The editor's small sheets, one per tool. Each edits a copy and hands the result back through its closure.

// MARK: - Adjust (speed, volume)

struct AdjustSheet: View {
    let cut: Cut
    let apply: (Double, Double, Bool, Double, Double) -> Void
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @State private var speed: Double
    @State private var volume: Double
    @State private var muted: Bool

    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16]

    init(cut: Cut, apply: @escaping (Double, Double, Bool, Double, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.cut = cut
        self.apply = apply
        self.cancel = cancel
        self.done = done
        _fadeIn = State(initialValue: cut.fadeIn)
        _fadeOut = State(initialValue: cut.fadeOut)
        _speed = State(initialValue: cut.speed)
        _volume = State(initialValue: cut.volume)
        _muted = State(initialValue: cut.isMuted)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Speed", "속도")) {
                    Picker(tr("Speed", "속도"), selection: $speed) {
                        ForEach(Self.speeds, id: \.self) { Text(label($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("speedPicker")
                }
                Section(tr("Volume", "볼륨")) {
                    Toggle(tr("Mute this cut", "이 컷 음소거"), isOn: $muted)
                    Slider(value: $volume, in: Cut.volumeRange, step: 0.05, onEditingChanged: { if !$0 { push() } })
                        .disabled(muted)
                    Text(muted ? tr("Muted", "음소거") : "\(Int((volume * 100).rounded()))%")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(tr("Sound fade", "소리 페이드")) {
                    Slider(value: $fadeIn, in: Cut.fadeRange, step: 0.1, onEditingChanged: { if !$0 { push() } }).disabled(muted)
                    Text(tr("Fade in: ", "페이드 인: ") + String(format: tr("%.1f s", "%.1f초"), fadeIn)).font(.footnote).foregroundStyle(.secondary)
                    Slider(value: $fadeOut, in: Cut.fadeRange, step: 0.1, onEditingChanged: { if !$0 { push() } }).disabled(muted)
                    Text(tr("Fade out: ", "페이드 아웃: ") + String(format: tr("%.1f s", "%.1f초"), fadeOut)).font(.footnote).foregroundStyle(.secondary)
                }
                if speed != 1 || muted || volume != 1 || fadeIn > 0 || fadeOut > 0 {
                    Section {
                        Label(speed != 1
                              ? tr("This cut will be re-encoded at the original quality settings. The rest stays an exact copy.", "이 컷은 원본과 같은 화질 설정으로 재인코딩되고, 나머지는 그대로 복사됩니다.")
                              : tr("Only this cut's sound will be re-encoded. The picture stays an exact copy.", "이 컷의 소리만 재인코딩되고 영상은 그대로 복사됩니다."),
                              systemImage: "info.circle")
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(tr("Clip", "클립"))
            .navigationBarTitleDisplayMode(.inline)
            // speed and mute show at once; sliders when the finger lifts
            .onChange(of: speed) { _, _ in push() }
            .onChange(of: muted) { _, _ in push() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "완료")) { push(); done(); dismiss() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func push() { apply(speed, volume, muted, fadeIn, fadeOut) }

    private func label(_ s: Double) -> String { s == s.rounded() ? "\(Int(s))×" : String(format: "%g×", s) }
}

// MARK: - Picture (fit or fill, turn, mirror, crop)

/// How the selected clip's picture sits in the frame. Each change shows in the preview at once and is one undo step.
struct PictureSheet: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    private var adjust: ClipAdjust { model.targetClipAdjust }

    private func crop(_ title: String, _ id: String, _ value: Double, _ set: @escaping (Double) -> ClipAdjust) -> some View {
        HStack {
            Text(title).font(.subheadline).frame(width: 64, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { model.setTargetClipAdjust(set(($0 * 100).rounded() / 100)) }), in: 0...0.45)
                .accessibilityLabel(title).accessibilityIdentifier(id)
            Text("\(Int((value * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: BKSpacing.lg) {
                        Button { model.setTargetClipAdjust(adjust.turned(clockwise: false)) } label: { Label(tr("Turn left", "왼쪽으로"), systemImage: "rotate.left") }
                            .accessibilityIdentifier("turnLeft")
                        Button { model.setTargetClipAdjust(adjust.turned(clockwise: true)) } label: { Label(tr("Turn right", "오른쪽으로"), systemImage: "rotate.right") }
                            .accessibilityIdentifier("turnRight")
                        Button {
                            var next = adjust; next.isFlipped.toggle(); model.setTargetClipAdjust(next)
                        } label: { Label(tr("Mirror", "좌우 반전"), systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                            .accessibilityIdentifier("mirror")
                    }
                    .buttonStyle(.bordered).labelStyle(.titleAndIcon).font(.footnote)
                    if model.outputSpec != nil, let fills = model.targetClipFills {
                        Picker(tr("Picture", "화면 채우기"), selection: Binding(get: { fills }, set: { _ in model.toggleTargetClipFill() })) {
                            Text(tr("Fit (black bars)", "맞춤 (검은 여백)")).tag(false)
                            Text(tr("Fill (crop)", "채우기 (잘라냄)")).tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section(tr("Crop", "자르기")) {
                    crop(tr("Left", "왼쪽"), "cropLeft", adjust.cropLeft) { ClipAdjust(quarterTurns: adjust.quarterTurns, isFlipped: adjust.isFlipped, cropLeft: $0, cropRight: adjust.cropRight, cropTop: adjust.cropTop, cropBottom: adjust.cropBottom) }
                    crop(tr("Right", "오른쪽"), "cropRight", adjust.cropRight) { ClipAdjust(quarterTurns: adjust.quarterTurns, isFlipped: adjust.isFlipped, cropLeft: adjust.cropLeft, cropRight: $0, cropTop: adjust.cropTop, cropBottom: adjust.cropBottom) }
                    crop(tr("Top", "위"), "cropTop", adjust.cropTop) { ClipAdjust(quarterTurns: adjust.quarterTurns, isFlipped: adjust.isFlipped, cropLeft: adjust.cropLeft, cropRight: adjust.cropRight, cropTop: $0, cropBottom: adjust.cropBottom) }
                    crop(tr("Bottom", "아래"), "cropBottom", adjust.cropBottom) { ClipAdjust(quarterTurns: adjust.quarterTurns, isFlipped: adjust.isFlipped, cropLeft: adjust.cropLeft, cropRight: adjust.cropRight, cropTop: adjust.cropTop, cropBottom: $0) }
                }
                if !adjust.isIdentity {
                    Section {
                        Text(tr("This video is re-encoded on export because its picture changed. Videos you leave as filmed are still copied exactly.", "화면을 바꾼 영상은 내보낼 때 재인코딩합니다. 그대로 둔 영상은 계속 원본 그대로 복사됩니다."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(tr("Reset", "초기화"), role: .destructive) { model.setTargetClipAdjust(ClipAdjust()) }.accessibilityIdentifier("resetPicture")
                    }
                }
            }
            .navigationTitle(tr("Picture", "화면"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "완료")) { dismiss() }.fontWeight(.semibold) } }
        }
    }
}

// MARK: - Dissolve

/// Length of the cross-dissolve at one cut boundary, 0.1 to 1.0 s. Only that stretch is re-encoded.
struct DissolveSheet: View {
    let current: Double?
    let apply: (Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var seconds: Double

    init(current: Double?, apply: @escaping (Double?) -> Void) {
        self.current = current
        self.apply = apply
        _seconds = State(initialValue: current ?? 0.5)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(String(format: tr("%.1f s", "%.1f초"), seconds)).font(.system(.title, design: .rounded)).fontWeight(.semibold).monospacedDigit()
                Slider(value: $seconds, in: Cut.transitionRange, step: 0.1) { Text(tr("Dissolve", "디졸브")) }
                    .accessibilityIdentifier("dissolveLength")
                Text(tr("The two cuts blend into each other for this long; only this stretch is re-encoded.", "두 컷이 이 시간 동안 서로 겹치며 바뀝니다. 이 구간만 재인코딩됩니다."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if current != nil {
                    Button(tr("Remove dissolve", "디졸브 없애기"), role: .destructive) { apply(nil); dismiss() }
                }
            }
            .padding(24)
            .navigationTitle(tr("Dissolve", "디졸브"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Apply", "적용")) { apply(seconds); dismiss() }.fontWeight(.semibold).accessibilityIdentifier("applyDissolve")
                }
            }
        }
    }
}

/// How long an empty stretch to add at the playhead.
struct GapSheet: View {
    let add: (Double) -> Void
    @State private var seconds = 1.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text(tr("Add empty space", "빈 구간 추가")).font(.headline)
            Text(tr("Black picture and silence, at the playhead. Everything after it moves later.", "재생헤드 위치에 검은 화면과 무음 구간을 넣습니다. 뒤의 컷은 그만큼 뒤로 밀립니다."))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Slider(value: $seconds, in: 0.1...10, step: 0.1)
                Text(String(format: tr("%.1f s", "%.1f초"), seconds)).font(.body.monospacedDigit()).frame(width: 60, alignment: .trailing)
            }
            .padding(.horizontal)
            HStack(spacing: 10) {
                ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { preset in
                    Button(String(format: tr("%g s", "%g초"), preset)) { seconds = preset }.buttonStyle(.bordered)
                }
            }
            Button(tr("Add", "추가")) { add(seconds); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("addGap")
        }
        .padding(24)
    }
}

/// Opacity, size, position and sound of the selected overlay.
struct OverlaySheet: View {
    let overlay: OverlayClip
    let apply: (OverlayStyle, Bool, Double) -> Void
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @State private var style: OverlayStyle
    @State private var soundOn: Bool
    @State private var volume: Double
    @Environment(\.dismiss) private var dismiss

    init(overlay: OverlayClip, apply: @escaping (OverlayStyle, Bool, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.overlay = overlay
        self.apply = apply
        self.cancel = cancel
        self.done = done
        _style = State(initialValue: overlay.style)
        _soundOn = State(initialValue: !overlay.isMuted)
        _volume = State(initialValue: overlay.volume)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(tr("Overlay", "오버레이")).font(.headline)
            slider(tr("Opacity", "투명도"), value: $style.opacity, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Size", "크기"), value: $style.scale, range: OverlayStyle.scaleRange, format: { "\(Int($0 * 100))%" })
            slider(tr("Horizontal", "가로 위치"), value: $style.centerX, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Vertical", "세로 위치"), value: $style.centerY, range: 0...1, format: { "\(Int($0 * 100))%" })
            DisclosureGroup(tr("Crop", "크롭")) {
                slider(tr("Left", "왼쪽"), value: $style.cropLeft, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Right", "오른쪽"), value: $style.cropRight, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Top", "위"), value: $style.cropTop, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Bottom", "아래"), value: $style.cropBottom, range: 0...0.8, format: { "\(Int($0 * 100))%" })
            }
            Toggle(tr("Overlay sound on", "오버레이 소리 켜기"), isOn: $soundOn)
            if soundOn { slider(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" }) }
            HStack {
                Button(tr("Reset", "초기화"), role: .destructive) { style = .default; soundOn = true; volume = 1; push() }.buttonStyle(.bordered)
                Spacer()
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.buttonStyle(.bordered)
                Button(tr("Done", "완료")) { push(); done(); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyOverlay")
            }
        }
        .padding(22)
        .onChange(of: soundOn) { _, _ in push() }
    }

    /// Changes show on the preview as they are made (sliders when the finger lifts).
    private func push() { apply(style, !soundOn, volume) }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range, onEditingChanged: { if !$0 { push() } })
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 48, alignment: .trailing)
        }
    }
}

/// Volume and fades of the selected sound on the audio track.
struct AudioSheet: View {
    let clip: AudioClip
    let apply: (Double, Double, Double) -> Void
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @State private var volume: Double
    @State private var fadeIn: Double
    @State private var fadeOut: Double
    @Environment(\.dismiss) private var dismiss

    init(clip: AudioClip, apply: @escaping (Double, Double, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.clip = clip
        self.apply = apply
        self.cancel = cancel
        self.done = done
        _volume = State(initialValue: clip.volume)
        _fadeIn = State(initialValue: clip.fadeIn)
        _fadeOut = State(initialValue: clip.fadeOut)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(clip.displayName).font(.headline).lineLimit(1)
            row(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" })
            row(tr("Fade in", "페이드 인"), value: $fadeIn, range: 0...3, format: { String(format: "%.1f s", $0) })
            row(tr("Fade out", "페이드 아웃"), value: $fadeOut, range: 0...3, format: { String(format: "%.1f s", $0) })
            Text(tr("The sound is mixed into the video when you export; the picture stays untouched.", "내보낼 때 영상에 소리가 섞입니다. 영상은 그대로 유지됩니다.")).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.buttonStyle(.bordered)
                Button(tr("Done", "완료")) { apply(volume, fadeIn, fadeOut); done(); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyAudio")
            }
        }
        .padding(22)
    }

    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title).frame(width: 78, alignment: .leading).font(.subheadline)
            Slider(value: value, in: range, onEditingChanged: { if !$0 { apply(volume, fadeIn, fadeOut) } })
            Text(format(value.wrappedValue)).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
    }
}

/// The text and look of one subtitle: text (with a line-break button), size, background, outline and its width, bold, font,
/// position; "save as default" makes this look the default for new subtitles.
struct SubtitleSheet: View {
    @State private var text: String
    @State private var style: SubtitleStyle
    let apply: (String, SubtitleStyle) -> Void
    var saveDefault: ((SubtitleStyle) -> Void)? = nil
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool

    init(text: String, style: SubtitleStyle, apply: @escaping (String, SubtitleStyle) -> Void, saveDefault: ((SubtitleStyle) -> Void)? = nil,
         cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        _text = State(initialValue: text); _style = State(initialValue: style)
        self.apply = apply; self.saveDefault = saveDefault; self.cancel = cancel; self.done = done
    }

    private static let fonts: [String] = UIFont.familyNames.sorted()

    var body: some View {
        VStack(spacing: 0) {
            BKSheetBar(title: tr("Subtitle", "자막"),
                       doneID: "applySubtitle",
                       onCancel: { cancel(); dismiss() },
                       onDone: { push(); done(); dismiss() })
            ScrollView {
                VStack(spacing: BKSpacing.md) {
                    BKStageField(placeholder: tr("Enter subtitle", "자막 입력"),
                                 text: $text, focus: $editing,
                                 accessibilityID: "subtitleText")
                    HStack(spacing: BKSpacing.md) {
                        Button { text += "\n"; editing = true } label: {
                            BKStagePill(title: tr("Line break", "줄바꿈"), systemImage: "return")
                        }
                        .tint(BKColor.onMedia)
                        .accessibilityIdentifier("subtitleLineBreak")
                        BKSliderRow(value: $style.size, range: SubtitleStyle.sizeRange,
                                    leadingImage: "textformat.size.smaller",
                                    trailingImage: "textformat.size.larger",
                                    accessibilityLabel: tr("Size", "크기"))
                    }
                    // look
                    HStack(spacing: BKSpacing.sm) {
                        BKChip(title: tr("Background", "배경"), style: .solid, isSelected: style.background) { style.background.toggle() }
                        BKChip(title: tr("Outline", "테두리"), style: .solid, isSelected: style.outline > 0) { style.outline = style.outline > 0 ? 0 : 0.06 }
                        BKChip(title: tr("Bold", "진하게"), style: .solid, isSelected: style.bold) { style.bold.toggle() }
                        BKChip(title: tr("Italic", "기울임"), style: .solid, isSelected: style.italic) { style.italic.toggle() }
                        if style.color != nil {
                            // a colour comes only from an SRT file; this takes it back to white
                            BKChip(title: tr("White", "흰색으로"), style: .solid, isSelected: false) { style.color = nil }
                        }
                        Spacer()
                    }
                    if style.outline > 0 {
                        BKSliderRow(value: $style.outline, range: 0.02...SubtitleStyle.outlineRange.upperBound,
                                    title: tr("Outline width", "테두리 굵기"))
                    }
                    HStack(spacing: BKSpacing.sm) {
                        Text(tr("Font", "폰트")).font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary)
                        Menu {
                            Button(tr("System", "기본")) { style.font = nil }
                            ForEach(Self.fonts, id: \.self) { name in Button(name) { style.font = name } }
                        } label: {
                            BKStagePill(title: style.font ?? tr("System", "기본"),
                                        trailingImage: "chevron.up.chevron.down",
                                        textFont: style.font.map { Font.custom($0, size: 14) } ?? BKFont.callout)
                        }
                        Spacer()
                    }
                    // position: offsets from the centre of the picture, in percent
                    HStack(spacing: BKSpacing.sm) {
                        Text(tr("Position", "위치")).foregroundStyle(BKColor.onMediaSecondary)
                        Stepper(value: Binding(get: { Int(((style.centerX - 0.5) * 100).rounded()) }, set: { style.centerX = min(max(0.5 + Double($0) / 100, 0), 1) }), in: -50...50) {
                            Text("X \(Int(((style.centerX - 0.5) * 100).rounded()))%").monospacedDigit()
                        }
                        Stepper(value: Binding(get: { Int(((style.centerY - 0.5) * 100).rounded()) }, set: { style.centerY = min(max(0.5 + Double($0) / 100, 0), 1) }), in: -50...50) {
                            Text("Y \(Int(((style.centerY - 0.5) * 100).rounded()))%").monospacedDigit()
                        }
                    }
                    .font(BKFont.subhead)
                    Text(tr("Drag the subtitle on the preview to move it; pinch to size it.", "미리보기에서 자막을 끌어 옮기고, 두 손가락으로 크기를 바꿀 수 있습니다."))
                        .font(BKFont.caption).foregroundStyle(BKColor.onMediaTertiary).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: BKSpacing.sm) {
                        if let saveDefault {
                            Button { saveDefault(style) } label: {
                                BKStagePill(title: tr("Save as default", "기본값으로 저장"), systemImage: "pin")
                            }
                            .tint(BKColor.onMedia)
                        }
                        Button { style = SubtitleStyle.default } label: {
                            BKStagePill(title: tr("Reset", "기본값으로"), systemImage: "arrow.counterclockwise")
                        }
                        .tint(BKColor.onMedia)
                        Spacer()
                    }
                }
                .padding(.horizontal, BKSpacing.lg).padding(.bottom, BKSpacing.lg)
            }
        }
        .background(BKColor.stage.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // the preview shows the text and look as they change
        .onChange(of: text) { _, _ in push() }
        .onChange(of: style) { _, _ in push() }
    }

    private func push() { apply(text, style) }
}
