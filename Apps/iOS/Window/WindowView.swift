import MacRemoteKit
import SwiftUI
import UIKit

/// Window: a live view of the Mac's screen with zoom, pan, display switching and built-in remote control.
///
/// The screen sits in a card under the top bar and the open tool (trackpad or keyboard) takes the space below
/// it, like the Trackpad tab's split view. With no tool open the card is as large as it can be and shortcuts to
/// the tools fill the rest. With the keyboard up everything sits above it, so the keyboard never covers the screen.
struct WindowView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Binding var selection: Tabs

    @AppStorage(RemoteSettings.pointerSpeed) private var speed = RemoteSettings.defaultPointerSpeed
    @AppStorage(RemoteSettings.naturalScrolling) private var naturalScrolling = true
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @AppStorage("windowShowsStats") private var showsStats = false

    @State private var controller = WindowViewerController()
    @State private var mode = WindowInteractionMode.view
    @State private var isFullScreen = false
    @State private var chromeVisible = true
    @State private var showsTrackpad = false
    @State private var isTyping = false
    @State private var modifiers: KeyModifiers = []
    @State private var typed = ""
    @State private var isZoomed = false
    @State private var isDragging = false
    @State private var isOnScreen = false

    private var model: WindowStreamModel { client.window }
    /// Every capsule and circle in the top bar shares this height.
    private static let barHeight: CGFloat = 40
    /// Every button in the bottom toolbar shares this height.
    private static let controlHeight: CGFloat = 44
    /// Space between the stacked pieces (top bar, screen, tool, toolbar).
    private static let spacing: CGFloat = 12
    /// The screen card's corners, the same as the Trackpad tab's screen preview.
    private static let cardRadius: CGFloat = 20
    /// The trackpad surface's corners, the same as the Trackpad tab's.
    private static let surfaceRadius: CGFloat = 36

    /// Landscape on iPhone: the tool sits beside the screen instead of under it.
    private var isWide: Bool { verticalSizeClass == .compact }

    var body: some View {
        Group {
            if !client.isConnected {
                NotConnectedView(selection: $selection)
            } else if !client.supportsWindow {
                ContentUnavailableView {
                    Label("Update MacRemote Host", systemImage: "arrow.down.app")
                } description: {
                    Text("Window needs the latest MacRemote Host on your Mac.")
                }
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.opacity(isFullScreen ? 1 : 0).ignoresSafeArea() }
        .remoteBackground()
        .toolbarVisibility(isFullScreen ? .hidden : .automatic, for: .tabBar)
        .statusBarHidden(isFullScreen)
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .onAppear {
            isOnScreen = true
            model.setViewerVisible(scenePhase == .active, viewer: "window")
            OrientationLock.allowLandscape(true)
        }
        .onDisappear {
            isOnScreen = false
            model.setViewerVisible(false, viewer: "window")
            isTyping = false
            isFullScreen = false
            OrientationLock.allowLandscape(false)
        }
        .onChange(of: scenePhase) { _, phase in
            if isOnScreen { model.setViewerVisible(phase == .active, viewer: "window") }
        }
        // One tool at a time: the trackpad and the keyboard both want the space under the screen.
        .onChange(of: isTyping) { _, typing in if typing { showsTrackpad = false } }
        .onChange(of: showsTrackpad) { _, shows in if shows { isTyping = false } }
        .animation(.smooth(duration: 0.25), value: chromeVisible)
        .animation(.smooth(duration: 0.35), value: showsTrackpad)
        .animation(.smooth(duration: 0.35), value: isTyping)
        .animation(.smooth(duration: 0.3), value: isFullScreen)
        .animation(.smooth(duration: 0.25), value: showsStats)
        #if DEBUG
        .task(id: model.hasFrame) { await applyScreenshotHooks() }
        #endif
    }

    #if DEBUG
    @State private var appliedScreenshotHooks = false

    /// Screenshot hooks (Debug builds only), read once from launch arguments when the first frame arrives:
    /// `-WindowZoom 3 -WindowZoomCenter 0.3,0.4` (center as 0...1 of the display), `-WindowMode control`,
    /// `-WindowFullScreen YES`, `-WindowShowsTrackpad YES`, `-WindowShowsKeyboard YES`, `-WindowLandscape YES`.
    /// (`-windowShowsStats YES` already works through @AppStorage.)
    private func applyScreenshotHooks() async {
        let defaults = UserDefaults.standard
        guard model.hasFrame, !appliedScreenshotHooks else { return }
        appliedScreenshotHooks = true
        if defaults.string(forKey: "WindowMode") == "control" { mode = .control }
        if defaults.bool(forKey: "WindowShowsTrackpad") { showsTrackpad = true }
        if defaults.bool(forKey: "WindowShowsKeyboard") {
            isTyping = true
            if let text = defaults.string(forKey: "WindowTypedText") { typed = text }
        }
        if defaults.bool(forKey: "WindowFullScreen") { isFullScreen = true }
        if defaults.bool(forKey: "WindowLandscape"),
           let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight), errorHandler: OrientationLock.ignoreGeometryError)
        }
        let zoom = defaults.double(forKey: "WindowZoom")
        guard zoom > 1 else { return }
        try? await Task.sleep(for: .seconds(1.5)) // let layout (and any rotation) settle first
        let parts = (defaults.string(forKey: "WindowZoomCenter") ?? "").split(separator: ",").compactMap { Double($0) }
        let center = parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : CGPoint(x: 0.5, y: 0.5)
        controller.debugZoom(scale: zoom, normalizedCenter: center)
    }
    #endif

    // MARK: Layout

    /// The display's shape (width / height), so the card hugs the screen with no bars.
    private var displayAspect: CGFloat {
        model.currentDisplay.map { CGFloat($0.pointWidth) / CGFloat(max($0.pointHeight, 1)) } ?? 16.0 / 10.0
    }

    private var content: some View {
        // The screen card keeps the same place in the hierarchy in every state (split, full screen, rotated),
        // so the viewer is never rebuilt and the zoom survives every change.
        VStack(spacing: isFullScreen ? 0 : Self.spacing) {
            if !isFullScreen {
                topBar
                if showsStats { StatsPanel(model: model).transition(.move(edge: .top).combined(with: .opacity)) }
            }

            let split = isWide ? AnyLayout(HStackLayout(spacing: Self.spacing)) : AnyLayout(VStackLayout(spacing: Self.spacing))
            split {
                screenCard
                    .layoutPriority(1)
                if !isFullScreen {
                    toolArea
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay { statusOverlay }

            if !isFullScreen {
                controlBar
            }
        }
        .padding(.horizontal, isFullScreen ? 0 : 12)
        .padding(.bottom, isFullScreen ? 0 : 8)
        .overlay {
            if isFullScreen && chromeVisible { fullScreenChrome.transition(.opacity) }
        }
        .background {
            KeyCaptureView(isActive: $isTyping, onText: { text in
                typed = RemoteTyping.appending(text, to: typed)
                RemoteTyping.send(text, modifiers: &modifiers, client: client)
            }, onDelete: {
                if !typed.isEmpty { typed.removeLast() }
                client.send(.key(code: MacKeyCode.delete, modifiers: modifiers))
            })
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .accessibilityHidden(true)
        }
    }

    /// The Mac's live screen. A rounded card shaped like the display in the split; edge to edge in full screen.
    private var screenCard: some View {
        AspectFitLayout(aspect: displayAspect, fills: isFullScreen) {
            ZStack {
                WindowViewer(model: model, controller: controller, mode: mode, isActive: isOnScreen,
                             displaySize: model.currentDisplay.map { CGSize(width: $0.pointWidth, height: $0.pointHeight) },
                             onZoomChange: { zoom in
                                 let zoomed = zoom > 1.01
                                 if zoomed != isZoomed { isZoomed = zoomed }
                             },
                             onSingleTap: {
                                 if isFullScreen { chromeVisible.toggle() }
                             },
                             sendCommand: { client.send($0) })
                    .opacity(model.hasFrame ? 1 : 0)
                if !model.hasFrame, case .starting = model.phase {
                    ProgressView()
                }
            }
            .clipShape(.rect(cornerRadius: isFullScreen ? 0 : Self.cardRadius))
            .glassEffect(isFullScreen ? .identity : .regular, in: .rect(cornerRadius: isFullScreen ? 0 : Self.cardRadius))
            // In Control mode touches go to the Mac, so the card says so with an accent edge.
            .overlay {
                RoundedRectangle(cornerRadius: Self.cardRadius)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
                    .opacity(mode == .control && !isFullScreen ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .animation(.smooth(duration: 0.25), value: mode)
        }
        // The keyboard sits under the split, never over the screen; full screen keeps the screen still under it.
        .ignoresSafeArea(.all, edges: isFullScreen ? .all : [])
    }

    /// Whatever goes with the screen: the trackpad, the keyboard keys, or shortcuts to them.
    @ViewBuilder private var toolArea: some View {
        if showsTrackpad {
            trackpadTool
                .transition(.move(edge: isWide ? .trailing : .bottom).combined(with: .opacity))
        } else if isTyping {
            keyboardTool
                .frame(maxHeight: isWide ? .infinity : nil, alignment: .bottom)
                .transition(.move(edge: isWide ? .trailing : .bottom).combined(with: .opacity))
        } else {
            ToolShelf(mode: mode,
                      openTrackpad: { showsTrackpad = true },
                      openKeyboard: { isTyping = true })
                .transition(.opacity)
        }
    }

    // MARK: Status

    @ViewBuilder private var statusOverlay: some View {
        switch model.phase {
        case .starting where !model.hasFrame:
            EmptyView() // The card shows a spinner.
        case .paused(let reason):
            StatusCard(symbol: "pause.circle.fill", tint: .orange, title: "Paused", message: reason)
        case .failed(let error):
            StatusCard(symbol: error.code == .permissionDenied ? "rectangle.dashed.badge.record" : "exclamationmark.triangle.fill",
                       tint: error.code == .permissionDenied ? .purple : .orange,
                       title: error.code == .permissionDenied ? "Allow Screen Recording on your Mac" : "Can’t show the screen",
                       message: error.code == .permissionDenied
                           ? "On the Mac, open System Settings › Privacy & Security › Screen & System Audio Recording and turn on MacRemote Host. It’s only used while Window is open, and nothing is recorded."
                           : error.message,
                       action: ("Try Again", { model.retry() }))
        case .idle where model.stoppedOnMac:
            StatusCard(symbol: "eye.slash.fill", tint: .purple, title: "Stopped on your Mac",
                       message: "Screen sharing was turned off from the Mac’s menu bar.",
                       action: ("Resume", { model.togglePause() }))
        case .idle where model.isPausedByUser:
            StatusCard(symbol: "pause.circle", tint: .secondary, title: "Viewing paused",
                       message: "Your Mac’s screen isn’t being shared.", action: ("Resume", { model.togglePause() }))
        default:
            EmptyView()
        }
    }

    // MARK: Top bar

    /// The widest layout that fits on one line: names drop first from the Mac pill, then from the display
    /// picker, so nothing ever wraps or squeezes into "Ee…" (iPhone portrait shows icons, landscape shows names).
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topBarRow(macName: true, displayName: true)
            topBarRow(macName: false, displayName: true)
            topBarRow(macName: false, displayName: false)
        }
    }

    private func topBarRow(macName: Bool, displayName: Bool) -> some View {
        HStack(spacing: 8) {
            ConnectionPill(showsName: macName, height: Self.barHeight, maxNameWidth: 160)
            if let label = model.qualityLabel {
                LiveBadge(model: model, label: label, height: Self.barHeight) { showsStats.toggle() }
            }
            Spacer(minLength: 0)
            DisplayPicker(model: model, compact: !displayName, height: Self.barHeight)
            Button(isFullScreen ? "Exit Full Screen" : "Full Screen",
                   systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                isFullScreen.toggle()
                chromeVisible = true
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .frame(width: Self.barHeight, height: Self.barHeight)
            .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    // MARK: Full screen

    /// Full screen: the same controls float over the screen (tap the screen to hide or show them).
    private var fullScreenChrome: some View {
        VStack(spacing: 10) {
            topBar
            if showsStats { StatsPanel(model: model).transition(.opacity) }
            Spacer(minLength: 0)
            if showsTrackpad {
                trackpadTool
                    .frame(height: 230)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if isTyping { keyboardTool.transition(.move(edge: .bottom).combined(with: .opacity)) }
            controlBar
        }
        .frame(maxWidth: isWide ? 560 : .infinity)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: Toolbar

    /// One glass bar: touch mode on the left, the tools on the right (filled in the accent color while open).
    private var controlBar: some View {
        HStack(spacing: 6) {
            ModeSwitch(mode: $mode, height: Self.controlHeight)
            Spacer(minLength: 0)
            if isZoomed {
                barButton("Fit to Screen", systemImage: "arrow.down.right.and.arrow.up.left.rectangle", isOn: false) { controller.fit() }
                    .transition(.scale.combined(with: .opacity))
            }
            barButton(showsTrackpad ? "Hide Trackpad" : "Trackpad", systemImage: "hand.point.up.left.fill", isOn: showsTrackpad) {
                showsTrackpad.toggle()
            }
            barButton(isTyping ? "Hide Keyboard" : "Keyboard", systemImage: isTyping ? "keyboard.chevron.compact.down.fill" : "keyboard",
                      isOn: isTyping) {
                isTyping.toggle()
            }
            moreMenu
        }
        .padding(4)
        .frame(maxWidth: isWide ? 520 : .infinity)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: isZoomed)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button("Zoom In", systemImage: "plus.magnifyingglass") { controller.zoomIn() }
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { controller.zoomOut() }
                Button("Fit to Screen", systemImage: "rectangle.arrowtriangle.2.inward") { controller.fit() }
            }
            if model.displays.count > 1 {
                Section("Display") {
                    ForEach(model.displays) { display in
                        Button {
                            model.select(display)
                        } label: {
                            if display.id == model.currentDisplay?.id {
                                Label(display.name, systemImage: "checkmark")
                            } else {
                                Text(display.name)
                            }
                        }
                    }
                }
            }
            Section {
                Button(model.isPausedByUser ? "Resume Viewing" : "Pause Viewing",
                       systemImage: model.isPausedByUser ? "play.fill" : "pause.fill") { model.togglePause() }
                Toggle("Stream Details", systemImage: "chart.bar.xaxis", isOn: $showsStats)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: Self.controlHeight, height: Self.controlHeight)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More viewer options")
    }

    private func barButton(_ title: String, systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.headline)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? .white : .primary)
                .frame(width: Self.controlHeight, height: Self.controlHeight)
                .background {
                    Circle().fill(Color.accentColor).opacity(isOn ? 1 : 0)
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn)
    }

    // MARK: Tools

    /// The Trackpad tab's surface and click buttons, sized to the space the screen leaves.
    private var trackpadTool: some View {
        VStack(spacing: Self.spacing) {
            ZStack {
                TrackpadSurface(speed: speed, naturalScrolling: naturalScrolling, haptics: haptics, swipeBetweenPages: false,
                                isDragging: $isDragging) { client.send($0) }
                TrackpadHints(compact: true, isDragging: isDragging)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
            .glassEffect(.regular.tint(isDragging ? Color.accentColor.opacity(0.25) : .clear), in: .rect(cornerRadius: Self.surfaceRadius))
            .animation(.smooth, value: isDragging)

            GlassEffectContainer(spacing: Self.spacing) {
                HStack(spacing: Self.spacing) {
                    ClickButton(title: "Left Click", button: .left, height: 52)
                    ClickButton(title: "Right Click", button: .right, height: 52)
                }
            }
        }
    }

    /// What you type and the keys the iOS keyboard lacks. It sits right above the keyboard, under the screen.
    private var keyboardTool: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
                TypingPreview(text: typed, isTyping: isTyping, placeholder: "Type to send keys to your Mac", minHeight: 0)
                    .lineLimit(1)
                if !typed.isEmpty {
                    // Clears only this preview; nothing is deleted on the Mac.
                    Button("Clear", systemImage: "xmark.circle.fill") { typed = "" }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear typed text preview")
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .glassEffect(.regular, in: .capsule)
            .contentShape(.capsule)
            .onTapGesture { isTyping = true }
            .animation(.snappy, value: typed.isEmpty)

            WindowKeyRow(modifiers: $modifiers)
        }
    }
}

/// Sizes its one subview to the largest rectangle of the given shape that fits, or to all of the space offered
/// when `fills` is on (full screen). Unlike `.aspectRatio`, switching between the two keeps the subview's identity.
private struct AspectFitLayout: Layout {
    var aspect: CGFloat
    var fills: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ratio = max(aspect, 0.1)
        switch (proposal.width, proposal.height) {
        case let (width?, height?):
            if fills { return CGSize(width: width, height: height) }
            let fitWidth = min(width, height * ratio)
            return CGSize(width: fitWidth, height: fitWidth / ratio)
        case let (width?, nil):
            return CGSize(width: width, height: width / ratio)
        case let (nil, height?):
            return CGSize(width: height * ratio, height: height)
        case (nil, nil):
            return CGSize(width: 320, height: 320 / ratio)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

/// Shown under the screen while no tool is open: the two tools as large targets, and what touch does right now.
private struct ToolShelf: View {
    let mode: WindowInteractionMode
    let openTrackpad: () -> Void
    let openKeyboard: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    ToolTile(title: "Trackpad", subtitle: "Move, click and scroll",
                             systemImage: "hand.point.up.left.fill", action: openTrackpad)
                    ToolTile(title: "Keyboard", subtitle: "Type into the focused app",
                             systemImage: "keyboard", action: openKeyboard)
                }
            }
            .frame(maxHeight: .infinity)
            hint
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var hint: some View {
        Label(mode == .view ? "Pinch to zoom · Double-tap to zoom in · Drag to pan"
                            : "Tap to click · Touch and hold to right-click · Drag to point",
              systemImage: mode == .view ? "hand.pinch" : "cursorarrow.click.2")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.opacity)
            .animation(.smooth, value: mode)
            .frame(maxWidth: .infinity)
    }
}

private struct ToolTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(height: 36)
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .accessibilityHint(subtitle)
    }
}

