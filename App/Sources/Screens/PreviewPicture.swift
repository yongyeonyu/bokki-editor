import BOKKICore
import SwiftUI
import UIKit

/// Crop mode on the preview: the selected clip is shown whole, with a box to drag by its corners and sides (or move by
/// its middle), and a bar under the picture: turn 90°, mirror, fit/fill, reset, cancel and done.
struct PictureCropOverlay: View {
    let model: EditorModel
    /// The box as fractions cut away from each side of the shown picture.
    @State private var insets: PictureInsets?
    @State private var dragStart: PictureInsets?

    var body: some View {
        GeometryReader { geo in
            if model.pictureCropMode, let cut = model.targetCut, let canvas = model.canvasDisplaySize, let seen = model.displaySize(of: cut.clipID) {
                let adjust = model.targetClipAdjust
                let picture = adjust.quarterTurns % 2 == 0 ? seen : CGSize(width: seen.height, height: seen.width)
                let area = Self.canvasRect(canvas: canvas, area: geo.size)
                let rect = Self.pictureRect(picture: picture, in: area, fill: model.targetClipFills == true)
                let box = insets ?? model.cropBoxInsets
                let frame = CGRect(x: rect.minX + rect.width * box.left, y: rect.minY + rect.height * box.top,
                                   width: rect.width * (1 - box.left - box.right), height: rect.height * (1 - box.top - box.bottom))
                ZStack {
                    // everything outside the box is dimmed
                    Path { p in p.addRect(CGRect(origin: .zero, size: geo.size)); p.addRect(frame) }
                        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                    // rule of thirds inside the box
                    Path { p in
                        for k in 1...2 {
                            let x = frame.minX + frame.width * CGFloat(k) / 3, y = frame.minY + frame.height * CGFloat(k) / 3
                            p.move(to: CGPoint(x: x, y: frame.minY)); p.addLine(to: CGPoint(x: x, y: frame.maxY))
                            p.move(to: CGPoint(x: frame.minX, y: y)); p.addLine(to: CGPoint(x: frame.maxX, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.4), lineWidth: 0.7).allowsHitTesting(false)
                    Rectangle().strokeBorder(Color.white, lineWidth: 2)
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                        .position(x: frame.midX, y: frame.midY)
                        .gesture(drag(rect: rect, box: box, handle: (0, 0)))
                    ForEach(Self.handles.indices, id: \.self) { i in
                        let h = Self.handles[i]
                        let point = CGPoint(x: frame.midX + CGFloat(h.0) * frame.width / 2, y: frame.midY + CGFloat(h.1) * frame.height / 2)
                        corner(h)
                            .frame(width: 40, height: 40).contentShape(Rectangle())
                            .position(point)
                            .highPriorityGesture(drag(rect: rect, box: box, handle: h))
                    }
                    VStack {
                        Spacer()
                        bar(box: box)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("cropBox")
                .onChange(of: adjust.quarterTurns) { _, _ in insets = nil }
            }
        }
    }

    private static let handles: [(Int, Int)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]

    @ViewBuilder private func corner(_ h: (Int, Int)) -> some View {
        if h.0 != 0 && h.1 != 0 {
            // an L at each corner
            Path { p in
                let l: CGFloat = 16
                p.move(to: CGPoint(x: 20 - CGFloat(h.0) * 2, y: 20 + CGFloat(h.1) * (l - 2)))
                p.addLine(to: CGPoint(x: 20 - CGFloat(h.0) * 2, y: 20 - CGFloat(h.1) * 2))
                p.addLine(to: CGPoint(x: 20 + CGFloat(h.0) * (l - 2), y: 20 - CGFloat(h.1) * 2))
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .frame(width: 40, height: 40)
        } else {
            Capsule().fill(Color.white).frame(width: h.0 == 0 ? 22 : 5, height: h.0 == 0 ? 5 : 22)
        }
    }

    /// Moves one side, two sides (a corner) or the whole box (`handle` (0, 0)), keeping at least 10 % of each direction.
    private func drag(rect: CGRect, box: PictureInsets, handle: (Int, Int)) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if dragStart == nil { dragStart = box }
                guard let s = dragStart else { return }
                let dx = Double(v.translation.width / max(rect.width, 1)), dy = Double(v.translation.height / max(rect.height, 1))
                var n = s
                let keep = 0.1
                if handle == (0, 0) {
                    let mx = min(max(dx, -s.left), s.right), my = min(max(dy, -s.top), s.bottom)
                    n = PictureInsets(left: s.left + mx, top: s.top + my, right: s.right - mx, bottom: s.bottom - my)
                } else {
                    if handle.0 == -1 { n.left = min(max(s.left + dx, 0), 1 - s.right - keep) }
                    if handle.0 == 1 { n.right = min(max(s.right - dx, 0), 1 - s.left - keep) }
                    if handle.1 == -1 { n.top = min(max(s.top + dy, 0), 1 - s.bottom - keep) }
                    if handle.1 == 1 { n.bottom = min(max(s.bottom - dy, 0), 1 - s.top - keep) }
                }
                insets = n
            }
            .onEnded { _ in dragStart = nil }
    }

    private func bar(box: PictureInsets) -> some View {
        HStack(spacing: 4) {
            barButton("xmark", tr("Cancel", "취소"), id: "cropCancel") { insets = nil; model.endCrop(insets: nil, keep: false) }
            Spacer(minLength: 0)
            barButton("rotate.right", tr("Turn", "90° 회전"), id: "turnRight") { insets = nil; model.cropTurn() }
            barButton("arrow.left.and.right.righttriangle.left.righttriangle.right", tr("Mirror", "좌우 반전"), id: "mirror") { model.cropMirror() }
            if model.targetClipFills != nil {
                barButton(model.targetClipFills == true ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          model.targetClipFills == true ? tr("Fit", "맞춤") : tr("Fill", "채우기"), id: "fitFill") { model.toggleTargetClipFill() }
            }
            barButton("arrow.counterclockwise", tr("Reset", "초기화"), id: "resetPicture") { insets = PictureInsets(); model.resetPicture() }
            Spacer(minLength: 0)
            barButton("checkmark", tr("Done", "완료"), id: "cropDone") { model.endCrop(insets: insets ?? box, keep: true); insets = nil }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 10).padding(.bottom, 8)
        .environment(\.colorScheme, .dark)
    }

    private func barButton(_ symbol: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 9))
            }
            .foregroundStyle(.white)
            .frame(minWidth: 44, minHeight: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    static func canvasRect(canvas: CGSize, area: CGSize) -> CGRect {
        let fit = min(area.width / max(canvas.width, 1), area.height / max(canvas.height, 1))
        let w = canvas.width * fit, h = canvas.height * fit
        return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
    }

    static func pictureRect(picture: CGSize, in area: CGRect, fill: Bool) -> CGRect {
        let sx = area.width / max(picture.width, 1), sy = area.height / max(picture.height, 1)
        let s = fill ? max(sx, sy) : min(sx, sy)
        let w = picture.width * s, h = picture.height * s
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }
}

/// Keep a single UIKit surface across player replacements. One-finger pans
/// and two-finger gestures share a single undo session until all fingers lift.
private struct FrameTouchSurface: UIViewRepresentable {
    let changed: (CGSize, CGFloat, CGFloat) -> Void
    let ended: (Bool) -> Void

    func makeUIView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        surface.isAccessibilityElement = true
        surface.accessibilityLabel = tr("Move, pinch or rotate", "이동, 확대 또는 회전")
        surface.accessibilityIdentifier = "framePreview"
        return surface
    }
    func updateUIView(_ view: Surface, context: Context) {
        view.changed = changed
        view.ended = ended
    }

    final class Surface: UIView {
        var changed: ((CGSize, CGFloat, CGFloat) -> Void)?
        var ended: ((Bool) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            let input = PictureInput(target: nil, action: nil)
            input.cancelsTouchesInView = false
            input.delaysTouchesEnded = false
            addGestureRecognizer(input)
        }
        required init?(coder: NSCoder) { nil }
    }

    /// Track the original contacts, including their final coordinates if iOS
    /// coalesced move events. Never let the sheet's pan cancel a picture edit.
    final class PictureInput: UIGestureRecognizer {
        private var fingers: [UITouch] = []
        private var origin = CGPoint.zero
        private var vector = CGVector.zero
        private var movement = CGSize.zero
        private var turned = false
        private enum Intent { case resize, rotate }
        private var intent: Intent?
        private var changed = false
        private var completed = false

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let view else { return }
            for touch in touches where fingers.count < 2 {
                fingers.append(touch)
                if fingers.count == 1 {
                    origin = touch.location(in: view)
                } else {
                    let a = fingers[0].location(in: view), b = touch.location(in: view)
                    vector = CGVector(dx: b.x - a.x, dy: b.y - a.y)
                    // Fingertips starting almost together have no reliable
                    // direction. Treat opening them as a pinch, never a twist.
                    if hypot(vector.dx, vector.dy) < 20 { intent = .resize }
                    turned = true
                }
            }
        }

        private func update() {
            guard let surface = view as? Surface, let first = fingers.first else { return }
            let a = first.location(in: surface)
            var scale: CGFloat = 1, angle: CGFloat = 0
            if turned {
                guard fingers.count == 2 else { return }
                let b = fingers[1].location(in: surface)
                let initialLength = hypot(vector.dx, vector.dy)
                let length = max(14, initialLength)
                let distance = hypot(b.x - a.x, b.y - a.y)
                if initialLength < 14 && !changed && distance <= 14 { return }
                scale = distance / length
                angle = (atan2(b.y - a.y, b.x - a.x) - atan2(vector.dy, vector.dx)) * 180 / .pi
                // Compare radial and tangential motion in equivalent units.
                // Once the fingers establish intent, keep the other axis fixed
                // until lift, even if the drag reverses or passes through zero.
                angle = angle.remainder(dividingBy: 360)
                if intent == nil {
                    let radial = abs(log(max(0.001, scale)))
                    let turn = abs(angle) * .pi / 180
                    guard max(radial, turn) >= (length < 30 ? 0.13 : 0.045) else { return }
                    intent = radial >= turn ? .resize : .rotate
                }
                if intent == .resize { angle = 0 } else { scale = 1 }
            } else {
                movement = CGSize(width: a.x - origin.x, height: a.y - origin.y)
                guard changed || hypot(movement.width, movement.height) > 3 else { return }
            }
            changed = true
            surface.changed?(movement, scale, angle)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { update() }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            update()
            fingers.removeAll { touches.contains($0) }
            if fingers.isEmpty {
                completed = true
                state = .failed
            }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func reset() {
            if changed { (view as? Surface)?.ended?(completed) }
            completed = false
            fingers.removeAll()
            movement = .zero
            changed = false
            turned = false
            intent = nil
            super.reset()
        }
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}

struct PictureGestures: View {
    let model: EditorModel
    let cutID: UUID
    let initial: ClipAdjust
    var onDraft: ((ClipAdjust) -> Void)?
    @State private var base: ClipAdjust?
    @State private var latest: ClipAdjust?
    @State private var lastUpdate = Date.distantPast
    @State private var direct = false

    var body: some View {
        GeometryReader { geo in
            let box = PictureCropOverlay.canvasRect(canvas: model.canvasDisplaySize ?? geo.size, area: geo.size)
            FrameTouchSurface(changed: { movement, zoom, degrees in
                guard model.targetCut?.id == cutID else { return }
                var next = base ?? initial
                if base == nil {
                    base = initial
                    if onDraft == nil {
                        model.beginSheetEdit()
                        direct = model.canDragFrameDirectly
                    }
                }
                next.offsetX = min(1, max(-1, next.offsetX + movement.width / max(1, box.width)))
                next.offsetY = min(1, max(-1, next.offsetY + movement.height / max(1, box.height)))
                next.zoom = min(4, max(0.1, next.zoom * zoom))
                if degrees != 0 {
                    let angle = (next.angle + degrees).remainder(dividingBy: 360)
                    let near = (angle / 90).rounded() * 90
                    next.angle = abs(near - angle) < 3 ? near : angle
                }
                latest = next
                if let onDraft { onDraft(next) }
                else if direct { model.gestureFrame = (cutID, next) }
                else if Date().timeIntervalSince(lastUpdate) >= 0.09 {
                    lastUpdate = Date()
                    model.liveSetClipAdjust(next)
                }
            }, ended: finish)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .overlay {
                Rectangle().stroke(.white.opacity(0.35), lineWidth: 1)
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
            }
            .onDisappear { finish(false) }
            .overlay(alignment: .top) {
                if let latest {
                    Text(String(format: "%.0f°  ·  %.0f%%", latest.angle, latest.zoom * 100))
                        .font(.caption.monospacedDigit()).padding(6)
                        .background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func finish(_ completed: Bool) {
        guard let original = base else { return }
        let keep = completed && model.targetCut?.id == cutID
        if let onDraft {
            if !keep { onDraft(original) }
        } else {
            if keep, let latest, latest != model.targetClipAdjust {
                model.liveEdit(rebuild: !direct || !model.layerFraming) {
                    $0.setFrame(cutID: cutID, adjust: latest)
                }
            }
            model.gestureFrame = nil
            direct = false
            model.endSheetEdit(keep: keep)
        }
        base = nil; latest = nil
    }
}

/// The same canvas as the export. Commit slider changes in batches to avoid rebuilding
/// the composition for every touch sample.
struct FrameControls: View {
    let model: EditorModel
    let cutID: UUID
    @State private var scope = EditProject.FrameScope.cut
    @State var draft: ClipAdjust
    @State var fill: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var pending: Task<Void, Never>?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var rangePicker: some View {
        Picker(tr("Apply to", "적용 범위"), selection: $scope) {
            Text(tr("This cut", "이 컷만")).tag(EditProject.FrameScope.cut)
            Text(tr("Same source", "같은 원본")).tag(EditProject.FrameScope.source)
            Text(tr("All cuts", "전체 컷")).tag(EditProject.FrameScope.project)
        }
    }

    private var scopeDescription: String {
        let cuts = model.project.cuts
        let source = cuts.first { $0.id == cutID }?.clipID
        let targets = cuts.filter { scope == .project || $0.clipID == source }
        let removed = targets.filter(\.isDeleted).count
        if removed > 0 {
            return tr("Applies to \(targets.count) cuts, including \(removed) removed.",
                      "지운 장면 \(removed)개를 포함해 총 \(targets.count)개 컷에 적용해요.")
        }
        if targets.count == 1 { return tr("Applies to one cut.", "한 컷에만 적용해요.") }
        return tr("Applies to \(targets.count) cuts.", "총 \(targets.count)개 컷에 적용해요.")
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                let wide = area.size.width >= 580 && area.size.width > area.size.height
                let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
                let width = wide ? floor(area.size.width * 0.48) : area.size.width
                layout {
                    ZStack {
                        Color.black
                        EditorPlayer(model: model).allowsHitTesting(false)
                        PictureGestures(model: model, cutID: cutID, initial: draft) { value in
                            draft = value
                            schedule()
                        }
                    }
                    .frame(width: width, height: wide ? area.size.height : min(320, area.size.height * 0.39))
                    controls(width: wide ? area.size.width - width : area.size.width)
                }
            }
            .navigationTitle(tr("Frame", "화면 조정"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "취소")) { pending?.cancel(); model.endSheetEdit(keep: false); dismiss() }
                        .accessibilityIdentifier("frameCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "완료")) { apply(scope); model.endSheetEdit(keep: true); dismiss() }
                        .accessibilityIdentifier("frameDone")
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            model.beginSheetEdit()
            AppOrientationController.shared.allowLandscape()
        }
        .onDisappear {
            pending?.cancel()
            AppOrientationController.shared.restorePortrait()
        }
    }

    private func controls(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            if typeSize.isAccessibilitySize || width < 355 {
                rangePicker.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                rangePicker.pickerStyle(.segmented).padding(.horizontal)
            }
            ScrollView {
                VStack(spacing: 16) {
                    if scope != .cut {
                        Text(scopeDescription).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("frameScopeSummary")
                    }
                    HStack {
                        preset(false)
                        preset(true)
                    }
                    HStack {
                        Button { draft = draft.turned(clockwise: true); apply() } label: {
                            Label(tr("Turn 90°", "90° 회전"), systemImage: "rotate.right")
                        }
                        Button { draft.isFlipped.toggle(); apply() } label: {
                            Label(tr("Mirror", "좌우 반전"), systemImage: "arrow.left.and.right")
                        }
                        .tint(draft.isFlipped ? Color.accentColor : Color.secondary)
                    }.buttonStyle(.bordered)
                    control(tr("Size", "크기"), \.zoom, 0.1...4)
                    control(tr("Left / right", "좌우 위치"), \.offsetX, -1...1)
                    control(tr("Up / down", "상하 위치"), \.offsetY, -1...1)
                    control(tr("Rotation", "회전"), \.angle, -180...180, degrees: true)
                    HStack {
                        Button(tr("Center", "가운데 정렬")) {
                            draft.offsetX = 0; draft.offsetY = 0; apply()
                        }
                        Spacer()
                        Button(tr("Reset", "초기화")) {
                            draft = ClipAdjust(); fill = false; apply()
                        }
                    }
                    Text(tr("Drag to move. Pinch or turn with two fingers. Done applies this frame to the selected cuts.",
                            "한 손가락으로 이동하고 두 손가락으로 크기와 각도를 조절하세요. 완료를 누르면 선택한 범위에 적용돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }
        }
        .frame(width: width)
    }

    private func preset(_ value: Bool) -> some View {
        Button {
            fill = value
            draft.zoom = 1; draft.offsetX = 0; draft.offsetY = 0; draft.angle = 0
            apply()
        } label: {
            Label(value ? tr("Fill", "채우기") : tr("Fit", "화면 맞춤"),
                  systemImage: value ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(fill == value ? Color.accentColor : Color.secondary)
        .accessibilityIdentifier(value ? "frameFill" : "frameFit")
    }

    private func control(_ title: String, _ key: WritableKeyPath<ClipAdjust, Double>,
                         _ range: ClosedRange<Double>, degrees: Bool = false) -> some View {
        let value = draft[keyPath: key]
        return VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(degrees ? "\(Int(value.rounded()))°" : "\(Int((value * 100).rounded()))%").monospacedDigit()
            }.font(.subheadline)
            Slider(value: Binding(get: { draft[keyPath: key] }, set: { number in
                draft[keyPath: key] = number
                schedule()
            }), in: range, step: degrees ? 1 : 0.01)
            .accessibilityLabel(title)
            .accessibilityValue(degrees ? "\(Int(value.rounded()))°" : "\(Int((value * 100).rounded()))%")
        }
    }

    private func schedule() {
        guard pending == nil else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            if !Task.isCancelled { apply() }
        }
    }

    private func apply(_ range: EditProject.FrameScope = .cut) {
        pending?.cancel(); pending = nil
        guard model.targetCut?.id == cutID else { return }
        let changeFit = model.targetClipFills != fill || range != .cut
        guard changeFit || draft != model.targetClipAdjust else { return }
        model.liveEdit {
            $0.setFrame(cutID: cutID, adjust: draft, fill: changeFit ? fill : nil, scope: range)
        }
    }
}
