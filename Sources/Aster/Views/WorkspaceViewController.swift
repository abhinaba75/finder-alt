import AppKit
import Combine
import Foundation
import AsterCore

/// Holds the two browser panes and the Quick Look preview pane, keeping the
/// panes balanced unless the user drags a divider.
@MainActor
final class BrowserSplitViewController: NSSplitViewController {
    let leftPane: FilePaneViewController
    let rightPane: FilePaneViewController
    let previewPane: PreviewPaneViewController

    private var leftItem: NSSplitViewItem!
    private var rightItem: NSSplitViewItem!
    private var previewItem: NSSplitViewItem!
    private var cancellables = Set<AnyCancellable>()
    private var isBalancing = false
    private var userAdjustedPanes = false
    private var balanceGeneration = 0
    private var preferredPreviewWidth: CGFloat = 300
    private var pendingPreviewVisibility: Bool?
    private var wantsPreviewVisible = false
    private var lastLayoutWidth: CGFloat = 0
    private var previewFitRecheckScheduled = false

    init(left: FilePaneViewController, right: FilePaneViewController, preview: PreviewPaneViewController) {
        self.leftPane = left
        self.rightPane = right
        self.previewPane = preview
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autosaveName = nil

        // The minimum thickness values are deliberately below the final
        // LayoutMath minimums. They only absorb transient sizes during a fast
        // window resize, before the preview collapses and panes rebalance.
        leftItem = NSSplitViewItem(viewController: leftPane)
        leftItem.minimumThickness = 40
        leftItem.holdingPriority = NSLayoutConstraint.Priority(250)
        leftItem.canCollapse = false

        rightItem = NSSplitViewItem(viewController: rightPane)
        rightItem.minimumThickness = 40
        rightItem.holdingPriority = NSLayoutConstraint.Priority(250)
        rightItem.canCollapse = false

        previewItem = NSSplitViewItem(viewController: previewPane)
        // A visible preview is never narrower than the LayoutMath minimum. The
        // preview collapses instead of shrinking below this width.
        previewItem.minimumThickness = 200
        previewItem.maximumThickness = 400
        previewItem.holdingPriority = NSLayoutConstraint.Priority(260)
        previewItem.canCollapse = true

        addSplitViewItem(leftItem)
        addSplitViewItem(rightItem)
        addSplitViewItem(previewItem)
        previewItem.isCollapsed = true

        leftPane.view.frame = NSRect(x: 0, y: 0, width: 420, height: 500)
        rightPane.view.frame = NSRect(x: 0, y: 0, width: 420, height: 500)
        previewPane.view.frame = NSRect(x: 0, y: 0, width: preferredPreviewWidth, height: 500)

        if let pending = pendingPreviewVisibility {
            pendingPreviewVisibility = nil
            wantsPreviewVisible = pending
            updateLayout(forBrowserWidth: splitView.bounds.width)
            if pending {
                DispatchQueue.main.async { [weak self] in
                    self?.userAdjustedPanes = false
                    self?.balancePanes()
                }
            }
        }

        NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification, object: splitView)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.splitDidResize() }
            }
            .store(in: &cancellables)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateLayout(forBrowserWidth: splitView.bounds.width)
    }

    func setPreviewVisible(_ visible: Bool) {
        wantsPreviewVisible = visible
        guard isViewLoaded else {
            pendingPreviewVisibility = visible
            return
        }
        updatePreviewVisibility(forBrowserWidth: splitView.bounds.width)
        if visible && !previewItem.isCollapsed {
            userAdjustedPanes = false
            DispatchQueue.main.async { [weak self] in
                self?.balancePanes()
            }
        } else {
            userAdjustedPanes = false
            balancePanes()
        }
    }

    /// Width for a visible preview, clamped to the 200...400 point range, or
    /// nil when the browser is too narrow to show it.
    private func fittedPreviewWidth(forBrowserWidth width: CGFloat) -> CGFloat? {
        guard let fitted = LayoutMath.previewWidth(
            browserWidth: Double(width),
            preferred: Double(preferredPreviewWidth)
        ) else { return nil }
        return min(400, max(200, CGFloat(fitted)))
    }

    /// Updates preview visibility for the available browser width. The preview
    /// collapses automatically when it would squeeze either file pane.
    func updateLayout(forBrowserWidth width: CGFloat) {
        guard isViewLoaded, previewItem != nil else { return }
        let phase = PerformanceProbe.shared.beginPhase("BrowserLayout", detail: "update layout")
        defer { PerformanceProbe.shared.endPhase(phase) }
        lastLayoutWidth = width
        let wasCollapsed = previewItem.isCollapsed
        updatePreviewVisibility(forBrowserWidth: width)
        if wasCollapsed != previewItem.isCollapsed || previewNeedsFit(forBrowserWidth: width) {
            schedulePreviewFitRecheck()
        }
        if !userAdjustedPanes && !isBalancing {
            balancePanes()
        }
    }

    private func updatePreviewVisibility(forBrowserWidth width: CGFloat) {
        guard previewItem != nil else { return }
        let canShow = wantsPreviewVisible && fittedPreviewWidth(forBrowserWidth: width) != nil
        let targetCollapsed = !canShow
        if previewItem.isCollapsed != targetCollapsed {
            previewItem.isCollapsed = targetCollapsed
            if canShow { userAdjustedPanes = false }
        }
    }

    private func previewNeedsFit(forBrowserWidth width: CGFloat) -> Bool {
        guard !previewItem.isCollapsed, let fitted = fittedPreviewWidth(forBrowserWidth: width) else { return false }
        return abs(previewPane.view.frame.width - fitted) > 0.5
    }

    /// AppKit can clamp a split item to its minimum thickness while the split
    /// view is laying out. Re-assert the fitted preview width on the next run
    /// loop turn so the visible preview never stays below 200 points.
    private func schedulePreviewFitRecheck() {
        guard !previewFitRecheckScheduled else { return }
        previewFitRecheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isViewLoaded, self.previewItem != nil else { return }
            self.previewFitRecheckScheduled = false
            let width = self.splitView.bounds.width
            self.updatePreviewVisibility(forBrowserWidth: width)
            if !self.isBalancing {
                self.balancePanes()
            }
        }
    }

    /// Called after the sidebar or window changes size so the panes can share
    /// the remaining space equally again.
    func rebalancePanes() {
        userAdjustedPanes = false
        guard isViewLoaded else { return }
        updateLayout(forBrowserWidth: splitView.bounds.width)
    }

    private func balancePanes() {
        let phase = PerformanceProbe.shared.beginPhase("BrowserLayout", detail: "balance panes")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let arranged = splitView.arrangedSubviews
        guard arranged.count >= 2, splitView.bounds.width > 0 else { return }
        let total = splitView.bounds.width
        updatePreviewVisibility(forBrowserWidth: total)
        let fitted = fittedPreviewWidth(forBrowserWidth: total)
        if !previewItem.isCollapsed, fitted == nil {
            // Never leave a visible preview squeezed to its minimum thickness.
            previewItem.isCollapsed = true
        }
        let previewVisible = !previewItem.isCollapsed && fitted != nil
        let dividerCount = CGFloat(arranged.count - 1)
        let dividers = dividerCount * splitView.dividerThickness
        let previewWidth = previewVisible ? (fitted ?? 0) : 0

        let usable = max(0, total - previewWidth - dividers)
        let half = floor(usable / 2)
        let leftWidth = arranged[0].frame.width
        let previewFrameWidth = previewVisible ? previewPane.view.frame.width : 0
        let needsLeft = !userAdjustedPanes && abs(leftWidth - half) > 0.5
        let needsPreview = previewVisible && arranged.count >= 3
            && abs(previewFrameWidth - previewWidth) > 0.5
        guard needsLeft || needsPreview else {
            lastLayoutWidth = total
            return
        }

        isBalancing = true
        balanceGeneration += 1
        let generation = balanceGeneration
        if needsLeft {
            splitView.setPosition(half, ofDividerAt: 0)
        }
        if (needsPreview || needsLeft), previewVisible, arranged.count >= 3 {
            splitView.setPosition(total - previewWidth - splitView.dividerThickness, ofDividerAt: 1)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.balanceGeneration == generation else { return }
            self.isBalancing = false
            let width = self.splitView.bounds.width
            if abs(width - self.lastLayoutWidth) > 0.5 {
                self.updateLayout(forBrowserWidth: width)
            }
        }
    }

    private func splitDidResize() {
        guard !isBalancing else { return }
        let arranged = splitView.arrangedSubviews
        guard !previewItem.isCollapsed, arranged.count >= 3 else { return }
        // A divider drag shows up as unequal file panes. Programmatic
        // balancing keeps the panes equal and must not overwrite the saved
        // preview width.
        let leftWidth = leftPane.view.frame.width
        let rightWidth = rightPane.view.frame.width
        if abs(leftWidth - rightWidth) > 36 {
            userAdjustedPanes = true
        }
    }
}

