import MacRemoteKit
import SwiftUI

/// Device picker and settings.
struct DevicesView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let error = client.browserError {
                    Section {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }
                }

                if case .failed(_, let message) = client.phase {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                            .font(.callout)
                        Button("Dismiss") { client.dismissFailure() }
                    }
                }

                let mine = client.hosts.filter(\.isTrusted)
                let nearby = client.hosts.filter { !$0.isTrusted }

                Section {
                    if mine.isEmpty {
                        Text("Macs you pair with appear here and reconnect automatically.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    ForEach(mine) { host in
                        HostRow(host: host)
                            .swipeActions {
                                Button("Forget", systemImage: "trash", role: .destructive) { client.forget(host.id) }
                            }
                            .contextMenu {
                                Button("Forget This Mac", systemImage: "trash", role: .destructive) { client.forget(host.id) }
                            }
                    }
                } header: {
                    Text("My Macs")
                }

                Section {
                    if nearby.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for Macs running MacRemote Host…")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                    }
                    ForEach(nearby) { host in
                        HostRow(host: host)
                    }
                } header: {
                    Text("Nearby")
                } footer: {
                    Text("New Macs need a one-time pairing: you’ll confirm the same 6-digit code on both screens.")
                }

                SettingsSection()
            }
            .navigationTitle("Macs")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .scrollContentBackground(.hidden)
            .remoteBackground()
        }
    }
}

private struct HostRow: View {
    @Environment(RemoteClient.self) private var client
    let host: RemoteClient.HostEntry

    var body: some View {
        Button {
            switch host.availability {
            case .connected: client.disconnect()
            case .connecting: client.disconnect()
            case .available, .offline: client.connect(to: host.id)
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "macbook")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(host.availability == .connected ? .green : .primary)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                trailing
            }
            .padding(.vertical, 4)
        }
        .disabled(host.availability == .offline)
    }

    private var status: String {
        switch host.availability {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .available: host.isTrusted ? "Available" : "New, tap to pair"
        case .offline: "Not nearby"
        }
    }

    @ViewBuilder private var trailing: some View {
        switch host.availability {
        case .connected:
            Text("Disconnect").font(.callout)
        case .connecting:
            ProgressView()
        case .available:
            Text(host.isTrusted ? "Connect" : "Pair")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(.accentColor.opacity(0.3)), in: .capsule)
        case .offline:
            EmptyView()
        }
    }
}

private struct SettingsSection: View {
    @Environment(RemoteClient.self) private var client
    @AppStorage(RemoteSettings.pointerSpeed) private var speed = RemoteSettings.defaultPointerSpeed
    @AppStorage(RemoteSettings.naturalScrolling) private var naturalScrolling = true
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @AppStorage(RemoteSettings.swipeBetweenPages) private var swipeBetweenPages = true

