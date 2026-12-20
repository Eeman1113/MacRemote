import MacRemoteKit
import SwiftUI

/// System controls and the app launcher.
struct ControlsView: View {
    @Environment(RemoteClient.self) private var client
    @Binding var selection: Tabs
    @State private var confirmSleep = false

    var body: some View {
        Group {
            if client.isConnected {
                ScrollView {
                    VStack(spacing: 20) {
                        ConnectionPill()
                        card("Sound", systemImage: "speaker.wave.2.fill") {
                            VolumeControl()
                        }
                        card("System", systemImage: "macbook") {
                            systemGrid
                        }
                        card("Apps", systemImage: "square.grid.2x2.fill") {
                            AppGrid()
                        }
                        if client.hostState?.permissions.canPostEvents == false {
                            PermissionHint()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            } else {
                NotConnectedView(selection: $selection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .remoteBackground()
        .confirmationDialog("Put the Mac to sleep?", isPresented: $confirmSleep, titleVisibility: .visible) {
            Button("Sleep", role: .destructive) { client.send(.sleep) }
        } message: {
            Text("You’ll need to wake it from the Mac itself to reconnect.")
        }
    }

    private var systemGrid: some View {
        GlassEffectContainer(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                SystemTile(title: "Brightness −", systemImage: "sun.min.fill") { client.send(.brightness(up: false)) }
                SystemTile(title: "Brightness +", systemImage: "sun.max.fill") { client.send(.brightness(up: true)) }
                SystemTile(title: "Display Off", systemImage: "display") { client.send(.displaySleep) }
                SystemTile(title: "Lock", systemImage: "lock.fill") { client.send(.lockScreen) }
                SystemTile(title: "Sleep", systemImage: "moon.zzz.fill") { confirmSleep = true }
                SystemTile(title: "Mute", systemImage: client.hostState?.isMuted == true ? "speaker.slash.fill" : "speaker.fill") {
                    client.send(.toggleMute)
                }
            }
        }
    }

    private func card<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage).font(.headline)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}

private struct SystemTile: View {
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
    }
}

private struct AppGrid: View {
    @Environment(RemoteClient.self) private var client

    var body: some View {
        if client.apps.isEmpty {
            Text("No apps yet. Add apps in MacRemote Host › Settings on your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 16) {
                ForEach(client.apps) { app in
                    AppTile(app: app, isFrontmost: client.hostState?.frontmostBundleID == app.bundleID) {
                        client.send(app.isRunning ? .activateApp(bundleID: app.bundleID) : .launchApp(bundleID: app.bundleID))
                    }
                }
            }
        }
    }
}

private struct AppTile: View {
    let app: AppInfo
    let isFrontmost: Bool
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let data = app.icon, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 52, height: 52)
                .scaleEffect(isFrontmost ? 1.08 : 1)
                .animation(.bouncy, value: isFrontmost)

                Text(app.name)
                    .font(.caption2)
                    .lineLimit(1)
                Circle()
                    .fill(app.isRunning ? Color.primary.opacity(0.7) : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(app.isRunning ? "\(app.name), running" : app.name)
        .accessibilityHint(app.isRunning ? "Switches to this app" : "Opens this app")
    }
}
