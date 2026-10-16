import BOKKICore
import CoreMedia
import SwiftUI

/// One continuous strip of all cuts. The playhead stays in the middle; dragging moves the film under it.
/// Deleted cuts stay visible but dimmed. A waveform is drawn inside each cut.
struct TimelineView: View {
    let model: EditorModel
    static let stripHeight: CGFloat = 60

    @State private var dragStartTime: CMTime?
    @State private var zoomStart: Double?

    var body: some View {
        // Read everything the drawing needs here so any change re-renders the Canvas.
        let time = model.time
        let pps = model.pointsPerSecond
        let project = model.project
        let selected = model.selectedCutID
        let thumbnails = model.thumbnails
        let peaks = model.peaks

        GeometryReader { geo in
            ZStack {
                Canvas { context, size in
                    Self.draw(&context, size: size, time: time, pps: pps, project: project, selected: selected, thumbnails: thumbnails, peaks: peaks)
                }
                .frame(width: geo.size.width, height: Self.stripHeight)

                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: Self.stripHeight + 12)
                    .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 1.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartTime == nil { dragStartTime = model.time }
                        let delta = -Double(value.translation.width) / model.pointsPerSecond
                        model.scrub(to: dragStartTime! + CMTime(seconds: delta, preferredTimescale: 600))
                    }
                    .onEnded { _ in dragStartTime = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if zoomStart == nil { zoomStart = model.pointsPerSecond }
                        model.zoom(to: zoomStart! * Double(value.magnification))
                    }
                    .onEnded { _ in zoomStart = nil }
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { tap in
                    let offset = (Double(tap.location.x) - Double(geo.size.width) / 2) / model.pointsPerSecond
                    model.selectCut(atTimeline: model.time + CMTime(seconds: offset, preferredTimescale: 600))
                }
            )
        }
        .frame(height: Self.stripHeight + 12)
    }

    // MARK: - Drawing

    static func draw(
        _ context: inout GraphicsContext, size: CGSize, time: CMTime, pps: Double, project: EditProject,
        selected: UUID?, thumbnails: [UUID: ThumbnailSet], peaks: [UUID: [Float]]
    ) {
        let h = stripHeight
        let originY = (size.height - h) / 2
        let center = size.width / 2
        var cursor = CMTime.zero

        for cut in project.cuts {
            let startX = center + (cursor.seconds - time.seconds) * pps
            let width = cut.duration.seconds * pps
            cursor = cursor + cut.duration
            guard startX + width >= 0, startX <= size.width, width > 0.5 else { continue }
            guard let clip = project.clip(cut.clipID) else { continue }

            let rect = CGRect(x: startX, y: originY, width: width, height: h)
            let inner = rect.insetBy(dx: 0.75, dy: 0)
            let path = Path(roundedRect: inner, cornerRadius: 4)

            context.drawLayer { layer in
                layer.clip(to: path)
                layer.fill(Path(inner), with: .color(Color(.tertiarySystemFill)))
                drawThumbnails(&layer, cut: cut, clip: clip, rect: rect, pps: pps, canvasWidth: size.width, set: thumbnails[clip.id])
                drawWaveform(&layer, cut: cut, rect: rect, pps: pps, canvasWidth: size.width, peaks: peaks[clip.id])
                if cut.isDeleted {
                    layer.fill(Path(inner), with: .color(Color(.systemBackground).opacity(0.74)))
                    let stripe = Path { p in
                        var x = inner.minX - h
                        while x < inner.maxX { p.move(to: CGPoint(x: x, y: inner.maxY)); p.addLine(to: CGPoint(x: x + h, y: inner.minY)); x += 10 }
                    }
                    layer.stroke(stripe, with: .color(Color.secondary.opacity(0.22)), lineWidth: 1)
                    if inner.width > 26 {
                        layer.draw(Text(Image(systemName: "trash.slash")).font(.system(size: 15)).foregroundColor(.secondary), at: CGPoint(x: inner.midX, y: inner.midY))
                    }
                }
            }

            if cut.id == selected {
                context.stroke(Path(roundedRect: inner.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 4), with: .color(.yellow), lineWidth: 3)
                for x in [inner.minX + 1.5, inner.maxX - 1.5] {
                    context.fill(Path(roundedRect: CGRect(x: x - 3, y: originY + h / 2 - 11, width: 6, height: 22), cornerRadius: 3), with: .color(.yellow))
                }
            }
        }
    }

    private static func drawThumbnails(
        _ layer: inout GraphicsContext, cut: Cut, clip: ClipRef, rect: CGRect, pps: Double, canvasWidth: CGFloat, set: ThumbnailSet?
    ) {
        guard let set, !set.images.isEmpty else { return }
        let aspect = clip.pixelHeight > 0 ? CGFloat(clip.pixelWidth) / CGFloat(clip.pixelHeight) : 0.6
        let tileWidth = max(rect.height * min(max(aspect, 0.4), 2.0), 12)
        let first = max(0, Int(floor((0 - rect.minX) / tileWidth)))
        let last = min(Int(ceil(rect.width / tileWidth)), Int(ceil((canvasWidth - rect.minX) / tileWidth)))
        guard first < last else { return }
        let total = clip.duration.seconds
        for k in first..<last {
            let tile = CGRect(x: rect.minX + CGFloat(k) * tileWidth, y: rect.minY, width: tileWidth, height: rect.height)
            let sourceSeconds = cut.start.seconds + (Double(k) + 0.5) * Double(tileWidth) / pps
            let index = min(max(Int((sourceSeconds / total) * Double(set.images.count)), 0), set.images.count - 1)
            guard let image = nearestImage(set.images, around: index) else { continue }
            layer.drawLayer { tl in
                tl.clip(to: Path(tile))
                let scale = max(tile.width / image.size.width, tile.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                tl.draw(Image(uiImage: image), in: CGRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
    }

    private static func nearestImage(_ images: [UIImage?], around index: Int) -> UIImage? {
        if let image = images[index] { return image }
        for d in 1..<images.count {
            if index - d >= 0, let image = images[index - d] { return image }
            if index + d < images.count, let image = images[index + d] { return image }
        }
        return nil
    }

    private static func drawWaveform(
        _ layer: inout GraphicsContext, cut: Cut, rect: CGRect, pps: Double, canvasWidth: CGFloat, peaks: [Float]?
    ) {
        guard let peaks, !peaks.isEmpty else { return }
        let band = CGRect(x: rect.minX, y: rect.maxY - 24, width: rect.width, height: 24)
        layer.fill(Path(band), with: .color(.black.opacity(0.32)))
        let perSecond = Double(Waveform.bucketsPerSecond)
        let step: CGFloat = 2
        var x = max(rect.minX, 0)
        let endX = min(rect.maxX, canvasWidth)
        var path = Path()
        while x < endX {
            let t0 = cut.start.seconds + Double(x - rect.minX) / pps
            let t1 = t0 + Double(step) / pps
            let i0 = min(max(Int(t0 * perSecond), 0), peaks.count - 1)
            let i1 = min(max(Int(t1 * perSecond), i0), peaks.count - 1)
            var amp: Float = 0
            for i in i0...i1 { amp = max(amp, peaks[i]) }
            let barHeight = max(1.5, CGFloat(amp) * 20)
            path.addRect(CGRect(x: x, y: band.midY - barHeight / 2, width: step - 0.6, height: barHeight))
            x += step
        }
        layer.fill(path, with: .color(.white.opacity(0.92)))
    }
}
