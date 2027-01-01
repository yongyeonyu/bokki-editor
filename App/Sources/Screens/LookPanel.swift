import BOKKICore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Filter (colour look) panel

/// Picks a colour look for the selected cut: a row of the looks drawn on the cut's own picture, how strong it is, and
/// whether every cut gets it. The picture at the top shows the choice before it is applied.
struct LookPanel: View {
    let current: CutLook?
    let allowLog: Bool
    /// A small still of the cut (nil while it loads, or when it cannot be read).
    let still: () async -> CGImage?
    let apply: (_ look: CutLook?, _ allCuts: Bool, _ sameSource: Bool) -> Void
    private var dismiss = BKDismiss()

    @State private var chosen: String?
    @State private var strength: Double
    @State private var scope = 0
    @State private var tab: Int
    @State private var original = false
    @State private var band = 0
    @State private var adjustments: [String: Double]
    @State private var inputLUT: String?
    @State private var importingInput = false
    @State private var duplicateTable = false
    @State private var confirmInput = false
    @State private var importing = false
    @State private var loading = false
    @State private var importError = false
    @State private var picture: CGImage?
    @State private var thumbnails: [String: CGImage] = [:]
    @State private var preview: CGImage?

    init(current: CutLook?, tab: Int, allowLog: Bool = true, still: @escaping () async -> CGImage?, apply: @escaping (CutLook?, Bool, Bool) -> Void) {
        self.allowLog = allowLog
        self.current = current; self.still = still; self.apply = apply
        _inputLUT = State(initialValue: current?.inputLUT)
        _tab = State(initialValue: tab)
        _adjustments = State(initialValue: current?.adjustments ?? [:])
        _chosen = State(initialValue: current?.id == "editor-neutral" ? nil : current?.id)
        _strength = State(initialValue: current?.intensity ?? 1)
    }

    private var look: CutLook? {
        let candidate = CutLook(id: chosen ?? "editor-neutral", intensity: chosen == nil ? 1 : strength, adjustments: adjustments, inputLUT: inputLUT)
        return chosen == nil && candidate.adjustments == nil && inputLUT == nil ? nil : candidate
    }

    private var previewKey: String { "\(look?.renderKey ?? "-")|\(strength.bitPattern)|\(picture == nil ? 0 : 1)" }

