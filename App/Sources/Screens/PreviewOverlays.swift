import BOKKICore
import CoreMedia
import SwiftUI

/// These images have no motion or sound. Display them on the same canvas as their handles.
/// Mixed video layers and images extending past the base stay in the video composition.
struct StillLayers: View {
    let model: EditorModel
    var body: some View {
        if model.drawsStillLayers, let canvas = model.canvasDisplaySize {
            GeometryReader { area in
                ForEach(model.project.overlayList.sorted { $0.lane < $1.lane }) { layer in
                    if model.time >= layer.timelineStart.cmTime, model.time < layer.timelineEnd,
                       let image = model.stillPictures[layer.clipID], let size = model.displaySize(of: layer.clipID) {
                        let layout = OverlayHandles.Layout(canvas: canvas, picture: size, area: area.size)
                        let style = layer.style.evaluated(at: layer.start.seconds + (model.time - layer.timelineStart.cmTime).seconds)
                        let frame = layout.frame(for: style)
                        let clipped = CGRect(x: frame.minX + frame.width * style.cropLeft,
                                             y: frame.minY + frame.height * style.cropTop,
                                             width: frame.width * (1 - style.cropLeft - style.cropRight),
                                             height: frame.height * (1 - style.cropTop - style.cropBottom))
                            .intersection(layout.canvasRect)
                        if !clipped.isEmpty {
                            Image(uiImage: image).resizable()
                                .frame(width: frame.width, height: frame.height)
                                .position(x: frame.midX, y: frame.midY)
                                .mask(Rectangle().frame(width: clipped.width, height: clipped.height)
                                    .position(x: clipped.midX, y: clipped.midY))
                                .opacity(style.opacity)
                                .accessibilityLabel(tr("Picture overlay", "화면 위 이미지"))
                                .accessibilityIdentifier("stillLayer")
                                #if DEBUG
                                .onAppear {
                                    // XCTest can sample the accessibility tree less frequently
                                    // than a short sticker is visible. Record actual view entry.
                                    if model.isPlaying && CommandLine.arguments.contains("-ui-test") {
                                        model.touchLogMark(String(format: "stillShown=%.3f", model.time.seconds))
                                    }
                                }
                                #endif
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The selected overlay's frame on the preview: drag the body to move it, pinch to resize, drag a corner handle to resize in proportion,
/// drag a side handle to stretch one way. The picture follows when the finger lifts (one undo step); while the finger is down the frame
/// shows where it will be.
struct OverlayHandles: View {
    let model: EditorModel
    @State private var live: OverlayStyle?
    @State private var dragStart: OverlayStyle?
    @State private var pinchStart: OverlayStyle?
    @State private var handleStart: (style: OverlayStyle, frame: CGRect)?
    /// True while a move is in progress: when the system cancels it, the preview goes back to the saved look.
    @GestureState private var moving = false
    @State private var guideX: CGFloat?
    @State private var guideY: CGFloat?

    private let handles: [(dx: Int, dy: Int)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]

    var body: some View {
        GeometryReader { geo in
            if let overlay = model.selectedOverlay, let canvas = model.canvasDisplaySize, let size = model.displaySize(of: overlay.clipID),
               model.time.seconds >= overlay.timelineStart.seconds - 0.001, model.time.seconds <= overlay.timelineEnd.seconds {
                let style = live ?? overlay.style.evaluated(at: overlay.start.seconds + (model.time - overlay.timelineStart.cmTime).seconds)
                let layout = Layout(canvas: canvas, picture: size, area: geo.size)
                let frame = layout.frame(for: style)
                ZStack {
                    if let guideX { Rectangle().fill(EditorInk.paper).frame(width: 1, height: layout.canvasRect.height).position(x: guideX, y: layout.canvasRect.midY) }
                    if let guideY { Rectangle().fill(EditorInk.paper).frame(width: layout.canvasRect.width, height: 1).position(x: layout.canvasRect.midX, y: guideY) }
                    Rectangle()
                        .strokeBorder(EditorInk.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(EditorInk.accent.opacity(0.08))
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                        .position(x: frame.midX, y: frame.midY)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("overlayArea"))
                                .updating($moving) { _, state, _ in state = true }
                                .onChanged { value in
                                    if dragStart == nil { dragStart = style; if model.isPlaying { model.pause() } }
                                    let base = dragStart ?? style
                                    // the move keeps the size a pinch may have set (live), and changes only the position
                                    var next = live ?? base
                                    next.centerX = base.centerX + Double(value.translation.width / layout.canvasRect.width)
                                    next.centerY = base.centerY + Double(value.translation.height / layout.canvasRect.height)
                                    live = layout.snappedMove(next, guideX: &guideX, guideY: &guideY)
                                }
                                .onEnded { _ in
                                    if let live { model.applyOverlayStyle(live) }
                                    live = nil; dragStart = nil; guideX = nil; guideY = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    if pinchStart == nil { pinchStart = style; if model.isPlaying { model.pause() } }
                                    let base = pinchStart ?? style
                                    var next = live ?? base
                                    next.scale = base.scale * Double(value.magnification)
                                    live = next
                                }
                                .onEnded { _ in
                                    if let live { model.applyOverlayStyle(live) }
                                    live = nil; pinchStart = nil
                                }
                        )
                    // eight handles: corners keep the shape, sides stretch one way
                    ForEach(0..<handles.count, id: \.self) { index in
                        let h = handles[index]
                        let point = CGPoint(x: frame.midX + CGFloat(h.dx) * frame.width / 2, y: frame.midY + CGFloat(h.dy) * frame.height / 2)
                        Circle().fill(Color.white).overlay(Circle().stroke(EditorInk.accent, lineWidth: 2))
                            .frame(width: 14, height: 14)
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                            .position(point)
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("overlayArea"))
                                    .onChanged { value in
                                        if handleStart == nil { handleStart = (style, layout.frame(for: style)); if model.isPlaying { model.pause() } }
                                        guard let start = handleStart else { return }
                                        let startPoint = CGPoint(x: start.frame.midX + CGFloat(h.dx) * start.frame.width / 2, y: start.frame.midY + CGFloat(h.dy) * start.frame.height / 2)
                                        live = layout.resized(start.style, from: start.frame, handle: h, to: layout.snappedPoint(value.location, guideX: &guideX, guideY: &guideY), startPoint: startPoint)
                                    }
                                    .onEnded { _ in
                                        if let live { model.applyOverlayStyle(live) }
                                        live = nil; handleStart = nil; guideX = nil; guideY = nil
                                    }
                            )
                    }
                }
                .coordinateSpace(name: "overlayArea")
                .accessibilityIdentifier("overlayFrame")
                .onChange(of: moving) { _, active in
                    // a gesture the system cancelled never reaches onEnded: drop the unsaved look
                    if !active && live != nil && dragStart != nil { live = nil; dragStart = nil; guideX = nil; guideY = nil }
                }
            }
        }
    }

    /// Where the canvas (the video's frame) sits in the preview and how the overlay's frame follows from its style.
    struct Layout {
        let canvas: CGSize, picture: CGSize, area: CGSize
        var fit: CGFloat { min(area.width / canvas.width, area.height / canvas.height) }
        var canvasRect: CGRect {
            let w = canvas.width * fit, h = canvas.height * fit
            return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
        }
        /// Preview points per pixel of the overlay's own picture at scale 1 (the picture fitted into the canvas).
        var perPixel: CGFloat { min(canvas.width / picture.width, canvas.height / picture.height) * fit }
        func frame(for style: OverlayStyle) -> CGRect {
            let w = picture.width * perPixel * CGFloat(style.scale * style.stretchX), h = picture.height * perPixel * CGFloat(style.scale * style.stretchY)
            let c = canvasRect
            return CGRect(x: c.minX + c.width * CGFloat(style.centerX) - w / 2, y: c.minY + c.height * CGFloat(style.centerY) - h / 2, width: w, height: h)
        }
        /// Sticks the frame's edges and middle to the canvas's edges and middle when they come within a few points.
        func snappedMove(_ style: OverlayStyle, guideX: inout CGFloat?, guideY: inout CGFloat?) -> OverlayStyle {
            let f = frame(for: style), c = canvasRect, reach: CGFloat = 8
            var result = style
            // a guide that is already held lets go only well outside its reach (no flicker at the line)
            let keep = SubtitleOverlay.releaseFactor
            func nearest(_ pairs: [(CGFloat, CGFloat)], held: CGFloat?) -> (CGFloat, CGFloat)? {
                var best: (CGFloat, CGFloat)?
                for pair in pairs {
                    let reachHere = held == pair.0 ? reach * keep : reach
                    guard abs(pair.0 - pair.1) <= reachHere else { continue }
                    if best == nil || abs(pair.0 - pair.1) < abs(best!.0 - best!.1) { best = pair }
                }
                return best
            }
            let xs = nearest([(c.minX, f.minX), (c.midX, f.midX), (c.maxX, f.maxX)], held: guideX)
            let ys = nearest([(c.minY, f.minY), (c.midY, f.midY), (c.maxY, f.maxY)], held: guideY)
            if let xs { result.centerX += Double((xs.0 - xs.1) / c.width) }
            if let ys { result.centerY += Double((ys.0 - ys.1) / c.height) }
            // one buzz when a guide is taken (not when it is kept, nor when one lets go)
            if (xs != nil && xs?.0 != guideX) || (ys != nil && ys?.0 != guideY) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            guideX = xs?.0; guideY = ys?.0
            return result
        }
        /// A dragged handle point sticks to the canvas's edges and middle lines.
        func snappedPoint(_ p: CGPoint, guideX: inout CGFloat?, guideY: inout CGFloat?) -> CGPoint {
            let c = canvasRect, reach: CGFloat = 8
            var q = p
            guideX = [c.minX, c.midX, c.maxX].first { abs($0 - p.x) <= reach }
            guideY = [c.minY, c.midY, c.maxY].first { abs($0 - p.y) <= reach }
            if let guideX { q.x = guideX }
            if let guideY { q.y = guideY }
            return q
        }
        func style(from frame: CGRect, base: OverlayStyle, stretchX: Double, stretchY: Double, scale: Double) -> OverlayStyle {
            let c = canvasRect
            var result = base
            result.scale = scale; result.centerX = Double((frame.midX - c.minX) / c.width); result.centerY = Double((frame.midY - c.minY) / c.height)
            result.stretchX = stretchX; result.stretchY = stretchY
            return result
        }
        /// A handle dragged to `point`: the opposite corner / side stays where it is. A corner keeps the picture's shape.
        func resized(_ base: OverlayStyle, from frame: CGRect, handle h: (dx: Int, dy: Int), to point: CGPoint, startPoint: CGPoint) -> OverlayStyle {
            let anchor = CGPoint(x: frame.midX - CGFloat(h.dx) * frame.width / 2, y: frame.midY - CGFloat(h.dy) * frame.height / 2)
            if h.dx != 0 && h.dy != 0 {
                let d0 = CGPoint(x: startPoint.x - anchor.x, y: startPoint.y - anchor.y), d = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                let f = max((d.x * d0.x + d.y * d0.y) / (d0.x * d0.x + d0.y * d0.y), 0.05)
                let scale = min(max(base.scale * Double(f), OverlayStyle.scaleRange.lowerBound), OverlayStyle.scaleRange.upperBound)
                let real = CGFloat(scale / base.scale)
                let w = frame.width * real, hgt = frame.height * real
                let box = CGRect(x: h.dx > 0 ? anchor.x : anchor.x - w, y: h.dy > 0 ? anchor.y : anchor.y - hgt, width: w, height: hgt)
                return style(from: box, base: base, stretchX: base.stretchX, stretchY: base.stretchY, scale: scale)
            }
            if h.dx != 0 {
                let width = max(abs(point.x - anchor.x), 12)
                let stretch = min(max(base.stretchX * Double(width / frame.width), OverlayStyle.stretchRange.lowerBound), OverlayStyle.stretchRange.upperBound)
                let w = frame.width * CGFloat(stretch / base.stretchX)
                let box = CGRect(x: h.dx > 0 ? anchor.x : anchor.x - w, y: frame.minY, width: w, height: frame.height)
                return style(from: box, base: base, stretchX: stretch, stretchY: base.stretchY, scale: base.scale)
            }
            let height = max(abs(point.y - anchor.y), 12)
            let stretch = min(max(base.stretchY * Double(height / frame.height), OverlayStyle.stretchRange.lowerBound), OverlayStyle.stretchRange.upperBound)
            let hh = frame.height * CGFloat(stretch / base.stretchY)
            let box = CGRect(x: frame.minX, y: h.dy > 0 ? anchor.y : anchor.y - hh, width: frame.width, height: hh)
            return style(from: box, base: base, stretchX: base.stretchX, stretchY: stretch, scale: base.scale)
        }
    }
}

/// The subtitle at the playhead, drawn as the style says (and, when it is the selected one, dragged to move it, pinched to size it,
/// sticking to the grid and the canvas's middle and edges).
struct SubtitleOverlay: View {
    let model: EditorModel
    @State private var live: SubtitleStyle?
    @State private var dragStart: SubtitleStyle?
    @State private var pinchStart: SubtitleStyle?
    /// True while a move is in progress (see OverlayHandles.moving).
    @GestureState private var moving = false
    @State private var guideX: CGFloat?
    @State private var guideY: CGFloat?

    var body: some View {
        GeometryReader { geo in
            if let cue = model.activeSubtitle, !cue.segment.isGap, !cue.segment.text.isEmpty, let canvas = model.canvasDisplaySize {
                let subtitle = cue.segment
                let style = live ?? model.subtitleStyle(for: subtitle)
                let fit = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                let width = canvas.width * fit, height = canvas.height * fit
                let rect = CGRect(x: (geo.size.width - width) / 2, y: (geo.size.height - height) / 2, width: width, height: height)
                let selected = model.selectedSubtitleID == subtitle.id
                let lines = model.gridLines
                ZStack {
                    if !lines.isEmpty { gridCanvas(in: rect, lines: lines) }
                    if let guideX { Rectangle().fill(EditorInk.paper).frame(width: 1, height: rect.height).position(x: guideX, y: rect.midY) }
                    if let guideY { Rectangle().fill(EditorInk.paper).frame(width: rect.width, height: 1).position(x: rect.midX, y: guideY) }
                    SubtitleText(text: subtitle.text, style: style, height: height, fraction: cue.fraction)
                        .frame(maxWidth: width * 0.92)
                        .fixedSize()
                        .overlay {
                            if selected { RoundedRectangle(cornerRadius: 4).strokeBorder(EditorInk.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).padding(-3) }
                        }
                        .position(x: rect.minX + rect.width * CGFloat(style.centerX), y: rect.minY + rect.height * CGFloat(style.centerY))
                        .allowsHitTesting(selected)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2)
                                .updating($moving) { _, state, _ in state = true }
                                .onChanged { value in
                                    guard selected else { return }
                                    if dragStart == nil { dragStart = model.subtitleStyle(for: subtitle); if model.isPlaying { model.pause() } }
                                    let base = dragStart ?? style
                                    var next = live ?? base
                                    next.centerX = min(max(base.centerX + Double(value.translation.width / rect.width), 0), 1)
                                    next.centerY = min(max(base.centerY + Double(value.translation.height / rect.height), 0), 1)
                                    live = snapped(next, rect: rect, lines: lines)
                                }
                                .onEnded { _ in
                                    if let live { model.applySubtitleStyle(live) }
                                    live = nil; dragStart = nil; guideX = nil; guideY = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    guard selected else { return }
                                    if pinchStart == nil { pinchStart = model.subtitleStyle(for: subtitle); if model.isPlaying { model.pause() } }
                                    let base = pinchStart ?? style
                                    var next = live ?? base
                                    next.size = min(max(base.size * Double(value.magnification), SubtitleStyle.sizeRange.lowerBound), SubtitleStyle.sizeRange.upperBound)
                                    live = next
                                }
                                .onEnded { _ in
                                    if let live { model.applySubtitleStyle(live) }
                                    live = nil; pinchStart = nil
                                }
                        )
                }
                .accessibilityIdentifier("subtitlePreview")
                .onChange(of: moving) { _, active in
                    if !active && live != nil && dragStart != nil { live = nil; dragStart = nil; guideX = nil; guideY = nil }
                }
            } else if let canvas = model.canvasDisplaySize, !model.gridLines.isEmpty {
                // the grid shows even without a subtitle under the playhead
                let fit = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                let width = canvas.width * fit, height = canvas.height * fit
                let rect = CGRect(x: (geo.size.width - width) / 2, y: (geo.size.height - height) / 2, width: width, height: height)
                gridCanvas(in: rect, lines: model.gridLines)
            }
        }
    }

    /// The grid lines over the picture rectangle, as fractions of its width and height.
    private func gridCanvas(in rect: CGRect, lines: [Double]) -> some View {
        Canvas { context, _ in
            for f in lines {
                let x = rect.minX + rect.width * CGFloat(f), y = rect.minY + rect.height * CGFloat(f)
                context.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
                context.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }, with: .color(.white.opacity(0.45)), lineWidth: 0.8)
            }
        }
        .allowsHitTesting(false)
    }

