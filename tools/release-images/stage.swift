// Stages neutral demo content on one Mac display for MacRemote release screenshots.
//
//   swift tools/release-images/stage.swift <displayID> [scene-file]
//
// Opens ONE borderless window covering the whole display (above the menu bar, so nothing personal shows),
// showing tools/release-images/demo/<scene>.html in a WKWebView (no URL bar, so no file paths). The scene
// is read from `scene-file` (default /tmp/macremote-scene.txt) every half second: write "report" or
// "gallery" to switch. Quit with Ctrl-C or by killing the process; the window goes away with it.
// No Dock icon, and it never touches other apps' windows.
import AppKit
import WebKit

let args = CommandLine.arguments
let displayID = args.count > 1 ? UInt32(args[1]) ?? 2 : 2
let sceneFile = args.count > 2 ? args[2] : "/tmp/macremote-scene.txt"
let demoDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("demo")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

guard let screen = NSScreen.screens.first(where: {
    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == displayID
}) else {
    FileHandle.standardError.write("No display \(displayID)\n".data(using: .utf8)!)
    exit(1)
}

let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
window.setFrame(screen.frame, display: true)
window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
window.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
window.backgroundColor = .black
window.isReleasedWhenClosed = false

let web = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size))
web.autoresizingMask = [.width, .height]
window.contentView = web
window.orderFrontRegardless()

var current = ""
func load(_ scene: String) {
    guard scene != current else { return }
    current = scene
    let file = demoDir.appendingPathComponent("\(scene).html")
    web.loadFileURL(file, allowingReadAccessTo: demoDir)
}
load((try? String(contentsOfFile: sceneFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "report")
Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
    if let scene = try? String(contentsOfFile: sceneFile, encoding: .utf8) {
        let name = scene.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { load(name) }
    }
}
signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }
app.run()