    var body: some View {
        @Bindable var client = client
        Section("This iPhone") {
            LabeledContent("Name") {
                TextField("Name", text: $client.deviceName)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
            }
        }
        Section("Trackpad") {
            VStack(alignment: .leading) {
                Text("Pointer Speed")
                Slider(value: $speed, in: 0.6...3.5) {
                    Text("Pointer Speed")
                } minimumValueLabel: {
                    Image(systemName: "tortoise.fill")
                } maximumValueLabel: {
                    Image(systemName: "hare.fill")
                }
            }
            Toggle("Natural Scrolling", isOn: $naturalScrolling)
            Toggle("Swipe Between Pages", isOn: $swipeBetweenPages)
            Toggle("Haptics", isOn: $haptics)
            NavigationLink {
                TrackpadGesturesView()
            } label: {
                Label("Trackpad Gestures", systemImage: "hand.draw")
            }
        }
        // Plain HStack rows with a fixed row count. The earlier menu-style Picker row plus a conditionally inserted
        // LabeledContent holding a Label left a large empty area under the last row of this card on iPhone (the
        // footer ended up at the bottom of the screen); these rows size to their text like the other sections.
        Section {
            HStack {
                Text("Connection")
                Spacer(minLength: 12)
                Menu {
                    Picker("Connection", selection: $client.connectionMode) {
                        ForEach(ConnectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(client.connectionMode.title)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.tint)
                }
                .accessibilityLabel("Connection, \(client.connectionMode.title)")
            }
            HStack {
                Text("Connected Over")
                Spacer(minLength: 12)
                let direct = client.connectedOverDirect
                Image(systemName: direct == true ? "dot.radiowaves.left.and.right" : direct == false ? "wifi" : "wifi.slash")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(direct == true ? "Direct Wi-Fi" : direct == false ? "Wi-Fi Network" : "Not Connected")
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        } header: {
            Text("Connection")
        } footer: {
            Text(client.connectionMode.detail)
        }
        Section {
            Label("Control traffic never leaves your local network and is end-to-end encrypted.", systemImage: "lock.shield.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Reference list of every trackpad gesture and what it does on the Mac.
private struct TrackpadGesturesView: View {
    private struct Gesture: Identifiable {
        let symbol: String
        let gesture: String
        let action: String
        var id: String { gesture }
    }

    private let pointer: [Gesture] = [
        Gesture(symbol: "hand.point.up.left", gesture: "Move one finger", action: "Move the pointer"),
        Gesture(symbol: "hand.tap", gesture: "Tap", action: "Click (tap twice to double-click)"),
        Gesture(symbol: "hand.tap.fill", gesture: "Two-finger tap", action: "Right-click"),
        Gesture(symbol: "hand.draw", gesture: "Touch and hold, then move", action: "Drag"),
        Gesture(symbol: "arrow.up.and.down.and.arrow.left.and.right", gesture: "Two-finger move", action: "Scroll"),
        Gesture(symbol: "plus.magnifyingglass", gesture: "Pinch with two fingers", action: "Zoom in or out"),
        Gesture(symbol: "arrow.left.arrow.right", gesture: "Swipe left or right with two fingers",
                action: "Swipe between pages (Back / Forward)"),
        Gesture(symbol: "text.magnifyingglass", gesture: "Three-finger tap", action: "Look up"),
        Gesture(symbol: "hand.point.up.braille", gesture: "Press firmly (3D Touch iPhones)", action: "Force click / look up"),
    ]

    private let system: [Gesture] = [
        Gesture(symbol: "rectangle.3.group", gesture: "Swipe up with three or four fingers", action: "Mission Control"),
        Gesture(symbol: "rectangle.stack", gesture: "Swipe down with three or four fingers", action: "App Exposé"),
        Gesture(symbol: "rectangle.lefthalf.inset.filled.arrow.left", gesture: "Swipe left or right with three or four fingers",
                action: "Move between Spaces and full-screen apps"),
        Gesture(symbol: "macwindow.on.rectangle", gesture: "Spread four fingers", action: "Show Desktop"),
    ]

    var body: some View {
        List {
            Section("Point & Click, Scroll & Zoom") {
                ForEach(pointer) { row($0) }
            }
            Section {
                ForEach(system) { row($0) }
            } header: {
                Text("More Gestures")
            } footer: {
                Text("System gestures use your Mac’s keyboard shortcuts (System Settings › Keyboard › Keyboard Shortcuts › Mission Control). If one doesn’t work, check that shortcut is turned on.")
            }
        }
        .navigationTitle("Trackpad Gestures")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .remoteBackground()
    }

    private func row(_ gesture: Gesture) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(gesture.gesture)
                Text(gesture.action).font(.callout).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: gesture.symbol).foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shown while pairing: the code to compare and the confirmation button.
struct PairingSheet: View {
    @Environment(RemoteClient.self) private var client
    let hostName: String
    let code: String?
    let confirmed: Bool

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "macbook.and.iphone")
                .font(.system(size: 54))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, isActive: code == nil || confirmed)
                .padding(.top, 28)

            VStack(spacing: 8) {
                Text("Pair with \(hostName)").font(.title2.weight(.bold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let code {
                CodeView(code: code)
            } else {
                ProgressView().controlSize(.large).frame(height: 64)
            }

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                if code != nil, !confirmed {
                    Button {
                        client.confirmPairingCode()
                    } label: {
                        Text("Codes Match").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
                Button {
                    client.disconnect()
                } label: {
                    Text(confirmed || code == nil ? "Cancel" : "Codes Don’t Match").frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
    }

    private var subtitle: String {
        if code == nil { return "Connecting…" }
        if confirmed { return "Now click **Pair** on your Mac." }
        return "Check that your Mac shows the same code."
    }
}

private struct CodeView: View {
    let code: String

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(Array(code.enumerated()), id: \.offset) { index, digit in
                    Text(String(digit))
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 44, height: 60)
                        .glassEffect(.regular.tint(.accentColor.opacity(0.15)), in: .rect(cornerRadius: 14))
                        .padding(.leading, index == 3 ? 12 : 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
    }
}
