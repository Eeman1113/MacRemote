import Foundation
import Testing
@testable import MacRemoteKit

@Suite("App actions: protocol")
struct AppActionsProtocolTests {
    static let requestID = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!

    static let menu = AppActions(requestID: requestID, bundleID: "com.google.Chrome", sections: [
        AppActionSection(title: "Tabs", actions: [
            AppAction(id: "tab:12:3", title: "Docs", subtitle: "github.com", systemImage: "globe", isActive: true),
        ]),
        AppActionSection(title: "", actions: [
            AppAction(id: "quit", title: "Quit Chrome", systemImage: "xmark.circle", style: .destructive),
        ]),
    ], hint: "Allow it")

    /// The same strings are checked by the Android app's `AppActionsProtocolTest`; keep them in sync.
    static let fixtures: [(WireMessage, String)] = [
        (.appActionsRequest(AppActionsRequest(requestID: requestID, bundleID: "com.google.Chrome")),
         #"{"body":{"bundleID":"com.google.Chrome","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"},"type":"appActionsRequest"}"#),
        (.appActions(menu),
         #"{"body":{"bundleID":"com.google.Chrome","hint":"Allow it","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sections":[{"actions":[{"id":"tab:12:3","isActive":true,"style":"normal","subtitle":"github.com","systemImage":"globe","title":"Docs"}],"title":"Tabs"},{"actions":[{"id":"quit","style":"destructive","systemImage":"xmark.circle","title":"Quit Chrome"}],"title":""}]},"type":"appActions"}"#),
        (.appActions(AppActions(requestID: requestID, bundleID: "com.apple.TextEdit", sections: [])),
         #"{"body":{"bundleID":"com.apple.TextEdit","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sections":[]},"type":"appActions"}"#),
    ]

    @Test("App action messages encode to the fixed JSON and round-trip")
    func fixtureJSON() throws {
        for (message, json) in Self.fixtures {
            #expect(String(decoding: try WireCoding.encode(message), as: UTF8.self) == json)
            #expect(try WireCoding.decode(WireMessage.self, from: Data(json.utf8)) == message)
        }
    }

    @Test("app.action uses a stable tag and keys")
    func commandJSON() throws {
        let command = RemoteCommand.appAction(bundleID: "com.google.Chrome", actionID: "tab:12:3")
        let json = #"{"actionID":"tab:12:3","bundleID":"com.google.Chrome","type":"app.action"}"#
        #expect(String(decoding: try WireCoding.encode(command), as: UTF8.self) == json)
        #expect(try WireCoding.decode(RemoteCommand.self, from: Data(json.utf8)) == command)
        #expect(command.isAsynchronous && !command.isHighFrequency)
        #expect(!RemoteCommand.activateApp(bundleID: "com.apple.Music").isAsynchronous)
    }

    @Test("Old hosts (no features, or no appActions feature) don't support app actions")
    func compatibility() throws {
        let old = #"{"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        #expect(try !WireCoding.decode(HostState.self, from: Data(old.utf8)).supports(HostFeature.appActions))
        let previous = #"{"features":["window","files"],"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        #expect(try !WireCoding.decode(HostState.self, from: Data(previous.utf8)).supports(HostFeature.appActions))
        let new = #"{"features":["window","files","appActions","somethingNew"],"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        let state = try WireCoding.decode(HostState.self, from: Data(new.utf8))
        #expect(state.supports(HostFeature.appActions) && state.supports(HostFeature.files))
    }

    @Test("A full menu fits comfortably in one frame")
    func menuFitsInFrame() throws {
        let tabs = (1...200).map { BrowserTab(windowID: 1, index: $0, title: String(repeating: "Ω", count: 500),
                                               url: "https://example.com/" + String(repeating: "a", count: 2_000), isActive: false) }
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.google.Chrome", appName: "Google Chrome", isRunning: true,
                                       canLaunch: true, privateWindowTitle: "New Incognito Window", tabs: tabs, hint: "h")
        #expect(try WireCoding.encode(WireMessage.appActions(menu)).count < ProtocolInfo.maxFrameSize / 8)
    }
}

@Suite("App actions: IDs")
struct AppActionKindTests {
    @Test("Known IDs parse and print back", arguments: [
        ("open", AppActionKind.open), ("newWindow", .newWindow), ("newTab", .newTab),
        ("newPrivateWindow", .newPrivateWindow), ("hide", .hide), ("quit", .quit),
        ("tab:12:3", .tab(window: 12, index: 3)), ("tab:0:1", .tab(window: 0, index: 1)),
        ("tab:2147483648:10000", .tab(window: 2_147_483_648, index: 10_000)), ("tab:999999999999:1", .tab(window: 999_999_999_999, index: 1)),
    ])
    func parses(_ id: String, _ kind: AppActionKind) {
        #expect(AppActionKind(id: id) == kind)
        #expect(kind.id == id)
    }

    @Test("Anything else is rejected", arguments: [
        "", "Quit", "quit ", " quit", "forceQuit", "quit\"; do shell script \"rm -rf ~", "tab", "tab:", "tab:1", "tab::1",
        "tab:1:", "tab:1:0", "tab:-1:2", "tab:1:-2", "tab:1:2:3", "tab:1:2 ", "tab:1.5:2", "tab:1:1e3", "TAB:1:2",
        "tab:1000000000000:1", "tab:1:10001", "tab:9999999999999:1", "tab:١:2", "tab:1:２", "newTab\n",
        String(repeating: "a", count: 65),
    ])
    func rejects(_ id: String) {
        #expect(AppActionKind(id: id) == nil)
    }

    @Test("app.action is validated before routing")
    func validation() {
        #expect(throws: RemoteError.self) { try RemoteCommand.appAction(bundleID: "com.google.Chrome", actionID: "rm -rf").validate() }
        #expect(throws: RemoteError.self) { try RemoteCommand.appAction(bundleID: "../../bin/sh", actionID: "quit").validate() }
        #expect(throws: Never.self) { try RemoteCommand.appAction(bundleID: "com.google.Chrome", actionID: "tab:1:2").validate() }
    }
}

@Suite("App actions: menus")
struct AppActionMenuTests {
    static func ids(_ menu: AppActions) -> [String] { menu.sections.flatMap { $0.actions.map(\.id) } }

    @Test("A launchable app that isn't running only offers Open")
    func notRunning() {
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.apple.Music", appName: "Music", isRunning: false, canLaunch: true)
        #expect(Self.ids(menu) == ["open"])
        #expect(menu.sections.first?.actions.first?.title == "Open")
        let none = AppActionMenu.build(requestID: UUID(), bundleID: "com.apple.Music", appName: "Music", isRunning: false, canLaunch: false)
        #expect(none.sections.isEmpty)
    }

    @Test("Other running apps: Switch To, New Window, Hide, then a destructive Quit")
    func regularApp() {
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.apple.TextEdit", appName: "TextEdit", isRunning: true, canLaunch: false)
        #expect(Self.ids(menu) == ["open", "newWindow", "hide", "quit"])
        #expect(menu.sections.first?.actions.first?.title == "Switch To")
        let quit = menu.sections.last?.actions.last
        #expect(quit?.title == "Quit TextEdit" && quit?.style == .destructive)
        #expect(menu.sections.allSatisfy { $0.actions.allSatisfy { $0.style == .normal || $0.id == "quit" } })
    }

    @Test("Browsers: tabs grouped by window, active tab marked, then browser actions")
    func browser() {
        let tabs = [
            BrowserTab(windowID: 7, index: 1, title: "Inbox", url: "https://mail.google.com/mail/u/0/", isActive: false),
            BrowserTab(windowID: 7, index: 2, title: "MacRemote", url: "https://www.github.com/Eeman1113/MacRemote", isActive: true),
            BrowserTab(windowID: 9, index: 1, title: "", url: "chrome://newtab/", isActive: true),
        ]
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.microsoft.edgemac", appName: "Microsoft Edge", isRunning: true,
                                       canLaunch: true, privateWindowTitle: "New InPrivate Window", tabs: tabs)
        #expect(menu.sections.map(\.title) == ["", "Window 1", "Window 2", "", ""])
        #expect(Self.ids(menu) == ["open", "tab:7:1", "tab:7:2", "tab:9:1", "newTab", "newWindow", "newPrivateWindow", "hide", "quit"])
        let window1 = menu.sections[1].actions
        #expect(window1[1].subtitle == "github.com" && window1[1].isActive == true)
        #expect(window1[0].subtitle == "mail.google.com" && window1[0].isActive == nil)
        #expect(menu.sections[2].actions[0].title == "Untitled")
        #expect(menu.sections[3].actions.contains { $0.title == "New InPrivate Window" })
        // Every ID the Mac hands out parses back.
        #expect(Self.ids(menu).allSatisfy { AppActionKind(id: $0) != nil })
    }

    @Test("One window is just \"Tabs\"; no tabs (or unreadable tabs) means no tab section")
    func tabSections() {
        let one = [BrowserTab(windowID: 1, index: 1, title: "A", url: "https://a.com", isActive: true)]
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.apple.Safari", appName: "Safari", isRunning: true, canLaunch: true,
                                       privateWindowTitle: "New Private Window", tabs: one)
        #expect(menu.sections.map(\.title) == ["", "Tabs", "", ""])
        let unreadable = AppActionMenu.build(requestID: UUID(), bundleID: "com.apple.Safari", appName: "Safari", isRunning: true,
                                             canLaunch: true, privateWindowTitle: "New Private Window", tabs: nil, hint: "Allow")
        #expect(Self.ids(unreadable) == ["open", "newTab", "newWindow", "newPrivateWindow", "hide", "quit"])
        #expect(unreadable.hint == "Allow")
    }