/// The keys an iOS keyboard doesn't have: latching modifiers (they apply to the next key, then release),
/// Escape, Tab, the arrows, Delete and Return. Two rows when there's room, otherwise one row that scrolls sideways.
private struct WindowKeyRow: View {
    @Environment(RemoteClient.self) private var client
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @Binding var modifiers: KeyModifiers
    @State private var taps = 0

    private enum Key {
        case modifier(KeyModifiers)
        case code(UInt16)
    }

    private struct Item: Identifiable {
        let name: String
        let label: KeyLabel
        let key: Key
        var id: String { name }
    }

    private enum KeyLabel {
        case symbol(String)
        case text(String)
    }

    private let top: [Item] = [
        Item(name: "Command", label: .symbol("command"), key: .modifier(.command)),
        Item(name: "Option", label: .symbol("option"), key: .modifier(.option)),
        Item(name: "Control", label: .symbol("control"), key: .modifier(.control)),
        Item(name: "Shift", label: .symbol("shift"), key: .modifier(.shift)),
        Item(name: "Escape", label: .text("esc"), key: .code(MacKeyCode.escape)),
        Item(name: "Tab", label: .symbol("arrow.right.to.line"), key: .code(MacKeyCode.tab)),
    ]
    private let bottom: [Item] = [
        Item(name: "Left", label: .symbol("arrow.left"), key: .code(MacKeyCode.leftArrow)),
        Item(name: "Up", label: .symbol("arrow.up"), key: .code(MacKeyCode.upArrow)),
        Item(name: "Down", label: .symbol("arrow.down"), key: .code(MacKeyCode.downArrow)),
        Item(name: "Right", label: .symbol("arrow.right"), key: .code(MacKeyCode.rightArrow)),
        Item(name: "Delete", label: .symbol("delete.left"), key: .code(MacKeyCode.delete)),
        Item(name: "Return", label: .symbol("return"), key: .code(MacKeyCode.returnKey)),
    ]

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 8) {
                    row(top, flexible: true)
                    row(bottom, flexible: true)
                }
                ScrollView(.horizontal) {
                    row(top + bottom, flexible: false)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
    }

    private func row(_ items: [Item], flexible: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                key(item, flexible: flexible)
            }
        }
    }

    private func key(_ item: Item, flexible: Bool) -> some View {
        let isOn: Bool = if case .modifier(let modifier) = item.key { modifiers.contains(modifier) } else { false }
        return Button {
            switch item.key {
            case .modifier(let modifier):
                if isOn { modifiers.remove(modifier) } else { modifiers.insert(modifier) }
            case .code(let code):
                taps += 1
                client.send(.key(code: code, modifiers: modifiers))
                modifiers = []
            }
        } label: {
            Group {
                switch item.label {
                case .symbol(let name): Image(systemName: name).font(.body.weight(.semibold))
                case .text(let text): Text(text).font(.subheadline.weight(.semibold))
                }
            }
            .frame(minWidth: 44, maxWidth: flexible ? .infinity : 50, minHeight: 44)
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? .white : .primary)
        .glassEffect(isOn ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: 14))
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Switches which Mac display is shown. Only appears when the Mac has more than one.
struct DisplayPicker: View {
    let model: WindowStreamModel
    /// Icon only, no display name.
    var compact = false
    /// Fixed capsule height, to line up with neighbouring controls.
    var height: CGFloat?

