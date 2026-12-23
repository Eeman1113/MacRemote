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
        case "window": return .window
        default: break
        }
        #endif
        return .media
    }()
    @State private var showsMacs = false
    /// The Trackpad tab shows the live screen when you come to it from Window.
    @State private var trackpadShowsScreen: Bool = {
        #if DEBUG
        // Screenshot hook (Debug only): launch with `-TrackpadShowsScreen YES` to open Trackpad in split view.
        return UserDefaults.standard.bool(forKey: "TrackpadShowsScreen")
        #else
        return false
        #endif
    }()

    var body: some View {
        TabView(selection: $selection) {
            Tab("Media", systemImage: "play.circle.fill", value: .media) {
                MediaView(selection: $selection)
            }
            Tab("Trackpad", systemImage: "hand.point.up.left.fill", value: .trackpad) {
                TrackpadView(selection: $selection, showsScreen: $trackpadShowsScreen)
            }
            Tab("Keyboard", systemImage: "keyboard.fill", value: .keyboard) {
                KeyboardView(selection: $selection)
            }
            Tab("Controls", systemImage: "slider.horizontal.3", value: .controls) {
                ControlsView(selection: $selection)
            }
            Tab("Window", systemImage: "macwindow", value: .window) {
                WindowView(selection: $selection)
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
        .environment(\.openMacs, OpenMacsAction { showsMacs = true })
        .sheet(isPresented: $showsMacs) {
            DevicesView()
                .presentationDragIndicator(.visible)
        }
        .onChange(of: selection) { old, new in
            if old == .window, new == .trackpad { trackpadShowsScreen = true }
        }
        .onChange(of: client.connectedHostID) { _, id in
            // Close the picker once a Mac connects from it.
            if id != nil { showsMacs = false }
        }
    }

    private var showsMiniPlayer: Bool {
        #if DEBUG
        // Screenshot hook (Debug only): `-HideMiniPlayer YES` keeps whatever the Mac is playing out of captures.
        if UserDefaults.standard.bool(forKey: "HideMiniPlayer") { return false }
        #endif
        return client.isConnected && client.hostState?.nowPlaying != nil && selection != .media
    }

    private var pairing: (hostName: String, code: String?, confirmed: Bool)? {
        if case .pairing(_, let name, let code, let confirmed) = client.phase { (name, code, confirmed) } else { nil }
    }
}
