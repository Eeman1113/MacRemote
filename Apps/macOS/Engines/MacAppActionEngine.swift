import AppKit
import MacRemoteKit
import os

/// Long-press menus for apps in the phone's Controls › Apps: browser tabs, New Tab, New Window, Hide, Quit.
///
/// Security: the phone only ever names a bundle ID and an `AppActionKind` (parsed from a closed set by
/// `CommandRouter`). Every script here is built from this file's own constants plus validated integers;
/// no text from the phone is ever put into a script.
@MainActor
final class MacAppActionEngine: AppActionEngine {
    private let apps: MacApplicationEngine
    private static let log = Logger(subsystem: "com.eeman1113.macremote.host", category: "AppActions")
    /// Menus being built right now; extra requests get a short answer instead of queueing more AppleScript.
    private var inFlight = 0
    private static let maxInFlight = 3

    init(apps: MacApplicationEngine) {
        self.apps = apps
    }

    // MARK: Browsers

    nonisolated enum Family: Sendable {
        /// Google Chrome and browsers built on Chromium that keep its AppleScript dictionary.
        case chromium
        /// Arc: driven with its keyboard shortcuts (no tab list).
        case arc
        case safari
    }

    nonisolated struct Browser: Sendable {
        let bundleID: String
        let family: Family
        /// The browser's own words for a private window.
        let privateWindowTitle: String
    }

    static let browsers: [String: Browser] = {
        let list: [(String, Family, String)] = [
            ("com.google.Chrome", .chromium, "New Incognito Window"),
            ("com.google.Chrome.beta", .chromium, "New Incognito Window"),
            ("com.google.Chrome.dev", .chromium, "New Incognito Window"),
            ("com.google.Chrome.canary", .chromium, "New Incognito Window"),
            ("org.chromium.Chromium", .chromium, "New Incognito Window"),
            ("com.brave.Browser", .chromium, "New Private Window"),
            ("com.brave.Browser.beta", .chromium, "New Private Window"),
            ("com.brave.Browser.nightly", .chromium, "New Private Window"),
            ("com.microsoft.edgemac", .chromium, "New InPrivate Window"),
            ("com.microsoft.edgemac.Beta", .chromium, "New InPrivate Window"),
            ("com.microsoft.edgemac.Dev", .chromium, "New InPrivate Window"),
            ("com.microsoft.edgemac.Canary", .chromium, "New InPrivate Window"),
            ("com.vivaldi.Vivaldi", .chromium, "New Private Window"),
            ("company.thebrowser.Browser", .arc, "New Private Window"),
            ("com.apple.Safari", .safari, "New Private Window"),
        ]
        return Dictionary(uniqueKeysWithValues: list.map { ($0.0, Browser(bundleID: $0.0, family: $0.1, privateWindowTitle: $0.2)) })
    }()

    // MARK: AppActionEngine