    var body: some View {
        if model.displays.count > 1 {
            Menu {
                Picker("Display", selection: Binding(
                    get: { model.currentDisplay?.id ?? model.displays.first(where: \.isMain)?.id ?? 0 },
                    set: { id in if let display = model.displays.first(where: { $0.id == id }) { model.select(display) } }
                )) {
                    ForEach(model.displays) { display in
                        Label("\(display.name) · \(display.pixelWidth)×\(display.pixelHeight)",
                              systemImage: display.isMain ? "laptopcomputer" : "display")
                            .tag(display.id)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "display.2")
                    if !compact {
                        Text(model.currentDisplay?.name ?? "Display")
                            .lineLimit(1)
                            .frame(maxWidth: 110)
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, height == nil ? 8 : 0)
                .frame(height: height)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Display: \(model.currentDisplay?.name ?? "unknown"). Choose another display")
        }
    }
}

/// Centered message over the viewer.
private struct StatusCard: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    var action: (String, () -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(tint).symbolRenderingMode(.hierarchical)
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1).buttonStyle(.glassProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: 360)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(24)
    }
}

/// The LIVE capsule: resolution tier and frame rate, with the real end-to-end latency of the last 30 seconds
/// drawn as a tiny line. Tapping it shows the stream details.
private struct LiveBadge: View {
    let model: WindowStreamModel
    let label: String
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        let latency = model.history.map(\.latencyMilliseconds)
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(.red).frame(width: 6, height: 6)
                Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.red)
                Sparkline(values: latency, minimumMax: 100, color: model.qualityLevel.color)
                    .frame(width: 28, height: 12)
                Text(label).font(.caption.weight(.semibold)).monospacedDigit()
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: height)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Live, \(label)")
        .accessibilityValue(Sparkline.describe(latency, name: "Latency", unit: "ms"))
        .accessibilityHint("Shows stream details")
    }
}

