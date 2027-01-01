import AVFoundation
import CoreImage
import BOKKICore
import SwiftUI
import Vision

final class PreviewFile {
    let url: URL
    let track: AVAssetTrack
    let size: CGSize
    let transform: CGAffineTransform
    let range: CMTimeRange
    private let asset: AVURLAsset
    init(url: URL) async throws {
        let media = AVURLAsset(url: url)
        guard let video = try await media.loadTracks(withMediaType: .video).first else { throw PhotoError.notFound }
        (size, transform, range) = try await video.load(.naturalSize, .preferredTransform, .timeRange)
        track = video
        asset = media
        self.url = url
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

private enum VideoJob: Int, CaseIterable, Identifiable {
    case reverse, person, green, mask, face, plate
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .reverse: tr("Reverse", "역재생")
        case .person: tr("Remove background", "배경 제거")
        case .green: tr("Green screen", "그린 스크린")
        case .mask: tr("Draw mask", "자유형 마스크")
        case .face: tr("Blur faces", "얼굴 가림")
        case .plate: tr("Blur text & plates", "문자·번호판 가림")
        }
    }
    var alpha: Bool { self == .person || self == .green || self == .mask }
}

private actor MovieProcessor {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var detected = false
    private var mask: CIImage?

    func preview(_ image: CGImage, job: VideoJob) throws -> CGImage? {
        let frame = try apply(image, job: job, path: [])
        if (job == .face || job == .plate) && !detected { return nil }
        return frame
    }

    private func apply(_ image: CGImage, job: VideoJob, path: [CGPoint]) throws -> CGImage {
        if job == .reverse { return image }
        if job == .person || job == .green {
            guard let output = try PhotoEffectsPanel.render(image, mode: job == .green ? 1 : 0, context: context) else {
                throw PhotoError.unsupported(tr("Could not isolate the subject in every frame.", "모든 프레임에서 대상을 분리할 수 없어요."))
            }
            return output
        }
        let source = CIImage(cgImage: image)
        var result = source
        if job == .mask {
            if mask == nil {
                guard path.count >= 3, let g = CGContext(data: nil, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { throw PhotoError.notFound }
                g.setFillColor(gray: 1, alpha: 1)
                g.addLines(between: path.map { CGPoint(x: $0.x * source.extent.width, y: (1 - $0.y) * source.extent.height) })
                g.closePath()
                g.fillPath()
                guard let plane = g.makeImage() else { throw PhotoError.notFound }
                mask = CIImage(cgImage: plane)
            }
            guard let mask else { throw PhotoError.notFound }
            result = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputMaskImageKey: mask,
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: source.extent)])
        } else {
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            let boxes: [CGRect]
            if job == .face {
                let request = VNDetectFaceRectanglesRequest()
                try handler.perform([request])
                boxes = (request.results ?? []).map(\.boundingBox)
            } else {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.01
                try handler.perform([request])
                boxes = (request.results ?? []).map(\.boundingBox)
            }
            if !boxes.isEmpty { detected = true }
            for box in boxes {
                let rect = VNImageRectForNormalizedRect(box, image.width, image.height)
                let area = rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.45).intersection(source.extent)
                let coarse = source.applyingFilter("CIPixellate", parameters: ["inputScale": max(12, rect.width / 5)])
                result = coarse.cropped(to: area).composited(over: result)
            }
        }
        guard let rendered = context.createCGImage(result, from: source.extent) else { throw PhotoError.notFound }
        return rendered
    }

    private func reversedPCM(_ input: URL, _ output: URL) throws {
        let original = try AVAudioFile(forReading: input)
        let format = original.processingFormat
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: output, settings: settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw PhotoError.notFound }
        var cursor = original.length
        while cursor > 0 {
            try Task.checkCancellation()
            let n = min(8192, Int(cursor))
            cursor -= Int64(n)
            original.framePosition = cursor
            try original.read(into: buffer, frameCount: AVAudioFrameCount(n))
            guard buffer.frameLength == n, let planes = buffer.floatChannelData else { throw PhotoError.notFound }
            for ch in 0..<Int(format.channelCount) {
                var samples = UnsafeMutableBufferPointer(start: planes[ch], count: n)
                samples.reverse()
            }
            try file.write(from: buffer)
        }
    }

    func render(url: URL, grid: FrameGrid, range: CMTimeRange, job: VideoJob, path: [CGPoint], output: URL,
                progress: @Sendable (Double) async -> Void) async throws {
        let source = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: source)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frames = grid.times.filter { $0 >= range.start && $0 < range.end }
        guard !frames.isEmpty else { throw PhotoError.unsupported(tr("No frames in this range.", "이 구간에는 프레임이 없어요.")) }
        var times = frames.map { $0 - range.start }
        times[0] = .zero
        if job == .reverse {
            times = [.zero] + times.dropFirst().reversed().map { range.duration - $0 }
        }
        let movie = output.deletingLastPathComponent().appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await BOKKICore.StillMovie.sequence(times: times, duration: range.duration, alpha: job.alpha, to: movie) { i in
            let time = frames[job == .reverse ? frames.count - i - 1 : i]
            let image = try await generator.image(at: time).image
            if i % 5 == 0 { await progress(Double(i + 1) / Double(frames.count)) }
            return try autoreleasepool { try self.apply(image, job: job, path: path) }
        }
        if (job == .face || job == .plate) && !detected {
            throw PhotoError.unsupported(tr("No regions detected. Original unchanged.", "가릴 영역을 찾지 못했어요. 원본을 유지합니다."))
        }
        try Task.checkCancellation()
        let audioRange = grid.audioRange.map { CMTimeRangeGetIntersection($0, otherRange: range) }
        guard let audioRange, audioRange.duration > .zero,
              let sourceAudio = try await source.loadTracks(withMediaType: .audio).first else {
            try FileManager.default.moveItem(at: movie, to: output)
            return
        }
        let temp = movie.deletingPathExtension().appendingPathExtension("caf")
        let reversed = temp.deletingPathExtension().appendingPathExtension("reverse.caf")
        defer { for file in [temp, reversed] { try? FileManager.default.removeItem(at: file) } }
        let composition = AVMutableComposition()
        let video = AVURLAsset(url: movie)
        guard let pictures = try await video.loadTracks(withMediaType: .video).first,
              let v = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let a = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw PhotoError.notFound }
        try v.insertTimeRange(CMTimeRange(start: .zero, duration: range.duration), of: pictures, at: .zero)
        if job == .reverse {
            _ = try await SoundLab.process(url, range: audioRange, to: temp)
            try reversedPCM(temp, reversed)
            let sound = AVURLAsset(url: reversed)
            guard let track = try await sound.loadTracks(withMediaType: .audio).first else { throw PhotoError.notFound }
            let duration = try await track.load(.timeRange).duration
            try a.insertTimeRange(CMTimeRange(start: .zero, duration: min(duration, audioRange.duration)), of: track, at: range.end - audioRange.end)
        } else {
            try a.insertTimeRange(audioRange, of: sourceAudio, at: audioRange.start - range.start)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { throw PhotoError.notFound }
        try await session.export(to: output, as: .mov)
    }
}

