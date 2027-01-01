import AVFoundation
import BOKKICore
import SwiftUI
import Vision

// One Vision sequence per run. Never reuse the observation after a lost track.
private actor OverlayObjectTracker {
    private var handler = VNSequenceRequestHandler()
    private var reference: [Double]?

    // Recover a lost observation only when a single textured patch is a close match.
    private func patch(_ image: CGImage, _ box: CGRect) -> [Double]? {
        let rect = CGRect(x: box.minX * CGFloat(image.width), y: (1 - box.maxY) * CGFloat(image.height),
                          width: box.width * CGFloat(image.width), height: box.height * CGFloat(image.height))
        guard let sample = image.cropping(to: rect),
              let ctx = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = ctx.data else { return nil }
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 256).map(Double.init)
        let mean = pixels.reduce(0,+) / 256
        let centered = pixels.map { $0 - mean }
        let norm = sqrt(centered.reduce(0) { $0 + $1 * $1 })
        guard norm > 160 else { return nil }
        return centered.map { $0 / norm }
    }

    private func recover(_ image: CGImage, near box: CGRect) -> VNDetectedObjectObservation? {
        guard let reference else { return nil }
        var hits = [(CGRect, Double)]()
        for y in -6...6 {
            for x in -6...6 {
                if Task.isCancelled { return nil }
                let r = box.offsetBy(dx: CGFloat(x) * box.width / 5, dy: CGFloat(y) * box.height / 5)
                guard r.minX >= 0, r.minY >= 0, r.maxX <= 1, r.maxY <= 1,
                      hypot(r.midX - box.midX, r.midY - box.midY) <= 0.22,
                      let candidate = patch(image, r) else { continue }
                let score = zip(candidate, reference).reduce(0.0) { $0 + $1.0 * $1.1 }
                hits.append((r, score))
            }
        }
        guard let best = hits.max(by: { $0.1 < $1.1 }), best.1 >= 0.83,
              !hits.contains(where: { !$0.0.contains(CGPoint(x: best.0.midX, y: best.0.midY)) && $0.1 >= best.1 - 0.08 })
        else { return nil }
        handler = VNSequenceRequestHandler()
        return VNDetectedObjectObservation(boundingBox: best.0)
    }
    private var observation: VNDetectedObjectObservation?

    func center(in image: CGImage, at point: CGPoint, width: Double) throws -> CGPoint? {
        let seed: VNDetectedObjectObservation
        if let observation {
            seed = observation
        } else {
            let side = min(0.36, max(0.08, width))
            let height = min(0.48, side * Double(image.width) / Double(image.height))
            let rect = CGRect(x: point.x - side / 2, y: 1 - point.y - height / 2, width: side, height: height)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard rect.width > 0.04, rect.height > 0.04 else { return nil }
            seed = VNDetectedObjectObservation(boundingBox: rect)
            reference = patch(image, rect)
        }
        let request = VNTrackObjectRequest(detectedObjectObservation: seed)
        request.trackingLevel = .accurate
        try handler.perform([request], on: image)
        let tracked = (request.results?.first as? VNDetectedObjectObservation).flatMap { $0.confidence >= 0.65 ? $0 : nil }
        guard let next = tracked ?? recover(image, near: seed.boundingBox) else { return nil }
        observation = next
        let center = CGPoint(x: next.boundingBox.midX, y: 1 - next.boundingBox.midY)
        guard (0...1).contains(center.x), (0...1).contains(center.y),
              hypot(point.x - center.x, point.y - center.y) <= 0.23 else { return nil }
        return center
    }
}

