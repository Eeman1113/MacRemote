import Foundation

/// macOS virtual key codes (`kVK_*` from Carbon's Events.h) for the keys the remote exposes.
///
/// Letter/number codes are positions on an ANSI (US) keyboard. Text entry should use
/// `RemoteCommand.typeText`, which is layout-independent; key codes are for shortcuts and special keys.
public enum MacKeyCode {
    public static let returnKey: UInt16 = 0x24
    public static let tab: UInt16 = 0x30
    public static let space: UInt16 = 0x31
    public static let delete: UInt16 = 0x33
    public static let escape: UInt16 = 0x35
    public static let forwardDelete: UInt16 = 0x75
    public static let home: UInt16 = 0x73
    public static let end: UInt16 = 0x77
    public static let pageUp: UInt16 = 0x74
    public static let pageDown: UInt16 = 0x79
    public static let leftArrow: UInt16 = 0x7B
    public static let rightArrow: UInt16 = 0x7C
    public static let downArrow: UInt16 = 0x7D
    public static let upArrow: UInt16 = 0x7E
    public static let f1: UInt16 = 0x7A
    public static let f2: UInt16 = 0x78
    public static let f3: UInt16 = 0x63
    public static let f4: UInt16 = 0x76
    public static let f5: UInt16 = 0x60
    public static let f6: UInt16 = 0x61
    public static let f7: UInt16 = 0x62
    public static let f8: UInt16 = 0x64
    public static let f9: UInt16 = 0x65
    public static let f10: UInt16 = 0x6D
    public static let f11: UInt16 = 0x67
    public static let f12: UInt16 = 0x6F

    /// ANSI positions for characters, used when a modifier is held while typing a character.
    public static let ansi: [Character: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
        "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
        "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
        "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32, " ": 0x31,
    ]

    /// Key code for a single typed character on an ANSI layout, if it has one.
    public static func code(for character: Character) -> UInt16? {
        ansi[Character(character.lowercased())]
    }

    private static let special: Set<UInt16> = [
        returnKey, tab, space, delete, escape, forwardDelete, home, end, pageUp, pageDown,
        leftArrow, rightArrow, downArrow, upArrow, f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12,
    ]
    private static let allowed: Set<UInt16> = special.union(ansi.values)

    /// The host only posts key codes from this allowlist.
    public static func isAllowed(_ code: UInt16) -> Bool { allowed.contains(code) }
}