@MainActor
final class WorkspaceViewController: NSSplitViewController {
    let context: AppContext
    let sidebarController: SidebarViewController
    let leftPane: FilePaneViewController
    let rightPane: FilePaneViewController
    let previewController: PreviewPaneViewController
    let browserController: BrowserSplitViewController

    private(set) var activePane: FilePaneViewController

    var onActivePaneChanged: (() -> Void)?
    var onActiveLocationChanged: (() -> Void)?
    var onSidebarVisibilityChanged: (() -> Void)?

    private var sidebarItem: NSSplitViewItem!
    private var browserItem: NSSplitViewItem!
    private var cancellables = Set<AnyCancellable>()
    private var didApplyInitialLayout = false
    private var isApplyingSidebarWidth = false
    private var lastSidebarRequestWidth: CGFloat = -1
    private var lastSidebarRequestWindowWidth: CGFloat = -1
    private var sidebarObserverGeneration = 0

    init(initialURL: URL, context: AppContext) {
        self.context = context
        let makeModel: (URL) -> PaneModel = { url in
            PaneModel(
                initialURL: url,
                showHiddenFiles: context.settings.showHiddenFiles,
                sortProvider: { folder in context.settings.sortOrder(for: folder) },
                sortDidChange: { folder, order in context.settings.setSortOrder(order, for: folder) }
            )
        }
        let leftModel = makeModel(initialURL)
        let rightModel = makeModel(initialURL)
        self.leftPane = FilePaneViewController(model: leftModel, context: context, title: "Left Pane")
        self.rightPane = FilePaneViewController(model: rightModel, context: context, title: "Right Pane")
        self.sidebarController = SidebarViewController(
            favorites: context.favorites,
            dragFeedback: context.dragFeedback,
            volumeCenter: context.volumes
        )
        self.previewController = PreviewPaneViewController()
        self.browserController = BrowserSplitViewController(left: leftPane, right: rightPane, preview: previewController)
        self.activePane = leftPane
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autosaveName = nil

        // Final sidebar and browser widths are enforced by LayoutMath. Lower
        // split-view item minimums let the window resize through intermediate
        // widths without an Auto Layout conflict before the adaptive pass.
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebarItem.minimumThickness = 100
        sidebarItem.maximumThickness = 320
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = NSLayoutConstraint.Priority(270)

        browserItem = NSSplitViewItem(viewController: browserController)
        browserItem.minimumThickness = 120
        browserItem.holdingPriority = NSLayoutConstraint.Priority(200)
        browserItem.canCollapse = false

        addSplitViewItem(sidebarItem)
        addSplitViewItem(browserItem)

        sidebarController.view.frame = NSRect(x: 0, y: 0, width: CGFloat(context.settings.sidebarWidth), height: 600)
        browserController.view.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)

