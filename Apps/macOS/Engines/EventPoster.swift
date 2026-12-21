import AppKit
import CoreGraphics
import MacRemoteKit

/// Thin wrapper over CoreGraphics event posting. Every call checks the "post events" (Accessibility) permission.
@MainActor
enum EventPoster {
    /// `CGPreflightPostEventAccess` can stay stale for the life of the process after the user grants access,
    /// so the live Accessibility check counts too.
    static var hasAccess: Bool { CGPreflightPostEventAccess() || AXIsProcessTrusted() }

    /// Shows the system prompt (once) and opens System Settings › Privacy & Security › Accessibility.
    static func requestAccess() {
        if !CGRequestPostEventAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func requireAccess() throws(RemoteError) {
        guard hasAccess else {
            throw RemoteError(.permissionDenied, "Allow MacRemote Host in System Settings › Privacy & Security › Accessibility.")
        }
    }

    static let source = CGEventSource(stateID: .hidSystemState)

    static func post(_ event: CGEvent?) throws(RemoteError) {
        guard let event else { throw RemoteError(.failed, "Couldn’t create the input event.") }
        event.post(tap: .cghidEventTap)
    }

    /// NX_KEYTYPE_* values from IOKit's ev_keymap.h.
    enum SystemKey: Int {
        case brightnessUp = 2
        case brightnessDown = 3
        case play = 16
        case next = 17
        case previous = 18
    }

    /// Posts a media/brightness key press the same way the hardware keys do (NX_SYSDEFINED, subtype 8).
    static func postSystemKey(_ key: SystemKey) throws(RemoteError) {
        try requireAccess()
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                           data1: (key.rawValue << 16) | (state << 8), data2: -1)
            try post(event?.cgEvent)
        }
    }

    static func flags(for modifiers: KeyModifiers) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    private static let arrowKeys: Set<UInt16> = [MacKeyCode.leftArrow, MacKeyCode.rightArrow, MacKeyCode.upArrow, MacKeyCode.downArrow]
    private static let fnRowKeys: Set<UInt16> = [
        MacKeyCode.f1, MacKeyCode.f2, MacKeyCode.f3, MacKeyCode.f4, MacKeyCode.f5, MacKeyCode.f6,
        MacKeyCode.f7, MacKeyCode.f8, MacKeyCode.f9, MacKeyCode.f10, MacKeyCode.f11, MacKeyCode.f12,
        MacKeyCode.home, MacKeyCode.end, MacKeyCode.pageUp, MacKeyCode.pageDown, MacKeyCode.forwardDelete,
    ]

    /// Physical modifier keys (kVK_Command, kVK_Shift, kVK_Option, kVK_Control) in press order.
    private static func modifierKeys(for modifiers: KeyModifiers) -> [(code: UInt16, flag: CGEventFlags)] {
        var keys: [(UInt16, CGEventFlags)] = []
        if modifiers.contains(.control) { keys.append((0x3B, .maskControl)) }
        if modifiers.contains(.option) { keys.append((0x3A, .maskAlternate)) }
        if modifiers.contains(.shift) { keys.append((0x38, .maskShift)) }
        if modifiers.contains(.command) { keys.append((0x37, .maskCommand)) }
        return keys
    }

    /// Posts a key press like a real keyboard does: modifier keys go down first and come up last, and
    /// arrow/function-row keys carry the Fn (and keypad) flags. System shortcuts such as Mission Control
    /// (⌃↑) and switching Spaces (⌃← / ⌃→) only react to events that look like this.
    static func postKey(_ code: UInt16, modifiers: KeyModifiers) throws(RemoteError) {
        try requireAccess()
        var flags = flags(for: modifiers)
        if arrowKeys.contains(code) {
            flags.insert([.maskSecondaryFn, .maskNumericPad])
        } else if fnRowKeys.contains(code) {
            flags.insert(.maskSecondaryFn)
        }

        let modifierKeys = modifierKeys(for: modifiers)
        var held = CGEventFlags()
        for key in modifierKeys {
            held.insert(key.flag)
            let event = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: true)
            event?.flags = held
            try post(event)
        }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            event?.flags = flags
            try post(event)
        }
        for key in modifierKeys.reversed() {
            held.remove(key.flag)
            let event = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: false)
            event?.flags = held
            try post(event)
        }
    }
}
