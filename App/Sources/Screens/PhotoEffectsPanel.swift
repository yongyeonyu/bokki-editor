import AVFoundation
import BOKKICore
import SwiftUI
import PhotosUI
import Vision
import CoreImage

struct PhotoEffectsPanel: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var output: CGImage?
    @State private var effect = 0
    @State private var processing = false
    @State private var processedRevision: UUID?
    @State private var saving = false
    @State private var failed = false
    @State private var revision = UUID()

    var body: some View {
        Form {
            PhotosPicker(selection: $item, matching: .images) {
                Label(tr("Choose photo", "사진 고르기"), systemImage: "photo")
            }.onChange(of: item) { _, _ in revision = UUID() }
            Picker(tr("Effect", "효과"), selection: $effect) {
                Text(tr("Remove background", "배경 제거")).tag(0)
                Text(tr("Green screen", "그린 스크린")).tag(1)
                Text(tr("Pixelate faces", "얼굴 모자이크")).tag(2)
            }.onChange(of: effect) { _, _ in revision = UUID() }
            if processing { ProgressView() }
            if failed { Text(tr("No result. Choose another photo or effect.", "처리할 수 없어요. 다른 사진이나 효과를 선택해 주세요.")) }
            if let output, processedRevision == revision {
                Image(decorative: output, scale: 1).resizable().scaledToFit()
                    .background(Color.gray.opacity(0.25))
                    .accessibilityLabel(tr("Processed photo", "처리한 사진"))
                if effect == 2 {
                    Text(tr("Check all faces. Detection can miss people.", "얼굴이 빠질 수 있어요. 가려진 범위를 직접 확인하세요."))
                }
                Button(tr("Add overlay", "오버레이 넣기")) {
                    saving = true
                    Task {
                        defer { saving = false }
                        if await model.addImageOverlay(image: output, name: "BOKKI-Image-" + UUID().uuidString, sticker: false, sound: nil) {
                            dismiss()
                        }
                    }
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .navigationTitle(tr("Photo effects", "사진 효과"))
        .task(id: revision) {
            output = nil
            failed = false
            guard let item else { processing = false; return }
            let mode = effect
            processing = true
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let data, let image = StillMovie.image(from: data, maxSide: 1600) else { return nil }
                return try? Self.render(image, mode: mode)
            }.value
            guard !Task.isCancelled else { return }
            processing = false
            failed = result == nil
            processedRevision = revision
            output = result
        }
    }

    nonisolated private static let greenTable: Data = {
            let side = 32
            var table = [Float]()
            table.reserveCapacity(side * side * side * 4)
            for blue in 0..<side {
                for green in 0..<side {
                    for red in 0..<side {
                        let r = Float(red) / 31, g = Float(green) / 31, b = Float(blue) / 31
                        let alpha = max(Float(0), min(Float(1), 1 - (g - max(r, b) - 0.08) * 6))
                        table.append(contentsOf: [r * alpha, g * alpha, b * alpha, alpha])
                    }
                }
            }
            return table.withUnsafeBufferPointer { Data(buffer: $0) }
    }()

    nonisolated static func render(_ image: CGImage, mode: Int, context: CIContext = CIContext(options: [.cacheIntermediates: false])) throws -> CGImage? {
        let input = CIImage(cgImage: image)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        var result: CIImage
        switch mode {
        case 0:
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let mask = request.results?.first, !mask.allInstances.isEmpty else { return nil }
            result = CIImage(cvPixelBuffer: try mask.generateMaskedImage(ofInstances: mask.allInstances,
                                                                          from: handler, croppedToInstancesExtent: false))
        case 1:
            // Premultiplied RGBA, with a soft falloff around green.
            let side = 32
            let data = greenTable
            result = input.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": side, "inputCubeData": data])
        default:
            let request = VNDetectFaceRectanglesRequest()
            try handler.perform([request])
            guard let faces = request.results, !faces.isEmpty else { return nil }
            result = input
            for face in faces {
                let r = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
                let area = r.insetBy(dx: -r.width * 0.2, dy: -r.height * 0.3).intersection(input.extent)
                let pixels = input.applyingFilter("CIPixellate", parameters: ["inputScale": max(8, r.width / 7)])
                result = pixels.cropped(to: area).composited(over: result)
            }
        }
        return context.createCGImage(result, from: input.extent)
    }
}
