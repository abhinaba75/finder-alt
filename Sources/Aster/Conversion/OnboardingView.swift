import AppKit
import SwiftUI
import AsterCore

/// Small first-use panel for the conversion donut. It explains the drag
/// gesture, the menu command and the built-in versus optional engines rule.
/// Skip closes it for now; Got It and Don't Show Again mark it as seen.
@MainActor
final class ConversionOnboardingController {
    private let preferences: ConversionPreferences
    private var panel: NSPanel?
    private let model = OnboardingModel()

    init(preferences: ConversionPreferences) {
        self.preferences = preferences
        model.onGotIt = { [weak self] in self?.finish(markSeen: true) }
        model.onSkip = { [weak self] in self?.hide() }
        model.onDontShowAgain = { [weak self] in self?.finish(markSeen: true) }
    }

    var isVisible: Bool { panel?.isVisible == true }

    var shownModifier: ConversionGestureModifier { model.modifier }

    func show(modifier: ConversionGestureModifier) {
        model.modifier = modifier
        if panel == nil {
            let hosting = NSHostingController(rootView: OnboardingView(model: model))
            let height: CGFloat
            if #available(macOS 26.0, *) {
                height = 310
            } else {
                height = 250
            }
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 430, height: height),
                styleMask: [.titled, .closable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            newPanel.title = "Convert with Aster"
            newPanel.isReleasedWhenClosed = false
            newPanel.isRestorable = false
            newPanel.hidesOnDeactivate = false
            newPanel.contentViewController = hosting
            newPanel.setAccessibilityLabel("Convert with Aster first-use guide")
            panel = newPanel
        }
        guard let panel else { return }
        if let host = NSApp.keyWindow ?? NSApp.mainWindow {
            let frame = panel.frame
            let origin = NSPoint(
                x: host.frame.midX - frame.width / 2,
                y: host.frame.midY - frame.height / 2
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func skip() {
        hide()
    }

    func dontShowAgain() {
        finish(markSeen: true)
    }

    private func finish(markSeen: Bool) {
        if markSeen {
            preferences.onboardingSeen = true
        }
        hide()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    var auditSnapshot: (visible: Bool, modifier: String, seen: Bool) {
        (isVisible, model.modifier.rawValue, preferences.onboardingSeen)
    }
}

@MainActor
private final class OnboardingModel: ObservableObject {
    @Published var modifier: ConversionGestureModifier = .option
    var onGotIt: (() -> Void)?
    var onSkip: (() -> Void)?
    var onDontShowAgain: (() -> Void)?
}

@MainActor
private struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GlassIconBadge(size: 44, tint: .accentColor) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Convert Files with Aster")
                        .font(.headline)
                    Text("Pick a format, get the result next to the original.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            instructionRows
            Spacer(minLength: 0)
            HStack {
                Button("Don't Show Again") { model.onDontShowAgain?() }
                    .buttonStyle(.link)
                    .accessibilityLabel("Don't show this guide again")
                Spacer()
                Button("Skip") { model.onSkip?() }
                    .accessibilityLabel("Skip the guide for now")
                Button("Got It") { model.onGotIt?() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Close the guide")
            }
        }
        .padding(18)
        .frame(width: 430, height: panelHeight, alignment: .topLeading)
    }

    private var panelHeight: CGFloat {
        if #available(macOS 26.0, *) { return 310 }
        return 250
    }

    @ViewBuilder
    private var instructionRows: some View {
        if #available(macOS 26.0, *) {
            AsterGlassGroup(spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    instructionRow("Hold \(model.modifier.title) (\(model.modifier.symbol)) and drag a file to pick a format in the donut.", systemImage: "cursorarrow.motionlines")
                    instructionRow("Or use File ▸ Convert Selection…, the toolbar Convert button or the keyboard shortcut.", systemImage: "menubar.rectangle")
                    instructionRow("Image, PDF and text conversions are built in and work offline. Optional engines are never installed without your permission.", systemImage: "lock.shield")
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("Hold \(model.modifier.title) (\(model.modifier.symbol)) and drag a file to pick a format in the donut.", systemImage: "cursorarrow.motionlines")
                Label("Or use File ▸ Convert Selection…, the toolbar Convert button or the keyboard shortcut.", systemImage: "menubar.rectangle")
                Label("Image, PDF and text conversions are built in and work offline. Optional engines are never installed without your permission.", systemImage: "lock.shield")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func instructionRow(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .asterGlassSurface(in: RoundedRectangle(cornerRadius: 12))
    }
}
