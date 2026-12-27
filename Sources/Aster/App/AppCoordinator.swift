import AppKit
import Foundation
import AsterCore

@MainActor
final class AppCoordinator {
    let context: AppContext
    private(set) var windowControllers: [WorkspaceWindowController] = []
    private var transfersWindowController: TransfersWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var conversionsWindowController: ConversionsWindowController?

    init(defaults: UserDefaults = .standard) {
        let settings = AppSettings(defaults: defaults)
        let favorites = FavoritesStore(defaults: defaults)
        let transfers = TransferCenter()
        let thumbnails = ThumbnailService(settings: settings)
        let recents = RecentsStore(defaults: defaults)
        let undo = UndoService()
        let clipboard = ClipboardState()
        let volumes = VolumeCenter()
        let conversion = ConversionCenter(defaults: defaults)
        self.context = AppContext(
            settings: settings,
            favorites: favorites,
            transfers: transfers,
            thumbnails: thumbnails,
            recents: recents,
            undo: undo,
            clipboard: clipboard,
            volumes: volumes,
            conversion: conversion
        )
        transfers.windowProvider = { [weak self] in self?.sheetWindow() }
        transfers.onJobFinished = { [weak self] job in
            self?.registerUndo(for: job)
        }
        undo.errorHandler = { [weak self] message in
            self?.presentAlert(title: "Couldn’t Undo", message: message)
        }
        conversion.onShowWindow = { [weak self] in self?.showConversions() }
        conversion.onRevealOutput = { [weak self] url in self?.selectInActivePane(url) ?? false }
        conversion.onJobFinished = { [weak self] job in
            self?.registerConversionUndo(for: job)
        }
    }

    // MARK: Undo for finished conversions

    private func registerConversionUndo(for job: ConversionJob) {
        let output = job.outputURL
        guard ConversionUndoPolicy.shouldRegisterUndo(
            job: job,
            outputExists: FileManager.default.fileExists(atPath: output.path)
        ) else { return }
        let undo = context.undo
        undo.register(title: ConversionUndoPolicy.undoTitle(for: job)) {
            guard FileManager.default.fileExists(atPath: output.path) else { return }
            _ = try LocalFileSystem.moveToTrash(at: output)
        }
    }

    var defaultStartURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    }

    // MARK: Undo for completed transfers

    private func registerUndo(for job: TransferJob) {
        guard job.state == .completed || job.state == .completedWithWarnings else { return }
        let pairs = job.completedPairs
        guard !pairs.isEmpty else { return }
        let undo = context.undo

        if job.operation == .copy {
            let title = pairs.count == 1 ? "Copy “\(pairs[0].destinationURL.lastPathComponent)”" : "Copy \(pairs.count) Items"
            undo.register(title: title) {
                var firstError: Error?
                for pair in pairs {
                    guard FileManager.default.fileExists(atPath: pair.destinationURL.path) else { continue }
                    do {
                        _ = try LocalFileSystem.moveToTrash(at: pair.destinationURL)
                    } catch {
                        if firstError == nil { firstError = error }
                    }
                }
                if let firstError { throw firstError }
            }
        } else {
            let title = pairs.count == 1 ? "Move “\(pairs[0].sourceURL.lastPathComponent)”" : "Move \(pairs.count) Items"
            undo.register(title: title) {
                var firstError: Error?
                for pair in pairs {
                    let destination = pair.destinationURL
                    let source = pair.sourceURL
                    guard FileManager.default.fileExists(atPath: destination.path) else { continue }
                    guard !FileManager.default.fileExists(atPath: source.path) else {
                        if firstError == nil { firstError = FileSystemError.alreadyExists(source.lastPathComponent) }
                        continue
                    }
                    do {
                        let summary = try await TransferService.transfer(
                            sources: [destination],
                            destinationDirectory: source.deletingLastPathComponent(),
                            operation: .move,
                            verifyContents: false
                        )
                        if let failure = summary.failures.first, firstError == nil {
                            firstError = TransferError.sourceUnavailable(failure.message)
                        }
                    } catch {
                        if firstError == nil { firstError = error }
                    }
                }
                if let firstError { throw firstError }
            }
        }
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
        let controller = PerformanceProbe.shared.measure("TabCreate", detail: folder.lastPathComponent) {
            WorkspaceWindowController(initialURL: folder, coordinator: self)
        }
        windowControllers.append(controller)

        PerformanceProbe.shared.measure("TabAddWindow") {
            if let parentWindow = parent?.window, let newWindow = controller.window, parentWindow !== newWindow {
                // Add as a tab before ordering front so no separate window flashes.
                parentWindow.addTabbedWindow(newWindow, ordered: .above)
                newWindow.makeKeyAndOrderFront(nil)
            } else {
                controller.showWindow(nil)
                controller.window?.makeKeyAndOrderFront(nil)
            }
        }
        PerformanceProbe.shared.measure("TabActivate") {
            NSApp.activate()
        }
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

    func showConversions() {
        if conversionsWindowController == nil {
            conversionsWindowController = ConversionsWindowController(center: context.conversion)
        }
        conversionsWindowController?.showWindow(nil)
        conversionsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: Conversions window actions

    func cancelAllConversions() {
        context.conversion.cancelAllJobs()
    }

    func clearFinishedConversions() {
        context.conversion.clearFinishedJobs()
    }

    func revealLastConversionOutput() {
        context.conversion.revealLastOutput()
    }

    func openLastConversionOutput() {
        context.conversion.openLastOutput()
    }

    // MARK: Finder Service

    private(set) var lastFinderServiceURLs: [URL] = []
    private(set) var lastFinderServiceError: String?

    func validateFinderService(urls: [URL]) -> Result<ConversionMenuPlan, FinderServiceError> {
        let conversion = context.conversion
        return ConversionFinderService.validate(
            urls: urls,
            engineAvailable: { id in conversion.isEngineAvailable(id) },
            isSwitchOn: { key in conversion.isSwitchOn(key) }
        )
    }

    /// Queues files sent by the Finder Service. When `presentMenu` is true it
    /// opens the Convert to menu in the active window; audit calls pass false.
    @discardableResult
    func handleFinderService(filenames: [String], presentMenu: Bool = true) -> String? {
        let urls = ConversionFinderService.urls(fromFilenames: filenames)
        switch validateFinderService(urls: urls) {
        case .failure(let error):
            lastFinderServiceError = error.errorDescription
            lastFinderServiceURLs = []
            return error.errorDescription
        case .success(let plan):
            lastFinderServiceError = nil
            lastFinderServiceURLs = plan.sources
            guard presentMenu else { return nil }
            if activeWorkspaceWindow() == nil {
                showInitialWindow()
            }
            NSApp.activate()
            if let pane = activeWorkspaceWindow()?.workspace.activePane {
                let point = NSEvent.mouseLocation
                pane.activate()
                DispatchQueue.main.async { [weak pane] in
                    pane?.presentConvertMenu(for: plan.sources, at: point)
                }
            }
            return nil
        }
    }

    /// Selects a finished output when a visible pane shows its folder.
    private func selectInActivePane(_ url: URL) -> Bool {
        guard let controller = activeWorkspaceWindow(),
              let window = controller.window, window.isVisible else { return false }
        let pane = controller.workspace.activePane
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard pane.model.virtualTitle == nil,
              pane.model.currentURL.standardizedFileURL == folder else { return false }
        pane.model.revealInFolder(folder, selecting: url.standardizedFileURL.path)
        pane.focusFileViewAfterNavigation()
        return true
    }

    // MARK: Helpers

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = sheetWindow() {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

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
