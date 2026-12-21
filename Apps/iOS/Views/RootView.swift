import MacRemoteKit
import SwiftUI

struct RootView: View {
    @Environment(RemoteClient.self) private var client
    @State private var selection: Tabs = {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "ScreenshotTab") {
        case "trackpad": return .trackpad
        case "keyboard": return .keyboard
        case "controls": return .controls
        case "macs": return .macs
        default: break
        }
        #endif
        return .media
    }()

    var body: some View {
        TabView(selection: $selection) {
            Tab("Media", systemImage: "play.circle.fill", value: .media) {
                MediaView(selection: $selection)
            }
            Tab("Trackpad", systemImage: "hand.point.up.left.fill", value: .trackpad) {
                TrackpadView(selection: $selection)
            }
            Tab("Keyboard", systemImage: "keyboard.fill", value: .keyboard) {
                KeyboardView(selection: $selection)
            }
            Tab("Controls", systemImage: "slider.horizontal.3", value: .controls) {
                ControlsView(selection: $selection)
            }
            Tab("Macs", systemImage: "macbook", value: .macs) {
                DevicesView()
            }
        }
        .tabViewBottomAccessory(isEnabled: showsMiniPlayer) {
            MiniPlayer()
        }
        .overlay(alignment: .top) {
            if let notice = client.notice {
                NoticeBanner(text: notice)
            }
        }
        .animation(.spring, value: client.notice)
        .sheet(isPresented: Binding(get: { pairing != nil }, set: { if !$0 { client.disconnect() } })) {
            if let pairing {
                PairingSheet(hostName: pairing.hostName, code: pairing.code, confirmed: pairing.confirmed)
            }
        }
        .onChange(of: client.connectedHostID) { _, id in
            // Jump to the player once a Mac connects from the picker.
            if id != nil, selection == .macs { selection = .media }
        }
    }

    private var showsMiniPlayer: Bool {
        client.isConnected && client.hostState?.nowPlaying != nil && selection != .media
    }

    private var pairing: (hostName: String, code: String?, confirmed: Bool)? {
        if case .pairing(_, let name, let code, let confirmed) = client.phase { (name, code, confirmed) } else { nil }
    }
}