struct VideoWorkshop: View {
    static var searchTerms: [String] {
        VideoJob.allCases.map(\.title) + ["720p", "Proxy", "Preview", "프록시", "미리보기"]
    }

    let model: EditorModel
    let overlay: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var job: VideoJob = .reverse
    @State private var path: [CGPoint] = []
    @State private var first: CGImage?
    @State private var example: CGImage?
    @State private var previewUnavailable = false
    @State private var progress = 0.0
    @State private var busy = false
    @State private var proxy = false
    @State private var failure: String?

    private var source: UUID? { overlay ? model.selectedOverlay?.clipID : model.targetCut?.clipID }
    private var range: CMTimeRange? {
        if overlay, let layer = model.selectedOverlay { return CMTimeRange(start: layer.start.cmTime, end: layer.end.cmTime) }
        if !overlay, let cut = model.targetCut { return CMTimeRange(start: cut.start.cmTime, end: cut.end.cmTime) }
        return nil
    }
    var body: some View {
        List {
            if busy {
                if proxy { ProgressView() } else { ProgressView(value: progress) }
                Button(tr("Cancel", "취소")) { busy = false }
            } else {
                if !overlay, let source {
                    Section {
                        if model.previewFiles[source] == nil {
                            Button(tr("Make 720p preview", "720p 편집용 프록시 만들기")) { proxy = true; busy = true }
                                .accessibilityIdentifier("makeProxy")
                                .disabled(model.project.cuts.contains { $0.transitionOut != nil })
                        } else {
                            Button(tr("Use original preview", "원본 미리보기로 복귀")) {
                                model.setPreviewFile(nil, for: source)
                                dismiss()
                            }
                            .accessibilityIdentifier("removeProxy")
                        }
                    } footer: {
                        Text(tr("For this session and source only. Transitions and exports use originals.",
                                "이번 편집 중 이 원본에만 사용합니다. 전환이 있거나 내보낼 때는 원본을 씁니다."))
                    }
                }
                Section {
                    Picker(tr("Effect", "작업"), selection: $job) {
                        ForEach(VideoJob.allCases.filter { overlay || !$0.alpha }) { item in Text(item.title).tag(item) }
                    }
                    if let first {
                        Image(decorative: example ?? first, scale: 1).resizable().aspectRatio(contentMode: .fit)
                            .overlay { if job == .mask { drawing } }
                            .task(id: job) {
                                example = nil
                                previewUnavailable = false
                                let effect = job
                                guard effect != .reverse, effect != .mask else { return }
                                let frame = try? await MovieProcessor().preview(first, job: effect)
                                guard !Task.isCancelled else { return }
                                example = frame
                                previewUnavailable = frame == nil
                            }
                            // Keep the effect picker and action within reach for portrait clips.
                            // The mask stays in the image's own fitted coordinate space.
                            .frame(maxHeight: job == .mask ? 440 : 260)
                            .frame(maxWidth: .infinity)
                        if previewUnavailable {
                            Text(tr("Showing the original. No preview for this frame.", "이 프레임에서는 효과를 미리 볼 수 없어 원본을 표시합니다."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if job == .mask { Button(tr("Clear drawing", "다시 그리기")) { path = [] } }
                    if job == .face || job == .plate {
                        Text(tr("Detection can miss frames. Review before sharing. Text mode covers all detected text, including plates.",
                                "자동 감지는 누락될 수 있어요. 문자 모드는 번호판을 포함해 인식한 글자를 모두 가립니다. 공유 전에 꼭 확인하세요."))
                    }
                    Button(tr("Make edited copy", "편집 사본으로 적용")) { proxy = false; busy = true }
                        .accessibilityIdentifier("applyVideoCopy")
                        .disabled(job == .mask && path.count < 3)
                } footer: {
                    Text(tr("Creates an SDR copy. Undo restores the original. Use an overlay for transparent masks.",
                            "SDR 사본을 만듭니다. 실행 취소로 원본으로 돌아갈 수 있어요. 투명 마스크는 오버레이에서 사용할 수 있습니다."))
                }
                if let failure { Text(failure) }
            }
        }
        .navigationTitle(tr("Video tools", "영상 처리"))
        .task {
            guard let id = source, let asset = model.videos[id], let range else { return }
            let g = AVAssetImageGenerator(asset: asset)
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 640, height: 640)
            first = try? await g.image(at: range.start).image
        }
        .task(id: busy) { if busy { await run() } }
    }

    private var drawing: some View {
        GeometryReader { geo in
            Path { p in
                p.addLines(path.map { CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height) })
                p.closeSubpath()
            }.stroke(.white, lineWidth: 2)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let x = drag.location.x / max(1, geo.size.width)
                let y = drag.location.y / max(1, geo.size.height)
                if path.count < 4096 { path.append(CGPoint(x: min(1,max(0,x)), y: min(1,max(0,y)))) }
            })
        }
    }

