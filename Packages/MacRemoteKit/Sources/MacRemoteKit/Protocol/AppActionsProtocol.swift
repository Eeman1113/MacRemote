import Foundation

// App actions: long-press an app in Controls › Apps for a menu the Mac builds (browser tabs, New Tab,
// New Window, Hide, Quit…).
//
//   phone → Mac: `appActionsRequest` asks for the menu of one app; the Mac answers with `appActions`.
//   phone → Mac: the `app.action` command runs one entry and gets the normal `CommandResponse`.
//
// Action IDs are opaque to the phone: it only echoes back an ID the Mac gave it. The Mac parses every ID into
// an `AppActionKind` (a closed set), checks the app again and looks tabs up again before doing anything.
// Nothing the phone sends is ever run as script.
//
// A host advertises support with `HostFeature.appActions`; phones must not send `appActionsRequest` or
// `app.action` to a host that doesn't list it, because older hosts close the session on unknown messages.

extension HostFeature {
    public static let appActions = "appActions"
}

/// Phone → Mac: "What can I do with this app?"
public struct AppActionsRequest: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var bundleID: String

    public init(requestID: UUID = UUID(), bundleID: String) {
        self.requestID = requestID
        self.bundleID = bundleID
    }
}

public enum AppActionStyle: String, Codable, Sendable {
    case normal
    /// Shown in red; the phone asks for confirmation first (Quit).
    case destructive
}

/// One entry in an app's menu.
public struct AppAction: Codable, Equatable, Sendable, Identifiable, Hashable {
    /// Opaque; sent back unchanged in `app.action`.
    public var id: String
    public var title: String
    public var subtitle: String?
    /// SF Symbol name (Android maps the ones it knows to Material icons).
    public var systemImage: String?
    public var style: AppActionStyle
    /// The current item, e.g. a browser window's active tab.
    public var isActive: Bool?

    public init(id: String, title: String, subtitle: String? = nil, systemImage: String? = nil,
                style: AppActionStyle = .normal, isActive: Bool? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.style = style
        self.isActive = isActive
    }
}

public struct AppActionSection: Codable, Equatable, Sendable, Hashable {
    /// Empty for an untitled group.
    public var title: String
    public var actions: [AppAction]

    public init(title: String, actions: [AppAction]) {
        self.title = title
        self.actions = actions
    }
}

/// Mac → phone: the menu for one app, in reply to `appActionsRequest`.
public struct AppActions: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var bundleID: String
    public var sections: [AppActionSection]
    /// Why something is missing (e.g. the Automation permission for reading tabs).
    public var hint: String?

    public init(requestID: UUID, bundleID: String, sections: [AppActionSection], hint: String? = nil) {
        self.requestID = requestID
        self.bundleID = bundleID
        self.sections = sections
        self.hint = hint
    }
}

/// Everything an action ID can mean. The Mac only ever acts on one of these, never on the raw string.
public enum AppActionKind: Hashable, Sendable {
    /// Open the app, or switch to it when it is running.
    case open
    case newWindow
    case newTab
    /// Incognito, InPrivate or Private, depending on the browser.
    case newPrivateWindow
    case hide
    /// A polite quit (like ⌘Q); never a force quit.
    case quit
    /// Bring a browser window to the front and select one of its tabs. `window` is the browser's own window ID,
    /// `index` the tab's 1-based position.
    case tab(window: Int, index: Int)

    /// Longest action ID accepted from the phone.
    public static let maxIDLength = 64
    /// Browsers' window IDs are large numbers (Chrome's are around 2³¹ and growing).
    static let maxWindowID = 999_999_999_999
    static let maxTabIndex = 10_000

    public var id: String {
        switch self {
        case .open: "open"
        case .newWindow: "newWindow"
        case .newTab: "newTab"
        case .newPrivateWindow: "newPrivateWindow"
        case .hide: "hide"
        case .quit: "quit"
        case .tab(let window, let index): "tab:\(window):\(index)"
        }
    }

    /// Parses an ID from the phone. Anything unexpected, including extra characters, is nil.
    public init?(id: String) {
        guard !id.isEmpty, id.count <= Self.maxIDLength, id.allSatisfy(\.isASCII) else { return nil }
        switch id {
        case "open": self = .open
        case "newWindow": self = .newWindow
        case "newTab": self = .newTab
        case "newPrivateWindow": self = .newPrivateWindow
        case "hide": self = .hide
        case "quit": self = .quit
        default:
            let parts = id.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "tab",
                  let window = Self.number(parts[1], max: Self.maxWindowID),
                  let index = Self.number(parts[2], max: Self.maxTabIndex), index >= 1 else { return nil }
            self = .tab(window: window, index: index)
        }
    }

