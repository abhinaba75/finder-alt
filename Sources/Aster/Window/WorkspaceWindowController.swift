import AppKit
import Combine
import Foundation
import AsterCore

private extension NSToolbarItem.Identifier {
    static let asterBack = NSToolbarItem.Identifier("Aster.Back")
    static let asterForward = NSToolbarItem.Identifier("Aster.Forward")
    static let asterViewMode = NSToolbarItem.Identifier("Aster.ViewMode")
    static let asterNewFolder = NSToolbarItem.Identifier("Aster.NewFolder")
    static let asterSplit = NSToolbarItem.Identifier("Aster.Split")
    static let asterTransfers = NSToolbarItem.Identifier("Aster.Transfers")
    static let asterSearch = NSToolbarItem.Identifier("Aster.Search")
}

@MainActor
final class WorkspaceWindowController: NSWindowController, NSWindowDelegate, NSToolbarItemValidation {
    let workspace: WorkspaceViewController
    let context: AppContext
    private weak var coordinator: AppCoordinator?

    private var toolbar: NSToolbar?
    private var backItem: NSToolbarItem?
    private var forwardItem: NSToolbarItem?
    private var splitItem: NSToolbarItem?
    private var viewModeControl: NSSegmentedControl?
    private var searchItem: NSSearchToolbarItem?

    init(initialURL: URL, coordinator: AppCoordinator) {
        self.context = coordinator.context
        self.coordinator = coordinator
        self.workspace = WorkspaceViewController(initialURL: initialURL, context: coordinator.context)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Aster"
        window.minSize = NSSize(width: 720, height: 460)
        window.isReleasedWhenClosed = false
        // Automatic window tabbing is disabled app-wide, so ⌘N stays a separate
        // window. Explicit tabs use addTabbedWindow(_:ordered:) and share this
        // identifier. The tab bar appears when a window has more than one tab.
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "Aster.Workspace"
        window.backgroundColor = .windowBackgroundColor

        super.init(window: window)

        window.delegate = self
        window.isRestorable = false
        window.contentViewController = workspace
        window.nextResponder = self
        self.nextResponder = NSApplication.shared
        window.center()
        _ = window.setFrameAutosaveName("Aster.MainWindow")

        workspace.onStateChange = { [weak self] in self?.syncChrome() }
        workspace.onActivePaneChange = { [weak self] in self?.syncChrome() }

        setupToolbar()
        window.toolbarStyle = .unified
        syncChrome()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var activePane: FilePaneViewController {
        workspace.activePane
    }

    var currentURL: URL {
        workspace.activePane.model.currentURL
    }

    // MARK: Toolbar

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("Aster.MainToolbar"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        self.toolbar = toolbar
        window?.toolbar = toolbar
    }

    private func syncChrome() {
        guard let window else { return }
        let model = workspace.activePane.model
        window.title = model.displayName
        window.representedURL = model.currentURL
        window.subtitle = ""

        backItem?.isEnabled = model.canGoBack
        forwardItem?.isEnabled = model.canGoForward
        splitItem?.isEnabled = true
        if let control = viewModeControl {
            control.selectedSegment = model.viewMode == .icons ? 0 : 1
        }
        if let field = searchItem?.searchField {
            if field.stringValue != model.filterText {
                field.stringValue = model.filterText
            }
            field.placeholderString = model.isRecursiveSearch
                ? "Search \(model.displayName) and Subfolders"
                : "Search This Folder"
        }
    }

    @objc private func toolbarBack(_ sender: Any?) { goBack(sender) }
    @objc private func toolbarForward(_ sender: Any?) { goForward(sender) }
    @objc private func toolbarNewFolder(_ sender: Any?) { newFolder(sender) }
    @objc private func toolbarToggleSplit(_ sender: Any?) { toggleSplit(sender) }
    @objc private func toolbarShowTransfers(_ sender: Any?) { showTransfers(sender) }

    // MARK: Tabs and close handling

    /// Called by the tab bar's plus button through the responder chain.
    override func newWindowForTab(_ sender: Any?) {
        coordinator?.openTab(from: self)
    }

    func windowWillClose(_ notification: Notification) {
        coordinator?.windowControllerWillClose(self)
    }
}

// MARK: - Toolbar delegate

extension WorkspaceWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .asterBack, .asterForward, .asterViewMode,
            .flexibleSpace,
            .asterNewFolder, .asterSplit, .asterTransfers,
            .space,
            .asterSearch
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .asterBack, .asterForward, .asterViewMode,
            .asterNewFolder, .asterSplit, .asterTransfers, .asterSearch,
            .flexibleSpace, .space
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .asterBack:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Back"
            item.paletteLabel = "Back"
            item.toolTip = "Back (⌘[)"
            item.image = SystemSymbol.image("chevron.left", accessibilityDescription: "Back", pointSize: 14, weight: .medium)
            item.target = self
            item.action = #selector(toolbarBack(_:))
            backItem = item
            return item

