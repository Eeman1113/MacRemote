import Foundation

/// User preferences stored with `@AppStorage`.
enum RemoteSettings {
    static let pointerSpeed = "pointerSpeed"
    static let naturalScrolling = "naturalScrolling"
    static let tapToClick = "tapToClick"
    static let haptics = "haptics"

    static let defaultPointerSpeed = 1.6
}

enum Tabs: Hashable {
    case media, trackpad, keyboard, controls, macs
}
