import BOKKICore
import SwiftUI

// MARK: - Clip panel (speed, volume, fade)

/// The clip's settings as a low panel under the preview, like the phone editors: tabs for Speed, Volume and Fade.
/// Speed is either constant (a scale with quick picks) or a curve (presets, then points dragged up and down).
/// Every change shows at once; Cancel puts the clip back, Done keeps it (one undo step for the whole panel).
struct ClipPanel: View {
    enum Tab: String, CaseIterable, Identifiable { case speed, volume, fade; var id: String { rawValue } }
    enum SpeedMode { case constant, curve }

    let soundOnly: Bool
    let cut: Cut
    /// speed, curve (nil: constant), volume, muted, fade in, fade out
    let apply: (Double, [SpeedPoint]?, Double, Bool, Double, Double) -> Void
    var cancel: () -> Void = {}
    var done: () -> Void = {}
    private var dismiss = BKDismiss()

    @State private var tab: Tab = .speed
    @State private var mode: SpeedMode
    @State private var speed: Double
    @State private var curve: [SpeedPoint]
    @State private var preset: SpeedCurvePreset?
    @State private var volume: Double
    @State private var muted: Bool
    @State private var fadeIn: Double
    @State private var fadeOut: Double

    static let quickSpeeds: [Double] = [0.5, 1, 1.5, 2, 3, 4]

