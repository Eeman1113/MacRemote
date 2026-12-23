import MacRemoteKit
import SwiftUI

/// A circular Liquid Glass control, used for transport and system buttons.
struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 64
    var tint: Color? = nil
    var accessibilityLabel: String
    let action: () -> Void

    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(tint.map { .regular.tint($0).interactive() } ?? .regular.interactive(), in: .circle)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps) { _, _ in haptics }
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Shown in place of a control surface when no Mac is connected.
/// Opens the Mac picker sheet (the "Macs" screen).
struct OpenMacsAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

extension EnvironmentValues {
    @Entry var openMacs = OpenMacsAction {}
}

struct NotConnectedView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.openMacs) private var openMacs
    @Binding var selection: Tabs

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
                .symbolEffect(.pulse, isActive: isWorking)
        } description: {
            Text(message)
        } actions: {
            Button("Choose a Mac") { openMacs() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }

    private var isWorking: Bool {
        switch client.phase {
        case .connecting, .pairing: true
        default: false
        }
    }

    private var title: String {
        switch client.phase {
        case .connecting(_, true): "Reconnecting…"
        case .connecting: "Connecting…"
        case .pairing: "Pairing…"
        default: "Not Connected"
        }
    }

    private var symbol: String {
        isWorking ? "dot.radiowaves.left.and.right" : "macbook.and.iphone"
    }

    private var message: String {
        if case .failed(_, let message) = client.phase { return message }
        return isWorking ? "Hang tight." : "Connect to a Mac running MacRemote Host on the same network."
    }
}

/// A floating Liquid Glass banner for command errors and permission hints.
struct NoticeBanner: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.weight(.medium))
            .symbolRenderingMode(.multicolor)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// A banner explaining that the Mac needs Accessibility permission for this feature.
struct PermissionHint: View {
    var body: some View {
        Label {
            Text("On your Mac, allow **MacRemote Host** in System Settings › Privacy & Security › Accessibility.")
                .font(.footnote)
        } icon: {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(.orange.opacity(0.15)), in: .rect(cornerRadius: 20))
    }
}

/// Small capsule showing the connected Mac.
/// The connected Mac's name. Tap it to switch Macs or change settings.
struct ConnectionPill: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.openMacs) private var openMacs
    /// Shows the Mac's name; off where space is tight (Window's top bar), leaving the status dot and chevron.
    var showsName = true
    /// Fixed capsule height, to line up with neighbouring controls.
    var height: CGFloat?
    /// Longest the name may get before it truncates.
    var maxNameWidth: CGFloat?

    var body: some View {
        Button {
            openMacs()
        } label: {
            HStack(spacing: 6) {
                if showsName {
                    Circle()
                        .fill(client.isConnected ? .green : .orange)
                        .frame(width: 7, height: 7)
                } else {
                    // No room for the name: a Mac icon with the status dot as a badge.
                    Image(systemName: "macbook")
                        .font(.subheadline.weight(.semibold))
                        .overlay(alignment: .bottomTrailing) {
                            Circle()
                                .fill(client.isConnected ? .green : .orange)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(.background.opacity(0.6), lineWidth: 1))
                                .offset(x: 3, y: 2)
                        }
                }
                if showsName {
                    Text(client.connectedHostName ?? "Not Connected")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: maxNameWidth)
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, height == nil ? 7 : 0)
            .frame(height: height)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(client.connectedHostName.map { "Connected to \($0)" } ?? "Not connected")
        .accessibilityHint("Shows your Macs and settings")
    }
}

extension View {
    /// Applies the shared app background: a soft gradient that gives the glass something to refract.
    func remoteBackground() -> some View {
        background {
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.6, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                .indigo.opacity(0.55), .blue.opacity(0.35), .purple.opacity(0.45),
                .blue.opacity(0.25), .clear, .cyan.opacity(0.2),
                .purple.opacity(0.3), .indigo.opacity(0.25), .blue.opacity(0.4),
            ])
            .background(Color(.systemBackground))
            .ignoresSafeArea()
        }
    }
}
