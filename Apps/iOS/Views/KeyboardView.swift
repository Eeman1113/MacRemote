import MacRemoteKit
import SwiftUI
import UIKit

struct KeyboardView: View {
    @Environment(RemoteClient.self) private var client
    @Binding var selection: Tabs

    @State private var isTyping = false
    @State private var modifiers: KeyModifiers = []
    @State private var echo = ""

    var body: some View {
        Group {
            if client.isConnected {
                ScrollView {
                    VStack(spacing: 18) {
                        ConnectionPill()
                        typingCard
                        ModifierRow(modifiers: $modifiers)
                        SpecialKeys(modifiers: $modifiers)
                        Shortcuts()
                        if client.hostState?.permissions.canPostEvents == false {
                            PermissionHint()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.never)
            } else {
                NotConnectedView(selection: $selection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .remoteBackground()
        .onChange(of: client.isConnected) { _, connected in
            if !connected { isTyping = false }
        }
    }

    private var typingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isTyping ? "Typing on your Mac" : "Keyboard", systemImage: isTyping ? "keyboard.fill" : "keyboard")
                    .font(.headline)
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                if !echo.isEmpty {
                    // Clears only this preview; nothing is deleted on the Mac.
                    Button("Clear", systemImage: "xmark.circle.fill") { echo = "" }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear typed text preview")
                        .transition(.scale.combined(with: .opacity))
                }
                Button(isTyping ? "Done" : "Start Typing") { isTyping.toggle() }
                    .buttonStyle(.glassProminent)
            }
            .animation(.snappy, value: echo.isEmpty)
            TypingPreview(text: echo, isTyping: isTyping,
                          placeholder: "Keys go straight to the Mac’s focused app as you type.")
            KeyCaptureView(isActive: $isTyping, onText: handleText, onDelete: handleDelete)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .accessibilityHidden(true)
        }
        .padding(18)
        .glassEffect(.regular.tint(isTyping ? Color.accentColor.opacity(0.18) : .clear), in: .rect(cornerRadius: 28))
        .contentShape(.rect(cornerRadius: 28))
        .onTapGesture { isTyping = true }
    }

    private func handleText(_ text: String) {
        echo = RemoteTyping.appending(text, to: echo)
        RemoteTyping.send(text, modifiers: &modifiers, client: client)
    }

    private func handleDelete() {
        if !echo.isEmpty { echo.removeLast() }
        client.send(.key(code: MacKeyCode.delete, modifiers: modifiers))
    }
}

/// Shared typing behaviour for the Keyboard tab and Window's keyboard.
enum RemoteTyping {
    /// The preview clears itself once it gets long, at a word boundary, so it never turns into a wall of text.
    static let autoClearLength = 160

    static func send(_ text: String, modifiers: inout KeyModifiers, client: RemoteClient) {
        // With a modifier latched, a single character becomes a shortcut (⌘C, ⌥←…).
        if !modifiers.isEmpty, text.count == 1, let character = text.first, let code = MacKeyCode.code(for: character) {
            client.send(.key(code: code, modifiers: modifiers))
            modifiers = []
            return
        }
        if text == "\n" {
            client.send(.key(code: MacKeyCode.returnKey, modifiers: modifiers))
        } else {
            client.send(.typeText(text))
        }
    }

    /// The preview after typing `text`: newlines show as ⏎, and a long preview starts over at the next space
    /// or newline (or outright if a paste makes it very long).
    static func appending(_ text: String, to preview: String) -> String {
        let shown = text == "\n" ? "⏎ " : text
        let isBoundary = text == " " || text == "\n"
        if (preview.count >= autoClearLength && isBoundary) || preview.count + shown.count > autoClearLength * 2 {
            return isBoundary ? "" : String(shown.suffix(autoClearLength))
        }
        return preview + shown
    }
}

/// The typed-text preview with a blinking cursor at the end while the keyboard is up.
struct TypingPreview: View {
    let text: String
    let isTyping: Bool
    let placeholder: String
    var minHeight: CGFloat = 60

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { context in
            let cursorOn = isTyping && Int(context.date.timeIntervalSinceReferenceDate / 0.55).isMultiple(of: 2)
            Group {
                if text.isEmpty && !isTyping {
                    Text(placeholder).foregroundStyle(.secondary)
                } else {
                    let cursor = Text("▏").foregroundStyle(Color.accentColor.opacity(cursorOn ? 1 : 0))
                    Text("\(Text(verbatim: text))\(cursor)")
                }
            }
            .font(.system(.body, design: .monospaced))
            .lineLimit(3)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: minHeight > 0 ? .topLeading : .leading)
            .accessibilityLabel(text.isEmpty ? placeholder : "Typed: \(text)")
        }
    }
}

/// Latching modifier toggles. They apply to the next key or shortcut, then release.
private struct ModifierRow: View {
    @Binding var modifiers: KeyModifiers

    private let items: [(String, String, KeyModifiers)] = [
        ("command", "Command", .command), ("option", "Option", .option),
        ("control", "Control", .control), ("shift", "Shift", .shift),
    ]

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(items, id: \.1) { symbol, name, modifier in
                    let isOn = modifiers.contains(modifier)
                    Button {
                        if isOn { modifiers.remove(modifier) } else { modifiers.insert(modifier) }
                    } label: {
                        Image(systemName: symbol)
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(isOn ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: 16))
                    .foregroundStyle(isOn ? .white : .primary)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .sensoryFeedback(.selection, trigger: isOn)
                }
            }
        }
    }
}