    init(cut: Cut, soundOnly: Bool = false, curve: [SpeedPoint]?, fadeIn: Double, fadeOut: Double,
         apply: @escaping (Double, [SpeedPoint]?, Double, Bool, Double, Double) -> Void,
         cancel: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.cut = cut
        self.soundOnly = soundOnly
        _tab = State(initialValue: soundOnly ? .volume : .speed)
        self.apply = apply
        self.cancel = cancel
        self.done = done
        _mode = State(initialValue: curve == nil ? .constant : .curve)
        _speed = State(initialValue: curve == nil ? cut.speed : 1)
        _curve = State(initialValue: curve ?? SpeedCurvePreset.montage.points)
        _preset = State(initialValue: curve.flatMap { c in SpeedCurvePreset.allCases.first { $0.points == c } })
        _volume = State(initialValue: cut.volume)
        _muted = State(initialValue: cut.isMuted)
        _fadeIn = State(initialValue: fadeIn)
        _fadeOut = State(initialValue: fadeOut)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().overlay(Color.white.opacity(0.08))
            Group {
                switch tab {
                case .speed: speedTab
                case .volume: volumeTab
                case .fade: fadeTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Button(tr("Cancel", "취소")) { cancel(); dismiss() }
                .foregroundStyle(.secondary)
            Spacer()
            Text(tr("Clip", "클립")).font(.headline)
            Spacer()
            Button(tr("Done", "완료")) { push(); done(); dismiss() }
                .fontWeight(.semibold).foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    private var tabBar: some View {
        HStack(spacing: 22) {
            ForEach(soundOnly ? [Tab.volume, .fade] : [.speed]) { t in
                Button { tab = t } label: {
                    VStack(spacing: 5) {
                        Text(title(t)).font(.subheadline.weight(tab == t ? .semibold : .regular))
                            .foregroundStyle(tab == t ? .primary : .secondary)
                        Capsule().fill(tab == t ? Color.white : .clear).frame(width: 18, height: 3)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
                .accessibilityIdentifier("clipTab-\(t.rawValue)")
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 4)
    }

    private func title(_ t: Tab) -> String {
        switch t { case .speed: tr("Speed", "속도"); case .volume: tr("Volume", "볼륨"); case .fade: tr("Fade", "페이드") }
    }

    // MARK: speed

    private var speedTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                modeButton(tr("Constant", "일정"), .constant, id: "speedPicker")
                modeButton(tr("Curve", "곡선"), .curve, id: "speedCurveMode")
            }
            .background(Color.white.opacity(0.08), in: Capsule())
            if mode == .constant { constantSpeed } else { curveSpeed }
            if mode == .curve || speed != 1 {
                Label(tr("This cut is re-encoded at the original quality settings. The rest stays an exact copy.",
                         "이 컷은 원본과 같은 화질 설정으로 재인코딩되고, 나머지는 그대로 복사됩니다."), systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func modeButton(_ title: String, _ value: SpeedMode, id: String) -> some View {
        Button {
            guard mode != value else { return }
            mode = value
            push()
        } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(mode == value ? Color.white.opacity(0.22) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var constantSpeed: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.label(speed)).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
            SpeedScale(speed: $speed) { push() }
                .frame(height: 46)
            HStack(spacing: 8) {
                ForEach(Self.quickSpeeds, id: \.self) { s in
                    Button(Self.label(s)) { speed = s; push() }
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(speed == s ? BKColor.brandFill : Color.white.opacity(0.1), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var curveSpeed: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(SpeedCurvePreset.allCases, id: \.self) { p in
                        Button { preset = p; curve = p.points; push() } label: {
                            VStack(spacing: 4) {
                                CurveThumbnail(points: p.points)
                                    .frame(width: 58, height: 38)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: BKRadius.md, style: .continuous).stroke(preset == p ? Color.accentColor : .clear, lineWidth: 2))
                                Text(p.title).font(.caption2).foregroundStyle(preset == p ? .primary : .secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("curvePreset-\(p.rawValue)")
                    }
                }
            }
            SpeedCurveEditor(points: $curve) { preset = SpeedCurvePreset.allCases.first { $0.points == curve }; push() }
                .frame(height: 150)
        }
    }

    // MARK: volume and fade

    private var volumeTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(tr("Mute this cut", "이 컷 음소거"), isOn: Binding(get: { muted }, set: { muted = $0; push() }))
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $volume, in: Cut.volumeRange, step: 0.05, onEditingChanged: { if !$0 { push() } })
                    .disabled(muted)
                Text(muted ? tr("Muted", "음소거") : "\(Int((volume * 100).rounded()))%")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            }
        }
    }

    private var fadeTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            fadeRow(tr("Fade in", "페이드 인"), value: $fadeIn)
            fadeRow(tr("Fade out", "페이드 아웃"), value: $fadeOut)
            Text(tr("Only the sound fades. The picture stays an exact copy.", "소리만 서서히 커지고 작아집니다. 영상은 그대로 복사됩니다."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(muted)
    }

    private func fadeRow(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: tr("%.1f s", "%.1f초"), value.wrappedValue)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: value, in: Cut.fadeRange, step: 0.1, onEditingChanged: { if !$0 { push() } })
        }
    }

    private func push() { apply(speed, mode == .curve ? curve : nil, volume, muted, fadeIn, fadeOut) }

    static func label(_ s: Double) -> String { s == s.rounded() ? "\(Int(s))×" : String(format: "%g×", (s * 100).rounded() / 100) }
}

/// A horizontal speed scale on a log axis (0.25× … 16×) that snaps to the usual steps. Lifting the finger commits.
struct SpeedScale: View {
    @Binding var speed: Double
    var commit: () -> Void
    static let steps: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16]
    static let labels: [Double] = [0.25, 0.5, 1, 2, 4, 8, 16]
    private static let lo = log2(0.25), hi = log2(16.0)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x: (Double) -> CGFloat = { s in CGFloat((log2(s) - Self.lo) / (Self.hi - Self.lo)) * (w - 16) + 8 }
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.white.opacity(0.15)).frame(width: w - 16, height: 4).offset(x: 8, y: 12)
                Capsule().fill(Color.accentColor).frame(width: max(0, x(speed) - 8), height: 4).offset(x: 8, y: 12)
                ForEach(Self.labels, id: \.self) { s in
                    Text(ClipPanel.label(s)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize().position(x: x(s), y: 36)
                }
                Circle().fill(.white).frame(width: 22, height: 22).shadow(radius: 2).position(x: x(speed), y: 14)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let f = Double((v.location.x - 8) / max(w - 16, 1))
                    let raw = exp2(Self.lo + min(max(f, 0), 1) * (Self.hi - Self.lo))
                    let snapped = Self.steps.min { abs(log2($0) - log2(raw)) < abs(log2($1) - log2(raw)) } ?? 1
                    if snapped != speed { speed = snapped; UISelectionFeedbackGenerator().selectionChanged() }
                }
                .onEnded { _ in commit() })
            .accessibilityElement()
            .accessibilityLabel(tr("Speed", "속도"))
            .accessibilityValue(ClipPanel.label(speed))
            .accessibilityAdjustableAction { dir in
                guard let i = Self.steps.firstIndex(of: speed) else { return }
                speed = Self.steps[min(max(i + (dir == .increment ? 1 : -1), 0), Self.steps.count - 1)]
                commit()
            }
        }
    }
}