    func actions(for request: AppActionsRequest) async -> AppActions {
        let bundleID = request.bundleID
        let empty = AppActions(requestID: request.requestID, bundleID: bundleID, sections: [])
        guard RemoteCommand.activateApp(bundleID: bundleID).isValid else { return empty }

        let running = Self.runningApp(bundleID)
        let canLaunch = apps.allowlist.contains(bundleID) && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        let name = running?.localizedName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(MacApplicationEngine.displayName(at:))
            ?? bundleID
        let browser = Self.browsers[bundleID]

        var tabs: [BrowserTab]?
        var hint: String?
        // Arc's tabs aren't listed: its dictionary isn't Chrome's, and it is driven with shortcuts instead.
        if running != nil, let browser, browser.family != .arc {
            if inFlight >= Self.maxInFlight {
                hint = "The Mac is still busy. Try again in a moment."
            } else {
                inFlight += 1
                defer { inFlight -= 1 }
                do {
                    tabs = try await Self.withTimeout(.milliseconds(2_500)) { try await Self.readTabs(of: browser) }
                } catch let error as ScriptRunner.ScriptError where error.isPermissionDenied {
                    hint = "Allow MacRemote Host to control \(name) in System Settings › Privacy & Security › Automation."
                } catch let error as ScriptRunner.ScriptError where error.isTimeout {
                    hint = "\(name) took too long to list its tabs. If the Mac shows a permission prompt, click Allow."
                } catch is TimedOut {
                    hint = "\(name) took too long to list its tabs. If the Mac shows a permission prompt, click Allow."
                } catch {
                    Self.log.info("Couldn’t read tabs of \(bundleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return AppActionMenu.build(requestID: request.requestID, bundleID: bundleID, appName: name, isRunning: running != nil,
                                   canLaunch: canLaunch, privateWindowTitle: browser?.privateWindowTitle, tabs: tabs, hint: hint)
    }

    func perform(_ action: AppActionKind, bundleID: String) async throws(RemoteError) {
        if case .open = action {
            // Same checks as the Apps grid: launch only allowlisted apps, switch to any running one.
            if Self.runningApp(bundleID) != nil { try apps.activate(bundleID: bundleID) } else { try apps.launch(bundleID: bundleID) }
            return
        }
        guard let app = Self.runningApp(bundleID) else { throw RemoteError(.notAllowed, "That app isn’t running.") }
        let browser = Self.browsers[bundleID]

        switch action {
        case .open:
            break
        case .hide:
            app.hide()
        case .quit:
            // terminate() asks politely (the app can still show "Save changes?"). Never forceTerminate().
            guard app.terminate() else { throw RemoteError(.failed, "\(app.localizedName ?? "The app") didn’t quit.") }
        case .newWindow:
            if let browser, browser.family != .arc {
                try await runScript(browser, Self.newWindowScript(browser))
            } else {
                try await shortcut(MacKeyCode.n, [.command], in: app)
            }
        case .newTab:
            guard let browser else { throw Self.unavailable }
            switch browser.family {
            case .chromium, .safari: try await runScript(browser, Self.newTabScript(browser))
            case .arc: try await shortcut(MacKeyCode.t, [.command], in: app)
            }
        case .newPrivateWindow:
            guard let browser else { throw Self.unavailable }
            switch browser.family {
            case .chromium: try await runScript(browser, Self.incognitoScript(browser))
            // Safari has no AppleScript for private windows; Arc's is its shortcut too.
            case .safari, .arc: try await shortcut(MacKeyCode.n, [.command, .shift], in: app)
            }
        case .tab(let window, let index):
            guard let browser, browser.family != .arc else { throw Self.unavailable }
            try await runScript(browser, Self.selectTabScript(browser, window: window, index: index))
        }
    }

    private static let unavailable = RemoteError(.invalidCommand, "That action isn’t available for this app.")

    static func runningApp(_ bundleID: String) -> NSRunningApplication? {
        MacApplicationEngine.runningRegularApps().first { $0.bundleIdentifier == bundleID && !$0.isTerminated }
    }

    // MARK: Running actions

    private func runScript(_ browser: Browser, _ source: String) async throws(RemoteError) {
        do {
            try await Self.withTimeout(.seconds(4)) { _ = try await ScriptRunner.shared.run(source) }
        } catch let error as ScriptRunner.ScriptError {
            if error.isPermissionDenied {
                throw RemoteError(.permissionDenied, "Allow MacRemote Host to control \(Self.name(of: browser)) in System Settings › Privacy & Security › Automation.")
            }
            if case .execution(let code, _) = error, code == Self.goneError {
                throw RemoteError(.failed, "That tab or window was closed. Long-press the app again to refresh.")
            }
            throw RemoteError(.failed, error.localizedDescription)
        } catch is TimedOut {
            throw RemoteError(.failed, "\(Self.name(of: browser)) didn’t respond.")
        } catch {
            throw RemoteError(.failed, error.localizedDescription)
        }
    }

    /// Brings the app to the front, then presses a shortcut in it (needs Accessibility, like the keyboard).
    private func shortcut(_ key: UInt16, _ modifiers: KeyModifiers, in app: NSRunningApplication) async throws(RemoteError) {
        try EventPoster.requireAccess()
        app.activate()
        // Wait for it to really be frontmost, so the shortcut doesn't land in the previous app.
        for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            throw RemoteError(.failed, "Couldn’t bring \(app.localizedName ?? "the app") to the front.")
        }
        try? await Task.sleep(for: .milliseconds(80))
        try EventPoster.postKey(key, modifiers: modifiers)
    }

    private static func name(of browser: Browser) -> String {
        runningApp(browser.bundleID)?.localizedName ?? "the browser"
    }

    // MARK: Scripts
    //
    // Only constants and validated integers go into these strings. `bundleID` comes from `browsers`, never the phone.

    /// AppleScript error number our scripts raise when the window or tab no longer exists.
    nonisolated static let goneError = 1_001

    nonisolated static func tabsScript(_ browser: Browser) -> String {
        let titles = browser.family == .safari ? "name of tabs of w" : "title of tabs of w"
        let active = browser.family == .safari ? "index of current tab of w" : "active tab index of w"
        return """
        if application id "\(browser.bundleID)" is running then
            with timeout of 2 seconds
                tell application id "\(browser.bundleID)"
                    set out to {}
                    repeat with w in windows
                        try
                            set end of out to {(id of w) as text, \(active), \(titles), URL of tabs of w}
                        end try
                        if (count of out) ≥ 20 then exit repeat
                    end repeat
                    return out
                end tell
            end timeout
        end if
        return {}
        """
    }

    nonisolated static func selectTabScript(_ browser: Browser, window: Int, index: Int) -> String {
        let select = browser.family == .safari ? "set current tab of w to tab \(index) of w" : "set active tab index of w to \(index)"
        return """
        with timeout of 3 seconds
            tell application id "\(browser.bundleID)"
                repeat with w in windows
                    if ((id of w) as text) is "\(window)" then
                        if (count of tabs of w) < \(index) then error "gone" number \(goneError)
                        \(select)
                        set index of w to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end tell
        end timeout
        error "gone" number \(goneError)
        """
    }

    nonisolated static func newTabScript(_ browser: Browser) -> String {
        let make = browser.family == .safari
            ? "make new document"
            : "make new window"
        let tab = browser.family == .safari
            ? "tell front window to set current tab to (make new tab)"
            : "make new tab at end of tabs of window 1"
        return """
        with timeout of 3 seconds
            tell application id "\(browser.bundleID)"
                activate
                if (count of windows) is 0 then
                    \(make)
                else
                    \(tab)
                end if
            end tell
        end timeout
        """
    }

    nonisolated static func newWindowScript(_ browser: Browser) -> String {
        """
        with timeout of 3 seconds
            tell application id "\(browser.bundleID)"
                \(browser.family == .safari ? "make new document" : "make new window")
                activate
            end tell
        end timeout
        """
    }

    nonisolated static func incognitoScript(_ browser: Browser) -> String {
        """
        with timeout of 3 seconds
            tell application id "\(browser.bundleID)"
                make new window with properties {mode:"incognito"}
                activate
            end tell
        end timeout
        """
    }

    // MARK: Reading tabs

    nonisolated static func readTabs(of browser: Browser) async throws -> [BrowserTab] {
        let result = try await ScriptRunner.shared.run(tabsScript(browser))
        return parseTabs(result)
    }

    /// `{{windowID, activeIndex, {titles}, {urls}}, …}` → tabs, front window first, capped for the menu.
    nonisolated static func parseTabs(_ descriptor: NSAppleEventDescriptor) -> [BrowserTab] {
        var tabs: [BrowserTab] = []
        guard descriptor.numberOfItems > 0 else { return tabs }
        for w in 1...descriptor.numberOfItems {
            guard let window = descriptor.atIndex(w), window.numberOfItems >= 4,
                  let idText = window.atIndex(1)?.stringValue, let windowID = Int(idText), windowID >= 0,
                  let titles = window.atIndex(3), let urls = window.atIndex(4) else { continue }
            let active = Int(window.atIndex(2)?.int32Value ?? 0)
            let count = titles.numberOfItems
            guard count > 0 else { continue }
            for i in 1...count {
                tabs.append(BrowserTab(windowID: windowID, index: i, title: titles.atIndex(i)?.stringValue ?? "",
                                       url: i <= urls.numberOfItems ? (urls.atIndex(i)?.stringValue ?? "") : "", isActive: i == active))
                if tabs.count >= AppActionMenu.maxTabs { return tabs }
            }
        }
        return tabs
    }

    // MARK: Timeouts

    nonisolated struct TimedOut: Error {}

    /// Returns `operation`'s result, or throws `TimedOut` after `limit` without waiting for it (an AppleScript
    /// waiting on a permission prompt can't be cancelled).
    nonisolated static func withTimeout<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let once = ResumeOnce(continuation)
            Task.detached {
                do { once.resume(.success(try await operation())) } catch { once.resume(.failure(error)) }
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                once.resume(.failure(TimedOut()))
            }
        }
    }

    private nonisolated final class ResumeOnce<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

        func resume(_ result: Result<T, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }
}

private extension ScriptRunner.ScriptError {
    /// errAETimeout: the app didn't answer within the script's `with timeout`.
    var isTimeout: Bool {
        if case .execution(-1712, _) = self { true } else { false }
    }
}

private extension RemoteCommand {
    var isValid: Bool { (try? validate()) != nil }
}

private extension MacKeyCode {
    static let n: UInt16 = 0x2D
    static let t: UInt16 = 0x11
}
