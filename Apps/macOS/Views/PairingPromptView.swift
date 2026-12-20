import AppKit
import MacRemoteKit
import SwiftUI

/// Shows a floating Liquid Glass panel asking the Mac user to compare the code and approve a new iPhone.
@MainActor
final class PairingPromptPresenter {
    static let shared = PairingPromptPresenter()

    private var panel: NSPanel?
    private var completion: ((Bool) -> Void)?

    func present(request: PairingApprovalRequest, hostName: String, completion: @escaping (Bool) -> Void) {
        dismiss()
        self.completion = completion

        let view = PairingPromptView(request: request, hostName: hostName) { [weak self] approved in
            self?.finish(approved)
        }
        let hosting = NSHostingView(rootView: view)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        NSSound(named: "Glass")?.play()
        self.panel = panel
    }

    /// Closes the panel without answering (e.g. the phone cancelled).
    func dismiss() {
        completion = nil
        panel?.close()
        panel = nil
    }

    private func finish(_ approved: Bool) {
        let completion = completion
        dismiss()
        completion?(approved)
    }
}

struct PairingPromptView: View {
    let request: PairingApprovalRequest
    let hostName: String
    let decide: (Bool) -> Void

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 44, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .symbolEffect(.variableColor.iterative.reversing, options: .repeat(.continuous))
                .padding(.top, 8)

            VStack(spacing: 6) {
                Text("Pair “\(request.deviceName)”?")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Make sure this code matches the one on your iPhone.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            CodeDigits(code: request.code)

            Text("A paired iPhone can control this Mac’s media, pointer and keyboard. You can revoke it any time from the menu bar.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button(role: .cancel) { decide(false) } label: {
                    Text("Don’t Allow").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)

                Button { decide(true) } label: {
                    Text("Pair").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 380)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}

/// The six-digit code split into two groups of three glass tiles.
struct CodeDigits: View {
    let code: String

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(Array(code.enumerated()), id: \.offset) { index, digit in
                    Text(String(digit))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 40, height: 52)
                        .glassEffect(.regular.tint(.accentColor.opacity(0.15)), in: .rect(cornerRadius: 12))
                        .padding(.leading, index == 3 ? 10 : 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
    }
}
