import AppKit
import Foundation
import AsterCore

@MainActor
final class AppCoordinator {
    let context: AppContext
    private(set) var windowControllers: [WorkspaceWindowController] = []
    private var transfersWindowController: TransfersWindowController?
    private var settingsWindowController: SettingsWindowController?

    init(defaults: UserDefaults = .standard) {
        let settings = AppSettings(defaults: defaults)
        let favorites = FavoritesStore(defaults: defaults)
        let transfers = TransferCenter()
        let thumbnails = ThumbnailService(settings: settings)
        self.context = AppContext(settings: settings, favorites: favorites, transfers: transfers, thumbnails: thumbnails)
        transfers.windowProvider = { [weak self] in self?.sheetWindow() }
    }

    var defaultStartURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    }

    // MARK: Windows and tabs

    func showInitialWindow() {
        if windowControllers.isEmpty {
            openWindow(at: defaultStartURL)
        } else {
            activeWorkspaceWindow()?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func activeWorkspaceWindow() -> WorkspaceWindowController? {
        if let key = NSApp.keyWindow?.windowController as? WorkspaceWindowController {
            return key
        }
        if let main = NSApp.mainWindow?.windowController as? WorkspaceWindowController {
            return main
        }
        return windowControllers.last(where: { $0.window?.isVisible == true }) ?? windowControllers.last
    }

    @discardableResult
    func openWindow(at url: URL, asTabOf parent: WorkspaceWindowController? = nil) -> WorkspaceWindowController {
        let folder = folderURL(for: url)
        let controller = WorkspaceWindowController(initialURL: folder, coordinator: self)
        windowControllers.append(controller)

        if let parentWindow = parent?.window, let newWindow = controller.window, parentWindow !== newWindow {
            // Add as a tab before ordering front so no separate window flashes.
            parentWindow.addTabbedWindow(newWindow, ordered: .above)
            newWindow.makeKeyAndOrderFront(nil)
        } else {
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
        return controller
    }

    func openNewWindow() {
        let url = activeWorkspaceWindow()?.currentURL ?? defaultStartURL
        openWindow(at: url)
    }

    func openNewTab() {
        if let parent = activeWorkspaceWindow() {
            openTab(from: parent)
        } else {
            openWindow(at: defaultStartURL)
        }
    }

    /// Opens a tab next to `parent` at the same folder.
    func openTab(from parent: WorkspaceWindowController) {
        openWindow(at: parent.currentURL, asTabOf: parent)
    }

    func windowControllerWillClose(_ controller: WorkspaceWindowController) {
        windowControllers.removeAll { $0 === controller }
    }

    func handleOpenFiles(_ urls: [URL]) {
        // Opening several folders at once shows the first in the active pane
        // and the rest as tabs next to it. Files map to their parent folder.
        var seen = Set<String>()
        let folders = urls.map(folderURL(for:)).filter { seen.insert($0.path).inserted }
        guard let first = folders.first else { return }

        let base: WorkspaceWindowController
        if let existing = activeWorkspaceWindow() {
            existing.workspace.activePane.model.navigate(to: first)
            existing.window?.makeKeyAndOrderFront(nil)
            existing.workspace.activePane.focusFileViewAfterNavigation()
            base = existing
        } else {
            base = openWindow(at: first)
        }
        for folder in folders.dropFirst() {
            openWindow(at: folder, asTabOf: base)
        }
        NSApp.activate()
    }

    // MARK: Utility windows

    func showTransfers() {
        if transfersWindowController == nil {
            transfersWindowController = TransfersWindowController(center: context.transfers)
        }
        transfersWindowController?.showWindow(nil)
        transfersWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func showSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                settings: context.settings,
                thumbnails: context.thumbnails
            )
        }
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: Helpers

    /// Returns the workspace window that should own a sheet. Utility panels
    /// are skipped so conflict sheets never attach to the Transfers window.
    private func sheetWindow() -> NSWindow? {
        let visible = windowControllers.compactMap { $0.window }.filter { $0.isVisible && !$0.isMiniaturized }
        return visible.first(where: { $0.isMainWindow })
            ?? visible.first(where: { $0.isKeyWindow })
            ?? visible.last
    }

    private func folderURL(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
           !isDirectory.boolValue {
            return standardized.deletingLastPathComponent()
        }
        return standardized
    }
}
