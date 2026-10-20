import SwiftUI
import UIKit

/// The app stays upright except while the full-screen preview is open (the same arrangement as in Taption Encoder:
/// the app delegate answers with whatever `AppOrientationController` currently allows).
@MainActor
final class AppOrientationController {
    static let shared = AppOrientationController()
    private(set) var supported: UIInterfaceOrientationMask = .portrait
    private init() {}

    func allowLandscape() { set([.portrait, .landscapeLeft, .landscapeRight]) }
    func restorePortrait() { set(.portrait) }

    private func set(_ orientations: UIInterfaceOrientationMask) {
        guard supported != orientations else { return }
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
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) { AppLog.shared.log("terminating"); AppLog.shared.markClosed() }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { AppOrientationController.shared.supported }
    }
}
