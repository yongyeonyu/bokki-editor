import AVFoundation
import BOKKICore
import SwiftUI
import UIKit

/// Plain video layer without any transport controls.
struct PlayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect
    /// Called (on the main thread) when the layer has a picture to show, and with false when it loses it.
    var onReadyForDisplay: ((Bool) -> Void)?

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = gravity
        view.playerLayer.player = player
        view.watchReadiness(onReadyForDisplay)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.watchReadiness(onReadyForDisplay)
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var readiness: NSKeyValueObservation?
    private var onReady: ((Bool) -> Void)?

    func watchReadiness(_ callback: ((Bool) -> Void)?) {
        onReady = callback
        guard readiness == nil, callback != nil else { return }
        readiness = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { self?.onReady?(ready) }
        }
    }
}


/// In the direct path AVPlayer delivers stored pixels with identity rotation.
/// The player layer is mapped into the same display rectangle as the export.
/// Keep the surface attached across cuts, including a change in orientation.
struct EditorPlayer: View {
    let model: EditorModel

    var body: some View {
        if model.layerFraming, let canvas = model.canvasDisplaySize,
           let id = model.cutAtPlayhead?.clipID ?? model.referenceClipID,
           let size = model.naturalSizes[id], let rotation = model.clipTransforms[id] {
            let fill = model.project.clipFills?[id] ?? (model.outputSpec?.fit == .fill)
            GeometryReader { geo in
                let box = PictureCropOverlay.canvasRect(canvas: canvas, area: geo.size)
                let placement = JoinLayout.transform(naturalSize: size, preferredTransform: rotation,
                                                     targetNaturalSize: box.size, targetTransform: .identity, fill: fill)
                PlayerView(player: model.player, gravity: .resize)
                    .frame(width: size.width, height: size.height)
                    .transformEffect(placement)
                    .frame(width: box.width, height: box.height, alignment: .topLeading)
                    .clipped()
                    .position(x: box.midX, y: box.midY)
                    .transaction { $0.animation = nil }
            }
        } else {
            PlayerView(player: model.player)
        }
    }
}
