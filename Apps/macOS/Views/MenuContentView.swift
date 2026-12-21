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

            remoteAccessSection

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
            .buttonStyle(.glass)
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { host.refreshNetworkInfo() }
    }

    private var remoteAccessSection: some View {
        let port = ProtocolInfo.defaultPort
        return section("Connect from Anywhere") {
            if let address = host.tailscaleAddress {
                if let name = host.tailscaleDNSName {
                    AddressRow(symbol: "globe", value: name, detail: "Tailscale name")
                }
                AddressRow(symbol: "network", value: address, detail: "Tailscale IP · port \(port)")
                Text("On your phone: Macs › Add Mac by Address. Both devices need Tailscale on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Port \(port)", systemImage: "network")
                    .font(.callout.weight(.medium))
                Text("Install Tailscale on this Mac and your phone to control it from anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !host.usingFixedPort {
                Label {
                    Text("Port \(port) is in use by another app; connecting by address won’t work until it’s free.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.top, 2)
            }
        }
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

/// A copyable address (MagicDNS name or IP) in the "Connect from Anywhere" section.
private struct AddressRow: View {
    let symbol: String
    let value: String
    let detail: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.callout.weight(.medium).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .help("Copy \(value)")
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
