import AppKit
import CoreGraphics
import MacRemoteKit

/// Pointer and keyboard injection with CoreGraphics events. Requires Accessibility permission.
@MainActor
final class MacInputEngine: InputEngine {
    private var heldButtons: Set<MouseButton> = []
    private var lastClick: (button: MouseButton, time: TimeInterval, location: CGPoint, count: Int64)?
    private var scrollRemainder = CGPoint.zero

    // MARK: Pointer

    func movePointer(dx: Double, dy: Double) throws(RemoteError) {
        try EventPoster.requireAccess()
        let target = Self.clampToDisplays(CGPoint(x: Self.cursorLocation.x + dx, y: Self.cursorLocation.y + dy))
        let (type, button): (CGEventType, CGMouseButton) =
            if heldButtons.contains(.left) { (.leftMouseDragged, .left) }
            else if heldButtons.contains(.right) { (.rightMouseDragged, .right) }
            else if heldButtons.contains(.middle) { (.otherMouseDragged, .center) }
            else { (.mouseMoved, .left) }
        let event = CGEvent(mouseEventSource: EventPoster.source, mouseType: type, mouseCursorPosition: target, mouseButton: button)
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
        try EventPoster.post(event)
    }

    /// Window's tap-to-click: put the pointer at a normalised position on a specific display.
    func movePointer(toDisplay display: UInt32, x: Double, y: Double) throws(RemoteError) {
        try EventPoster.requireAccess()
        let bounds = CGDisplayBounds(display)
        guard !bounds.isEmpty else { throw RemoteError(.unsupported, "That display isn’t connected.") }
        let target = CGPoint(x: bounds.minX + min(x, 0.9999) * bounds.width, y: bounds.minY + min(y, 0.9999) * bounds.height)
        let (type, button): (CGEventType, CGMouseButton) =
            if heldButtons.contains(.left) { (.leftMouseDragged, .left) }
            else if heldButtons.contains(.right) { (.rightMouseDragged, .right) }
            else { (.mouseMoved, .left) }
        try EventPoster.post(CGEvent(mouseEventSource: EventPoster.source, mouseType: type, mouseCursorPosition: target, mouseButton: button))
    }

    func mouseButton(_ button: MouseButton, _ action: ButtonAction) throws(RemoteError) {
        try EventPoster.requireAccess()
        let location = Self.cursorLocation
        switch action {
        case .click:
            let count = clickCount(for: button, at: location)
            try post(button, down: true, at: location, clickCount: count)
            try post(button, down: false, at: location, clickCount: count)
        case .down:
            heldButtons.insert(button)
            try post(button, down: true, at: location, clickCount: 1)
        case .up:
            heldButtons.remove(button)
            try post(button, down: false, at: location, clickCount: 1)
        }
    }

    func scroll(dx: Double, dy: Double) throws(RemoteError) {
        try EventPoster.requireAccess()
        // Accumulate sub-pixel deltas so slow scrolling still moves.
        scrollRemainder.x += dx
        scrollRemainder.y += dy
        let wheelY = Int32(scrollRemainder.y.rounded(.towardZero))
        let wheelX = Int32(scrollRemainder.x.rounded(.towardZero))
        guard wheelX != 0 || wheelY != 0 else { return }
        scrollRemainder.x -= Double(wheelX)
        scrollRemainder.y -= Double(wheelY)
        let event = CGEvent(scrollWheelEvent2Source: EventPoster.source, units: .pixel, wheelCount: 2, wheel1: wheelY, wheel2: wheelX, wheel3: 0)
        event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        try EventPoster.post(event)
    }

    // MARK: Keyboard

    func key(code: UInt16, modifiers: KeyModifiers) throws(RemoteError) {
        try EventPoster.postKey(code, modifiers: modifiers)
    }

    func type(_ text: String) throws(RemoteError) {
        try EventPoster.requireAccess()
        // Newlines and tabs become real key presses so they trigger default buttons and focus changes.
        var pending = ""
        func flush() throws(RemoteError) {
            guard !pending.isEmpty else { return }
            try postUnicode(pending)
            pending = ""
        }
        for character in text {
            switch character {
            case "\n", "\r\n", "\r":
                try flush()
                try EventPoster.postKey(MacKeyCode.returnKey, modifiers: [])
            case "\t":
                try flush()
                try EventPoster.postKey(MacKeyCode.tab, modifiers: [])
            default:
                pending.append(character)
            }
        }
        try flush()
    }

    /// Posts text with `keyboardSetUnicodeString`, which is independent of the active keyboard layout.
    private func postUnicode(_ text: String) throws(RemoteError) {
        let units = Array(text.utf16)
        // CGEvents carry at most 20 UTF-16 units; avoid splitting surrogate pairs.
        var index = 0
        while index < units.count {
            var end = min(index + 20, units.count)
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            var chunk = Array(units[index..<end])
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: EventPoster.source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                try EventPoster.post(event)
            }
            index = end
        }
    }

    // MARK: Helpers

    private func clickCount(for button: MouseButton, at location: CGPoint) -> Int64 {
        let now = ProcessInfo.processInfo.systemUptime
        var count: Int64 = 1
        if let last = lastClick, last.button == button, now - last.time < NSEvent.doubleClickInterval,
           hypot(location.x - last.location.x, location.y - last.location.y) < 6 {
            count = min(last.count + 1, 3)
        }
        lastClick = (button, now, location, count)
        return count
    }

    private func post(_ button: MouseButton, down: Bool, at location: CGPoint, clickCount: Int64) throws(RemoteError) {
        let (type, cgButton): (CGEventType, CGMouseButton) = switch button {
        case .left: (down ? .leftMouseDown : .leftMouseUp, .left)
        case .right: (down ? .rightMouseDown : .rightMouseUp, .right)
        case .middle: (down ? .otherMouseDown : .otherMouseUp, .center)
        }
        let event = CGEvent(mouseEventSource: EventPoster.source, mouseType: type, mouseCursorPosition: location, mouseButton: cgButton)
        event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
        try EventPoster.post(event)
    }

    /// Current cursor position in global display coordinates (origin top-left).
    private static var cursorLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    private static func clampToDisplays(_ point: CGPoint) -> CGPoint {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        let frames = displays.map(CGDisplayBounds)
        if frames.contains(where: { $0.contains(point) }) { return point }
        // Snap to the nearest point on the closest display.
        let clamped = frames.map { frame in
            CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
        }
        return clamped.min { hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y) } ?? point
    }
}
