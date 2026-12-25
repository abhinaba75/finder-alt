import AppKit
import SwiftUI

struct EditorProcessError: Error, LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

/// Runs an optional external engine binary with arguments and captures stderr
/// for the editor status line. Used only after an explicit export action.
enum EditorProcessRunner {
    static func run(binary: String, arguments: [String]) -> Result<Void, EditorProcessError> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()
        do {
            try process.run()
        } catch {
            return .failure(EditorProcessError(message: "Could not run \(binary): \(error.localizedDescription)"))
        }
        process.waitUntilExit()
        if process.terminationStatus == 0 {
            return .success(())
        }
        let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detail = text.isEmpty ? "Exit status \(process.terminationStatus)" : text
        return .failure(EditorProcessError(message: String(detail.prefix(400))))
    }
}

/// Common utility panel host for native editor views.
@MainActor
final class EditorPanelController: NSWindowController {
    init(title: String, size: NSSize, view: AnyView) {
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.minSize = size
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentViewController = hosting
        panel.center()
        super.init(window: panel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Shared status line used by editor panels to show the exact disabled reason.
@MainActor
struct EditorReasonBanner: View {
    let reason: String?

    var body: some View {
        if let reason {
            if #available(macOS 26.0, *) {
                banner(reason)
                    .foregroundStyle(.primary)
                    .padding(8)
                    .asterGlassSurface(in: RoundedRectangle(cornerRadius: 8), tint: .orange)
                    .accessibilityLabel("Disabled: \(reason)")
            } else {
                banner(reason)
                    .foregroundStyle(.orange)
                    .padding(8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Disabled: \(reason)")
            }
        }
    }

    private func banner(_ reason: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text(reason)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.callout)
    }
}

/// Shared preview frame for an editor page or media snapshot.
@MainActor
struct EditorPreviewFrame<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .asterGlassSurface(
                    in: RoundedRectangle(cornerRadius: 8),
                    fallbackFill: Color(nsColor: .controlBackgroundColor),
                    fallbackStroke: Color.secondary.opacity(0.25)
                )
        }
    }
}
