import UIKit

/// The app is portrait-only except while Window is on screen, where landscape shows a wide Mac display better.
@MainActor
enum OrientationLock {
    private(set) static var mask: UIInterfaceOrientationMask = .portrait

    static func allowLandscape(_ allowed: Bool) {
        mask = allowed ? .allButUpsideDown : .portrait
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene else { return }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // Only ask for portrait while the app is on screen; during close the request fails anyway.
        // The error handler runs on a background queue, so it must not inherit this type's main-actor
        // isolation: an isolated closure there traps the app (it looked like a crash when closing it).
        if !allowed, scene.activationState == .foregroundActive {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait), errorHandler: OrientationLock.ignoreGeometryError)
        }
    }

    nonisolated static func ignoreGeometryError(_ error: any Error) {
        // Nothing to do: the next layout pass applies the portrait-only mask.
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
