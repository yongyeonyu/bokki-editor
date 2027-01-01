import AVFoundation
import BOKKICore
import SwiftUI

private actor CameraSampler {
    let context = CIContext(options: [.cacheIntermediates: false])
    func average(_ cut: Cut, url: URL) async throws -> [Double] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 15)
        var mean = [Double](repeating: 0, count: 3)
        let grade: LookGrader?
        if let look = cut.look {
            let input = look.inputLUT.flatMap { LookLibrary.look(id: $0) }
            guard let table = LookLibrary.look(id: look.id), look.inputLUT == nil || input != nil else { throw PhotoError.notFound }
            grade = LookGrader(look: table, intensity: look.intensity, adjustments: look.adjustments, inputTable: input)
        } else { grade = nil }
        for fraction in [0.15, 0.5, 0.85] {
            try Task.checkCancellation()
            let t = cut.start.cmTime + CMTimeMultiplyByFloat64(cut.duration, multiplier: fraction)
            let picture = try await generator.image(at: t).image
            let image = CIImage(cgImage: picture)
            let averaged = (grade?.graded(image) ?? image).applyingFilter("CIAreaAverage",
                parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
            var rgba = [Float](repeating: 0, count: 4)
            context.render(averaged, toBitmap: &rgba, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!)
            for i in mean.indices { mean[i] += Double(rgba[i]) / 3 }
        }
        return mean
    }

    func match(_ cut: Cut, _ reference: Cut, source: URL, target: URL) async throws -> CutLook {
        let before = try await average(cut, url: source)
        let after = try await average(reference, url: target)
        var settings = cut.look?.adjustments ?? [:]
        for (i, channel) in ["red","green","blue"].enumerated() {
            let scale = max(0.08, before[i] * (1 - before[i]) * 0.9)
            let shift = min(0.65, max(-0.65, (after[i] - before[i]) / scale))
            settings[channel] = min(1, max(-1, (settings[channel] ?? 0) + shift))
        }
        return CutLook(id: cut.look?.id ?? "editor-neutral", intensity: cut.look?.intensity ?? 1,
                       adjustments: settings, inputLUT: cut.look?.inputLUT)
    }
}

struct MatchCamera: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var reference: Cut?
    @State private var candidate: CutLook?
    @State private var original: Cut?
    @State private var sample: CGImage?
    @State private var failed = false
    var body: some View {
        List {
            if let cut = model.targetCut, !cut.isDeleted {
                let options = model.project.cuts.filter { !$0.isDeleted && $0.clipID != cut.clipID }
                Section {
                    if options.isEmpty { Text(tr("Add another video first.", "먼저 다른 영상을 추가하세요.")) }
                    ForEach(options) { item in
                        Button {
                            reference = item
                            candidate = nil
                            sample = nil
                            failed = false
                        } label: {
                            HStack {
                                Text(model.project.clip(item.clipID)?.filename ?? "")
                                Text(String(format: "%.2f s", item.start.seconds)).foregroundStyle(.secondary)
                                if reference == item { Image(systemName: "checkmark") }
                            }
                        }
                        .accessibilityIdentifier("matchReference")
                    }
                } footer: {
                    Text(tr("Select a reference showing the same scene. Estimates RGB midtones from three frames.",
                            "같은 장면을 찍은 기준 컷을 선택하세요. 세 프레임에서 RGB 중간톤을 추정합니다."))
                }
                if failed { Text(tr("Could not match this scene.", "이 장면의 색을 맞출 수 없어요.")) }
                else if let candidate, let sample {
                    Image(decorative: sample, scale: 1).resizable().scaledToFit()
                    Button(tr("Apply to this cut", "이 컷에 적용")) {
                        guard model.page == .color, model.targetCut == original else { return }
                        model.applyLook(candidate, allCuts: false)
                        dismiss()
                    }
                    .accessibilityIdentifier("applyMatch")
                } else if reference != nil { ProgressView() }
            } else { Text(tr("Select a kept cut.", "남긴 컷을 선택하세요.")) }
        }
        .navigationTitle(tr("Match color", "색 맞춤"))
        .task(id: reference) {
            guard let reference, let cut = model.targetCut else { return }
            do {
                guard let a = model.videos[cut.clipID], let b = model.videos[reference.clipID] else { throw PhotoError.notFound }
                let result = try await CameraSampler().match(cut, reference, source: a.url, target: b.url)
                let generator = AVAssetImageGenerator(asset: a)
                generator.maximumSize = CGSize(width: 640, height: 640)
                generator.appliesPreferredTrackTransform = true
                let frame = try await generator.image(at: cut.start.cmTime + CMTimeMultiplyByFloat64(cut.duration, multiplier: 0.5)).image
                guard let table = LookLibrary.look(id: result.id),
                      let graded = LookGrader(look: table, intensity: result.intensity, adjustments: result.adjustments,
                                              inputTable: result.inputLUT.flatMap { LookLibrary.look(id: $0) }).graded(frame) else { throw PhotoError.notFound }
                try Task.checkCancellation()
                sample = graded
                original = cut
                candidate = result
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
