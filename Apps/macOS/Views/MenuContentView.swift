import MacRemoteKit
import SwiftUI

/// The menu bar window: status, connected and trusted iPhones, permissions and pairing toggle.
struct MenuContentView: View {
    @Environment(HostController.self) private var host
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var host = host
        VStack(alignment: .leading, spacing: 14) {
            header

            if !host.viewingSessions.isEmpty {
                ScreenSharingCard(viewers: host.viewingSessions.map { $0.peer?.name ?? "Phone" }) { host.stopAllScreenSharing() }
            }

            if host.windowNeedsPermission {
                PermissionCard(title: "Screen Recording needed for Window",
                               message: "Your phone asked to view this Mac’s screen. Allow MacRemote Host under Screen & System Audio Recording. Nothing is ever recorded or saved.",
                               button: "Open Screen Recording Settings") { host.requestScreenRecording() }
            }

            if !host.canPostEvents {
                PermissionCard { host.requestAccessibility() }
            }

            if let hint = host.nowPlaying.hint {
                NoticeCard(symbol: "play.rectangle", tint: .orange, text: hint)
            }

            section("Connected") {
                if host.connectedSessions.isEmpty {
                    Text("No phone connected")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .padding(.vertical, 4)
                } else {
                    ForEach(host.connectedSessions) { session in
                        DeviceRow(name: session.peer?.name ?? "Phone", detail: "Connected", symbol: "iphone.gen3", isLive: true) {
                            Button("Disconnect", systemImage: "xmark") { host.disconnect(session) }
                        }
                    }
                }
            }

            section("Trusted Devices") {
                if host.trustedDevices.isEmpty {
                    Text("Open MacRemote on your iPhone or Android phone to pair.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .padding(.vertical, 4)
                } else {
                    ForEach(host.trustedDevices) { peer in
                        DeviceRow(name: peer.name, detail: "Paired \(peer.pairedAt.formatted(.relative(presentation: .named)))",
                                  symbol: "iphone.gen3", isLive: false) {
                            Button("Remove", systemImage: "trash", role: .destructive) { host.revoke(peer) }
                        }
                    }
                }
            }

            if !host.recentFiles.isEmpty {
                section("Recent Files") {
                    ForEach(host.recentFiles) { item in
                        RecentFileRow(item: item) { host.reveal(item) }
                    }
                    Button("Open MacDrop Folder", systemImage: "folder") { host.openMacDropFolder() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .padding(.top, 2)
                }
            }

            Toggle(isOn: $host.allowPairing) {
                Label("Allow New Phones to Pair", systemImage: "plus.circle")
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if let error = host.lastError {
                NoticeCard(symbol: "exclamationmark.triangle.fill", tint: .red, text: error)
            }

            Divider()

            HStack {
                Button("Settings…", systemImage: "gearshape") {
                    NSApp.activate()
                    openSettings()
                }
                Spacer()
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .compatGlassButton()
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "macbook")
                .font(.title)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 48, height: 48)
                .compatGlass(tint: statusTint.opacity(0.25), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(host.hostName).font(.headline)
                Label(statusText, systemImage: statusSymbol)
                    .font(.caption)
                    .foregroundStyle(statusTint)
                    .contentTransition(.symbolEffect(.replace))
            }
            Spacer()
        }
    }

    private var statusText: String {
        switch host.listenerStatus {
        case .starting: "Starting…"
        case .advertising: host.connectedSessions.isEmpty ? "Ready for your phone" : "Being controlled"
        case .failed(let message): "Network error: \(message)"
        }
    }

    private var statusSymbol: String {
        switch host.listenerStatus {
        case .starting: "hourglass"
        case .advertising: host.connectedSessions.isEmpty ? "dot.radiowaves.left.and.right" : "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        switch host.listenerStatus {
        case .starting: .secondary
        case .advertising: host.connectedSessions.isEmpty ? .blue : .green
        case .failed: .red
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            VStack(alignment: .leading, spacing: 4) { content() }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .compatGlass(in: .rect(cornerRadius: 14))
        }
    }
}

private struct DeviceRow<Actions: View>: View {
    let name: String
    let detail: String
    let symbol: String
    let isLive: Bool
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(isLive ? .green : .secondary)
                .symbolEffect(.pulse, isActive: isLive)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }
}

/// A file or batch received from a phone. Clicking shows it in Finder (a batch opens its folder).
private struct RecentFileRow: View {
    let item: ReceivedItem
    let reveal: () -> Void

    var body: some View {
        Button(action: reveal) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(.blue)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.subject)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("From \(item.peerName), \(item.receivedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: item.isFolder ? "folder" : "magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(item.isFolder ? "Open the folder" : "Show in Finder")
        .padding(.vertical, 2)
    }

    private var symbol: String {
        if item.isFolder { return "square.stack" }
        let mime = item.mimeTypes.first??.lowercased() ?? ""
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("video/") { return "video" }
        if mime.hasPrefix("audio/") { return "waveform" }
        return "doc"
    }
}

/// Shown while any phone is viewing the screen, so the Mac user always knows and can stop it.
private struct ScreenSharingCard: View {
    let viewers: [String]
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.fill")
                .foregroundStyle(.purple)
                .symbolEffect(.pulse)
            VStack(alignment: .leading, spacing: 1) {
                Text("Screen visible on \(viewers.formatted(.list(type: .and)))")
                    .font(.callout.weight(.semibold))
                Text("Live through Window. Not recorded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Stop", action: stop)
                .compatGlassButton(prominent: true)
                .tint(.purple)
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .compatGlass(tint: .purple.opacity(0.14), in: .rect(cornerRadius: 14))
    }
}

private struct PermissionCard: View {
    var title = "Accessibility access needed"
    var message = "Media keys, trackpad, keyboard and lock need permission to post input events. MacRemote never records what you type."
    var button = "Open Accessibility Settings"
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "hand.raised.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
                .compatGlassButton(prominent: true)
                .tint(.orange)
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .compatGlass(tint: .orange.opacity(0.12), in: .rect(cornerRadius: 14))
    }
}

private struct NoticeCard: View {
    let symbol: String
    let tint: Color
    let text: String

    var body: some View {
        Label {
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .compatGlass(tint: tint.opacity(0.1), in: .rect(cornerRadius: 12))
    }
}

// MARK: - Liquid Glass with a Sequoia fallback

/// Liquid Glass on macOS 26; on macOS 15 (e.g. Intel Macs on Sequoia) a material background instead.
extension View {
    @ViewBuilder
    func compatGlass<S: Shape>(tint: Color? = nil, in shape: S) -> some View {
        if #available(macOS 26, *) {
            glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint { shape.fill(tint) }
                    shape.stroke(.white.opacity(0.12), lineWidth: 0.5)
                }
            }
        }
    }

    @ViewBuilder
    func compatGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

/// `GlassEffectContainer` on macOS 26; a plain pass-through on older systems.
struct CompatGlassContainer<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}