    @Test("Tabs are capped and titles truncated")
    func limits() {
        let tabs = (1...120).map { BrowserTab(windowID: $0 <= 60 ? 1 : 2, index: $0, title: String(repeating: "x", count: 300) + "\nnext",
                                               url: "https://example.com", isActive: false) }
        let menu = AppActionMenu.build(requestID: UUID(), bundleID: "com.google.Chrome", appName: "Google Chrome", isRunning: true,
                                       canLaunch: true, privateWindowTitle: "New Incognito Window", tabs: tabs)
        let listed = menu.sections.flatMap(\.actions).filter { $0.id.hasPrefix("tab:") }
        #expect(listed.count == AppActionMenu.maxTabs)
        #expect(listed.allSatisfy { $0.title.count <= AppActionMenu.maxTitleLength && $0.title.hasSuffix("…") && !$0.title.contains("\n") })
        #expect(menu.sections.map(\.title).filter { $0.hasPrefix("Window") }.isEmpty) // The first 50 are all in window 1.
    }

    @Test("Subtitles are the host without www, or the address itself")
    func subtitles() {
        #expect(AppActionMenu.subtitle(for: "https://www.youtube.com/watch?v=1") == "youtube.com")
        #expect(AppActionMenu.subtitle(for: "http://localhost:8080/") == "localhost")
        #expect(AppActionMenu.subtitle(for: "about:blank") == "about:blank")
        #expect(AppActionMenu.subtitle(for: "") == nil)
        #expect(AppActionMenu.subtitle(for: "file:///" + String(repeating: "a", count: 200))?.count == AppActionMenu.maxSubtitleLength)
    }
}