        case .asterForward:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Forward"
            item.paletteLabel = "Forward"
            item.toolTip = "Forward (⌘])"
            item.image = SystemSymbol.image("chevron.right", accessibilityDescription: "Forward", pointSize: 14, weight: .medium)
            item.target = self
            item.action = #selector(toolbarForward(_:))
            forwardItem = item
            return item

        case .asterViewMode:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "View"
            item.paletteLabel = "View"
            item.toolTip = "Change how items are shown"
            let images = [
                SystemSymbol.image("square.grid.2x2", accessibilityDescription: "Icons", pointSize: 14) ?? NSImage(),
                SystemSymbol.image("list.bullet", accessibilityDescription: "List", pointSize: 14) ?? NSImage()
            ]
            let control = NSSegmentedControl(images: images, trackingMode: .selectOne, target: self, action: #selector(viewModeChanged(_:)))
            control.segmentStyle = .texturedRounded
            control.setToolTip("as Icons (⌘1)", forSegment: 0)
            control.setToolTip("as List (⌘2)", forSegment: 1)
            control.selectedSegment = 1
            control.setAccessibilityLabel("View as Icons or List")
            item.view = control
            viewModeControl = control
            return item

        case .asterNewFolder:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "New Folder"
            item.paletteLabel = "New Folder"
            item.toolTip = "New Folder (⇧⌘N)"
            item.image = SystemSymbol.image("folder.badge.plus", accessibilityDescription: "New Folder", pointSize: 14)
            item.target = self
            item.action = #selector(toolbarNewFolder(_:))
            return item

        case .asterSplit:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Split"
            item.paletteLabel = "Split"
            item.toolTip = "Show or Hide the Second Pane (⌘\\)"
            item.image = SystemSymbol.image("rectangle.split.2x1", accessibilityDescription: "Split", pointSize: 14)
            item.target = self
            item.action = #selector(toolbarToggleSplit(_:))
            splitItem = item
            return item

        case .asterTransfers:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Transfers"
            item.paletteLabel = "Transfers"
            item.toolTip = "Show Transfers"
            item.image = SystemSymbol.image("arrow.up.arrow.down", accessibilityDescription: "Transfers", pointSize: 14)
            item.target = self
            item.action = #selector(toolbarShowTransfers(_:))
            return item

        case .asterSearch:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.preferredWidthForSearchField = 240
            item.resignsFirstResponderWithCancel = true
            let field = item.searchField
            field.placeholderString = "Search This Folder"
            field.delegate = self
            field.target = self
            field.action = #selector(searchFieldAction(_:))
            field.sendsSearchStringImmediately = false
            field.sendsWholeSearchString = true
            field.setAccessibilityLabel("Search this folder; press Return to search subfolders")
            searchItem = item
            return item

        default:
            return nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        let model = workspace.activePane.model
        if item.action == #selector(toolbarBack(_:)) || item.action == #selector(goBack(_:)) {
            return model.canGoBack
        }
        if item.action == #selector(toolbarForward(_:)) || item.action == #selector(goForward(_:)) {
            return model.canGoForward
        }
        return true
    }

    @objc private func viewModeChanged(_ sender: NSSegmentedControl) {
        let mode: PaneViewMode = sender.selectedSegment == 0 ? .icons : .list
        workspace.activePane.model.viewMode = mode
    }
}

// MARK: - Search field

extension WorkspaceWindowController: NSSearchFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField, field === searchItem?.searchField else { return }
        let pane = workspace.activePane
        if pane.model.filterText != field.stringValue {
            pane.model.filterText = field.stringValue
        }
    }

    @objc private func searchFieldAction(_ sender: NSSearchField) {
        let pane = workspace.activePane
        let value = sender.stringValue
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !pane.model.filterText.isEmpty { pane.model.filterText = "" }
            return
        }
        if pane.model.filterText != value {
            pane.model.filterText = value
        }
        pane.model.beginRecursiveSearch()
    }
}

// MARK: - Commands

extension WorkspaceWindowController: NSMenuItemValidation {
    // MARK: File and clipboard

    @objc func newFolder(_ sender: Any?) {
        workspace.activePane.newFolder()
    }

    @objc func openSelection(_ sender: Any?) {
        workspace.activePane.openSelection()
    }

    @objc func quickLookSelection(_ sender: Any?) {
        workspace.activePane.toggleQuickLook()
    }

    @objc func renameSelection(_ sender: Any?) {
        workspace.activePane.beginRenameSelection()
    }

    @objc func duplicateSelection(_ sender: Any?) {
        workspace.activePane.duplicateSelection()
    }

