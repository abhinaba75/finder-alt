import AppKit
import Combine
import Foundation
import SwiftUI
import AsterCore

private extension NSToolbarItem.Identifier {
    static let asterSidebar = NSToolbarItem.Identifier("Aster.Sidebar")
    static let asterBack = NSToolbarItem.Identifier("Aster.Back")
    static let asterForward = NSToolbarItem.Identifier("Aster.Forward")
    static let asterViewMode = NSToolbarItem.Identifier("Aster.ViewMode")
    static let asterSort = NSToolbarItem.Identifier("Aster.Sort")
    static let asterConvert = NSToolbarItem.Identifier("Aster.Convert")
    static let asterNewFolder = NSToolbarItem.Identifier("Aster.NewFolder")
    static let asterSearch = NSToolbarItem.Identifier("Aster.Search")
}

/// Workspace window. In `--ui-audit` mode AppKit's screen constraint is
/// bypassed so CI can lay out and capture 1280 and 1600 point windows on a
/// smaller runner display.
final class AsterWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if CommandLine.arguments.contains("--ui-audit") {
            return frameRect
        }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}

@MainActor
final class WorkspaceWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSMenuItemValidation, NSSearchFieldDelegate {
    let workspace: WorkspaceViewController
    let context: AppContext
    private weak var coordinator: AppCoordinator?

    private var sidebarItem: NSToolbarItem?
    private var backItem: NSToolbarItem?
    private var forwardItem: NSToolbarItem?
    private var viewModeItem: NSMenuToolbarItem?
    private var sortItem: NSMenuToolbarItem?
    private var searchItem: NSSearchToolbarItem?
    private let pathBar = PathBarView(frame: .zero)
    private var viewOptionsController: ViewOptionsWindowController?
    private var editorControllers: [EditorPanelController] = []
    private var activePaneCancellables = Set<AnyCancellable>()
    private var cancellables = Set<AnyCancellable>()
    private var chromeScheduled = false
    private var decorationScheduled = false
    private var lastChromeTitle = ""
    private var lastViewMode: PaneViewMode?
    private var lastSortMenuKey = ""
    private var toolbarInstalled = false
    private var toolbarInstallScheduled = false