@MainActor
final class RecordingAppActions: AppActionEngine {
    var performed: [String] = []
    var failure: RemoteError?

    func actions(for request: AppActionsRequest) async -> AppActions {
        AppActions(requestID: request.requestID, bundleID: request.bundleID, sections: [])
    }

    func perform(_ action: AppActionKind, bundleID: String) async throws(RemoteError) {
        if let failure { throw failure }
        performed.append("\(bundleID) \(action.id)")
    }
}

@MainActor
@Suite("App actions: routing")
struct AppActionRoutingTests {
    let engines = RecordingEngines()
    let appActions = RecordingAppActions()

    @Test("app.action reaches the app action engine once, with the parsed action")
    func dispatch() async {
        let router = CommandRouter(media: engines, audio: engines, input: engines, apps: engines, system: engines, appActions: appActions)
        let envelope = CommandEnvelope(command: .appAction(bundleID: "com.google.Chrome", actionID: "tab:4:2"))
        let response = await router.handleAsync(envelope)
        #expect(response?.succeeded == true)
        _ = await router.handleAsync(envelope) // A resend never runs twice.
        #expect(appActions.performed == ["com.google.Chrome tab:4:2"])
        #expect(engines.calls.isEmpty)
    }

    @Test("Bad action IDs and errors come back in the response")
    func errors() async {
        let router = CommandRouter(media: engines, audio: engines, input: engines, apps: engines, system: engines, appActions: appActions)
        let bad = await router.handleAsync(CommandEnvelope(command: .appAction(bundleID: "com.google.Chrome", actionID: "tab:4:0")))
        #expect(bad?.error?.code == .invalidCommand)
        appActions.failure = RemoteError(.notAllowed, "That app isn’t running.")
        let refused = await router.handleAsync(CommandEnvelope(command: .appAction(bundleID: "com.google.Chrome", actionID: "quit")))
        #expect(refused?.error?.code == .notAllowed)
        #expect(appActions.performed.isEmpty)
    }

    @Test("Without an engine, or through the synchronous path, app.action is unsupported")
    func unsupported() async {
        let plain = CommandRouter(media: engines, audio: engines, input: engines, apps: engines, system: engines)
        let response = await plain.handleAsync(CommandEnvelope(command: .appAction(bundleID: "com.google.Chrome", actionID: "quit")))
        #expect(response?.error?.code == .unsupported)
        let sync = plain.handle(CommandEnvelope(command: .appAction(bundleID: "com.google.Chrome", actionID: "quit")))
        #expect(sync?.error?.code == .unsupported)
        // Ordinary commands still work through the async path.
        _ = await plain.handleAsync(CommandEnvelope(command: .playPause))
        #expect(engines.calls == ["playPause"])
    }
}