    @objc func moveSelectionToTrash(_ sender: Any?) {
        workspace.activePane.moveSelectionToTrash()
    }

    @objc func getInfo(_ sender: Any?) {
        workspace.activePane.showInfoForSelection()
    }

    @objc func copySelectedPaths(_ sender: Any?) {
        workspace.activePane.copySelectedPaths()
    }

    @objc func copyWindowsPath(_ sender: Any?) {
        workspace.activePane.copySelectedPathsAsWindows()
    }

    @objc func showEnclosingFolder(_ sender: Any?) {
        workspace.activePane.showEnclosingFolderOfSelection()
    }

    @objc func revealInFinder(_ sender: Any?) {
        workspace.activePane.revealSelectionInFinder()
    }

    @objc func copy(_ sender: Any?) {
        workspace.activePane.copySelection()
    }

    @objc func paste(_ sender: Any?) {
        if workspace.activePane.pasteFromPasteboard(move: false) {
            coordinator?.showTransfers()
        }
    }

    @objc func moveItemsHere(_ sender: Any?) {
        if workspace.activePane.pasteFromPasteboard(move: true) {
            coordinator?.showTransfers()
        }
    }

    @objc override func selectAll(_ sender: Any?) {
        workspace.activePane.selectAllItems()
    }

    @objc func copyToOtherPane(_ sender: Any?) {
        transferToOtherPane(operation: .copy)
    }

    @objc func moveToOtherPane(_ sender: Any?) {
        transferToOtherPane(operation: .move)
    }

    private func transferToOtherPane(operation: TransferOperation) {
        let sourcePane = workspace.activePane
        let targetPane = workspace.otherPane
        let items = sourcePane.model.selectedItems
        guard workspace.isSplitVisible, !items.isEmpty else {
            NSSound.beep()
            return
        }
        let destination = targetPane.model.currentURL
        if operation == .move, destination.standardizedFileURL == sourcePane.model.currentURL.standardizedFileURL {
            presentError(
                title: "Choose a Different Destination",
                message: "The source and destination are the same folder. Use Copy to add a copy with a new name."
            )
            return
        }
        let jobID = context.transfers.enqueue(
            sources: items.map(\.url),
            destination: destination,
            operation: operation,
            verifyContents: context.settings.copyVerifiesContents
        )
        if jobID == nil {
            NSSound.beep()
        } else {
            coordinator?.showTransfers()
        }
    }

