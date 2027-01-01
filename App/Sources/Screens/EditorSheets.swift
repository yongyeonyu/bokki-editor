import BOKKICore
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// The editor's small sheets, one per tool. Each edits a copy and hands the result back through its closure.

// The clip panel (speed, volume, fade) is in ClipPanel.swift.

// Crop, turn, mirror and fit/fill are on the preview (PreviewPicture.swift).

// MARK: - Dissolve

/// The transition into the next cut, like the editors' transition panel: a row of effect tiles (None first), the length,
/// and "apply to all". Only the overlap is re-encoded, whatever the effect.
struct DissolveSheet: View {
    let current: Double?
    let apply: (TransitionStyle, Double?, Bool) -> Void
    private var dismiss = BKDismiss()
    @State private var seconds: Double
    /// nil: no transition
    @State private var style: TransitionStyle?
    @State private var everywhere = false

    init(current: Double?, style: TransitionStyle?, apply: @escaping (TransitionStyle, Double?, Bool) -> Void) {
        self.current = current
        self.apply = apply
        _seconds = State(initialValue: current ?? 0.5)
        _style = State(initialValue: current == nil ? .dissolve : (style ?? .dissolve))
    }

    static func symbol(_ style: TransitionStyle) -> String {
        switch style {
        case .dissolve: "square.on.square.intersection.dashed"
        case .fadeBlack: "circle.lefthalf.filled"
        case .fadeWhite: "circle.righthalf.filled"
        case .slideLeft: "arrow.left.square"
        case .slideRight: "arrow.right.square"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .wipe: "rectangle.righthalf.inset.filled.arrow.right"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button(tr("Cancel", "취소")) { dismiss() }.foregroundStyle(.secondary)
                Spacer()
                Text(tr("Transition", "전환")).font(.headline)
                Spacer()
                Button(tr("Apply", "적용")) { apply(style ?? .dissolve, style == nil ? nil : seconds, everywhere); dismiss() }
                    .fontWeight(.semibold).accessibilityIdentifier("applyDissolve")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    tile(nil, title: tr("None", "없음"), symbol: "nosign")
                    ForEach(TransitionStyle.allCases, id: \.self) { s in tile(s, title: s.title, symbol: Self.symbol(s)) }
                }
                .padding(.vertical, 2)
            }
            if style != nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tr("Length", "길이")).font(.subheadline)
                        Spacer()
                        Text(String(format: tr("%.1f s", "%.1f초"), seconds)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Slider(value: $seconds, in: Cut.transitionRange, step: 0.1) { Text(tr("Length", "길이")) }
                        .accessibilityIdentifier("dissolveLength")
                }
            }
            // the whole row is the button: a plain Toggle only answers to its small switch, and a tap on the words did nothing
            Button { everywhere.toggle() } label: {
                HStack {
                    Text(tr("Apply to all cuts", "모든 컷에 적용")).font(.subheadline)
                    Spacer()
                    Image(systemName: everywhere ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22)).foregroundStyle(everywhere ? Color.accentColor : .secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(everywhere ? "1" : "0")
            .accessibilityIdentifier("transitionEverywhere")
            Text(tr("Only the stretch where the two cuts meet is re-encoded.", "두 컷이 만나는 구간만 재인코딩됩니다."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.top, 14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
    }

    private func tile(_ value: TransitionStyle?, title: String, symbol: String) -> some View {
        let on = style == value
        return Button { style = value } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 20))
                    .frame(width: 56, height: 44)
                    .background(Color.white.opacity(on ? 0.2 : 0.08), in: RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).stroke(on ? Color.accentColor : .clear, lineWidth: 2))
                Text(title).font(.caption2).foregroundStyle(on ? .primary : .secondary).lineLimit(1).frame(width: 62)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("transition-\(value?.rawValue ?? "none")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// How long an empty stretch to add at the playhead.
struct GapSheet: View {
    let add: (Double) -> Void
    @State private var seconds = 1.0
    private var dismiss = BKDismiss()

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
    @State private var endPose = false
    @State private var soundOn: Bool
    @State private var volume: Double
    private var dismiss = BKDismiss()

    init(overlay: OverlayClip, apply: @escaping (OverlayStyle, Bool, Double) -> Void, cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.overlay = overlay
        self.apply = apply
        self.cancel = cancel
        self.done = done
        _style = State(initialValue: overlay.style.evaluated(at: overlay.start.seconds))
        _soundOn = State(initialValue: !overlay.isMuted)
        _volume = State(initialValue: overlay.volume)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(tr("Overlay", "오버레이")).font(.headline)
            ScrollView {
            VStack(spacing: 12) {
            Toggle(tr("Animate position and size", "위치·크기 애니메이션"), isOn: Binding(
                get: { style.keyframes != nil },
                set: { enabled in
                    endPose = false
                    style.setMotion(enabled ? [.init(time: overlay.start.seconds, style: style),
                                               .init(time: overlay.end.seconds, style: style)] : [])
                    push()
                }))
            if style.keyframes != nil {
                Picker(tr("Keyframe", "키프레임"), selection: Binding(get: { endPose }, set: { end in
                    endPose = end
                    style = style.evaluated(at: end ? overlay.end.seconds : overlay.start.seconds)
                })) {
                    Text(tr("Start", "시작")).tag(false)
                    Text(tr("End", "끝")).tag(true)
                }.pickerStyle(.segmented)
            }
            slider(tr("Opacity", "투명도"), value: $style.opacity, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Size", "크기"), value: $style.scale, range: OverlayStyle.scaleRange, format: { "\(Int($0 * 100))%" })
            slider(tr("Horizontal", "가로 위치"), value: $style.centerX, range: 0...1, format: { "\(Int($0 * 100))%" })
            slider(tr("Vertical", "세로 위치"), value: $style.centerY, range: 0...1, format: { "\(Int($0 * 100))%" })
            DisclosureGroup(tr("Rectangular mask", "사각 마스크·크롭")) {
                slider(tr("Left", "왼쪽"), value: $style.cropLeft, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Right", "오른쪽"), value: $style.cropRight, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Top", "위"), value: $style.cropTop, range: 0...0.8, format: { "\(Int($0 * 100))%" })
                slider(tr("Bottom", "아래"), value: $style.cropBottom, range: 0...0.8, format: { "\(Int($0 * 100))%" })
            }
            }
            }
            Toggle(tr("Overlay sound on", "오버레이 소리 켜기"), isOn: $soundOn)
            if soundOn { slider(tr("Volume", "볼륨"), value: $volume, range: 0...2, format: { "\(Int($0 * 100))%" }) }
            HStack {
                Button(tr("Reset", "초기화"), role: .destructive) { style = .default; endPose = false; soundOn = true; volume = 1; push() }.buttonStyle(.bordered)
                Spacer()
                Button(tr("Cancel", "취소")) { cancel(); dismiss() }.buttonStyle(.bordered)
                Button(tr("Done", "완료")) { push(); done(); dismiss() }.buttonStyle(.borderedProminent).accessibilityIdentifier("applyOverlay")
            }
        }
        .padding(22)
        .onChange(of: soundOn) { _, _ in push() }
    }

    /// Changes show on the preview as they are made (sliders when the finger lifts).
    private func push() {
        style.cropRight = min(style.cropRight, OverlayStyle.maxCrop - style.cropLeft)
        style.cropBottom = min(style.cropBottom, OverlayStyle.maxCrop - style.cropTop)
        if var frames = style.keyframes {
            let time = endPose ? overlay.end.seconds : overlay.start.seconds
            frames.removeAll { abs($0.time - time) < 0.00001 }
            frames.append(.init(time: time, style: style))
            style.setMotion(frames)
        }
        apply(style, !soundOn, volume)
    }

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
    private var dismiss = BKDismiss()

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
    /// The words and the look are edited apart (owner, after build 85): typing gets a small sheet that leaves the preview
    /// in view, and the look has its own sheet. The position is not here: the subtitle is dragged on the preview.
    enum Part { case text, style }
    var part: Part = .text
    @State private var text: String
    @State private var style: SubtitleStyle
    let apply: (String, SubtitleStyle) -> Void
    var saveDefault: ((SubtitleStyle) -> Void)? = nil
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    /// Splits the subtitle at the typing cursor (a character index), after the sheet has closed with what was typed.
    var splitAt: ((Int) -> Void)? = nil
    private var dismiss = BKDismiss()
    @FocusState private var editing: Bool
    @State private var cursor: TextSelection?
    /// The words of a subtitle that was never typed into (`EditorModel.newSubtitleText`): the field starts empty instead,
    /// and closing it with nothing typed keeps them, so the subtitle never ends up blank.
    private let untyped: String?

    init(part: Part = .text, text: String, style: SubtitleStyle, apply: @escaping (String, SubtitleStyle) -> Void, saveDefault: ((SubtitleStyle) -> Void)? = nil,
         cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}, splitAt: ((Int) -> Void)? = nil) {
        self.part = part
        // a new subtitle opens empty: its words would otherwise be mixed into what is typed, the cursor inside them.
        // (No starting cursor is set: a `TextSelection` index made from another string than the field's traps in
        // `cursorIndex`, seen 2026-11-29.)
        let fresh = text == EditorModel.newSubtitleText
        untyped = fresh ? text : nil
        _text = State(initialValue: fresh ? "" : text); _style = State(initialValue: style)
        self.apply = apply; self.saveDefault = saveDefault; self.cancel = cancel; self.done = done; self.splitAt = splitAt
    }

    private static let fonts: [String] = UIFont.familyNames.sorted()

    var body: some View {
        VStack(spacing: 0) {
            BKSheetBar(title: part == .text ? tr("Subtitle", "자막") : tr("Subtitle style", "자막 스타일"),
                       doneID: "applySubtitle",
                       onCancel: { cancel(); dismiss() },
                       onDone: { push(); done(); dismiss() })
            ScrollView {
                VStack(spacing: BKSpacing.md) {
                  if part == .text {
                    BKStageField(placeholder: tr("Enter subtitle", "자막 입력"),
                                 text: $text, focus: $editing,
                                 accessibilityID: "subtitleText", selection: $cursor)
                    HStack(spacing: BKSpacing.md) {
                        Button { breakLine() } label: {
                            BKStagePill(title: tr("Line break", "줄바꿈"), systemImage: "return")
                        }
                        .tint(BKColor.onMedia)
                        .accessibilityIdentifier("subtitleLineBreak")
                        if let splitAt {
                            // FINALiER's split from the input: the words at the cursor, the time at the same fraction
                            let at = cursorIndex(cursor, in: text)
                            Button {
                                guard let at else { return }
                                push(); done(); dismiss(); splitAt(at)
                            } label: {
                                BKStagePill(title: tr("Split at cursor", "커서에서 나누기"), systemImage: "scissors")
                            }
                            .tint(BKColor.onMedia)
                            .disabled(at == nil || at == 0 || at == text.count)
                            .accessibilityIdentifier("subtitleSplitAtCursor")
                        }
                        Spacer()
                    }
                  } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(0..<20, id: \.self) { n in
                                let color = ["FFFFFF", "FFDB52", "7BEEFC", "FF97B3", "AFF3AC"][n % 5]
                                Button {
                                    style.background = n < 10
                                    style.bold = n % 10 >= 5
                                    style.outline = n >= 10 ? 0.09 : 0
                                    style.size = n % 10 >= 5 ? 0.06 : 0.045
                                    style.color = SubtitleStyle.normalizedColor(color)
                                    push()
                                } label: {
                                    Text(tr("Sample", "자막")).bold(n % 10 >= 5)
                                        .foregroundStyle([Color.white,.yellow,.cyan,.pink,.green][n % 5])
                                        .padding(10).background(n < 10 ? Color.black : Color.gray.opacity(0.3), in: Capsule())
                                }
                            }
                        }
                    }
                    BKSliderRow(value: $style.size, range: SubtitleStyle.sizeRange,
                                leadingImage: "textformat.size.smaller",
                                trailingImage: "textformat.size.larger",
                                accessibilityLabel: tr("Size", "크기"))
                    Toggle(tr("Highlight words in sequence", "단어 순서대로 강조"), isOn: Binding(
                        get: { style.wordHighlight == true }, set: { style.wordHighlight = $0 ? true : nil }))
                        .accessibilityIdentifier("highlightWords")
                    BKSliderRow(value: $style.shadow, range: 0...1, title: tr("Text shadow", "글자 그림자"))
                    ScrollView(.horizontal, showsIndicators: false) {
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
                    Text(tr("Drag the subtitle on the preview to move it; pinch to size it.", "위치는 미리보기에서 자막을 끌어 옮기고, 두 손가락으로 크기를 바꿉니다."))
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
                }
                .padding(.horizontal, BKSpacing.lg).padding(.bottom, BKSpacing.lg)
            }
        }
        .background(BKColor.stage.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // the preview shows the text and look as they change
        .onChange(of: text) { _, _ in push() }
        .onChange(of: style) { _, _ in push() }
        .analyticsScreen(.textEditor, back: .editor)
    }

    private func push() { apply(text.isEmpty ? (untyped ?? text) : text, style) }

    /// A line break at the typing cursor, with the cursor after it. It used to be added at the end with the cursor left
    /// where it was, so the next words went in front of it ("HelloWorld\n", 2026-11-29).
    private func breakLine() {
        let at = cursorIndex(cursor, in: text) ?? text.count
        text.insert("\n", at: text.index(text.startIndex, offsetBy: at))
        cursor = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: at + 1))
        editing = true
    }
}
