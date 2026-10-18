import AVFoundation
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