    private static func number(_ text: Substring, max: Int) -> Int? {
        guard (1...12).contains(text.count), text.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let value = Int(text), value <= max else { return nil }
        return value
    }
}

// MARK: - Building menus

/// A browser tab as the Mac read it.
public struct BrowserTab: Equatable, Sendable {
    public var windowID: Int
    /// 1-based position in its window.
    public var index: Int
    public var title: String
    public var url: String
    public var isActive: Bool

    public init(windowID: Int, index: Int, title: String, url: String, isActive: Bool) {
        self.windowID = windowID
        self.index = index
        self.title = title
        self.url = url
        self.isActive = isActive
    }
}

/// Builds the menu the Mac sends for one app. Pure, so the layout is unit-tested.
public enum AppActionMenu {
    /// Most tabs listed per browser.
    public static let maxTabs = 50
    public static let maxTitleLength = 80
    public static let maxSubtitleLength = 60

    /// - Parameters:
    ///   - privateWindowTitle: the browser's own words ("New Incognito Window"); nil for apps that aren't browsers.
    ///   - tabs: nil when the app isn't a browser or its tabs couldn't be read.
    public static func build(requestID: UUID, bundleID: String, appName: String, isRunning: Bool, canLaunch: Bool,
                             privateWindowTitle: String? = nil, tabs: [BrowserTab]? = nil, hint: String? = nil) -> AppActions {
        guard isRunning else {
            let sections = canLaunch ? [AppActionSection(title: "", actions: [
                AppAction(id: AppActionKind.open.id, title: "Open", systemImage: "arrow.up.forward.app"),
            ])] : []
            return AppActions(requestID: requestID, bundleID: bundleID, sections: sections, hint: hint)
        }

        var sections = [AppActionSection(title: "", actions: [
            AppAction(id: AppActionKind.open.id, title: "Switch To", systemImage: "arrow.up.forward.app"),
        ])]

        let isBrowser = privateWindowTitle != nil
        if isBrowser, let tabs, !tabs.isEmpty {
            let limited = Array(tabs.prefix(maxTabs))
            var windows: [Int] = []
            for tab in limited where !windows.contains(tab.windowID) { windows.append(tab.windowID) }
            for (number, window) in windows.enumerated() {
                let title = windows.count == 1 ? "Tabs" : "Window \(number + 1)"
                let actions = limited.filter { $0.windowID == window }.map { tab in
                    AppAction(id: AppActionKind.tab(window: tab.windowID, index: tab.index).id,
                              title: truncate(tab.title.isEmpty ? "Untitled" : tab.title, to: maxTitleLength),
                              subtitle: subtitle(for: tab.url), systemImage: "globe", isActive: tab.isActive ? true : nil)
                }
                sections.append(AppActionSection(title: title, actions: actions))
            }
        }

        var actions: [AppAction] = []
        if isBrowser { actions.append(AppAction(id: AppActionKind.newTab.id, title: "New Tab", systemImage: "plus.square.on.square")) }
        actions.append(AppAction(id: AppActionKind.newWindow.id, title: "New Window", systemImage: "macwindow.badge.plus"))
        if let privateWindowTitle {
            actions.append(AppAction(id: AppActionKind.newPrivateWindow.id, title: privateWindowTitle, systemImage: "eyeglasses"))
        }
        actions.append(AppAction(id: AppActionKind.hide.id, title: "Hide", systemImage: "eye.slash"))
        sections.append(AppActionSection(title: "", actions: actions))
        sections.append(AppActionSection(title: "", actions: [
            AppAction(id: AppActionKind.quit.id, title: "Quit \(appName)", systemImage: "xmark.circle", style: .destructive),
        ]))
        return AppActions(requestID: requestID, bundleID: bundleID, sections: sections, hint: hint)
    }

    /// The host part of a URL without "www.", or the URL itself for pages without one (e.g. chrome://newtab).
    public static func subtitle(for url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let host = URLComponents(string: trimmed)?.host, !host.isEmpty {
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return truncate(bare, to: maxSubtitleLength)
        }
        return truncate(trimmed, to: maxSubtitleLength)
    }

    static func truncate(_ text: String, to limit: Int) -> String {
        let clean = String(text.map { $0.isNewline ? " " : $0 }).trimmingCharacters(in: .whitespaces)
        guard clean.count > limit else { return clean }
        return String(clean.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