    /// A held guide lets go only this many times its reach away.
    static let releaseFactor: CGFloat = 1.6

    /// The centre sticks to the grid lines, the canvas's middle and its edges when it comes within a few points.
    private func snapped(_ style: SubtitleStyle, rect: CGRect, lines: [Double]) -> SubtitleStyle {
        let reach: CGFloat = 8
        let targets = Set(lines + [0, 0.5, 1]).sorted()
        var result = style
        let px = rect.minX + rect.width * CGFloat(style.centerX), py = rect.minY + rect.height * CGFloat(style.centerY)
        let sx = targets.map { (f: $0, x: rect.minX + rect.width * CGFloat($0)) }.filter { abs($0.x - px) <= ($0.x == guideX ? reach * Self.releaseFactor : reach) }.min { abs($0.x - px) < abs($1.x - px) }
        let sy = targets.map { (f: $0, y: rect.minY + rect.height * CGFloat($0)) }.filter { abs($0.y - py) <= ($0.y == guideY ? reach * Self.releaseFactor : reach) }.min { abs($0.y - py) < abs($1.y - py) }
        if let sx { result.centerX = sx.f }
        if let sy { result.centerY = sy.f }
        // one buzz when a guide is taken (not when it is kept, nor when one lets go)
        if (sx != nil && sx?.x != guideX) || (sy != nil && sy?.y != guideY) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        guideX = sx?.x; guideY = sy?.y
        return result
    }
}

