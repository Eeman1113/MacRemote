import SwiftUI

@main
struct MacRemoteHostApp: App {
    @State private var host: HostController

    init() {
        // Start advertising at launch, not when the menu is first opened.
        let host = HostController()
        host.start()
        _host = State(initialValue: host)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(host)
        } label: {
            // While a phone views the screen through Window, the menu bar icon says so.
            Image(systemName: !host.viewingSessions.isEmpty ? "eye.fill"
                  : host.connectedSessions.isEmpty ? "appletvremote.gen4" : "appletvremote.gen4.fill")
        }
        .menuBarExtraStyle(.window)

        Settings {
            HostSettingsView()
                .environment(host)
        }
    }
}