    @objc func focusSearch(_ sender: Any?) {
        guard let field = searchItem?.searchField else { return }
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    @objc func addCurrentFolderToSidebar(_ sender: Any?) {
        let url = workspace.activePane.model.currentURL
        if !context.favorites.add(url) {
            NSSound.beep()
        }
    }

    // MARK: Navigation

    @objc func goBack(_ sender: Any?) {
        workspace.activePane.model.goBack()
    }

    @objc func goForward(_ sender: Any?) {
        workspace.activePane.model.goForward()
    }

    @objc func goUp(_ sender: Any?) {
        workspace.activePane.model.goUp()
    }

    @objc func refresh(_ sender: Any?) {
        workspace.activePane.model.refresh()
    }

    @objc func goHome(_ sender: Any?) {
        navigateActivePane(to: FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc func goDesktop(_ sender: Any?) {
        navigateActivePane(to: FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first)
    }

    @objc func goDocuments(_ sender: Any?) {
        navigateActivePane(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
    }

    @objc func goDownloads(_ sender: Any?) {
        navigateActivePane(to: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
    }

    @objc func goApplications(_ sender: Any?) {
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.fileExists(atPath: applications.path) {
            navigateActivePane(to: applications)
        } else {
            NSSound.beep()
        }
    }

    private func navigateActivePane(to url: URL?) {
        guard let url else {
            NSSound.beep()
            return
        }
        workspace.activePane.model.navigate(to: url)
    }

    @objc func goToFolder(_ sender: Any?) {
        Task { [weak self] in
            guard let self else { return }
            let pane = self.workspace.activePane
            let initial = pane.currentPathText
            guard let input = await self.promptForText(
                title: "Go to Folder",
                message: "Enter a folder or file path. Windows-style paths such as C:\\Users\\You\\Documents and Mac paths both work. Type ~ for your home folder.",
                defaultValue: initial,
                confirmTitle: "Go"
            ) else { return }

            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            guard let target = PathInputResolver.resolve(trimmed, relativeTo: pane.model.currentURL) else {
                self.presentError(title: "Folder Not Found", message: "“\(trimmed)” is not a valid path.")
                return
            }
            pane.invalidateDriveCache()
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
                self.presentError(title: "Folder Not Found", message: "“\(target.path)” does not exist.")
                return
            }
            if isDirectory.boolValue {
                pane.model.navigate(to: target)
            } else {
                pane.model.revealInFolder(
                    target.deletingLastPathComponent(),
                    selecting: target.path
                )
            }
            pane.focusFileViewAfterNavigation()
        }
    }

    // MARK: View and layout

    @objc func toggleSplit(_ sender: Any?) {
        workspace.toggleSplit()
    }

    @objc func switchPane(_ sender: Any?) {
        workspace.switchActivePane()
    }

    @objc func toggleSidebar(_ sender: Any?) {
        workspace.toggleSidebar()
    }

    @objc func showAsIcons(_ sender: Any?) {
        workspace.activePane.model.viewMode = .icons
    }

    @objc func showAsList(_ sender: Any?) {
        workspace.activePane.model.viewMode = .list
    }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        context.settings.showHiddenFiles.toggle()
    }

    @objc func togglePathStyle(_ sender: Any?) {
        workspace.activePane.togglePathStyle()
    }

    @objc func showTransfers(_ sender: Any?) {
        coordinator?.showTransfers()
    }

    // MARK: Menu validation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let pane = workspace.activePane
        let model = pane.model
        let selection = model.selectedItems
        let action = menuItem.action

        if action == #selector(goBack(_:)) { return model.canGoBack }
        if action == #selector(goForward(_:)) { return model.canGoForward }
        if action == #selector(goUp(_:)) { return model.canGoUp }
        if action == #selector(showAsIcons(_:)) {
            menuItem.state = model.viewMode == .icons ? .on : .off
            return true
        }
        if action == #selector(showAsList(_:)) {
            menuItem.state = model.viewMode == .list ? .on : .off
            return true
        }
        if action == #selector(toggleHiddenFiles(_:)) {
            menuItem.state = context.settings.showHiddenFiles ? .on : .off
            return true
        }
        if action == #selector(togglePathStyle(_:)) {
            menuItem.state = context.settings.pathStyle == .windows ? .on : .off
            return true
        }
        if action == #selector(toggleSidebar(_:)) {
            menuItem.title = workspace.isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar"
            return true
        }
        if action == #selector(switchPane(_:)) { return workspace.isSplitVisible }
        if action == #selector(copyToOtherPane(_:)) {
            return workspace.isSplitVisible && !selection.isEmpty
        }
        if action == #selector(moveToOtherPane(_:)) {
            return workspace.isSplitVisible && canMoveSelectionToOtherPane()
        }
        if action == #selector(addCurrentFolderToSidebar(_:)) {
            return !context.favorites.isFavorite(model.currentURL)
        }
        if action == #selector(newFolder(_:)) {
            return FileManager.default.isWritableFile(atPath: model.currentURL.path)
        }
        if action == #selector(copy(_:)) { return !selection.isEmpty }
        if action == #selector(paste(_:)) || action == #selector(moveItemsHere(_:)) {
            return canReadFileURLsFromPasteboard()
        }
        if action == #selector(selectAll(_:)) { return !model.items.isEmpty }
        if action == #selector(renameSelection(_:)) { return selection.count == 1 }
        if action == #selector(openSelection(_:))
            || action == #selector(quickLookSelection(_:))
            || action == #selector(duplicateSelection(_:))
            || action == #selector(getInfo(_:))
            || action == #selector(copySelectedPaths(_:))
            || action == #selector(copyWindowsPath(_:))
            || action == #selector(showEnclosingFolder(_:))
            || action == #selector(revealInFinder(_:)) {
            return !selection.isEmpty
        }
        if action == #selector(moveSelectionToTrash(_:)) { return !selection.isEmpty }

        return true
    }

    private func canMoveSelectionToOtherPane() -> Bool {
        let sourcePane = workspace.activePane
        let target = workspace.otherPane.model.currentURL.standardizedFileURL
        let current = sourcePane.model.currentURL.standardizedFileURL
        guard workspace.isSplitVisible, !sourcePane.model.selectedItems.isEmpty, target != current else { return false }
        for item in sourcePane.model.selectedItems where item.isDirectory && !item.isSymbolicLink {
            let sourcePath = item.url.standardizedFileURL.path
            let prefix = sourcePath.hasSuffix("/") ? sourcePath : sourcePath + "/"
            if target.path == sourcePath || target.path.hasPrefix(prefix) {
                return false
            }
        }
        return true
    }

    private func canReadFileURLsFromPasteboard() -> Bool {
        NSPasteboard.general.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
    }

    // MARK: Helpers

    private func promptForText(title: String, message: String, defaultValue: String, confirmTitle: String) async -> String? {
        guard let window else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.stringValue = defaultValue
        field.selectText(nil)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                continuation.resume(returning: response)
            }
        }
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }

    private func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window {
            if window.attachedSheet != nil {
                alert.runModal()
            } else {
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        } else {
            alert.runModal()
        }
    }
}
