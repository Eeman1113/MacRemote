import MacRemoteKit
import SwiftUI
import UIKit

struct TrackpadView: View {
    @Environment(RemoteClient.self) private var client
    @Binding var selection: Tabs
    @AppStorage(RemoteSettings.pointerSpeed) private var speed = RemoteSettings.defaultPointerSpeed
    @AppStorage(RemoteSettings.naturalScrolling) private var naturalScrolling = true
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    @State private var isDragging = false

    var body: some View {
        Group {
            if client.isConnected {
                VStack(spacing: 14) {
                    ConnectionPill()

                    ZStack {
                        TrackpadSurface(speed: speed, naturalScrolling: naturalScrolling, haptics: haptics,
                                        isDragging: $isDragging) { client.send($0) }
                        hints
                            .allowsHitTesting(false)
                    }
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
    }

    private var hints: some View {
        VStack(spacing: 18) {
            Image(systemName: isDragging ? "hand.draw.fill" : "hand.point.up.left.fill")
                .font(.system(size: 40))
                .symbolEffect(.bounce, value: isDragging)
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 8) {
                hint("hand.tap", "Tap to click")
                hint("hand.tap.fill", "Two-finger tap to right-click")
                hint("arrow.up.and.down.and.arrow.left.and.right", "Two fingers to scroll")
                hint("hand.draw", "Touch and hold, then move to drag")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .opacity(isDragging ? 0.4 : 1)
    }

    private func hint(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
    }
}

private struct ClickButton: View {
    @Environment(RemoteClient.self) private var client
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let title: String
    let button: MouseButton
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            client.send(.mouseButton(button, .click))
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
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
        view.send = send
        view.onDragChange = { dragging in
            if isDragging != dragging { isDragging = dragging }
        }
    }
}

final class TrackpadUIView: UIView, UIGestureRecognizerDelegate {
    var speed = RemoteSettings.defaultPointerSpeed
    var naturalScrolling = true
    var haptics = true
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        accessibilityLabel = "Trackpad"
        accessibilityHint = "Move one finger to move the pointer. Tap to click."

        let move = UIPanGestureRecognizer(target: self, action: #selector(handleMove))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap))
        twoFingerTap.numberOfTouchesRequired = 2

        let drag = UILongPressGestureRecognizer(target: self, action: #selector(handleDrag))
        drag.minimumPressDuration = 0.35
        drag.allowableMovement = 8

        for recognizer in [move, scroll, tap, twoFingerTap, drag] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil
        guard window != nil else { return }
        // Flush accumulated deltas once per frame instead of once per touch event.
        let link = CADisplayLink(target: self, selector: #selector(flush))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    // MARK: Gestures

    /// Pointer acceleration: slow movements stay precise, fast flicks cross the screen.
    private func accelerated(_ delta: CGPoint, velocity: CGPoint) -> CGPoint {
        let speedPointsPerSecond = hypot(velocity.x, velocity.y)
        let gain = speed * (1 + min(speedPointsPerSecond / 900, 2.5))
        return CGPoint(x: delta.x * gain, y: delta.y * gain)
    }

    @objc private func handleMove(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else { return }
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
        case .changed:
            let delta = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            pendingScroll.x += delta.x * 1.6 * direction
            pendingScroll.y += delta.y * 1.6 * direction
        case .ended:
            // Hand off to a decaying momentum scroll, like a real trackpad.
            let velocity = recognizer.velocity(in: self)
            scrollVelocity = CGPoint(x: velocity.x * 1.6 * direction, y: velocity.y * 1.6 * direction)
        default:
            scrollVelocity = .zero
        }
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        scrollVelocity = .zero
        if haptics { tapFeedback.impactOccurred() }
        flush()
        send?(.mouseButton(.left, .click))
    }

    @objc private func handleSecondaryTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        if haptics { tapFeedback.impactOccurred(intensity: 0.8) }
        flush()
        send?(.mouseButton(.right, .click))
    }

    @objc private func handleDrag(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            dragAnchor = location
            isDragging = true
            onDragChange?(true)
            if haptics { dragFeedback.impactOccurred() }
            send?(.mouseButton(.left, .down))
        case .changed:
            let delta = CGPoint(x: location.x - dragAnchor.x, y: location.y - dragAnchor.y)
            dragAnchor = location
            let moved = accelerated(delta, velocity: .zero)
            pendingMove.x += moved.x
            pendingMove.y += moved.y
        case .ended, .cancelled, .failed:
            guard isDragging else { return }
            flush()
            isDragging = false
            onDragChange?(false)
            send?(.mouseButton(.left, .up))
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }

    // MARK: Sending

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
