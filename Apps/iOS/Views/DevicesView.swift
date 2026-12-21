import MacRemoteKit
import SwiftUI

/// Device picker and settings.
struct DevicesView: View {
    @Environment(RemoteClient.self) private var client
    @State private var addingByAddress = false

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
                                if host.hasManualAddress {
                                    Button("Remove Address", systemImage: "network.slash") { client.removeManualHost(host.id) }
                                }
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
                        if host.hasManualAddress {
                            HostRow(host: host)
                                .swipeActions {
                                    Button("Remove", systemImage: "trash", role: .destructive) { client.removeManualHost(host.id) }
                                }
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) { client.removeManualHost(host.id) }
                                }
                        } else {
                            HostRow(host: host)
                        }
                    }
                    Button {
                        addingByAddress = true
                    } label: {
                        Label("Add Mac by Address", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Nearby")
                } footer: {
                    Text("New Macs need a one-time pairing: you’ll confirm the same 6-digit code on both screens. Using Tailscale? Add your Mac by address.")
                }

                SettingsSection()
            }
            .navigationTitle("Macs")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Mac by Address", systemImage: "plus") { addingByAddress = true }
                }
            }
            .scrollContentBackground(.hidden)
            .remoteBackground()
            .sheet(isPresented: $addingByAddress) {
                AddByAddressSheet()
            }
        }
    }
}

/// Adds a Mac by IP address or hostname, for networks where Bonjour doesn't reach (e.g. Tailscale).
private struct AddByAddressSheet: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var port = String(ProtocolInfo.defaultPort)
    @FocusState private var addressFocused: Bool

    private var parsed: (host: String, port: UInt16)? {
        RemoteClient.ManualHost.parse(address: address, port: port)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("100.101.102.103 or my-mac.tailnet.ts.net", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($addressFocused)
                        .submitLabel(.done)
                        .onSubmit(add)
                    LabeledContent("Port") {
                        TextField("Port", text: $port)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Address")
                } footer: {
                    Text("Use this for Tailscale or another network where your Mac doesn’t appear automatically. Find the address in the MacRemote menu on your Mac.")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Add Mac by Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(parsed == nil)
                }
            }
            .onAppear { addressFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        guard let parsed else { return }
        client.addManualHost(host: parsed.host, port: parsed.port)
        dismiss()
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
        case .available:
            if let address = host.viaAddress {
                host.isTrusted ? "Via \(address)" : "\(address) — tap to pair"
            } else {
                host.isTrusted ? "Available" : "New — tap to pair"
            }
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
            Toggle("Haptics", isOn: $haptics)
        }
        Section {
            Label("Control traffic goes directly between your devices and is end-to-end encrypted.", systemImage: "lock.shield.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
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
