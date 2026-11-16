import BOKKICore
import SwiftUI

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
            if model.outputSpec != nil, model.targetClipFills != nil {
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

/// Two fingers on the preview turn and zoom the selected clip's picture (one undo step per gesture). A label shows the
/// angle and zoom while the fingers are down.
struct PictureTwoFingerGesture: ViewModifier {
    let model: EditorModel
    @State private var base: ClipAdjust?
    @State private var rotation: Angle = .zero
    @State private var magnification: CGFloat = 1

    private var active: Bool {
        model.selectedCutID != nil && model.selectedLayer == nil && !model.pictureCropMode && model.targetCut?.isDeleted == false
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                RotationGesture()
                    .simultaneously(with: MagnifyGesture())
                    .onChanged { value in
                        guard active else { return }
                        if base == nil { base = model.targetClipAdjust; model.pictureGestureBegan() }
                        rotation = value.first ?? rotation
                        magnification = value.second?.magnification ?? magnification
                        if let base { model.pictureGestureChanged(base: base, rotation: rotation.degrees, magnification: Double(magnification)) }
                    }
                    .onEnded { _ in
                        guard base != nil else { return }
                        base = nil; rotation = .zero; magnification = 1
                        model.pictureGestureEnded()
                    },
                including: active ? .all : .subviews
            )
            .overlay(alignment: .top) {
                if base != nil {
                    let a = model.targetClipAdjust
                    Text(String(format: "%.0f°  ·  %.0f%%", a.angle, a.zoom * 100))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(.top, 8)
                }
            }
    }
}