        wirePanes()
        wireSidebar()
        bindSettings()
        bindVolumes()
        observeFileSystemChanges()
        observeSplitResize()

        leftPane.isActivePane = true
        rightPane.isActivePane = false
        previewController.update(selection: [], currentFolder: nil)
        browserController.setPreviewVisible(context.settings.showPreviewPane)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !didApplyInitialLayout else { return }
        didApplyInitialLayout = true
        applySidebarWidth(targetSidebarWidth(), animated: false)
        DispatchQueue.main.async { [weak self] in
            self?.browserController.rebalancePanes()
            self?.updateChromeForActivePane()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard didApplyInitialLayout else { return }
        applyAdaptiveLayout()
    }

    private func targetSidebarWidth() -> CGFloat {
        let total = splitView.bounds.width
        let preferred = min(320, max(190, context.settings.sidebarWidth))
        let width = LayoutMath.sidebarWidth(windowWidth: Double(total), preferred: preferred)
        return CGFloat(width)
    }

    private func applyAdaptiveLayout() {
        guard isViewLoaded, sidebarItem != nil, splitView.bounds.width > 0 else { return }
        let phase = PerformanceProbe.shared.beginPhase("WorkspaceLayout", detail: "adaptive")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let total = splitView.bounds.width
        if abs(total - lastSidebarRequestWindowWidth) > 0.5 {
            lastSidebarRequestWindowWidth = total
            lastSidebarRequestWidth = -1
        }
        let currentWidth = sidebarController.view.frame.width
        // Persist a user-dragged sidebar width only when the window has enough
        // room for the normal 190-320 range. Compact widths are temporary.
        if total >= 720, !sidebarItem.isCollapsed, !isApplyingSidebarWidth {
            let rounded = Double(currentWidth.rounded())
            if rounded >= 190, rounded <= 320, abs(context.settings.sidebarWidth - rounded) >= 1 {
                context.settings.sidebarWidth = rounded
            }
        }
        guard !sidebarItem.isCollapsed, !isApplyingSidebarWidth else { return }
        let target = targetSidebarWidth()
        // If the split view clamps a request (for example at a compact width),
        // do not retry the same target on every layout pass. Retrying creates
        // a feedback loop with the browser rebalance.
        if abs(currentWidth - target) > 1, abs(lastSidebarRequestWidth - target) > 0.5 {
            lastSidebarRequestWidth = target
            applySidebarWidth(target, animated: false)
        }
    }

