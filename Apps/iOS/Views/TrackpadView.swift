import MacRemoteKit
import SwiftUI
import UIKit

struct TrackpadView: View {
    @Environment(RemoteClient.self) private var client
    @Binding var selection: Tabs
    /// Show the Mac's live screen above a smaller trackpad (turned on when arriving from the Window tab).
    @Binding var showsScreen: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var previewController = WindowViewerController()
    @State private var isOnScreen = false
    @AppStorage(RemoteSettings.pointerSpeed) private var speed = RemoteSettings.defaultPointerSpeed
    @AppStorage(RemoteSettings.naturalScrolling) private var naturalScrolling = true
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @AppStorage(RemoteSettings.swipeBetweenPages) private var swipeBetweenPages = true
    @State private var isDragging = false

    var body: some View {
        Group {
            if client.isConnected {
                VStack(spacing: 14) {
                    HStack {
                        ConnectionPill()
                        if client.supportsWindow {
                            Button(showsScreen ? "Hide Screen" : "Show Screen", systemImage: showsScreen ? "macwindow.badge.plus" : "macwindow") {
                                showsScreen.toggle()
                            }
                            .labelStyle(.iconOnly)
                            .font(.headline)
                            .frame(width: 38, height: 38)
                            .foregroundStyle(showsScreen ? .white : .primary)
                            .glassEffect(showsScreen ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .circle)
                            .accessibilityLabel(showsScreen ? "Hide Mac screen" : "Show Mac screen")
                        }
                    }

                    if showsScreen && client.supportsWindow {
                        screenPreview
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    ZStack {
                        TrackpadSurface(speed: speed, naturalScrolling: naturalScrolling, haptics: haptics,
                                        swipeBetweenPages: swipeBetweenPages, isDragging: $isDragging) { client.send($0) }
                        TrackpadHints(compact: showsScreen && client.supportsWindow, isDragging: isDragging)
                            .allowsHitTesting(false)
                    }
                    // With the screen showing, the trackpad takes whatever room the screen leaves.
                    .frame(maxHeight: .infinity)
                    .glassEffect(.regular.tint(isDragging ? Color.accentColor.opacity(0.25) : .clear), in: .rect(cornerRadius: 36))
                    .animation(.smooth, value: isDragging)

                    GlassEffectContainer(spacing: 12) {
                        HStack(spacing: 12) {
                            ClickButton(title: "Left Click", button: .left)
                            ClickButton(title: "Right Click", button: .right)
                        }
                    }

                    if client.hostState?.permissions.canPostEvents == false {
                        PermissionHint()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            } else {
                NotConnectedView(selection: $selection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .remoteBackground()
        .animation(.smooth(duration: 0.3), value: showsScreen)
        .onAppear {
            isOnScreen = true
            updatePreviewStreaming()
        }
        .onDisappear {
            isOnScreen = false
            updatePreviewStreaming()
        }
        .onChange(of: showsScreen) { updatePreviewStreaming() }
        .onChange(of: scenePhase) { updatePreviewStreaming() }
        .onChange(of: client.supportsWindow) { updatePreviewStreaming() }
    }

    /// The live screen streams only while this tab is visible with the preview on.
    private func updatePreviewStreaming() {
        let visible = isOnScreen && showsScreen && client.supportsWindow && scenePhase == .active
        client.window.setViewerVisible(visible, viewer: "trackpad")
    }

    /// The Mac's live screen, pinch-to-zoom like Window, so you can watch the pointer as you move it.
    private var screenPreview: some View {
        let model = client.window
        return ZStack {
            WindowViewer(model: model, controller: previewController, mode: .view,
                         isActive: isOnScreen && showsScreen,
                         displaySize: model.currentDisplay.map { CGSize(width: $0.pointWidth, height: $0.pointHeight) },
                         onZoomChange: { _ in }, onSingleTap: {}, sendCommand: { client.send($0) })
                .opacity(model.hasFrame ? 1 : 0)
            DisplayPicker(model: model, compact: true)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            if !model.hasFrame {
                switch model.phase {
                case .failed(let error):
                    Label(error.code == .permissionDenied ? "Allow Screen Recording on your Mac" : error.message,
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding()
                default:
                    ProgressView()
                }
            }
        }
        .frame(maxWidth: .infinity)
        // The card takes the display's exact shape, so the screen fills it edge to edge with no bars.
        .aspectRatio(model.currentDisplay.map { CGFloat($0.pointWidth) / CGFloat(max($0.pointHeight, 1)) } ?? 16.0 / 10.0,
                     contentMode: .fit)
        .clipShape(.rect(cornerRadius: 20))
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// Trackpad gesture hints, shared by the Trackpad tab and Window's trackpad. `compact` fits a shorter surface.
struct TrackpadHints: View {
    var compact: Bool
    var isDragging: Bool

    var body: some View {
        VStack(spacing: compact ? 8 : 18) {
            Image(systemName: isDragging ? "hand.draw.fill" : "hand.point.up.left.fill")
                .font(.system(size: compact ? 22 : 40))
                .symbolEffect(.bounce, value: isDragging)
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                hint("hand.tap", "Tap to click · Two fingers to right-click")
                hint("arrow.up.and.down.and.arrow.left.and.right", "Two fingers to scroll · Pinch to zoom")
                hint("rectangle.3.group", "Three fingers: swipe for Mission Control & Spaces")
                hint("text.magnifyingglass", "Three-finger tap to look up")
                hint("hand.draw", "Touch and hold, then move to drag")
            }
            .font(compact ? .caption2 : .footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .opacity(isDragging ? 0.4 : 1)
    }

    private func hint(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
    }
}

/// Left or right click button, shared by the Trackpad tab and Window's trackpad.
struct ClickButton: View {
    @Environment(RemoteClient.self) private var client
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let title: String
    let button: MouseButton
    var height: CGFloat = 56
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            client.send(.mouseButton(button, .click))
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
    }
}

/// UIKit gesture surface: precise multi-touch handling and display-link-paced pointer updates.
struct TrackpadSurface: UIViewRepresentable {
    var speed: Double
    var naturalScrolling: Bool
    var haptics: Bool
    var swipeBetweenPages: Bool
    @Binding var isDragging: Bool
    let send: (RemoteCommand) -> Void

    func makeUIView(context: Context) -> TrackpadUIView {
        let view = TrackpadUIView()
        update(view)
        return view
    }

    func updateUIView(_ view: TrackpadUIView, context: Context) {
        update(view)
    }

    private func update(_ view: TrackpadUIView) {
        view.speed = speed
        view.naturalScrolling = naturalScrolling
        view.haptics = haptics
        view.swipeBetweenPages = swipeBetweenPages
        view.send = send
        view.onDragChange = { dragging in
            if isDragging != dragging { isDragging = dragging }
        }
    }
}

/// The gesture engine.
///
/// One- and two-finger gestures (pointer, click, right-click, scroll, drag) run on UIKit recognizers. Everything
/// else (pinch, three/four-finger swipes and taps, four-finger spread and force click) is computed from raw
/// touches, which the view always sees because no recognizer cancels touches in the view.
final class TrackpadUIView: UIView, UIGestureRecognizerDelegate {
    var speed = RemoteSettings.defaultPointerSpeed
    var naturalScrolling = true
    var haptics = true
    var swipeBetweenPages = true
    var send: ((RemoteCommand) -> Void)?
    var onDragChange: ((Bool) -> Void)?

    private var pendingMove = CGPoint.zero
    private var pendingScroll = CGPoint.zero
    private var scrollVelocity = CGPoint.zero
    private var dragAnchor = CGPoint.zero
    private var isDragging = false
    private var displayLink: CADisplayLink?
    private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
    private let dragFeedback = UIImpactFeedbackGenerator(style: .medium)

    private var moveRecognizer: UIPanGestureRecognizer!
    private var scrollRecognizer: UIPanGestureRecognizer!
    private var tapRecognizer: UITapGestureRecognizer!
    private var twoFingerTapRecognizer: UITapGestureRecognizer!
    private var dragRecognizer: UILongPressGestureRecognizer!
    private var recognizers: [UIGestureRecognizer] {
        [moveRecognizer, scrollRecognizer, tapRecognizer, twoFingerTapRecognizer, dragRecognizer]
    }

    /// Every finger currently on the surface.
    private var activeTouches = Set<UITouch>()

    // Two fingers: pinch and scroll are mutually exclusive; the first to cross the threshold wins the gesture.
    private enum TwoFingerMode { case undecided, scroll, pinch }
    private var twoFingerMode = TwoFingerMode.undecided
    private var pinchBaseDistance: CGFloat = 0
    private var pinchStepDistance: CGFloat = 0
    private var twoFingerBaseCentroid = CGPoint.zero
    private var undecidedScroll = CGPoint.zero
    private var scrollTravel = CGPoint.zero
    private var scrollMaxVerticalTravel: CGFloat = 0

    // Three or more fingers.
    private var isMultiFinger = false
    private var multiStartTime: CFTimeInterval = 0
    private var multiTranslation = CGPoint.zero
    private var multiMaxTouches = 0
    private var multiFired = false
    private var spreadBase: CGFloat = 0

    // Force click.
    private var forceStartLocation = CGPoint.zero
    private var forceFired = false

    private enum Tuning {
        static let decisionDistance: CGFloat = 12
        static let pinchStep: CGFloat = 1.25
        static let swipeVelocity: CGFloat = 900
        static let swipeTravel: CGFloat = 60
        static let multiSwipeDistance: CGFloat = 50
        static let multiTapMovement: CGFloat = 12
        static let multiTapDuration: CFTimeInterval = 0.45
        static let spreadGrowth: CGFloat = 1.4
        static let forceFraction: CGFloat = 0.8
        static let forceStillness: CGFloat = 10
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        accessibilityLabel = "Trackpad"
        accessibilityHint = "Move one finger to move the pointer. Tap to click."

        moveRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleMove))
        moveRecognizer.minimumNumberOfTouches = 1
        moveRecognizer.maximumNumberOfTouches = 1

        scrollRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        scrollRecognizer.minimumNumberOfTouches = 2
        scrollRecognizer.maximumNumberOfTouches = 2

        tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        twoFingerTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap))
        twoFingerTapRecognizer.numberOfTouchesRequired = 2

        dragRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleDrag))
        dragRecognizer.minimumPressDuration = 0.35
        dragRecognizer.allowableMovement = 8

        for recognizer in recognizers {
            recognizer.delegate = self
            // The view tracks raw touches for pinch and multi-finger gestures, so it must keep receiving them.
            recognizer.cancelsTouchesInView = false
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil
        guard window != nil else {
            endDrag()
            activeTouches.removeAll()
            isMultiFinger = false
            twoFingerMode = .undecided
            scrollVelocity = .zero
            return
        }
        // Flush accumulated deltas once per frame instead of once per touch event.
        let link = CADisplayLink(target: self, selector: #selector(flush))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    // MARK: Recognizer gestures

    /// Pointer acceleration: slow movements stay precise, fast flicks cross the screen.
    private func accelerated(_ delta: CGPoint, velocity: CGPoint) -> CGPoint {
        let speedPointsPerSecond = hypot(velocity.x, velocity.y)
        let gain = speed * (1 + min(speedPointsPerSecond / 900, 2.5))
        return CGPoint(x: delta.x * gain, y: delta.y * gain)
    }

    @objc private func handleMove(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed, !isMultiFinger else { return }
        let delta = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let moved = accelerated(delta, velocity: recognizer.velocity(in: self))
        pendingMove.x += moved.x
        pendingMove.y += moved.y
    }

    @objc private func handleScroll(_ recognizer: UIPanGestureRecognizer) {
        let direction: CGFloat = naturalScrolling ? 1 : -1
        switch recognizer.state {
        case .began:
            scrollVelocity = .zero
            scrollTravel = recognizer.translation(in: self)
            scrollMaxVerticalTravel = abs(scrollTravel.y)
        case .changed:
            guard !isMultiFinger else { return }
            let delta = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            scrollTravel.x += delta.x
            scrollTravel.y += delta.y
            scrollMaxVerticalTravel = max(scrollMaxVerticalTravel, abs(scrollTravel.y))
            let scaled = CGPoint(x: delta.x * 1.6 * direction, y: delta.y * 1.6 * direction)
            switch twoFingerMode {
            case .scroll:
                pendingScroll.x += scaled.x
                pendingScroll.y += scaled.y
            case .undecided:
                // Held back until the gesture proves to be a scroll rather than a pinch.
                undecidedScroll.x += scaled.x
                undecidedScroll.y += scaled.y
            case .pinch:
                break
            }
        case .ended:
            guard twoFingerMode == .scroll, !isMultiFinger else {
                scrollVelocity = .zero
                return
            }
            let velocity = recognizer.velocity(in: self)
            if swipeBetweenPages, isPageSwipe(velocity: velocity) {
                // Fingers moving right go back, like swiping between pages on a Mac trackpad.
                scrollVelocity = .zero
                if haptics { tapFeedback.impactOccurred() }
                flush()
                sendKey(MacKeyCode.ansi[velocity.x > 0 ? "[" : "]"]!, .command)
            } else {
                // Hand off to a decaying momentum scroll, like a real trackpad.
                scrollVelocity = CGPoint(x: velocity.x * 1.6 * direction, y: velocity.y * 1.6 * direction)
            }
        default:
            scrollVelocity = .zero
        }
    }

    private func isPageSwipe(velocity: CGPoint) -> Bool {
        let dx = abs(scrollTravel.x)
        return abs(velocity.x) >= Tuning.swipeVelocity
            && dx >= Tuning.swipeTravel
            && (velocity.x > 0) == (scrollTravel.x > 0)
            && dx >= 3 * abs(scrollTravel.y)
            && dx >= 3 * scrollMaxVerticalTravel
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        scrollVelocity = .zero
        if haptics { tapFeedback.impactOccurred() }
        flush()
        send?(.mouseButton(.left, .click))
    }

    @objc private func handleSecondaryTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, twoFingerMode != .pinch else { return }
        if haptics { tapFeedback.impactOccurred(intensity: 0.8) }
        flush()
        send?(.mouseButton(.right, .click))
    }

    @objc private func handleDrag(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            guard !isMultiFinger, !forceFired else { return }
            dragAnchor = location
            isDragging = true
            onDragChange?(true)
            if haptics { dragFeedback.impactOccurred() }
            send?(.mouseButton(.left, .down))
        case .changed:
            guard isDragging else { return }
            let delta = CGPoint(x: location.x - dragAnchor.x, y: location.y - dragAnchor.y)
            dragAnchor = location
            let moved = accelerated(delta, velocity: .zero)
            pendingMove.x += moved.x
            pendingMove.y += moved.y
        case .ended, .cancelled, .failed:
            endDrag()
        default:
            break
        }
    }

    /// Releases the left button if a drag holds it. Safe to call at any time.
    private func endDrag() {
        guard isDragging else { return }
        flush()
        isDragging = false
        onDragChange?(false)
        send?(.mouseButton(.left, .up))
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if isMultiFinger || activeTouches.count >= 3 { return false }
        // A force click replaces the tap and the hold-to-drag for that touch.
        if forceFired, recognizer === tapRecognizer || recognizer === dragRecognizer { return false }
        if twoFingerMode == .pinch, recognizer === scrollRecognizer || recognizer === twoFingerTapRecognizer { return false }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }

    // MARK: Raw touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        activeTouches = activeTouches.filter { $0.phase != .ended && $0.phase != .cancelled }
        activeTouches.formUnion(touches)
        let count = activeTouches.count
        if isMultiFinger {
            multiTouchCountChanged()
        } else if count >= 3 {
            beginMultiFinger()
        } else if count == 2 {
            beginTwoFinger()
        } else if count == 1, let touch = touches.first {
            forceStartLocation = touch.location(in: self)
            forceFired = false
            twoFingerMode = .undecided
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        if isMultiFinger {
            multiFingerMoved(touches)
        } else if activeTouches.count == 2 {
            twoFingerMoved()
        } else if activeTouches.count == 1, let touch = touches.first {
            checkForceClick(touch)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        touchesLifted(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        touchesLifted(touches, cancelled: true)
    }

    private func touchesLifted(_ touches: Set<UITouch>, cancelled: Bool) {
        activeTouches.subtract(touches)
        // Drop any touches UIKit finished without telling us (e.g. the view left the window mid-gesture).
        activeTouches = activeTouches.filter { $0.phase != .ended && $0.phase != .cancelled }
        if isMultiFinger {
            if activeTouches.isEmpty {
                endMultiFinger(cancelled: cancelled)
            } else {
                multiTouchCountChanged()
            }
        }
        if activeTouches.isEmpty {
            forceFired = false
        }
    }

    private func centroid(of touches: Set<UITouch>) -> CGPoint {
        guard !touches.isEmpty else { return .zero }
        var sum = CGPoint.zero
        for touch in touches {
            let point = touch.location(in: self)
            sum.x += point.x
            sum.y += point.y
        }
        return CGPoint(x: sum.x / CGFloat(touches.count), y: sum.y / CGFloat(touches.count))
    }

    private func meanSpread(of touches: Set<UITouch>) -> CGFloat {
        let center = centroid(of: touches)
        guard !touches.isEmpty else { return 0 }
        let total = touches.reduce(CGFloat(0)) { sum, touch in
            let point = touch.location(in: self)
            return sum + hypot(point.x - center.x, point.y - center.y)
        }
        return total / CGFloat(touches.count)
    }

    private func twoFingerDistance() -> CGFloat {
        let points = activeTouches.map { $0.location(in: self) }
        guard points.count == 2 else { return 0 }
        return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    }

    // MARK: Two fingers: pinch vs scroll

    private func beginTwoFinger() {
        twoFingerMode = .undecided
        undecidedScroll = .zero
        pinchBaseDistance = twoFingerDistance()
        pinchStepDistance = pinchBaseDistance
        twoFingerBaseCentroid = centroid(of: activeTouches)
    }

    private func twoFingerMoved() {
        let distance = twoFingerDistance()
        switch twoFingerMode {
        case .undecided:
            let center = centroid(of: activeTouches)
            let translation = hypot(center.x - twoFingerBaseCentroid.x, center.y - twoFingerBaseCentroid.y)
            let distanceChange = abs(distance - pinchBaseDistance)
            guard max(translation, distanceChange) >= Tuning.decisionDistance else { return }
            if distanceChange > translation, pinchBaseDistance > 0 {
                twoFingerMode = .pinch
                undecidedScroll = .zero
                scrollVelocity = .zero
                pinchStepDistance = pinchBaseDistance
                pinchMoved(distance)
            } else {
                twoFingerMode = .scroll
                pendingScroll.x += undecidedScroll.x
                pendingScroll.y += undecidedScroll.y
                undecidedScroll = .zero
            }
        case .pinch:
            pinchMoved(distance)
        case .scroll:
            break
        }
    }

    /// One zoom keystroke per 1.25× change in finger distance.
    private func pinchMoved(_ distance: CGFloat) {
        guard pinchStepDistance > 0, distance > 0 else { return }
        while distance / pinchStepDistance >= Tuning.pinchStep {
            pinchStepDistance *= Tuning.pinchStep
            zoomStep(in: true)
        }
        while pinchStepDistance / distance >= Tuning.pinchStep {
            pinchStepDistance /= Tuning.pinchStep
            zoomStep(in: false)
        }
    }

    private func zoomStep(in zoomIn: Bool) {
        if haptics { tapFeedback.impactOccurred(intensity: 0.6) }
        sendKey(MacKeyCode.ansi[zoomIn ? "=" : "-"]!, .command)
    }

    // MARK: Three and four fingers

    private func beginMultiFinger() {
        isMultiFinger = true
        multiStartTime = CACurrentMediaTime()
        multiTranslation = .zero
        multiFired = false
        multiMaxTouches = activeTouches.count
        spreadBase = activeTouches.count == 4 ? meanSpread(of: activeTouches) : 0
        twoFingerMode = .undecided
        undecidedScroll = .zero

        // Stop all pointer and scroll output and cancel in-flight recognizers.
        endDrag()
        pendingMove = .zero
        pendingScroll = .zero
        scrollVelocity = .zero
        for recognizer in recognizers where recognizer.isEnabled {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
    }

    private func multiTouchCountChanged() {
        multiMaxTouches = max(multiMaxTouches, activeTouches.count)
        spreadBase = activeTouches.count == 4 ? meanSpread(of: activeTouches) : 0
    }

    private func multiFingerMoved(_ touches: Set<UITouch>) {
        guard !activeTouches.isEmpty else { return }
        // Sum per-touch deltas so fingers landing or lifting don't make the centroid jump.
        var sum = CGPoint.zero
        for touch in touches where activeTouches.contains(touch) {
            let now = touch.location(in: self)
            let before = touch.previousLocation(in: self)
            sum.x += now.x - before.x
            sum.y += now.y - before.y
        }
        multiTranslation.x += sum.x / CGFloat(activeTouches.count)
        multiTranslation.y += sum.y / CGFloat(activeTouches.count)
        guard !multiFired else { return }

        if activeTouches.count == 4, spreadBase > 0,
           meanSpread(of: activeTouches) / spreadBase >= Tuning.spreadGrowth,
           hypot(multiTranslation.x, multiTranslation.y) < Tuning.multiSwipeDistance {
            fireMulti(MacKeyCode.f11, .function)
            return
        }

        let dx = multiTranslation.x, dy = multiTranslation.y
        if abs(dx) >= abs(dy) {
            guard abs(dx) > Tuning.multiSwipeDistance, abs(dx) >= 1.5 * abs(dy) else { return }
            // Fingers left → the Space to the right; fingers right → the Space to the left.
            fireMulti(dx < 0 ? MacKeyCode.rightArrow : MacKeyCode.leftArrow, [.control, .function])
        } else {
            guard abs(dy) > Tuning.multiSwipeDistance, abs(dy) >= 1.5 * abs(dx) else { return }
            // Up → Mission Control; down → App Exposé.
            fireMulti(dy < 0 ? MacKeyCode.upArrow : MacKeyCode.downArrow, [.control, .function])
        }
    }

    private func fireMulti(_ code: UInt16, _ modifiers: KeyModifiers) {
        multiFired = true
        if haptics { dragFeedback.impactOccurred() }
        sendKey(code, modifiers)
    }

    private func endMultiFinger(cancelled: Bool) {
        isMultiFinger = false
        defer { twoFingerMode = .undecided }
        guard !cancelled, !multiFired,
              multiMaxTouches == 3,
              hypot(multiTranslation.x, multiTranslation.y) < Tuning.multiTapMovement,
              CACurrentMediaTime() - multiStartTime < Tuning.multiTapDuration else { return }
        // Three-finger tap: Look Up.
        if haptics { tapFeedback.impactOccurred() }
        lookUp()
    }

    // MARK: Force click

    private func checkForceClick(_ touch: UITouch) {
        guard !forceFired, !isDragging,
              traitCollection.forceTouchCapability == .available,
              touch.maximumPossibleForce > 0,
              touch.force >= Tuning.forceFraction * touch.maximumPossibleForce else { return }
        let point = touch.location(in: self)
        guard hypot(point.x - forceStartLocation.x, point.y - forceStartLocation.y) < Tuning.forceStillness else { return }
        forceFired = true
        if haptics { dragFeedback.impactOccurred() }
        lookUp()
    }

    // MARK: Sending

    private func lookUp() {
        sendKey(MacKeyCode.ansi["d"]!, [.control, .command])
    }

    private func sendKey(_ code: UInt16, _ modifiers: KeyModifiers) {
        flush()
        send?(.key(code: code, modifiers: modifiers))
    }

    @objc private func flush() {
        if let link = displayLink, scrollVelocity != .zero {
            let dt = link.targetTimestamp - link.timestamp
            pendingScroll.x += scrollVelocity.x * dt
            pendingScroll.y += scrollVelocity.y * dt
            scrollVelocity.x *= 0.94
            scrollVelocity.y *= 0.94
            if hypot(scrollVelocity.x, scrollVelocity.y) < 15 { scrollVelocity = .zero }
        }
        if pendingMove != .zero {
            send?(.movePointer(dx: clamp(pendingMove.x), dy: clamp(pendingMove.y)))
            pendingMove = .zero
        }
        if abs(pendingScroll.x) >= 0.5 || abs(pendingScroll.y) >= 0.5 {
            send?(.scroll(dx: clamp(pendingScroll.x), dy: clamp(pendingScroll.y)))
            pendingScroll = .zero
        }
    }

    private func clamp(_ value: CGFloat) -> Double {
        min(max(Double(value), -RemoteCommand.maxPointerDelta), RemoteCommand.maxPointerDelta)
    }
}
