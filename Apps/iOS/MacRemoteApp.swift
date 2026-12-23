import SwiftUI

@main
struct MacRemoteApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var client = RemoteClient()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(client)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: client.sceneBecameActive()
            case .background: client.sceneEnteredBackground()
            default: break
            }
        }
    }
}
