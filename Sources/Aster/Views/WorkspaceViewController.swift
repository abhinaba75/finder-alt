import AppKit
import Combine
import Foundation
import AsterCore

@MainActor
final class FilePaneSplitViewController: NSSplitViewController {
    let leftPane: FilePaneViewController
    let rightPane: FilePaneViewController
    private let rightItem: NSSplitViewItem

    var isSplitVisible: Bool { !rightItem.isCollapsed }

    init(leftPane: FilePaneViewController, rightPane: FilePaneViewController) {
        self.leftPane = leftPane
        self.rightPane = rightPane
        let leftItem = NSSplitViewItem(viewController: leftPane)
        leftItem.minimumThickness = 280
        let rightItem = NSSplitViewItem(viewController: rightPane)
        rightItem.minimumThickness = 280
        rightItem.canCollapse = true
        self.rightItem = rightItem
        super.init(nibName: nil, bundle: nil)
        addSplitViewItem(leftItem)
        addSplitViewItem(rightItem)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        // Collapse only after the item belongs to the loaded split view.
        rightItem.isCollapsed = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSplitVisible(_ visible: Bool, mirroring url: URL?) {
        if visible {
            if rightItem.isCollapsed, let url {
                rightPane.model.navigate(to: url)
            }
            rightItem.isCollapsed = false
        } else {
            rightItem.isCollapsed = true
        }
    }
}

@MainActor
final class WorkspaceViewController: NSSplitViewController {
    let context: AppContext
    let sidebarViewController: SidebarViewController
    let paneSplitViewController: FilePaneSplitViewController
    let leftPane: FilePaneViewController
    let rightPane: FilePaneViewController

    var onStateChange: (() -> Void)?
    var onActivePaneChange: (() -> Void)?

    private(set) var activePaneIndex = 0
    private let sidebarItem: NSSplitViewItem
    private var cancellables = Set<AnyCancellable>()

    var activePane: FilePaneViewController {
        activePaneIndex == 1 ? rightPane : leftPane
    }

    var otherPane: FilePaneViewController {
        activePaneIndex == 1 ? leftPane : rightPane
    }

    var isSplitVisible: Bool {
        paneSplitViewController.isSplitVisible
    }

    var isSidebarCollapsed: Bool {
        sidebarItem.isCollapsed
    }

    init(initialURL: URL, context: AppContext) {
        self.context = context
        let leftModel = PaneModel(
            initialURL: initialURL,
            showHiddenFiles: context.settings.showHiddenFiles,
            foldersFirst: context.settings.foldersFirst
        )
        let rightModel = PaneModel(
            initialURL: initialURL,
            showHiddenFiles: context.settings.showHiddenFiles,
            foldersFirst: context.settings.foldersFirst
        )
        self.leftPane = FilePaneViewController(model: leftModel, context: context, paneName: "A")
        self.rightPane = FilePaneViewController(model: rightModel, context: context, paneName: "B")
        self.paneSplitViewController = FilePaneSplitViewController(leftPane: leftPane, rightPane: rightPane)
        self.sidebarViewController = SidebarViewController(favorites: context.favorites)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarViewController)
        sidebarItem.minimumThickness = 170
        sidebarItem.maximumThickness = 300
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .defaultHigh
        self.sidebarItem = sidebarItem

        super.init(nibName: nil, bundle: nil)

        addSplitViewItem(sidebarItem)
        let contentItem = NSSplitViewItem(viewController: paneSplitViewController)
        contentItem.minimumThickness = 480
        addSplitViewItem(contentItem)
        // A vertical NSSplitView stacks its panes side by side (vertical divider).
        splitView.isVertical = true
        splitView.dividerStyle = .thin
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        leftPane.isActivePane = true
        rightPane.isActivePane = false

        leftPane.onActivate = { [weak self] in self?.setActivePane(0) }
        rightPane.onActivate = { [weak self] in self?.setActivePane(1) }
        sidebarViewController.onOpen = { [weak self] url in
            guard let self else { return }
            self.activePane.model.navigate(to: url)
            self.activePane.focusFileViewAfterNavigation()
        }

        // Changing a global view preference updates every open pane.
        context.settings.$showHiddenFiles
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                self.leftPane.model.showHiddenFiles = value
                self.rightPane.model.showHiddenFiles = value
            }
            .store(in: &cancellables)

        context.settings.$foldersFirst
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                for pane in [self.leftPane, self.rightPane] {
                    var order = pane.model.sortOrder
                    order.foldersFirst = value
                    if order != pane.model.sortOrder {
                        pane.model.sortOrder = order
                    }
                }
            }
            .store(in: &cancellables)

        for model in [leftPane.model, rightPane.model] {
            model.objectWillChange
                .sink { [weak self] _ in
                    DispatchQueue.main.async { self?.onStateChange?() }
                }
                .store(in: &cancellables)
        }

        NotificationCenter.default.publisher(for: .asterTransferDidFinish)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let job = notification.userInfo?["job"] as? TransferJob else { return }
                self?.refreshFoldersAffected(by: job)
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUnavailableFolders() }
            .store(in: &cancellables)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        collapseSidebarIfNarrow()
        activePane.focusFileView()
    }

    // MARK: Active pane

    func setActivePane(_ index: Int) {
        guard index == 0 || index == 1 else { return }
        if index == 1, !isSplitVisible { return }
        guard index != activePaneIndex else { return }
        activePaneIndex = index
        leftPane.isActivePane = index == 0
        rightPane.isActivePane = index == 1
        onActivePaneChange?()
        onStateChange?()
        activePane.focusFileViewAfterNavigation()
    }

    func switchActivePane() {
        guard isSplitVisible else {
            NSSound.beep()
            return
        }
        setActivePane(activePaneIndex == 0 ? 1 : 0)
    }

    // MARK: Window layout

    func toggleSplit() {
        if isSplitVisible {
            paneSplitViewController.setSplitVisible(false, mirroring: nil)
            activePaneIndex = 0
            leftPane.isActivePane = true
            rightPane.isActivePane = false
            onActivePaneChange?()
        } else {
            paneSplitViewController.setSplitVisible(true, mirroring: leftPane.model.currentURL)
            activePaneIndex = 0
            leftPane.isActivePane = true
            rightPane.isActivePane = false
            onActivePaneChange?()
        }
        onStateChange?()
        activePane.focusFileViewAfterNavigation()
    }

    func toggleSidebar() {
        sidebarItem.isCollapsed.toggle()
        onStateChange?()
    }

    func collapseSidebarIfNarrow() {
        if view.bounds.width < 900 {
            sidebarItem.isCollapsed = true
        }
    }

    // MARK: Refreshing after changes outside the pane

    private func refreshFoldersAffected(by job: TransferJob) {
        var affected = Set<URL>()
        affected.insert(job.destination.standardizedFileURL)
        for source in job.sources {
            affected.insert(source.deletingLastPathComponent().standardizedFileURL)
        }
        for pane in [leftPane, rightPane] {
            if affected.contains(pane.model.currentURL.standardizedFileURL) {
                pane.model.refresh()
            }
        }
    }

    private func refreshUnavailableFolders() {
        for pane in [leftPane, rightPane] {
            let url = pane.model.currentURL
            if url.path != "/", !FileManager.default.fileExists(atPath: url.path) {
                pane.model.refresh()
            }
        }
    }
}