    // MARK: Wiring

    private func wirePanes() {
        for pane in [leftPane, rightPane] {
            pane.onActivate = { [weak self, weak pane] in
                guard let self, let pane else { return }
                self.setActivePane(pane)
            }
            pane.onPathChanged = { [weak self, weak pane] url in
                guard let self, let pane else { return }
                self.context.recents.note(url)
                if pane === self.activePane {
                    self.updateChromeForActivePane()
                }
            }
            pane.onVirtualTitleChanged = { [weak self, weak pane] _ in
                guard let self, let pane, pane === self.activePane else { return }
                self.updateChromeForActivePane()
            }
            pane.onSelectionChanged = { [weak self, weak pane] selection in
                guard let self, let pane, pane === self.activePane else { return }
                self.previewController.update(selection: selection, currentFolder: pane.model.currentURL)
            }
            pane.onRequestClearSearch = { [weak self, weak pane] in
                guard let self, let pane else { return }
                pane.model.filterText = ""
                self.onActiveLocationChanged?()
                pane.focusFileViewAfterNavigation()
            }
            pane.onRequestEjectVolume = { [weak self] volume in
                self?.requestEject(volume)
            }
        }
    }

    private func wireSidebar() {
        sidebarController.onOpen = { [weak self] url in
            self?.openFromSidebar(url)
        }
        sidebarController.onShowRecents = { [weak self] in
            self?.showRecents()
        }
        sidebarController.onShowTag = { [weak self] tag in
            self?.showTag(tag)
        }
        sidebarController.onEjectVolume = { [weak self] volume in
            self?.requestEject(volume)
        }
        sidebarController.onValidateDrop = { [weak self] urls, destination, modifier, toTrash in
            self?.activePane.dropDecision(urls: urls, destination: destination, modifier: modifier, toTrash: toTrash)
                ?? .rejected("This window is not ready for drops.")
        }
        sidebarController.onPerformDrop = { [weak self] urls, destination, modifier, toTrash in
            self?.activePane.performDrop(urls: urls, destination: destination, modifier: modifier, toTrash: toTrash) ?? false
        }
    }

    private func bindSettings() {
        context.settings.$showHiddenFiles
            .dropFirst()
            .sink { [weak self] value in
                DispatchQueue.main.async { [weak self] in
                    self?.leftPane.model.showHiddenFiles = value
                    self?.rightPane.model.showHiddenFiles = value
                }
            }
            .store(in: &cancellables)

        context.settings.$foldersFirst
            .dropFirst()
            .sink { [weak self] value in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    for pane in [self.leftPane, self.rightPane] {
                        var order = pane.model.sortOrder
                        if order.foldersFirst != value {
                            order.foldersFirst = value
                            pane.model.sortOrder = order
                        }
                    }
                }
            }
            .store(in: &cancellables)