struct TrackOverlayPanel: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var failed = false
    @State private var proposed: OverlayStyle?
    @State private var snapshot: EditProject?
    @State private var trackedID: UUID?

    var body: some View {
        Form {
            Section {
                if task != nil { ProgressView(value: progress) }
                Button(tr("Track nearest face", "가장 가까운 얼굴 따라가기")) { start(object: false) }
                    .disabled(task != nil)
                Button(tr("Track object under graphic", "그림 아래 물체 따라가기")) { start(object: true) }
                    .disabled(task != nil)
                if failed {
                    Text(tr("Could not follow the target throughout the shot. Try a shorter overlay on one unframed clip.",
                            "끝까지 따라갈 대상을 찾지 못했어요. 화면 조정이 없는 한 컷 안에서 구간을 줄여 보세요."))
                }
                if let proposed {
                    Button(tr("Apply motion", "움직임 적용")) {
                        guard snapshot == model.project, model.page == .finish, let id = trackedID,
                              id == model.selectedOverlayID else { failed = true; return }
                        if model.perform({ try $0.setOverlayStyle(proposed, overlayID: id) }) { dismiss() }
                    }
                }
            } footer: {
                Text(tr("Place the graphic over a face or object at the start. Size it to fit the object. One shot up to 30 s. Applying replaces motion keys. Check the result before sharing.",
                        "첫 화면에서 얼굴이나 물체 위에 그림을 놓고 대상 크기에 맞추세요. 한 컷 안에서 최대 30초까지 추적합니다. 적용하면 기존 키프레임이 교체됩니다. 공유 전 결과를 확인하세요."))
            }
        }.navigationTitle(tr("Motion tracking", "움직임 추적"))
            .onDisappear { task?.cancel() }
    }

    private func start(object: Bool) {
        failed = false
        proposed = nil
        progress = 0
        let project = model.project
        guard let item = model.selectedOverlay, item.duration.seconds > 0, item.duration.seconds <= 30,
              let loc = project.location(atTimeline: item.timelineStart.cmTime) else { failed = true; return }
        let cut = project.cuts[loc.index]
        guard !cut.isDeleted, cut.speed == 1, cut.timelapse == nil, cut.transitionOut == nil,
              loc.index == 0 || project.cuts[loc.index - 1].transitionOut == nil,
              loc.sourceTime + item.duration <= cut.end.cmTime, project.pictureAdjust(for: cut) == nil,
              let video = model.videos[cut.clipID], let size = model.displaySize(of: cut.clipID),
              let canvas = model.canvasDisplaySize, canvas.height > 0, size.height > 0,
              abs(size.width / size.height - canvas.width / canvas.height) < 0.002 else { failed = true; return }
        snapshot = project
        trackedID = item.id
        task = Task {
            defer { task = nil }
            let generator = AVAssetImageGenerator(asset: video)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 24)
            generator.requestedTimeToleranceAfter = .zero
            var pose = item.style.evaluated(at: item.start.seconds)
            var frames = [OverlayStyle.Keyframe]()
            let tracker = object ? OverlayObjectTracker() : nil
            let count = max(1, Int(ceil(item.duration.seconds * (object ? 10 : 5))))
            do {
                for i in 0...count {
                    try Task.checkCancellation()
                    let dt = item.duration.seconds * Double(i) / Double(count)
                    let request = loc.sourceTime + CMTime(seconds: max(0, min(dt, item.duration.seconds - 0.04)), preferredTimescale: 60000)
                    let image = try await generator.image(at: request).image
                    try Task.checkCancellation()
                    if let tracker {
                        let center = CGPoint(x: pose.centerX, y: pose.centerY)
                        guard let match = try await tracker.center(in: image, at: center, width: pose.scale) else {
                            failed = true
                            return
                        }
                        pose.centerX = match.x
                        pose.centerY = match.y
                    } else {
                        let centers = try await Task.detached(priority: .utility) {
                            let detection = VNDetectFaceRectanglesRequest()
                            try VNImageRequestHandler(cgImage: image, options: [:]).perform([detection])
                            return (detection.results ?? []).map { CGPoint(x: $0.boundingBox.midX, y: 1 - $0.boundingBox.midY) }
                        }.value
                        let x = pose.centerX, y = pose.centerY
                        func distance(_ point: CGPoint) -> Double { hypot(Double(point.x) - x, Double(point.y) - y) }
                        guard let match = centers.min(by: { distance($0) < distance($1) }),
                              distance(match) < (i == 0 ? 0.45 : 0.23) else { failed = true; return }
                        pose.centerX = match.x
                        pose.centerY = match.y
                    }
                    frames.append(.init(time: item.start.seconds + dt, style: pose))
                    progress = Double(i + 1) / Double(count + 1)
                }
                try Task.checkCancellation()
                pose.setMotion(frames)
                proposed = pose
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