/// The vertical axis of the curve editor and thumbnails: log speed from 0.25× (bottom) to 16× (top), 1× a third up.
enum CurveAxis {
    static let lo = log2(0.25), hi = log2(16.0)
    static func y(_ speed: Double, height: CGFloat) -> CGFloat { height * CGFloat(1 - (log2(speed) - lo) / (hi - lo)) }
    static func speed(y: CGFloat, height: CGFloat) -> Double {
        let f = 1 - Double(min(max(y / max(height, 1), 0), 1))
        return exp2(lo + f * (hi - lo))
    }
    static func path(_ points: [SpeedPoint], in size: CGSize, inset: CGFloat) -> Path {
        Path { p in
            let w = size.width - inset * 2, h = size.height - inset * 2
            for k in 0...60 {
                let f = Double(k) / 60
                let pt = CGPoint(x: inset + CGFloat(f) * w, y: inset + y(SpeedCurve.value(points, at: f), height: h))
                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
    }
}

/// A preset's shape, small.
struct CurveThumbnail: View {
    let points: [SpeedPoint]
    var body: some View {
        Canvas { ctx, size in
            ctx.stroke(CurveAxis.path(points, in: size, inset: 5), with: .color(.orange), lineWidth: 1.8)
        }
    }
}

/// The curve with its points: drag a point up (faster) or down (slower), the middle ones also sideways between their
/// neighbours; tap the curve to add a point there; a selected middle point can be removed.
struct SpeedCurveEditor: View {
    @Binding var points: [SpeedPoint]
    var commit: () -> Void
    @State private var selected: Int?
    @State private var dragging: Int?
    private let inset: CGFloat = 12

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let size = geo.size
                let w = size.width - inset * 2, h = size.height - inset * 2
                let pos: (SpeedPoint) -> CGPoint = { p in CGPoint(x: inset + CGFloat(p.position) * w, y: inset + CurveAxis.y(p.speed, height: h)) }
                ZStack {
                    Canvas { ctx, _ in
                        // 1x line and the speed marks
                        for s in [0.5, 1, 2, 4, 8] {
                            let y = inset + CurveAxis.y(s, height: h)
                            ctx.stroke(Path { p in p.move(to: CGPoint(x: inset, y: y)); p.addLine(to: CGPoint(x: size.width - inset, y: y)) },
                                       with: .color(.white.opacity(s == 1 ? 0.35 : 0.1)), style: StrokeStyle(lineWidth: 1, dash: s == 1 ? [4, 3] : []))
                            ctx.draw(Text(ClipPanel.label(s)).font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: inset + 2, y: y - 7), anchor: .leading)
                        }
                        // the area under the curve and the curve
                        var fill = CurveAxis.path(points, in: size, inset: inset)
                        fill.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
                        fill.addLine(to: CGPoint(x: inset, y: size.height - inset))
                        fill.closeSubpath()
                        ctx.fill(fill, with: .linearGradient(Gradient(colors: [.orange.opacity(0.35), .orange.opacity(0.03)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                        ctx.stroke(CurveAxis.path(points, in: size, inset: inset), with: .color(.orange), lineWidth: 2.5)
                    }
                    ForEach(points.indices, id: \.self) { i in
                        let isOn = selected == i || dragging == i
                        Circle()
                            .fill(isOn ? Color.white : Color.orange)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .frame(width: isOn ? 20 : 16, height: isOn ? 20 : 16)
                            .position(pos(points[i]))
                            .accessibilityHidden(true)
                    }
                    if let i = dragging ?? selected, points.indices.contains(i) {
                        Text(ClipPanel.label((points[i].speed * 10).rounded() / 10))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .position(x: min(max(pos(points[i]).x, 30), size.width - 30), y: max(pos(points[i]).y - 22, 10))
                    }
                }
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragging == nil {
                            // the nearest point within reach, else a new point on the curve where the finger is
                            let near = points.indices.min { hypot(pos(points[$0]).x - v.startLocation.x, pos(points[$0]).y - v.startLocation.y) < hypot(pos(points[$1]).x - v.startLocation.x, pos(points[$1]).y - v.startLocation.y) }
                            if let near, hypot(pos(points[near]).x - v.startLocation.x, pos(points[near]).y - v.startLocation.y) < 28 {
                                dragging = near
                            } else {
                                let f = Double(min(max((v.startLocation.x - inset) / max(w, 1), 0.02), 0.98))
                                points.append(SpeedPoint(f, SpeedCurve.value(points, at: f)))
                                points.sort { $0.position < $1.position }
                                dragging = points.firstIndex { $0.position == f }
                            }
                            selected = dragging
                        }
                        guard let i = dragging else { return }
                        var p = points[i]
                        p.speed = SpeedCurve.clamp(CurveAxis.speed(y: v.location.y - inset, height: h))
                        if i > 0, i < points.count - 1 {
                            let f = Double((v.location.x - inset) / max(w, 1))
                            p.position = min(max(f, points[i - 1].position + 0.04), points[i + 1].position - 0.04)
                        }
                        points[i] = p
                    }
                    .onEnded { _ in dragging = nil; commit() })
            }
            HStack {
                Text(tr("Drag the points. Tap the curve to add one.", "점을 끌어 조절하고, 곡선을 누르면 점이 생겨요."))
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let i = selected, i > 0, i < points.count - 1 {
                    Button(tr("Remove point", "점 삭제"), role: .destructive) {
                        points.remove(at: i); selected = nil; commit()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speedCurveEditor")
    }
}