private struct SpecialKeys: View {
    @Environment(RemoteClient.self) private var client
    @Binding var modifiers: KeyModifiers

    private let keys: [(String, String, UInt16)] = [
        ("escape", "Escape", MacKeyCode.escape), ("arrow.right.to.line", "Tab", MacKeyCode.tab),
        ("space", "Space", MacKeyCode.space), ("delete.left", "Delete", MacKeyCode.delete),
        ("arrow.up.to.line", "Page Up", MacKeyCode.pageUp), ("arrow.up", "Up", MacKeyCode.upArrow),
        ("arrow.down.to.line", "Page Down", MacKeyCode.pageDown), ("return", "Return", MacKeyCode.returnKey),
        ("arrow.left", "Left", MacKeyCode.leftArrow), ("arrow.down", "Down", MacKeyCode.downArrow),
        ("arrow.right", "Right", MacKeyCode.rightArrow), ("delete.right", "Forward Delete", MacKeyCode.forwardDelete),
    ]

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(keys, id: \.1) { symbol, name, code in
                    KeyButton(systemImage: symbol, label: name) {
                        client.send(.key(code: code, modifiers: modifiers))
                        modifiers = []
                    }
                }
            }
        }
    }
}

private struct Shortcuts: View {
    @Environment(RemoteClient.self) private var client

    private struct Shortcut: Identifiable {
        let name: String
        let symbol: String
        let key: UInt16
        let modifiers: KeyModifiers
        var id: String { name }
    }

    private let shortcuts: [Shortcut] = [
        Shortcut(name: "Copy", symbol: "doc.on.doc", key: MacKeyCode.ansi["c"]!, modifiers: .command),
        Shortcut(name: "Paste", symbol: "doc.on.clipboard", key: MacKeyCode.ansi["v"]!, modifiers: .command),
        Shortcut(name: "Undo", symbol: "arrow.uturn.backward", key: MacKeyCode.ansi["z"]!, modifiers: .command),
        Shortcut(name: "Select All", symbol: "selection.pin.in.out", key: MacKeyCode.ansi["a"]!, modifiers: .command),
        Shortcut(name: "Spotlight", symbol: "magnifyingglass", key: MacKeyCode.space, modifiers: .command),
        Shortcut(name: "Switch App", symbol: "square.on.square", key: MacKeyCode.tab, modifiers: .command),
        Shortcut(name: "New Tab", symbol: "plus.square.on.square", key: MacKeyCode.ansi["t"]!, modifiers: .command),
        Shortcut(name: "Close Window", symbol: "xmark.square", key: MacKeyCode.ansi["w"]!, modifiers: .command),
        Shortcut(name: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", key: MacKeyCode.ansi["f"]!, modifiers: [.command, .control]),
        Shortcut(name: "Mission Control", symbol: "rectangle.3.group", key: MacKeyCode.upArrow, modifiers: .control),
        Shortcut(name: "Screenshot", symbol: "camera.viewfinder", key: MacKeyCode.ansi["5"]!, modifiers: [.command, .shift]),
        Shortcut(name: "Refresh", symbol: "arrow.clockwise", key: MacKeyCode.ansi["r"]!, modifiers: .command),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shortcuts").font(.headline).padding(.leading, 4)
            GlassEffectContainer(spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(shortcuts) { shortcut in
                        KeyButton(systemImage: shortcut.symbol, label: shortcut.name, showsLabel: true) {
                            client.send(.key(code: shortcut.key, modifiers: shortcut.modifiers))
                        }
                    }
                }
            }
        }
    }
}

private struct KeyButton: View {
    @AppStorage(RemoteSettings.haptics) private var haptics = true
    let systemImage: String
    let label: String
    var showsLabel = false
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.title3)
                if showsLabel {
                    Text(label).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: showsLabel ? 64 : 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
        .sensoryFeedback(.impact(weight: .light), trigger: taps) { _, _ in haptics }
        .accessibilityLabel(label)
    }
}

/// An invisible first responder that forwards every keystroke from the iOS keyboard.
struct KeyCaptureView: UIViewRepresentable {
    @Binding var isActive: Bool
    let onText: (String) -> Void
    let onDelete: () -> Void

    func makeUIView(context: Context) -> KeyCaptureUIView {
        let view = KeyCaptureUIView()
        view.onResign = { isActive = false }
        return view
    }

    func updateUIView(_ view: KeyCaptureUIView, context: Context) {
        view.onText = onText
        view.onDelete = onDelete
        view.onResign = { if isActive { isActive = false } }
        DispatchQueue.main.async {
            if isActive, !view.isFirstResponder {
                view.becomeFirstResponder()
            } else if !isActive, view.isFirstResponder {
                view.resignFirstResponder()
            }
        }
    }
}

final class KeyCaptureUIView: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onResign: (() -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }

    // Always report text so the delete key keeps working.
    var hasText: Bool { true }
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onDelete?() }

    // Plain keystrokes: no autocorrection or smart punctuation rewriting what the Mac receives.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default
}
