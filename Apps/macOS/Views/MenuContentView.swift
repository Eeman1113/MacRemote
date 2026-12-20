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

            if !host.canPostEvents {
                PermissionCard { host.requestAccessibility() }
            }

            if !host.nowPlaying.deniedPlayers.isEmpty {
                NoticeCard(symbol: "music.note", tint: .orange,
                           text: "Allow MacRemote Host to control \(host.nowPlaying.deniedPlayers.sorted().formatted(.list(type: .and))) in System Settings › Privacy & Security › Automation to show track info.")
            }

            section("Connected") {
                if host.connectedSessions.isEmpty {
                    Text("No iPhone connected")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .padding(.vertical, 4)
                } else {
                    ForEach(host.connectedSessions) { session in
                        DeviceRow(name: session.peer?.name ?? "iPhone", detail: "Connected", symbol: "iphone.gen3", isLive: true) {
                            Button("Disconnect", systemImage: "xmark") { host.disconnect(session) }
                        }
                    }
                }
            }

            section("Trusted iPhones") {
                if host.trustedDevices.isEmpty {
                    Text("Open MacRemote on your iPhone to pair.")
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

            Toggle(isOn: $host.allowPairing) {
                Label("Allow New iPhones to Pair", systemImage: "plus.circle")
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
            .buttonStyle(.glass)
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
                .glassEffect(.regular.tint(statusTint.opacity(0.25)), in: .circle)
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
        case .advertising: host.connectedSessions.isEmpty ? "Ready for your iPhone" : "Being controlled"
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
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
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

private struct PermissionCard: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Accessibility access needed", systemImage: "hand.raised.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Media keys, trackpad, keyboard and lock need permission to post input events. MacRemote never records what you type.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Accessibility Settings", action: action)
                .buttonStyle(.glassProminent)
                .tint(.orange)
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(.orange.opacity(0.12)), in: .rect(cornerRadius: 14))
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
        .glassEffect(.regular.tint(tint.opacity(0.1)), in: .rect(cornerRadius: 12))
    }
}