    init(initialURL: URL, coordinator: AppCoordinator) {
        self.context = coordinator.context
        self.coordinator = coordinator
        self.workspace = PerformanceProbe.shared.measure("TabWorkspaceInit") {
            WorkspaceViewController(initialURL: initialURL, context: coordinator.context)
        }

        let window = AsterWindow(
            contentRect: Self.initialWindowFrame(),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Aster"
        window.minSize = NSSize(width: 390, height: 480)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "Aster.Workspace"
        window.backgroundColor = .windowBackgroundColor
        window.isRestorable = false
        PerformanceProbe.shared.measure("TabFrame") {
            _ = window.setFrameAutosaveName("Aster.MainWindow.v2")
        }

        super.init(window: window)

        window.delegate = self
        PerformanceProbe.shared.measure("TabContentLoad") {
            window.contentViewController = workspace
        }
        window.nextResponder = self
        self.nextResponder = NSApplication.shared

        PerformanceProbe.shared.measure("TabPathBar") {
            installPathBar()
        }

        workspace.onActivePaneChanged = { [weak self] in
            self?.bindActivePane()
            self?.syncChrome()
        }
        workspace.onActiveLocationChanged = { [weak self] in
            self?.syncChrome()
        }
        workspace.onSidebarVisibilityChanged = { [weak self] in
            self?.syncChrome()
        }

        scheduleToolbarInstall()
        PerformanceProbe.shared.measure("TabBind") {
            bindActivePane()
        }
        context.volumes.$lastEjectFailure
            .receive(on: RunLoop.main)
            .sink { [weak self] failure in
                guard let self, let failure else { return }
                self.presentEjectFailure(failure)
            }
            .store(in: &cancellables)
        syncChrome()
    }

    private func presentEjectFailure(_ failure: VolumeEjectFailure) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could Not Eject “\(failure.volumeName)”"
        alert.informativeText = failure.message
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window) { [weak self] _ in
                self?.context.volumes.dismissEjectFailure()
            }
        } else {
            alert.runModal()
            context.volumes.dismissEjectFailure()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Keeps the first window inside the usable screen area, including on
    /// smaller displays, while still opening near 1280 points wide when there
    /// is room. The panes split whatever width is available.
    private static func initialWindowFrame() -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            return NSRect(x: 0, y: 0, width: 1240, height: 680)
        }
        let width = min(1280, max(390, visible.width - 16))
        let height = min(800, max(480, visible.height - 8))
        return NSRect(
            x: visible.midX - width / 2,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        // Start with the active file list as first responder. Otherwise the
        // titlebar path bar picks up a focus ring even though it is not being
        // edited.
        DispatchQueue.main.async { [weak self] in
            self?.activePane.focusFileView()
        }
    }

    var activePane: FilePaneViewController {
        workspace.activePane
    }

    var currentURL: URL {
        workspace.activePane.model.currentURL
    }

    // MARK: Path bar

    private func installPathBar() {
        guard let window else { return }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 36))
        container.autoresizingMask = [.width]
        container.addSubview(pathBar)
        NSLayoutConstraint.activate([
            pathBar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            pathBar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            pathBar.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            pathBar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2)
        ])
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = container
        accessory.layoutAttribute = .bottom
        window.addTitlebarAccessoryViewController(accessory)

        pathBar.onNavigate = { [weak self] url in
            guard let self else { return }
            self.activePane.activate()
            self.activePane.model.navigate(to: url)
            self.activePane.focusFileViewAfterNavigation()
        }
        pathBar.onInvalidInput = { [weak self] message in
            self?.presentPathError(message)
        }
    }

    func auditToolbarInfo() -> (total: Int, visible: Int, customViewOverflow: Bool) {
        guard let toolbar = window?.toolbar else { return (0, 0, false) }
        let visible = toolbar.visibleItems ?? []
        var overflow = false
        if let window {
            for item in visible {
                guard let itemView = item.view else { continue }
                let rect = itemView.convert(itemView.bounds, to: nil)
                if !window.frame.insetBy(dx: -1, dy: -1).contains(rect) {
                    overflow = true
                }
            }
        }
        return (toolbar.items.count, visible.count, overflow)
    }

    func auditPathBarView() -> PathBarView {
        pathBar
    }

    private func presentPathError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message.contains("do not exist on this Mac")
            ? "Windows Drive Paths Aren’t Available"
            : "Can’t Open That Path"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    // MARK: Toolbar

    /// Creating the toolbar and its unified titlebar layout is the most
    /// expensive part of opening a window. Install it on a later run loop turn
    /// so the new window shows its content first.
    private func scheduleToolbarInstall() {
        guard !toolbarInstalled, !toolbarInstallScheduled else { return }
        toolbarInstallScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            self?.installToolbarIfNeeded()
        }
    }

    private func installToolbarIfNeeded() {
        toolbarInstallScheduled = false
        guard !toolbarInstalled, let window else { return }
        toolbarInstalled = true
        PerformanceProbe.shared.measure("TabToolbar") {
            setupToolbar()
            window.toolbarStyle = .unified
        }
        // The chrome pass in init ran before the toolbar items existed.
        lastViewMode = nil
        lastSortMenuKey = ""
        syncChrome()
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("Aster.MainToolbar"))
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        window?.toolbar = toolbar
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(conversionEntrySettingsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        syncConvertToolbarItem()
    }

    var showsConvertToolbarItem: Bool {
        context.conversion.isSwitchOn("enabled") && context.conversion.isSwitchOn("entry.menuAndToolbar")
    }

    @objc private func conversionEntrySettingsChanged() {
        if Thread.isMainThread {
            syncConvertToolbarItem()
        } else {
            DispatchQueue.main.async { [weak self] in self?.syncConvertToolbarItem() }
        }
    }

    /// Adds or removes the Convert toolbar button for `entry.menuAndToolbar`.
    func syncConvertToolbarItem() {
        guard let toolbar = window?.toolbar else { return }
        let exists = toolbar.items.contains { $0.itemIdentifier == .asterConvert }
        if showsConvertToolbarItem, !exists {
            let anchor = toolbar.items.firstIndex { $0.itemIdentifier == .asterSort }
            let raw = (anchor ?? toolbar.items.count - 1) + 1
            let index = max(0, min(raw, toolbar.items.count))
            toolbar.insertItem(withItemIdentifier: .asterConvert, at: index)
        } else if !showsConvertToolbarItem, exists,
                  let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == .asterConvert }) {
            toolbar.removeItem(at: index)
        }
    }

    private func bindActivePane() {
        activePaneCancellables.removeAll()
        let model = activePane.model
        // Only chrome-relevant changes trigger a window chrome pass. Selection
        // and item changes no longer rebuild the path bar or sort menu.
        model.$currentURL
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$virtualTitle
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$canGoBack
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$canGoForward
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$viewMode
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$sortOrder
            .map { "\($0.field.rawValue)|\($0.ascending)|\($0.foldersFirst)" }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$filterText
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
        model.$searchScope
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.scheduleChromeSync() } }
            .store(in: &activePaneCancellables)
    }

    private func scheduleChromeSync() {
        guard !chromeScheduled else { return }
        chromeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.chromeScheduled = false
            self.syncChrome()
        }
    }

    private func syncChrome() {
        guard let window else { return }
        let phase = PerformanceProbe.shared.beginPhase("WindowChrome", detail: "sync window")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let model = workspace.activePane.model
        let titlePhase = PerformanceProbe.shared.beginPhase("ChromeTitle", detail: "title")
        let title = model.displayName
        if lastChromeTitle != title || window.title != title {
            lastChromeTitle = title
            window.title = title
        }
        PerformanceProbe.shared.endPhase(titlePhase)
        let decorationCheckPhase = PerformanceProbe.shared.beginPhase("ChromeDecorationCheck", detail: "represented url and subtitle")
        let represented: URL? = model.isVirtual ? nil : model.currentURL
        let subtitle = model.isVirtual ? "Saved Search" : ""
        if window.representedURL != represented || window.subtitle != subtitle {
            scheduleWindowDecoration()
        }
        PerformanceProbe.shared.endPhase(decorationCheckPhase)

        let historyPhase = PerformanceProbe.shared.beginPhase("ChromeHistory", detail: "back forward")
        if backItem?.isEnabled != model.canGoBack {
            backItem?.isEnabled = model.canGoBack
        }
        if forwardItem?.isEnabled != model.canGoForward {
            forwardItem?.isEnabled = model.canGoForward
        }
        PerformanceProbe.shared.endPhase(historyPhase)

        if lastViewMode != model.viewMode {
            let viewPhase = PerformanceProbe.shared.beginPhase("ChromeViewMode", detail: "view mode control")
            lastViewMode = model.viewMode
            updateViewModeToolbarItem(model.viewMode)
            PerformanceProbe.shared.endPhase(viewPhase)
        }
        let sortKey = "\(model.sortOrder.field.rawValue)|\(model.sortOrder.ascending)|\(model.sortOrder.foldersFirst)"
        if lastSortMenuKey != sortKey {
            let sortPhase = PerformanceProbe.shared.beginPhase("ChromeSort", detail: "sort menu")
            lastSortMenuKey = sortKey
            sortItem?.menu = makeSortMenu(order: model.sortOrder)
            PerformanceProbe.shared.endPhase(sortPhase)
        }

        let searchPhase = PerformanceProbe.shared.beginPhase("ChromeSearch", detail: "search field")
        if let field = searchItem?.searchField {
            if field.stringValue != model.filterText {
                field.stringValue = model.filterText
            }
            let placeholder: String
            if model.isVirtual, let virtual = model.virtualTitle {
                placeholder = "Filter \(virtual)"
            } else {
                switch model.searchScope {
                case .folder:
                    placeholder = "Filter in \(model.displayName)"
                case .subfolders:
                    placeholder = "Search \(model.displayName) and Subfolders"
                case .thisMac:
                    placeholder = "Search This Mac"
                }
            }
            if field.placeholderString != placeholder {
                field.placeholderString = placeholder
            }
        }
        PerformanceProbe.shared.endPhase(searchPhase)

        if !pathBar.isEditing {
            let pathPhase = PerformanceProbe.shared.beginPhase("PathBarUpdate", detail: model.displayName)
            if model.isVirtual {
                let title = model.virtualTitle ?? "Saved Search"
                pathBar.update(
                    url: model.currentURL,
                    breadcrumbs: [PathSegment(title: title, url: model.currentURL)]
                )
            } else {
                let breadcrumbs = PathBreadcrumb.segments(for: model.currentURL) { root in
                    PathBarView.volumeName(for: root)
                }
                pathBar.update(url: model.currentURL, breadcrumbs: breadcrumbs)
            }
            PerformanceProbe.shared.endPhase(pathPhase)
        }

        let tipPhase = PerformanceProbe.shared.beginPhase("ChromeSidebarTip", detail: "sidebar tooltip")
        let sidebarTip = workspace.isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar"
        if sidebarItem?.toolTip != sidebarTip {
            sidebarItem?.toolTip = sidebarTip
        }
        PerformanceProbe.shared.endPhase(tipPhase)
    }

    /// The proxy icon and subtitle are cosmetic. Updating them forces AppKit
    /// to resolve a file icon and relayout the titlebar, so that work runs on
    /// the next turn instead of stretching the navigation frame.
    private func scheduleWindowDecoration() {
        guard !decorationScheduled else { return }
        decorationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.decorationScheduled = false
            self.applyWindowDecoration()
        }
    }

    private func applyWindowDecoration() {
        guard let window else { return }
        let phase = PerformanceProbe.shared.beginPhase("WindowDecoration", detail: "proxy icon")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let model = workspace.activePane.model
        let represented: URL? = model.isVirtual ? nil : model.currentURL
        if window.representedURL != represented {
            window.representedURL = represented
        }
        let subtitle = model.isVirtual ? "Saved Search" : ""
        if window.subtitle != subtitle {
            window.subtitle = subtitle
        }
    }

    private func makeSortMenu(order: FileSortOrder) -> NSMenu {
        SortMenuBuilder.build(
            order: order,
            target: self,
            fieldAction: #selector(sortFieldChosen(_:)),
            ascendingAction: #selector(sortAscendingChosen(_:)),
            descendingAction: #selector(sortDescendingChosen(_:)),
            foldersFirstAction: #selector(sortFoldersFirstToggled(_:)),
            defaultAction: #selector(sortUseAsDefaultChosen(_:)),
            viewOptionsAction: #selector(showViewOptions(_:))
        )
    }

    private func makeViewModeMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        let entries: [(String, Selector, String)] = [
            ("as Icons", #selector(viewAsIcons(_:)), "1"),
            ("as List", #selector(viewAsList(_:)), "2"),
            ("as Columns", #selector(viewAsColumns(_:)), "3"),
            ("as Gallery", #selector(viewAsGallery(_:)), "4")
        ]
        for (title, action, key) in entries {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = [.command]
            menu.addItem(item)
        }
        return menu
    }

    private func updateViewModeToolbarItem(_ mode: PaneViewMode) {
        let symbol: String
        let name: String
        switch mode {
        case .icons:
            symbol = "square.grid.2x2"
            name = "Icons"
        case .list:
            symbol = "list.bullet"
            name = "List"
        case .columns:
            symbol = "rectangle.split.3x1"
            name = "Columns"
        case .gallery:
            symbol = "photo.on.rectangle"
            name = "Gallery"
        }
        viewModeItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "View: \(name)")
        viewModeItem?.toolTip = "View: \(name)"
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .asterSidebar,
            .asterBack,
            .asterForward,
            .asterViewMode,
            .asterSort,
            .asterConvert,
            .asterNewFolder,
            .flexibleSpace,
            .asterSearch
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .asterSidebar:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Sidebar"
            item.paletteLabel = "Sidebar"
            item.toolTip = "Show or Hide Sidebar"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Sidebar")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleSidebar(_:))
            sidebarItem = item
            return item

        case .asterBack:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Back"
            item.paletteLabel = "Back"
            item.toolTip = "Back (⌘[)"
            item.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
            item.isBordered = true
            item.target = self
            item.action = #selector(goBack(_:))
            backItem = item
            return item

        case .asterForward:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Forward"
            item.paletteLabel = "Forward"
            item.toolTip = "Forward (⌘])"
            item.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")
            item.isBordered = true
            item.target = self
            item.action = #selector(goForward(_:))
            forwardItem = item
            return item

        case .asterViewMode:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "View"
            item.paletteLabel = "View"
            item.toolTip = "View Mode"
            item.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "View Mode")
            item.isBordered = true
            item.showsIndicator = true
            item.menu = makeViewModeMenu()
            viewModeItem = item
            return item

        case .asterSort:
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Sort"
            item.paletteLabel = "Sort"
            item.toolTip = "Sort By"
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "Sort By")
            item.isBordered = true
            item.showsIndicator = true
            item.menu = makeSortMenu(order: workspace.activePane.model.sortOrder)
            sortItem = item
            return item

        case .asterConvert:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Convert"
            item.paletteLabel = "Convert"
            item.toolTip = "Convert Selection"
            item.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Convert")
            item.isBordered = true
            item.target = self
            item.action = #selector(convertFromToolbar(_:))
            return item

        case .asterNewFolder:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "New Folder"
            item.paletteLabel = "New Folder"
            item.toolTip = "New Folder (⇧⌘N)"
            item.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "New Folder")
            item.isBordered = true
            item.target = self
            item.action = #selector(newFolder(_:))
            return item

        case .asterSearch:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.paletteLabel = "Search"
            item.preferredWidthForSearchField = 210
            let field = item.searchField
            field.placeholderString = "Search"
            field.target = self
            field.action = #selector(searchFieldChanged(_:))
            field.sendsSearchStringImmediately = true
            field.sendsWholeSearchString = false
            field.delegate = self
            field.setAccessibilityLabel("Search")
            searchItem = item
            return item

        default:
            return nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == .asterBack { return activePane.model.canGoBack }
        if item.itemIdentifier == .asterForward { return activePane.model.canGoForward }
        if item.itemIdentifier == .asterConvert { return canRunConvertEntry() }
        return true
    }

    private func canRunConvertEntry() -> Bool {
        let sources = activePane.model.selectedItems.map(\.url)
        guard !sources.isEmpty else { return false }
        return activePane.convertEntryKind(for: sources) != .none
    }

    func auditToolbarHasConvertItem() -> Bool {
        window?.toolbar?.items.contains { $0.itemIdentifier == .asterConvert } ?? false
    }

    // MARK: Tabs and close handling

    override func newWindowForTab(_ sender: Any?) {
        coordinator?.openTab(from: self)
    }

    func windowWillClose(_ notification: Notification) {
        editorControllers.removeAll()
        coordinator?.windowControllerWillClose(self)
    }

    // MARK: Search field

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        activePane.activate()
        if activePane.model.filterText != sender.stringValue {
            activePane.model.filterText = sender.stringValue
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchItem?.searchField else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if activePane.model.filterText != control.stringValue {
                activePane.model.filterText = control.stringValue
            }
            if !control.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                activePane.model.beginSearch()
            }
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            control.stringValue = ""
            activePane.model.filterText = ""
            window?.makeFirstResponder(workspace)
            return true
        }
        return false
    }

    @objc func focusSearch(_ sender: Any?) {
        guard let field = searchItem?.searchField else { return }
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    // MARK: Navigation actions

    @objc func goBack(_ sender: Any?) {
        activePane.model.goBack()
        activePane.focusFileViewAfterNavigation()
    }

    @objc func goForward(_ sender: Any?) {
        activePane.model.goForward()
        activePane.focusFileViewAfterNavigation()
    }

    @objc func goEnclosingFolder(_ sender: Any?) {
        activePane.model.goUp()
        activePane.focusFileViewAfterNavigation()
    }

    @objc func refresh(_ sender: Any?) {
        activePane.model.refresh()
    }

    @objc func focusPathBar(_ sender: Any?) {
        pathBar.beginEditing()
    }

    @objc func goToFolder(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Go to Folder"
        alert.informativeText = "Enter a Mac path, such as /Users/you/Documents or ~/Documents."
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.stringValue = activePane.model.currentURL.path
        field.placeholderString = "/Users/you/Documents"
        field.selectText(nil)
        alert.accessoryView = field
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let result = PathInputResolver.resolve(
                field.stringValue,
                relativeTo: self.activePane.model.currentURL,
                homeDirectory: FileManager.default.homeDirectoryForCurrentUser
            )
            switch result {
            case .success(let url):
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    self.activePane.activate()
                    self.activePane.model.navigate(to: url)
                    self.activePane.focusFileViewAfterNavigation()
                } else if FileManager.default.fileExists(atPath: url.path) {
                    self.activePane.activate()
                    self.activePane.model.revealInFolder(url.deletingLastPathComponent(), selecting: url.standardizedFileURL.path)
                    self.activePane.focusFileViewAfterNavigation()
                } else {
                    self.presentPathError("There is no folder at \(url.path).")
                }
            case .failure(let error):
                self.presentPathError(error.errorDescription ?? "That path cannot be opened.")
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    private func goToKnownFolder(_ url: URL) {
        activePane.activate()
        activePane.model.navigate(to: url)
        activePane.focusFileViewAfterNavigation()
    }

    @objc func goHomeFolder(_ sender: Any?) {
        goToKnownFolder(FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc func goDocumentsFolder(_ sender: Any?) {
        if let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            goToKnownFolder(url)
        }
    }

    @objc func goDownloadsFolder(_ sender: Any?) {
        if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            goToKnownFolder(url)
        }
    }

    @objc func goApplicationsFolder(_ sender: Any?) {
        goToKnownFolder(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    // MARK: Window and tab actions

    @objc func newWindow(_ sender: Any?) {
        coordinator?.openNewWindow()
    }

    @objc func newTab(_ sender: Any?) {
        coordinator?.openNewTab()
    }

    @objc func showSettings(_ sender: Any?) {
        coordinator?.showSettings()
    }

    @objc func showTransfers(_ sender: Any?) {
        coordinator?.showTransfers()
    }

    // MARK: File actions

    @objc func openSelection(_ sender: Any?) {
        activePane.openSelection()
    }

    @objc func newFolder(_ sender: Any?) {
        activePane.newFolder()
    }

    @objc func renameSelection(_ sender: Any?) {
        activePane.beginRenameSelection()
    }

    @objc func duplicateSelection(_ sender: Any?) {
        activePane.duplicateSelection()
    }

    @objc func compressSelection(_ sender: Any?) {
        activePane.compressSelection()
    }

    @objc func convertSelection(_ sender: Any?) {
        activePane.performConvertEntry()
    }

    @objc func convertFromToolbar(_ sender: Any?) {
        activePane.performConvertEntry()
    }

    @objc func editMergeOrder(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.mergeOrder.toggleKey) else { return }
        let urls = activePane.model.selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        let view = MergeOrderEditorView(urls: urls)
        presentEditor(title: "Merge Order", size: NSSize(width: 640, height: 440), view: AnyView(view))
    }

    @objc func clipVideo(_ sender: Any?) {
        openVideoEditor(for: .videoClip)
    }

    @objc func cropVideo(_ sender: Any?) {
        openVideoEditor(for: .videoCrop)
    }

    private func openVideoEditor(for tool: EditorToolID) {
        guard context.conversion.isSwitchOn(tool.toggleKey) else { return }
        let urls = activePane.model.selectedItems.map(\.url)
        guard let url = urls.first else { return }
        let view = VideoClipCropView(url: url, center: context.conversion, initialTool: tool)
        presentEditor(title: tool == .videoCrop ? "Crop Video" : "Clip Video", size: NSSize(width: 760, height: 560), view: AnyView(view))
    }

    @objc func signPDF(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.pdfSign.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = PDFSignView(url: url, center: context.conversion)
        presentEditor(title: "Sign PDF", size: NSSize(width: 760, height: 600), view: AnyView(view))
    }

    @objc func editPDFPages(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.pdfPages.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = PDFPageEditorView(url: url, center: context.conversion)
        presentEditor(title: "PDF Page Editor", size: NSSize(width: 800, height: 640), view: AnyView(view))
    }

    @objc func pdfNUp(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.pdfNup.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = PDFNUpView(url: url, center: context.conversion)
        presentEditor(title: "PDF N-up and Print Studio", size: NSSize(width: 800, height: 640), view: AnyView(view))
    }

    @objc func finishPDF(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.pdfFinishing.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = PDFFinishingView(url: url, center: context.conversion)
        presentEditor(title: "PDF Finishing", size: NSSize(width: 760, height: 580), view: AnyView(view))
    }

    @objc func openPrintStudio(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.printStudio.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = SpreadsheetPrintStudioView(url: url, center: context.conversion)
        presentEditor(title: "Spreadsheet Print Studio", size: NSSize(width: 800, height: 640), view: AnyView(view))
    }

    @objc func recognizeText(_ sender: Any?) {
        guard context.conversion.isSwitchOn(EditorToolID.ocr.toggleKey) else { return }
        guard let url = activePane.model.selectedItems.map(\.url).first else { return }
        let view = OCRToolView(url: url, center: context.conversion)
        presentEditor(title: "Text Recognition", size: NSSize(width: 800, height: 640), view: AnyView(view))
    }

    private func presentEditor(title: String, size: NSSize, view: AnyView) {
        let controller = EditorPanelController(title: title, size: size, view: view)
        editorControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    @objc func moveSelectionToTrash(_ sender: Any?) {
        activePane.moveSelectionToTrash()
    }

    @objc func deleteSelectionImmediately(_ sender: Any?) {
        activePane.deleteImmediately()
    }

    @objc func getInfoSelection(_ sender: Any?) {
        activePane.getInfoSelection()
    }

    @objc func revealSelectionInFinder(_ sender: Any?) {
        activePane.revealSelectionInFinder()
    }

    @objc func copySelectionPath(_ sender: Any?) {
        activePane.copySelectedPaths()
    }

    @objc func quickLookSelection(_ sender: Any?) {
        activePane.toggleQuickLook()
    }

    @objc func undoAction(_ sender: Any?) {
        // While renaming or typing in the path/search field, Command-Z must
        // undo text edits instead of a file operation.
        if let editor = window?.firstResponder as? NSTextView {
            if editor.undoManager?.canUndo == true {
                editor.undoManager?.undo()
            }
            return
        }
        context.undo.undo()
    }

    @objc func cut(_ sender: Any?) {
        activePane.cutSelection()
    }

    @objc func copy(_ sender: Any?) {
        activePane.copySelection()
    }

    @objc func paste(_ sender: Any?) {
        _ = activePane.pasteFromPasteboard(move: false)
    }

    @objc func pasteMoveSelection(_ sender: Any?) {
        _ = activePane.pasteFromPasteboard(move: true)
    }

    @objc override func selectAll(_ sender: Any?) {
        activePane.selectAllItems()
    }

    // MARK: View actions

    @objc func viewAsIcons(_ sender: Any?) {
        setActiveViewMode(.icons)
    }

    @objc func viewAsList(_ sender: Any?) {
        setActiveViewMode(.list)
    }

    @objc func viewAsColumns(_ sender: Any?) {
        setActiveViewMode(.columns)
    }

    @objc func viewAsGallery(_ sender: Any?) {
        setActiveViewMode(.gallery)
    }

    private func setActiveViewMode(_ mode: PaneViewMode) {
        activePane.activate()
        activePane.model.viewMode = mode
        activePane.focusFileViewAfterNavigation()
    }

    @objc private func viewModeChanged(_ sender: NSSegmentedControl) {
        let modes: [PaneViewMode] = [.icons, .list, .columns, .gallery]
        let index = min(max(sender.selectedSegment, 0), modes.count - 1)
        setActiveViewMode(modes[index])
    }

    @objc func sortFieldChosen(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let field = SortField(rawValue: raw) else { return }
        var order = activePane.model.sortOrder
        order.field = field
        activePane.model.sortOrder = order
    }

    @objc func sortAscendingChosen(_ sender: Any?) {
        var order = activePane.model.sortOrder
        order.ascending = true
        activePane.model.sortOrder = order
    }

    @objc func sortDescendingChosen(_ sender: Any?) {
        var order = activePane.model.sortOrder
        order.ascending = false
        activePane.model.sortOrder = order
    }

    @objc func sortFoldersFirstToggled(_ sender: Any?) {
        context.settings.foldersFirst.toggle()
    }

    @objc func sortUseAsDefaultChosen(_ sender: Any?) {
        context.settings.setDefaultSortOrder(activePane.model.sortOrder)
    }

    @objc func showViewOptions(_ sender: Any?) {
        let settings = context.settings
        let currentOrder = activePane.model.sortOrder
        viewOptionsController = ViewOptionsWindowController(
            settings: settings,
            currentOrder: currentOrder,
            onSetAsDefault: { [weak self] in
                guard let self else { return }
                settings.setDefaultSortOrder(self.activePane.model.sortOrder)
            },
            onResetSortMemory: { [weak self] in
                guard let self else { return }
                settings.resetFolderSortMemory()
                for pane in [self.workspace.leftPane, self.workspace.rightPane] where !pane.model.isVirtual {
                    pane.model.applyStoredSort(for: pane.model.currentURL)
                }
            }
        )
        viewOptionsController?.showWindow(nil)
        viewOptionsController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func toggleSidebar(_ sender: Any?) {
        workspace.toggleSidebar()
        syncChrome()
    }

    @objc func togglePreviewPane(_ sender: Any?) {
        workspace.togglePreviewPane()
        syncChrome()
    }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        context.settings.showHiddenFiles.toggle()
        syncChrome()
    }

    // MARK: Eject

    func performEjectVolume(_ volume: VolumeItem) {
        workspace.preparePanesForEject(volume)
        context.volumes.eject(volume)
    }

    @objc func ejectVolume(_ sender: Any?) {
        guard let volume = context.volumes.ejectableVolume(containing: activePane.model.currentURL) else {
            NSSound.beep()
            return
        }
        performEjectVolume(volume)
    }

    func ejectableVolumeForActivePane() -> VolumeItem? {
        context.volumes.ejectableVolume(containing: activePane.model.currentURL)
    }

    // MARK: Menu validation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let model = activePane.model
        let selectionCount = model.selectedItems.count

        switch menuItem.action {
        case #selector(undoAction(_:)):
            if let editor = window?.firstResponder as? NSTextView {
                menuItem.title = "Undo"
                return editor.undoManager?.canUndo ?? false
            }
            menuItem.title = context.undo.menuTitle
            return context.undo.canUndo

        case #selector(cut(_:)), #selector(copy(_:)):
            return selectionCount > 0
        case #selector(paste(_:)), #selector(pasteMoveSelection(_:)):
            return activePane.canPasteFromPasteboard() && !model.isVirtual

        case #selector(goBack(_:)):
            return model.canGoBack
        case #selector(goForward(_:)):
            return model.canGoForward
        case #selector(goEnclosingFolder(_:)):
            return model.canGoUp

        case #selector(openSelection(_:)), #selector(copySelectionPath(_:)), #selector(quickLookSelection(_:)):
            return selectionCount > 0
        case #selector(renameSelection(_:)):
            return selectionCount == 1
        case #selector(duplicateSelection(_:)):
            return selectionCount > 0
        case #selector(compressSelection(_:)):
            return selectionCount > 0 && !model.isVirtual
        case #selector(convertSelection(_:)), #selector(convertFromToolbar(_:)):
            if menuItem.action == #selector(convertSelection(_:)) {
                let shortcutOn = context.conversion.isSwitchOn("enabled")
                    && context.conversion.isSwitchOn("entry.selectionShortcut")
                if shortcutOn {
                    let shortcut = context.conversion.options.resolvedShortcut
                    menuItem.keyEquivalent = shortcut.keyEquivalent
                    menuItem.keyEquivalentModifierMask = shortcut.modifiers.eventFlags
                } else {
                    menuItem.keyEquivalent = ""
                    menuItem.keyEquivalentModifierMask = []
                }
            }
            return canRunConvertEntry()
        case #selector(moveSelectionToTrash(_:)), #selector(deleteSelectionImmediately(_:)),
             #selector(getInfoSelection(_:)), #selector(revealSelectionInFinder(_:)):
            return selectionCount > 0
        case #selector(newFolder(_:)):
            return !model.isVirtual
        case #selector(editMergeOrder(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.mergeOrder.toggleKey)
        case #selector(clipVideo(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.videoClip.toggleKey)
        case #selector(cropVideo(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.videoCrop.toggleKey)
        case #selector(signPDF(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.pdfSign.toggleKey)
        case #selector(editPDFPages(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.pdfPages.toggleKey)
        case #selector(pdfNUp(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.pdfNup.toggleKey)
        case #selector(finishPDF(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.pdfFinishing.toggleKey)
        case #selector(openPrintStudio(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.printStudio.toggleKey)
        case #selector(recognizeText(_:)):
            return selectionCount > 0 && context.conversion.isSwitchOn(EditorToolID.ocr.toggleKey)

        case #selector(ejectVolume(_:)):
            guard let volume = ejectableVolumeForActivePane() else {
                menuItem.title = "Eject"
                return false
            }
            let ejecting = context.volumes.isEjecting(volume)
            menuItem.title = ejecting ? "Ejecting “\(volume.name)”…" : "Eject “\(volume.name)”"
            return !ejecting

        case #selector(viewAsIcons(_:)):
            menuItem.state = model.viewMode == .icons ? .on : .off
            return true
        case #selector(viewAsList(_:)):
            menuItem.state = model.viewMode == .list ? .on : .off
            return true
        case #selector(viewAsColumns(_:)):
            menuItem.state = model.viewMode == .columns ? .on : .off
            return true
        case #selector(viewAsGallery(_:)):
            menuItem.state = model.viewMode == .gallery ? .on : .off
            return true

        case #selector(sortFieldChosen(_:)):
            if let raw = menuItem.representedObject as? String, let field = SortField(rawValue: raw) {
                menuItem.state = field == model.sortOrder.field ? .on : .off
            }
            return true
        case #selector(sortAscendingChosen(_:)):
            menuItem.state = model.sortOrder.ascending ? .on : .off
            return true
        case #selector(sortDescendingChosen(_:)):
            menuItem.state = model.sortOrder.ascending ? .off : .on
            return true
        case #selector(sortFoldersFirstToggled(_:)):
            menuItem.state = model.sortOrder.foldersFirst ? .on : .off
            return true
        case #selector(sortUseAsDefaultChosen(_:)):
            menuItem.title = "Use “\(model.sortOrder.field.title)” as Default for New Folders"
            return true

        case #selector(toggleSidebar(_:)):
            menuItem.title = workspace.isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar"
            return true
        case #selector(togglePreviewPane(_:)):
            menuItem.title = context.settings.showPreviewPane ? "Hide Preview Pane" : "Show Preview Pane"
            menuItem.state = context.settings.showPreviewPane ? .on : .off
            return true
        case #selector(toggleHiddenFiles(_:)):
            menuItem.state = context.settings.showHiddenFiles ? .on : .off
            return true

        default:
            return true
        }
    }
}
