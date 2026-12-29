import AppKit
import MacRemoteKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings window: launch-at-login and the list of apps the iPhone may open.
struct HostSettingsView: View {
    @Environment(HostController.self) private var host

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Apps", systemImage: "square.grid.2x2") { AppAllowlistSettings() }
        }
        .frame(width: 480, height: 420)
    }
}

private struct GeneralSettings: View {
    @Environment(HostController.self) private var host

    var body: some View {
        @Bindable var host = host
        Form {
            Section {
                Toggle("Open at Login", isOn: Binding(get: { host.launchAtLogin }, set: { host.launchAtLogin = $0 }))
                Toggle("Allow New Phones to Pair", isOn: $host.allowPairing)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Receive Files from Phones", isOn: $host.receiveFiles)
                    Text("Photos, videos and files you send from a paired phone are saved in Downloads › MacDrop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Connection", selection: $host.connectionMode) {
                        ForEach(ConnectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    Text(host.connectionMode.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if host.canPostEvents {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow…") { host.requestAccessibility() }
                    }
                }
                LabeledContent("Screen Recording") {
                    if host.canCaptureScreen {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow…") { host.requestScreenRecording() }
                    }
                }
                Text("Screen Recording is only used by Window, when you open it on your phone. Accessibility is needed for media keys, trackpad, keyboard, lock and brightness. Track info asks for Automation access the first time Music, Spotify, Safari or Chrome is used. Safari and Chrome may also need JavaScript from Apple Events enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Privacy") {
                Text("Everything stays on your local network. Pairing uses a code you confirm on both devices, and every session is end-to-end encrypted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppAllowlistSettings: View {
    @Environment(HostController.self) private var host
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your phone can open these apps. It can also switch to any app that’s already running.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List(selection: $selection) {
                ForEach(host.apps.allowlist, id: \.self) { bundleID in
                    AllowlistRow(bundleID: bundleID).tag(bundleID)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            HStack {
                Button("Add App…", systemImage: "plus", action: addApp)
                Button("Remove", systemImage: "minus") {
                    if let selection { host.apps.disallow(selection) }
                    selection = nil
                }
                .disabled(selection == nil)
                Spacer()
            }
            .compatGlassButton()
        }
        .padding()
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Allow"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { host.apps.allow(id) }
        }
    }
}

private struct AllowlistRow: View {
    let bundleID: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                Text(MacApplicationEngine.displayName(at: url))
            } else {
                Image(systemName: "questionmark.app.dashed").frame(width: 24, height: 24)
                Text(bundleID).foregroundStyle(.secondary)
            }
        }
    }
}