    private func run() async {
        defer { if !Task.isCancelled { busy = false } }
        failure = nil
        progress = 0
        let snapshot = model.project, layer = model.selectedOverlay, cut = model.targetCut
        guard let id = source, let range, let movie = model.videos[id], let grid = model.grids[id] else { return }
        let uuid = UUID()
        let folder = proxy ? FileManager.default.temporaryDirectory : ClipRef.renderFolder
        let url = folder.appendingPathComponent(uuid.uuidString + ".mov")
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: url) } }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if proxy {
                guard let session = AVAssetExportSession(asset: movie, presetName: AVAssetExportPreset1280x720) else { throw PhotoError.notFound }
                try await session.export(to: url, as: .mov)
                let file = try await PreviewFile(url: url)
                try Task.checkCancellation()
                guard model.project == snapshot, file.range.start <= range.start, file.range.end >= range.end else { throw PhotoError.notFound }
                model.setPreviewFile(file, for: id)
                keep = true
            } else {
                guard overlay || (cut?.timelapse == nil && cut?.speedGroup == nil) else {
                    throw PhotoError.unsupported(tr("Choose a regular cut.", "일반 컷을 선택하세요."))
                }
                try await MovieProcessor().render(url: movie.url, grid: grid, range: range, job: job, path: path, output: url) { fraction in
                    await MainActor.run { progress = fraction }
                }
                let video = AVURLAsset(url: url)
                let result = try await FrameGrid.load(url)
                guard result.count == grid.times.filter({ $0 >= range.start && $0 < range.end }).count,
                      abs((result.end - range.duration).seconds) < 0.0001,
                      let track = try await video.loadTracks(withMediaType: .video).first else { throw PhotoError.notFound }
                let size = try await track.load(.naturalSize)
                let audio = try await video.loadTracks(withMediaType: .audio).first
                let ref = ClipRef(assetIdentifier: "bokki-render:" + uuid.uuidString, filename: job.title,
                                  creationDate: nil, pixelWidth: Int(size.width), pixelHeight: Int(size.height),
                                  duration: RationalTime(result.end))
                guard !Task.isCancelled, snapshot == model.project, model.page == (overlay ? .finish : .cuts) else { throw CancellationError() }
                model.videos[ref.id] = video
                model.grids[ref.id] = result
                model.videoTracks[ref.id] = track
                model.audioTracks[ref.id] = audio
                model.clipTransforms[ref.id] = .identity
                model.naturalSizes[ref.id] = size
                guard model.perform(followLayers: false, { p in
                    p.clips.append(ref)
                    if overlay, let layer, let i = p.overlayList.firstIndex(of: layer) {
                        var copy = layer
                        if let keys = layer.style.keyframes {
                            let times = [0.0] + keys.map { $0.time - layer.start.seconds }.filter { $0 > 0 && $0 < layer.duration.seconds } + [layer.duration.seconds]
                            copy.style.setMotion(times.map { .init(time: $0, style: layer.style.evaluated(at: $0 + layer.start.seconds)) })
                        }
                        copy.clipID = ref.id
                        copy.start = RationalTime(.zero)
                        copy.end = ref.duration
                        p.overlays?[i] = copy
                    } else if !overlay, let cut, let i = p.cuts.firstIndex(of: cut) {
                        p.preserveCaptionsBeforeReplacing(cut)
                        p.cuts[i].frameAdjust = p.pictureAdjust(for: cut)
                        p.cuts[i].frameFill = p.pictureFill(for: cut)
                        p.cuts[i].clipID = ref.id
                        p.cuts[i].start = RationalTime(.zero)
                        p.cuts[i].end = ref.duration
                    } else { throw EditError.cutNotFound }
                    p.touchNow()
                }) else {
                    model.videos[ref.id] = nil
                    model.grids[ref.id] = nil
                    model.videoTracks[ref.id] = nil
                    model.audioTracks[ref.id] = nil
                    model.clipTransforms[ref.id] = nil
                    model.naturalSizes[ref.id] = nil
                    throw PhotoError.notFound
                }
                keep = true
                if !overlay {
                    model.sceneNotes.removeAll()
                    model.recognizedCaptions.removeAll()
                }
                model.startThumbnails(for: ref)
                model.startWaveform(for: ref)
                await model.recordInfo(of: ref)
            }
            dismiss()
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
