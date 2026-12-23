import MacRemoteKit
import SwiftUI

/// Window: a live view of the Mac's screen with zoom, pan, display switching and built-in remote control.
struct WindowView: View {
    @Environment(RemoteClient.self) private var client
    @Environment(\.scenePhase) private var scenePhase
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
                viewer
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
        .animation(.smooth(duration: 0.25), value: chromeVisible)
        .animation(.smooth(duration: 0.25), value: showsTrackpad)
        .animation(.smooth(duration: 0.3), value: isFullScreen)
    }

    // MARK: Viewer

    private var viewer: some View {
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
                // The keyboard slides over the viewer instead of squashing it (which would reset the zoom).
                .ignoresSafeArea(.keyboard)
                .ignoresSafeArea(edges: isFullScreen ? .all : [])
                .opacity(model.hasFrame ? 1 : 0)

            statusOverlay

            if chromeVisible || !isFullScreen {
                VStack(spacing: 10) {
                    topBar
                    if showsStats { StatsPanel(model: model).transition(.opacity) }
                    Spacer(minLength: 0)
                    if showsTrackpad { trackpadPanel.transition(.move(edge: .bottom).combined(with: .opacity)) }
                    if isTyping { typingStrip.transition(.move(edge: .bottom).combined(with: .opacity)) }
                    controlBar
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.opacity)
            }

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

    @ViewBuilder private var statusOverlay: some View {
        switch model.phase {
        case .starting where !model.hasFrame:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Connecting to your Mac’s screen…").font(.callout).foregroundStyle(.secondary)
            }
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

    private var topBar: some View {
        HStack(spacing: 8) {
            ConnectionPill()
            if let label = model.qualityLabel {
                Button {
                    showsStats.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(qualityColor).frame(width: 7, height: 7)
                        Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.red)
                        Text(label).font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live, \(label). Shows stream details")
            }
            Spacer(minLength: 0)
            DisplayPicker(model: model)
            Button(isFullScreen ? "Exit Full Screen" : "Full Screen",
                   systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                isFullScreen.toggle()
                chromeVisible = true
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .frame(width: 40, height: 40)
            .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    private var qualityColor: Color {
        switch model.qualityLevel {
        case .good: .green
        case .fair: .yellow
        case .poor: .red
        }
    }

    private var controlBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Touch", selection: $mode) {
                    Label("View", systemImage: "eye").tag(WindowInteractionMode.view)
                    Label("Control", systemImage: "cursorarrow.click.2").tag(WindowInteractionMode.control)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 170)
                .accessibilityHint("View zooms and pans. Control clicks where you tap.")

                barButton(showsTrackpad ? "Hide Trackpad" : "Trackpad", systemImage: "hand.point.up.left.fill", isOn: showsTrackpad) {
                    showsTrackpad.toggle()
                }
                barButton(isTyping ? "Hide Keyboard" : "Keyboard", systemImage: "keyboard", isOn: isTyping) {
                    isTyping.toggle()
                }
                if isZoomed {
                    barButton("Fit to Screen", systemImage: "arrow.down.right.and.arrow.up.left.rectangle", isOn: false) { controller.fit() }
                        .transition(.scale.combined(with: .opacity))
                }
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
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel("More viewer options")
            }
        }
        .animation(.snappy, value: isZoomed)
    }

    private func barButton(_ title: String, systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.headline)
            .frame(width: 44, height: 44)
            .foregroundStyle(isOn ? .white : .primary)
            .glassEffect(isOn ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .circle)
            .sensoryFeedback(.selection, trigger: isOn)
    }

    private var trackpadPanel: some View {
        ZStack {
            TrackpadSurface(speed: speed, naturalScrolling: naturalScrolling, haptics: haptics, swipeBetweenPages: false,
                            isDragging: $isDragging) { client.send($0) }
            if !isDragging {
                Text("Trackpad").font(.caption.weight(.medium)).foregroundStyle(.tertiary).allowsHitTesting(false)
            }
        }
        .frame(height: 170)
        .glassEffect(.regular.tint(isDragging ? Color.accentColor.opacity(0.2) : .clear), in: .rect(cornerRadius: 26))
    }

    private var typingStrip: some View {
        HStack(spacing: 10) {
            TypingPreview(text: typed, isTyping: isTyping, placeholder: "Type to send keys to your Mac")
                .frame(minHeight: 0)
                .lineLimit(1)
            if !typed.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { typed = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

/// Switches which Mac display is shown. Only appears when the Mac has more than one.
struct DisplayPicker: View {
    let model: WindowStreamModel
    var compact = false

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
                .padding(.vertical, 8)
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

/// Development diagnostics: capture/encode/decode rates, bitrate, bandwidth, latency, drops, resolution.
private struct StatsPanel: View {
    let model: WindowStreamModel

    var body: some View {
        let stats = model.hostStats
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
            row("Resolution", stats.map { "\($0.width)×\($0.height)" } ?? "—")
            row("Mode", model.info?.mode.capitalized ?? "—")
            row("Capture / Encode", stats.map { "\(Int($0.captureFPS)) / \(Int($0.encodeFPS)) fps" } ?? "—")
            row("Decode", "\(Int(model.decodeFPS)) fps")
            row("Bitrate", stats.map { Self.rate($0.bitrate) } ?? "—")
            row("Bandwidth", stats.map { Self.rate($0.estimatedBandwidth) } ?? "—")
            row("Latency", stats.map { "\(Int($0.latencyMilliseconds)) ms" } ?? "—")
            row("Skipped / Dropped", "\(stats?.skippedFrames ?? 0) / \(model.droppedFrames)")
        }
        .font(.caption2.monospacedDigit())
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }
    }

    static func rate(_ bits: Int) -> String {
        bits >= 1_000_000 ? String(format: "%.1f Mb/s", Double(bits) / 1_000_000) : "\(bits / 1000) kb/s"
    }
}