        context.settings.$showPreviewPane
            .dropFirst()
            .sink { [weak self] value in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.browserController.setPreviewVisible(value)
                    if value {
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.previewController.update(
                                selection: self.activePane.model.selectedItems,
                                currentFolder: self.activePane.model.currentURL
                            )
                        }
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func bindVolumes() {
        context.volumes.$volumes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.leftPane.refreshVolumeControls()
                    self.rightPane.refreshVolumeControls()
                }
            }
            .store(in: &cancellables)
        context.volumes.$ejectingIDs
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.leftPane.refreshVolumeControls()
                    self.rightPane.refreshVolumeControls()
                }
            }
            .store(in: &cancellables)
        context.volumes.$lastEjectedVolume
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] volume in
                DispatchQueue.main.async {
                    guard let self, let volume else { return }
                    self.navigatePanesOut(of: volume)
                    self.context.volumes.acknowledgeEjectedVolume()
                }
            }
            .store(in: &cancellables)
    }

    private func requestEject(_ volume: VolumeItem) {
        if let controller = view.window?.windowController as? WorkspaceWindowController {
            controller.performEjectVolume(volume)
        } else {
            preparePanesForEject(volume)
            context.volumes.eject(volume)
        }
    }

    private func isURL(_ url: URL, inside volume: VolumeItem) -> Bool {
        let path = url.standardizedFileURL.path
        let root = volume.url.standardizedFileURL.path
        return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// Moves panes showing a folder inside the volume to the home folder before
    /// unmounting so no open folder watcher or preview keeps the disk busy.
    func preparePanesForEject(_ volume: VolumeItem) {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        for pane in [leftPane, rightPane] where pane.model.virtualTitle == nil {
            if isURL(pane.model.currentURL, inside: volume) {
                pane.model.navigate(to: home)
                pane.focusFileViewAfterNavigation()
            }
        }
    }

    private func navigatePanesOut(of volume: VolumeItem) {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        for pane in [leftPane, rightPane] where pane.model.virtualTitle == nil {
            if isURL(pane.model.currentURL, inside: volume) {
                pane.model.navigate(to: home)
                pane.focusFileViewAfterNavigation()
            }
        }
    }

    private func observeFileSystemChanges() {
        let center = NotificationCenter.default
        center.publisher(for: .asterTransferDidFinish)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshAllPanes() }
            }
            .store(in: &cancellables)
        center.publisher(for: .asterFileSystemDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshAllPanes() }
            }
            .store(in: &cancellables)
    }

    private func observeSplitResize() {
        NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification, object: splitView)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.sidebarItem.isCollapsed {
                        self.sidebarObserverGeneration += 1
                        let generation = self.sidebarObserverGeneration
                        self.isApplyingSidebarWidth = true
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.sidebarObserverGeneration == generation else { return }
                            self.isApplyingSidebarWidth = false
                        }
                    }
                    self.browserController.rebalancePanesIfNeeded()
                }
            }
            .store(in: &cancellables)
    }

    func refreshAllPanes() {
        leftPane.model.refresh()
        rightPane.model.refresh()
        if activePane.model.isVirtual {
            activePane.model.refresh()
        }
    }

    // MARK: Active pane

    func setActivePane(_ pane: FilePaneViewController) {
        guard pane !== activePane else {
            updateChromeForActivePane()
            return
        }
        activePane = pane
        leftPane.isActivePane = pane === leftPane
        rightPane.isActivePane = pane === rightPane
        previewController.update(selection: pane.model.selectedItems, currentFolder: pane.model.currentURL)
        updateChromeForActivePane()
        onActivePaneChanged?()
    }

    private func updateChromeForActivePane() {
        let phase = PerformanceProbe.shared.beginPhase("WindowChrome", detail: "update chrome")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let model = activePane.model
        if let virtualTitle = model.virtualTitle {
            if virtualTitle == "Recents" {
                sidebarController.selectVirtual(nodeID: "recents")
            } else {
                sidebarController.selectVirtual(nodeID: "tag:" + virtualTitle)
            }
        } else {
            sidebarController.select(url: model.currentURL)
        }
        onActiveLocationChanged?()
    }

    // MARK: Sidebar actions

    private func openFromSidebar(_ url: URL) {
        let phase = PerformanceProbe.shared.beginPhase("SidebarSelection", detail: "open folder")
        defer { PerformanceProbe.shared.endPhase(phase) }
        if url.pathExtension.lowercased() == "app" {
            NSWorkspace.shared.open(url)
            return
        }
        activePane.activate()
        activePane.model.navigate(to: url)
        activePane.focusFileViewAfterNavigation()
    }

    private func showRecents() {
        let pane = activePane
        pane.activate()
        let install: () -> Void = { [weak self, weak pane] in
            guard let self, let pane else { return }
            pane.model.showVirtual(title: "Recents", items: self.context.recents.fileItems()) { [weak self, weak pane] in
                guard let self, let pane else { return }
                pane.model.updateVirtualItems(self.context.recents.fileItems())
            }
        }
        install()
        pane.focusFileViewAfterNavigation()
        updateChromeForActivePane()
    }

    private func showTag(_ tag: String) {
        let pane = activePane
        pane.activate()
        pane.model.showVirtual(title: tag, items: []) { [weak self, weak pane] in
            guard let self, let pane else { return }
            self.fetchTagItems(tag, into: pane)
        }
        fetchTagItems(tag, into: pane)
        pane.focusFileViewAfterNavigation()
        updateChromeForActivePane()
    }

    private func fetchTagItems(_ tag: String, into pane: FilePaneViewController) {
        Task { [weak self, weak pane] in
            let items = await SpotlightService.items(tagged: tag)
            guard let self, let pane, pane.model.virtualTitle == tag else { return }
            _ = self
            pane.model.updateVirtualItems(items)
            if pane === self.activePane {
                self.previewController.update(selection: pane.model.selectedItems, currentFolder: pane.model.currentURL)
            }
        }
    }

    // MARK: Sidebar and preview visibility

    var isSidebarCollapsed: Bool {
        sidebarItem?.isCollapsed ?? false
    }

    func toggleSidebar() {
        guard let sidebarItem else { return }
        if sidebarItem.isCollapsed {
            sidebarItem.isCollapsed = false
            applySidebarWidth(targetSidebarWidth(), animated: false)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.applySidebarWidth(self.targetSidebarWidth(), animated: false)
                self.browserController.rebalancePanes()
                self.onSidebarVisibilityChanged?()
            }
        } else {
            sidebarItem.isCollapsed = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.browserController.rebalancePanes()
                self.onSidebarVisibilityChanged?()
            }
        }
    }

    func togglePreviewPane() {
        context.settings.showPreviewPane.toggle()
    }

    private func applySidebarWidth(_ width: CGFloat, animated: Bool) {
        guard isViewLoaded, !sidebarItem.isCollapsed else { return }
        let target = min(320, max(140, width))
        isApplyingSidebarWidth = true
        splitView.setPosition(target, ofDividerAt: 0)
        sidebarObserverGeneration += 1
        let generation = sidebarObserverGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sidebarObserverGeneration == generation else { return }
            self.isApplyingSidebarWidth = false
            self.applyAdaptiveLayout()
            self.browserController.rebalancePanes()
        }
        _ = animated
    }

    func focusActivePane() {
        activePane.focusFileView()
    }

    func showViewOptions() {
        // Handled by the owning window controller, which also knows the active sort.
        (view.window?.windowController as? WorkspaceWindowController)?.showViewOptions(nil)
    }
}