/// The subtitle's text as its style draws it: the font (bold, a device family), the dark box, the black outline.
struct SubtitleText: View {
    let text: String
    let style: SubtitleStyle
    /// Height of the canvas in preview points (the letter size is a fraction of it).
    let height: CGFloat
    var fraction: Double = 0
    private var highlighted: Text {
        guard style.wordHighlight == true, fraction.isFinite else { return Text(text) }
        let words = CaptionWords.ranges(text)
        guard !words.isEmpty else { return Text(text) }
        let range = words[min(words.count - 1, Int(max(0, fraction) * Double(words.count)))]
        var string = AttributedString(text)
        if let r = Range(range, in: string) {
            string[r].foregroundColor = Color(red: 1, green: 0.82, blue: 0.2)
        }
        return Text(string)
    }

    var body: some View {
        let size = max(height * style.size, 8)
        let font: Font = style.font.map { Font.custom($0, size: size) } ?? .system(size: size)
        let weight: Font.Weight = style.bold ? .bold : .semibold
        let outline = CGFloat(style.outline) * size
        let rgb = style.rgb
        let color = Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        ZStack {
            if outline > 0 {
                // the outline: the same text in black, offset around the letters
                ForEach(0..<8, id: \.self) { k in
                    let angle = Double(k) * .pi / 4
                    Text(text).font(font).fontWeight(weight).italic(style.italic).multilineTextAlignment(.center).foregroundStyle(.black)
                        .offset(x: outline * CGFloat(cos(angle)), y: outline * CGFloat(sin(angle)))
                }
            }
            highlighted.font(font).fontWeight(weight).italic(style.italic).multilineTextAlignment(.center).foregroundStyle(color)
        }
        .shadow(color: .black.opacity(style.shadow), radius: style.shadow > 0 ? size * 0.12 : 0, y: size * 0.08)
        .padding(.horizontal, size * 0.5).padding(.vertical, size * 0.25)
        .background(style.background ? Color.black.opacity(0.6) : Color.clear, in: RoundedRectangle(cornerRadius: size * 0.25))
    }
}
