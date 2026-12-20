import AppKit
import SwiftUI
import AsterCore

@MainActor
final class TransfersWindowController: NSWindowController {
    init(center: TransferCenter) {
        let view = TransfersView(center: center) { job in
            if !job.completedURLs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(job.completedURLs)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([job.destination])
            }
        }
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Transfers"
        panel.minSize = NSSize(width: 430, height: 260)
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

@MainActor
final class SettingsWindowController: NSWindowController {
    init(settings: AppSettings, thumbnails: ThumbnailService) {
        let view = SettingsView(settings: settings, thumbnails: thumbnails)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 330),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Aster Settings"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentViewController = hosting
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