extension BrowserSplitViewController {
    /// Rebalances the panes when the enclosing workspace changed width and the
    /// user has not chosen a custom split.
    func rebalancePanesIfNeeded() {
        guard isViewLoaded, !isBalancing else { return }
        updateLayout(forBrowserWidth: splitView.bounds.width)
    }

    var auditPreviewIsCollapsed: Bool {
        previewItem?.isCollapsed ?? true
    }
}

extension WorkspaceViewController {
    func auditSetSidebar(width: Double, collapsed: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            sidebarItem.isCollapsed = collapsed
        }
        if !collapsed {
            context.settings.sidebarWidth = min(320, max(190, width))
            applySidebarWidth(targetSidebarWidth(), animated: false)
        } else {
            browserController.rebalancePanes()
        }
    }

    func auditSidebarWidth() -> CGFloat {
        sidebarItem.isCollapsed ? 0 : sidebarController.view.frame.width
    }

    func auditPreviewCollapsed() -> Bool {
        browserController.auditPreviewIsCollapsed
    }

    func auditSetPreviewVisible(_ visible: Bool) {
        context.settings.showPreviewPane = visible
        browserController.setPreviewVisible(visible)
    }

    func auditActivePaneIs(_ pane: FilePaneViewController) -> Bool {
        activePane === pane
    }

    func auditSelectPane(_ pane: FilePaneViewController) {
        setActivePane(pane)
    }

    func auditPaneFrames() -> (left: NSRect, right: NSRect, browser: NSRect, sidebar: NSRect, preview: NSRect) {
        (
            leftPane.view.frame,
            rightPane.view.frame,
            browserController.view.frame,
            sidebarController.view.frame,
            previewController.view.frame
        )
    }
}
