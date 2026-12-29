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
    /// The app whose long-press menu is open.
    @State private var menuApp: AppInfo?

    var body: some View {
        if client.apps.isEmpty {
            Text("No apps yet. Add apps in MacRemote Host › Settings on your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 16) {
                ForEach(client.apps) { app in
                    // Older hosts don't build menus: long-press stays a plain tap there.
                    AppTile(app: app, isFrontmost: client.hostState?.frontmostBundleID == app.bundleID,
                            longPress: client.supportsAppActions ? { menuApp = app } : nil) {
                        client.send(app.isRunning ? .activateApp(bundleID: app.bundleID) : .launchApp(bundleID: app.bundleID))
                    }
                }
            }
            .sheet(item: $menuApp) { app in
                AppActionsSheet(app: app)
            }
            #if DEBUG
            // Screenshot hook (Debug only): `-ScreenshotAppActions <bundle ID>` opens that app's menu at launch.
            .task {
                guard let bundleID = UserDefaults.standard.string(forKey: "ScreenshotAppActions"), menuApp == nil else { return }
                try? await Task.sleep(for: .seconds(0.6))
                menuApp = client.apps.first { $0.bundleID == bundleID }
            }
            #endif
        }
    }
}

private struct AppTile: View {
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let app: AppInfo
    let isFrontmost: Bool
    /// Opens the app's menu; nil when the Mac doesn't support app actions.
    var longPress: (() -> Void)?
    let action: () -> Void
    @State private var taps = 0
    @State private var holds = 0
    @State private var isPressing = false

    var body: some View {
        if let longPress {
            label
                .scaleEffect(isPressing ? 0.92 : 1)
                .animation(.spring(duration: 0.25), value: isPressing)
                .onTapGesture {
                    taps += 1
                    action()
                }
                .onLongPressGesture(minimumDuration: 0.4) {
                    holds += 1
                    longPress()
                } onPressingChanged: { isPressing = $0 }
                .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
                .sensoryFeedback(.impact(weight: .light), trigger: holds) { _, _ in haptics }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(app.isRunning ? "\(app.name), running" : app.name)
                .accessibilityHint(app.isRunning ? "Switches to this app. Touch and hold for more." : "Opens this app. Touch and hold for more.")
                .accessibilityAction { action() }
                .accessibilityAction(named: "More Actions") { longPress() }
        } else {
            Button {
                taps += 1
                action()
            } label: {
                label
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
            .accessibilityLabel(app.isRunning ? "\(app.name), running" : app.name)
            .accessibilityHint(app.isRunning ? "Switches to this app" : "Opens this app")
        }
    }

    private var label: some View {
        VStack(spacing: 6) {
            AppIcon(app: app)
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
}

private struct AppIcon: View {
    let app: AppInfo

    var body: some View {
        if let data = app.icon, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().interpolation(.high)
        } else {
            Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
        }
    }
}

/// Long-press menu for one app, built by the Mac: browser tabs, New Tab, New Window, Hide, Quit.
private struct AppActionsSheet: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let app: AppInfo
    @State private var confirming: AppAction?
    @State private var timedOut = false
    @State private var runs = 0
    @State private var detent: PresentationDetent = {
        #if DEBUG
        // Screenshot hook (Debug only): `-ScreenshotSheetDetent large` opens the menu full height.
        if UserDefaults.standard.string(forKey: "ScreenshotSheetDetent") == "large" { return .large }
        #endif
        return .medium
    }()

    private var menu: AppActions? {
        guard let menu = client.appActions, menu.bundleID == app.bundleID else { return nil }
        return menu
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let menu {
                        if menu.sections.isEmpty {
                            message("There’s nothing to do with \(app.name) right now.")
                        }
                        ForEach(Array(menu.sections.enumerated()), id: \.offset) { _, section in
                            sectionView(section)
                        }
                        if let hint = menu.hint {
                            Label(hint, systemImage: "hand.raised.fill")
                                .font(.footnote)
                                .symbolRenderingMode(.multicolor)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassEffect(.regular.tint(.orange.opacity(0.15)), in: .rect(cornerRadius: 20))
                        }
                    } else if timedOut {
                        message("The Mac didn’t answer.")
                        sectionView(AppActionSection(title: "", actions: [
                            AppAction(id: AppActionKind.open.id, title: app.isRunning ? "Switch To" : "Open", systemImage: "arrow.up.forward.app"),
                        ]))
                    } else {
                        ProgressView("Asking the Mac…")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .padding(16)
                .animation(.default, value: menu)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        AppIcon(app: app).frame(width: 24, height: 24)
                        Text(app.name).font(.headline).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .sensoryFeedback(.impact(weight: .light), trigger: runs) { _, _ in haptics }
        .task {
            client.requestAppActions(for: app.bundleID)
            try? await Task.sleep(for: .seconds(6))
            if menu == nil { timedOut = true }
        }
        .onDisappear { client.cancelAppActions() }
        .confirmationDialog("\(confirming?.title ?? "Quit")?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { action in
            Button(action.title, role: .destructive) { perform(action) }
        } message: { _ in
            Text("If something isn’t saved, the app asks on the Mac first.")
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionView(_ section: AppActionSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !section.title.isEmpty {
                Text(section.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 0) {
                ForEach(Array(section.actions.enumerated()), id: \.element.id) { index, action in
                    if index > 0 { Divider().padding(.leading, 50) }
                    row(action)
                }
            }
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
    }

    private func row(_ action: AppAction) -> some View {
        let destructive = action.style == .destructive
        return Button {
            if destructive { confirming = action } else { perform(action) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: Self.symbol(action.systemImage))
                    .font(.body.weight(.medium))
                    .frame(width: 26)
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title)
                        .foregroundStyle(destructive ? Color.red : Color.primary)
                        .lineLimit(1)
                    if let subtitle = action.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if action.isActive == true {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(action.isActive == true ? "Current tab" : "")
    }

    /// Symbols come from the Mac; fall back for one this iOS doesn't have.
    private static func symbol(_ name: String?) -> String {
        guard let name, UIImage(systemName: name) != nil else { return "circle" }
        return name
    }

    private func perform(_ action: AppAction) {
        runs += 1
        if menu == nil {
            // The Mac never answered: plain Open / Switch To, which every host understands.
            client.send(app.isRunning ? .activateApp(bundleID: app.bundleID) : .launchApp(bundleID: app.bundleID))
        } else {
            client.send(.appAction(bundleID: app.bundleID, actionID: action.id))
        }
        dismiss()
    }
}