/// Stream details: capture/encode/decode rates, bitrate, delivered rate, latency, drops, resolution, each rate
/// with its real history over the last 30 seconds.
private struct StatsPanel: View {
    let model: WindowStreamModel

    var body: some View {
        let stats = model.hostStats
        let history = model.history
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            row("Resolution", stats.map { "\($0.width)×\($0.height)" } ?? "-")
            row("Mode", model.info?.mode.capitalized ?? "-")
            row("Capture / Encode", stats.map { "\(Int($0.captureFPS)) / \(Int($0.encodeFPS)) fps" } ?? "-",
                history.map(\.encodeFPS), minimumMax: 30, color: .accentColor)
            row("Decode", "\(Int(model.decodeFPS)) fps", history.map(\.decodeFPS), minimumMax: 30, color: .accentColor)
            row("Target Bitrate", stats.map { Self.rate($0.bitrate) } ?? "-",
                history.map(\.bitrate), minimumMax: 1_000_000, color: .purple)
            // Acked bytes per second: what actually reached the phone. Tiny on a static screen (nothing to send).
            row("Delivered", stats.map { Self.rate($0.estimatedBandwidth) } ?? "-",
                history.map(\.delivered), minimumMax: 1_000_000, color: .purple)
            row("Latency", stats.map { "\(Int($0.latencyMilliseconds)) ms" } ?? "-",
                history.map(\.latencyMilliseconds), minimumMax: 100, color: model.qualityLevel.color)
            row("Skipped / Dropped", "\(stats?.skippedFrames ?? 0) / \(model.droppedFrames)")
        }
        .font(.caption2.monospacedDigit())
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String, _ series: [Double]? = nil, minimumMax: Double = 1,
                     color: Color = .accentColor) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
            if let series {
                Sparkline(values: series, minimumMax: minimumMax, color: color)
                    .frame(width: 48, height: 14)
            } else {
                Color.clear.frame(width: 48, height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    static func rate(_ bits: Int) -> String {
        bits >= 1_000_000 ? String(format: "%.1f Mb/s", Double(bits) / 1_000_000) : "\(bits / 1000) kb/s"
    }
}

extension WindowStreamModel.QualityLevel {
    var color: Color {
        switch self {
        case .good: .green
        case .fair: .yellow
        case .poor: .red
        }
    }
}

/// A tiny line chart of a metric's recent history, newest sample at the right edge.
///
/// The scale is fixed at 0 and tops out at the larger of the largest sample and `minimumMax`, so a steady value
/// draws a truly flat line and small jitter doesn't fill the whole height.
struct Sparkline: View {
    let values: [Double]
    let minimumMax: Double
    let color: Color
    var capacity = WindowStreamModel.historyLength

    var body: some View {
        Canvas { context, size in
            let samples = values.suffix(capacity).map { $0.isFinite ? max(0, $0) : 0 }
            let lineWidth: CGFloat = 1.5
            let height = size.height - lineWidth
            // Baseline (the zero line), so an empty or all-zero history still reads as a chart.
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - lineWidth / 2))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - lineWidth / 2))
            context.stroke(baseline, with: .color(color.opacity(0.25)), lineWidth: 1)
            guard let last = samples.last else { return }

            let top = max(samples.max() ?? 0, minimumMax)
            let step = size.width / CGFloat(max(capacity - 1, 1))
            let start = size.width - step * CGFloat(samples.count - 1)
            func point(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(x: start + step * CGFloat(index), y: lineWidth / 2 + height * (1 - CGFloat(value / top)))
            }
            var line = Path()
            for (index, value) in samples.enumerated() {
                if index == 0 { line.move(to: point(index, value)) } else { line.addLine(to: point(index, value)) }
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: start, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            // The newest sample as a dot, so a single sample is visible too.
            let end = point(samples.count - 1, last)
            context.fill(Path(ellipseIn: CGRect(x: end.x - 1.5, y: end.y - 1.5, width: 3, height: 3)), with: .color(color))
        }
        .accessibilityHidden(true)
    }

    /// "Latency 73 ms, steady" for VoiceOver: the newest value and which way it's heading.
    static func describe(_ values: [Double], name: String, unit: String) -> String {
        guard let last = values.last else { return "\(name) not measured yet" }
        let recent = values.suffix(5), earlier = values.dropLast(5).suffix(5)
        var trend = "steady"
        if !earlier.isEmpty {
            let now = recent.reduce(0, +) / Double(recent.count)
            let before = earlier.reduce(0, +) / Double(earlier.count)
            let change = now - before
            if abs(change) > max(10, before * 0.2) { trend = change > 0 ? "rising" : "falling" }
        }
        return "\(name) \(Int(last)) \(unit), \(trend)"
    }
}

/// View / Control switch: a capsule track inside the toolbar, the same height as the round buttons next to it.
private struct ModeSwitch: View {
    @Binding var mode: WindowInteractionMode
    let height: CGFloat
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            segment(.view, title: "View")
            segment(.control, title: "Control")
        }
        .padding(3)
        .frame(height: height)
        .background(.primary.opacity(0.07), in: .capsule)
        .sensoryFeedback(.selection, trigger: mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Touch mode")
        .accessibilityHint("View zooms and pans. Control clicks where you tap.")
    }

    private func segment(_ value: WindowInteractionMode, title: String) -> some View {
        let isSelected = mode == value
        return Button {
            withAnimation(.snappy) { mode = value }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
                .background {
                    if isSelected {
                        Capsule().fill(.white.opacity(0.18)).matchedGeometryEffect(id: "selected", in: selection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
