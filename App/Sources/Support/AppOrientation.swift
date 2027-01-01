import AVFoundation
import SwiftUI
import UIKit

/// On iPhone the app stays upright except in full-screen preview and framing (the same arrangement as in Taption
/// Encoder: the app delegate answers with whatever `AppOrientationController` currently allows). On iPad every
/// orientation is always allowed: an iPad app has to turn with the device and live in Split View and Stage Manager
/// windows (TN3192), so the lock is never applied there.
@MainActor
final class AppOrientationController {
    static let shared = AppOrientationController()
    /// iPad: the lock is a phone thing. (The idiom, not the window size: a narrow iPad window must still turn.)
    private let locks = UIDevice.current.userInterfaceIdiom == .phone
    private(set) var supported: UIInterfaceOrientationMask
    private init() { supported = locks ? .portrait : .all }

    func allowLandscape() { set([.portrait, .landscapeLeft, .landscapeRight]) }
    func restorePortrait() { set(.portrait) }

    private func set(_ orientations: UIInterfaceOrientationMask) {
        guard locks, supported != orientations else { return }
        supported = orientations
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppLog.shared.startSession()
        // a video editor plays its sound with the ring/silent switch on silent, as every editor and player does; the default
        // (ambient) session is silenced by the switch, which looked like "no sound on play"
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // Activation can wait on the audio server. Keep the first screen responsive.
        DispatchQueue.global(qos: .userInitiated).async {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) { AppLog.shared.log("terminating"); AppLog.shared.markClosed() }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { AppOrientationController.shared.supported }
    }
}