    private func slider(_ label: String, _ name: String, positive: Bool = false) -> some View {
        let value = Binding<Double>(get: { adjustments[name] ?? 0 }, set: { next in
            adjustments[name] = next == 0 ? nil : next
        })
        return VStack(spacing: 0) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))").monospacedDigit()
            }.font(.subheadline).accessibilityHidden(true)
            Slider(value: value, in: (positive ? 0.0 : -1.0)...1, step: 0.01)
                .accessibilityLabel(label).accessibilityIdentifier("grade-" + name)
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            slider(tr("Brightness", "밝기"), "light")
            slider(tr("Contrast", "대비"), "contrast")
            slider(tr("Saturation", "채도"), "saturation")
            slider(tr("Warmth", "색온도"), "warmth")
            slider(tr("Highlights", "하이라이트"), "highlights")
            slider(tr("Shadows", "그림자"), "shadows")
            slider(tr("Hue", "색상"), "hue")
            slider(tr("S-curve", "S 커브"), "curve")
            DisclosureGroup(tr("Tone curve", "밝기 곡선")) {
                ToneCurveEditor(values: $adjustments)
            }
            DisclosureGroup(tr("Color bands · HSL", "색상별 조정 · HSL")) {
                Picker(tr("Color band", "색상 범위"), selection: $band) {
                    Text(tr("Red", "빨강")).tag(0)
                    Text(tr("Yellow", "노랑")).tag(1)
                    Text(tr("Green", "초록")).tag(2)
                    Text(tr("Cyan", "청록")).tag(3)
                    Text(tr("Blue", "파랑")).tag(4)
                    Text(tr("Magenta", "자홍")).tag(5)
                }
                slider(tr("Hue", "색상"), "hslH" + String(band))
                slider(tr("Saturation", "채도"), "hslS" + String(band))
                slider(tr("Lightness", "명도"), "hslL" + String(band))
            }
            DisclosureGroup(tr("RGB curves", "RGB 커브")) {
                slider(tr("Red midtones", "빨강 중간톤"), "red")
                slider(tr("Green midtones", "초록 중간톤"), "green")
                slider(tr("Blue midtones", "파랑 중간톤"), "blue")
            }
            DisclosureGroup(tr("Effects", "효과")) {
                slider(tr("Blur", "블러"), "blur", positive: true)
                slider(tr("Glow", "글로우"), "glow", positive: true)
                slider(tr("Sepia", "세피아"), "film", positive: true)
                slider(tr("Pixelate frame", "전체 모자이크"), "mosaic", positive: true)
            }
            Button(tr("Reset adjustments", "보정 초기화")) { adjustments.removeAll() }
        }.padding(.horizontal, 16)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.08))
            bigPicture
            Picker(tr("Color", "색감"), selection: $tab) {
                Text(tr("Filter", "필터")).tag(0)
                Text(tr("Adjust", "색보정")).tag(1)
                Text(tr("Compare", "비교")).tag(2)
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if tab == 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            tile(id: nil, name: tr("None", "없음"))
                            ForEach(LookCatalog.all, id: \.id) { tile(id: $0.id, name: $0.name) }
                        }
                        .padding(.horizontal, 16)
                    }
                    .accessibilityIdentifier("lookStrip")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(tr("Strength", "강도")).font(.subheadline).foregroundStyle(.secondary)
                            Slider(value: $strength, in: min(0.001, current?.intensity ?? 1)...1, step: 0.001)
                                .accessibilityIdentifier("lookStrength")
                            Text(strength, format: .percent.precision(.fractionLength(0...2))).font(.subheadline.monospacedDigit()).frame(minWidth: 52, alignment: .trailing)
                        }
                        .disabled(chosen == nil).opacity(chosen == nil ? 0.4 : 1)
                        Button(tr("Import 3D LUT (.cube)", "3D LUT 가져오기 (.cube)")) { importingInput = false; importing = true }
                            .disabled(loading)
                        if inputLUT != nil {
                            Button(tr("Remove Log conversion", "Log 입력 변환 해제")) { inputLUT = nil }
                        } else if allowLog {
                            Button(tr("Camera Log → SDR", "카메라 Log → SDR")) { confirmInput = true }
                                .disabled(loading)
                                .confirmationDialog(tr("Only use the camera’s input LUT on unconverted Log footage.", "변환 전 Log 원본에만 해당 기종의 입력 LUT를 사용하세요."), isPresented: $confirmInput, titleVisibility: .visible) {
                                    Button(tr("Choose camera .cube", "기종별 .cube 선택")) { importingInput = true; importing = true }
                                }
                        }
                        if loading { ProgressView() }
                        if chosen?.hasPrefix("user-") == true { Text(tr("Imported LUT", "가져온 LUT")).font(.caption) }
                    }.padding(.horizontal, 16)
                    } else if tab == 1 {
                        controls
                    } else {
                        Toggle(tr("Show original", "보정 전 보기"), isOn: $original)
                            .accessibilityIdentifier("showOriginal").padding(.horizontal, 16)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(tr("Apply to", "적용 범위"), selection: $scope) {
                            Text(tr("This cut", "이 컷")).tag(0)
                            Text(tr("Same source", "같은 원본")).tag(1)
                            if inputLUT == nil { Text(tr("All kept cuts", "남긴 컷 전체")).tag(2) }
                        }.accessibilityIdentifier("lookAll")
                        Text(tr("A cut with a filter is re-encoded when you save (other cuts stay untouched copies). The original video is never changed.",
                                "필터를 쓴 컷은 저장할 때 다시 인코딩됩니다(다른 컷은 원본 그대로 복사). 원본 영상은 바뀌지 않습니다."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 12).padding(.bottom, 16)
            }
        }
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(loading)
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]) { result in
            guard let url = try? result.get() else { return }
            loading = true
            Task {
                defer { loading = false }
                do {
                    let existing = importingInput ? chosen : inputLUT
                    let table = try await Task.detached { () throws -> String? in
                        let id = try LookLibrary.importCube(from: url)
                        if let existing, let a = LookLibrary.look(id: existing),
                           let b = LookLibrary.look(id: id), a.rgba == b.rgba { return nil }
                        return id
                    }.value
                    guard let table else { duplicateTable = true; return }
                    if importingInput { inputLUT = table; scope = 0 }
                    else { chosen = table; strength = 1 }
                } catch { importError = true }
            }
        }
        .alert(tr("This LUT is already applied", "이미 사용 중인 LUT입니다"), isPresented: $duplicateTable) {
            Button(tr("OK", "확인")) {}
        }
        .alert(tr("Cannot load LUT", "LUT를 읽을 수 없어요"), isPresented: $importError) {
            Button(tr("OK", "확인")) {}
        } message: { Text(tr("Use a 2–65 point 3D cube with a 0–1 domain, up to 20 MB.", "0~1 범위, 2~65포인트의 20MB 이하 3D cube를 선택하세요.")) }
        .task {
            guard let image = await still() else { return }
            picture = image; preview = image
            // the small pictures, one look after another, off the main thread
            guard let small = Self.scaled(image, side: 220) else { return }
            for item in LookCatalog.all {
                if Task.isCancelled { return }
                let id = item.id
                let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let table = LookLibrary.look(id: id) else { return nil }
                    return LookGrader(look: table, intensity: 1).graded(small)
                }.value
                if let made { thumbnails[id] = made }
            }
        }
        .task(id: previewKey) {
            guard let picture else { return }
            guard let look else { preview = picture; return }
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let table = LookLibrary.look(id: look.id) else { return nil }
                let conversion = look.inputLUT.flatMap { LookLibrary.look(id: $0) }
                guard look.inputLUT == nil || conversion != nil else { return nil }
                return LookGrader(look: table, intensity: look.intensity, adjustments: look.adjustments, inputTable: conversion).graded(picture)
            }.value
            if !Task.isCancelled { preview = made ?? picture; importError = made == nil }
        }
    }

    private var header: some View {
        HStack {
            Button(tr("Cancel", "취소")) { dismiss() }.foregroundStyle(.secondary)
            Spacer()
            Text(tr("Color", "색감")).font(.headline)
            Spacer()
            Button(tr("Apply", "적용")) { apply(look, scope == 2, scope == 1); dismiss() }
                .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                .disabled(loading || importError)
                .accessibilityIdentifier("lookApply")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    private var bigPicture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous).fill(Color.black)
            if let preview = (tab == 2 && original ? picture : preview) {
                Image(decorative: preview, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
            } else {
                ProgressView()
            }
        }
        .frame(minHeight: 68, idealHeight: 156, maxHeight: 190)
        .padding(.horizontal, 16)
        .accessibilityElement()
        .accessibilityIdentifier("lookPreview")
        .accessibilityLabel(chosen.map(LookCatalog.name) ?? tr("No filter", "필터 없음"))
    }

    private func tile(id: String?, name: String) -> some View {
        let selected = chosen == id
        return Button { chosen = id } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).fill(Color.white.opacity(0.08))
                    if let image = id.flatMap({ thumbnails[$0] }) ?? (id == nil ? picture : nil) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).stroke(selected ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(name).font(.caption2).lineLimit(1).frame(width: 72)
                    .foregroundStyle(selected ? Color.accentColor : Color.white.opacity(0.85))
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id.map { "look-\($0)" } ?? "lookNone")
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// `image` drawn no larger than `side` on its longer edge.
    nonisolated private static func scaled(_ image: CGImage, side: CGFloat) -> CGImage? {
        let scale = min(1, side / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

private struct ToneCurveEditor: View {
    @Binding var values: [String: Double]
    @State private var selected = 50

    private func point(_ index: Int) -> Double {
        LookGrader.level(index, values)
    }

    private func move(_ index: Int, to y: Double) {
        let key = index % 25 == 0 ? "tone" + String(index / 25) : "knot" + String(index)
        let base = LookGrader.level(index, ["curve": values["curve"] ?? 0])
        let delta = (min(1, max(0, y)) - base)
        values[key] = abs(delta) < 0.00001 ? (index % 25 == 0 ? nil : 0.000001) : delta
    }

    var body: some View {
        VStack {
            Canvas { context, size in
                let w = size.width - 20, h = size.height - 20
                var path = Path()
                for index in LookGrader.knots(values) {
                    let p = CGPoint(x: 10 + w * CGFloat(index) / 100, y: 10 + h * (1 - point(index)))
                    if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    let dot = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                    context.fill(Path(ellipseIn: dot), with: .color(index == selected ? EditorInk.accent : .white))
                }
                context.stroke(path, with: .color(EditorInk.accent), lineWidth: 1.5)
            }
            .frame(height: 136)
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let x = (drag.startLocation.x - 10) / max(1, geo.size.width - 20)
                        selected = min(100, max(0, Int((x * 100).rounded())))
                        move(selected, to: 1 - (drag.location.y - 10) / max(1, geo.size.height - 20))
                    })
                }
            }
            .accessibilityHidden(true)
            let knots = LookGrader.knots(values)
            Picker(tr("Input", "입력"), selection: $selected) {
                ForEach(0...100, id: \.self) { index in
                    Text((knots.contains(index) ? "• " : "") + String(index) + "%").tag(index)
                }
            }.pickerStyle(.menu)
            if selected % 25 != 0 && values["knot\(selected)"] != nil {
                Button(tr("Remove point", "제어점 삭제")) { values["knot\(selected)"] = nil }
            }
            Slider(value: Binding(get: { point(selected) }, set: { move(selected, to: $0) }), in: 0...1, step: 0.01)
                .accessibilityLabel(tr("Output brightness", "출력 밝기"))
            Button(tr("Reset curve", "곡선 초기화")) {
                values = values.filter { !$0.key.hasPrefix("knot") }
                values["curve"] = nil
                for i in 0...4 { values["tone" + String(i)] = nil }
            }
        }
    }
}
