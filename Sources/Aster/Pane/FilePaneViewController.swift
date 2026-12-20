import AppKit
import Combine
import Foundation
import QuartzCore
import QuickLookUI
import AsterCore

@MainActor
final class FilePaneViewController: NSViewController {
    let model: PaneModel
    let context: AppContext
    let paneName: String

    var onActivate: (() -> Void)?
    var isActivePane = false {
        didSet { updateActiveAppearance() }
    }

    private let rootView = PaneRootView()
    private let pathBar = ActivatingVisualEffectView()
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let upButton = NSButton()
    private let refreshButton = NSButton()
    private let pathControl = NSPathControl()
    private let windowsPathField = NSTextField()
    private let pathStyleButton = NSButton()
    private let listScroll = NSScrollView()
    private let table = PaneTableView()
    private let iconScroll = NSScrollView()
    private let collectionView = FileCollectionView()
    private let statusBar = NSVisualEffectView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let stateStack = NSStackView()
    private let spinner = NSProgressIndicator()
    private let stateIcon = NSImageView()
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "Try Again", target: nil, action: nil)
    private let contextMenu = NSMenu()

    private var cancellables = Set<AnyCancellable>()
    private var isSyncingSelection = false
    private var editingItemID: String?
    private weak var editingCell: NameCellView?
    private var driveCache: (drives: [WindowsDrive], date: TimeInterval)?

    private enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("name")
        static let date = NSUserInterfaceItemIdentifier("dateModified")
        static let size = NSUserInterfaceItemIdentifier("size")
        static let kind = NSUserInterfaceItemIdentifier("kind")
    }

    init(model: PaneModel, context: AppContext, paneName: String) {
        self.model = model
        self.context = context
        self.paneName = paneName
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: Lifecycle

    override func loadView() {
        rootView.wantsLayer = true
        rootView.onActivate = { [weak self] in self?.onActivate?() }
        rootView.setAccessibilityElement(true)
        rootView.setAccessibilityRole(.group)
        rootView.setAccessibilityLabel("\(paneName) pane")
        view = rootView

        buildPathBar()
        buildFileViews()
        buildStatusBar()
        buildStateView()
        installConstraints()
        updateActiveAppearance()
        contextMenu.delegate = self
        table.menu = contextMenu
        collectionView.menu = contextMenu
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        bindModel()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateCollectionFrame()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopQuickLookIfOwned()
    }

    // MARK: Build UI

    private func buildPathBar() {
        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.material = .headerView
        pathBar.blendingMode = .withinWindow
        pathBar.state = .active
        pathBar.onActivate = { [weak self] in self?.onActivate?() }
        rootView.addSubview(pathBar)

        let badge = NSTextField(labelWithString: paneName)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = .monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.alignment = .center
        badge.textColor = .secondaryLabelColor
        badge.toolTip = "Click a file in this pane to make pane \(paneName) active."
        badge.setAccessibilityLabel("Pane \(paneName)")
        pathBar.addSubview(badge)

        backButton.translatesAutoresizingMaskIntoConstraints = false
        configureBarButton(backButton, symbol: "chevron.left", toolTip: "Back (⌘[)", action: #selector(backClicked(_:)))
        forwardButton.translatesAutoresizingMaskIntoConstraints = false
        configureBarButton(forwardButton, symbol: "chevron.right", toolTip: "Forward (⌘])", action: #selector(forwardClicked(_:)))
        upButton.translatesAutoresizingMaskIntoConstraints = false
        configureBarButton(upButton, symbol: "arrow.up", toolTip: "Enclosing Folder (⌘↑)", action: #selector(upClicked(_:)))
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        configureBarButton(refreshButton, symbol: "arrow.clockwise", toolTip: "Refresh (⌘R)", action: #selector(refreshClicked(_:)))
        pathBar.addSubview(backButton)
        pathBar.addSubview(forwardButton)
        pathBar.addSubview(upButton)
        pathBar.addSubview(refreshButton)

        pathControl.translatesAutoresizingMaskIntoConstraints = false
        pathControl.pathStyle = .standard
        pathControl.isEditable = false
        pathControl.backgroundColor = .clear
        pathControl.target = self
        pathControl.action = #selector(pathControlClicked(_:))
        pathControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathBar.addSubview(pathControl)

        windowsPathField.translatesAutoresizingMaskIntoConstraints = false
        windowsPathField.isBordered = true
        windowsPathField.isBezeled = true
        windowsPathField.bezelStyle = .roundedBezel
        windowsPathField.drawsBackground = true
        windowsPathField.backgroundColor = .textBackgroundColor
        windowsPathField.font = .systemFont(ofSize: 12)
        windowsPathField.usesSingleLineMode = true
        windowsPathField.lineBreakMode = .byTruncatingHead
        windowsPathField.cell?.isScrollable = true
        windowsPathField.placeholderString = "C:\\Users\\…"
        windowsPathField.delegate = self
        windowsPathField.toolTip = "Type a Windows-style path and press Return to go."
        windowsPathField.setAccessibilityLabel("Windows-style path")
        pathBar.addSubview(windowsPathField)

        pathStyleButton.translatesAutoresizingMaskIntoConstraints = false
        pathStyleButton.bezelStyle = .rounded
        pathStyleButton.controlSize = .small
        pathStyleButton.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        pathStyleButton.target = self
        pathStyleButton.action = #selector(togglePathStyleClicked(_:))
        pathStyleButton.setContentHuggingPriority(.required, for: .horizontal)
        pathStyleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        pathBar.addSubview(pathStyleButton)

        NSLayoutConstraint.activate([
            pathBar.topAnchor.constraint(equalTo: rootView.topAnchor),
            pathBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: 34),

            badge.leadingAnchor.constraint(equalTo: pathBar.leadingAnchor, constant: 7),
            badge.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 13),

            backButton.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 3),
            backButton.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 24),
            backButton.heightAnchor.constraint(equalToConstant: 24),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 1),
            forwardButton.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 24),
            forwardButton.heightAnchor.constraint(equalToConstant: 24),

            upButton.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 1),
            upButton.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            upButton.widthAnchor.constraint(equalToConstant: 24),
            upButton.heightAnchor.constraint(equalToConstant: 24),

            pathControl.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 5),
            pathControl.trailingAnchor.constraint(equalTo: pathStyleButton.leadingAnchor, constant: -3),
            pathControl.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            pathControl.heightAnchor.constraint(equalToConstant: 24),

            windowsPathField.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 5),
            windowsPathField.trailingAnchor.constraint(equalTo: pathStyleButton.leadingAnchor, constant: -3),
            windowsPathField.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            windowsPathField.heightAnchor.constraint(equalToConstant: 24),

            pathStyleButton.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -2),
            pathStyleButton.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            pathStyleButton.widthAnchor.constraint(equalToConstant: 36),
            pathStyleButton.heightAnchor.constraint(equalToConstant: 22),

            refreshButton.trailingAnchor.constraint(equalTo: pathBar.trailingAnchor, constant: -5),
            refreshButton.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 24),
            refreshButton.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func configureBarButton(_ button: NSButton, symbol: String, toolTip: String, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = SystemSymbol.image(symbol, accessibilityDescription: toolTip, pointSize: 12, weight: .medium)
        button.target = self
        button.action = action
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
    }

    private func buildFileViews() {
        buildListScroll()
        buildIconScroll()
    }

    private func buildListScroll() {
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.hasVerticalScroller = true
        listScroll.hasHorizontalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.borderType = .noBorder
        listScroll.drawsBackground = true
        listScroll.backgroundColor = .controlBackgroundColor
        listScroll.scrollerStyle = .overlay

        table.frame = NSRect(x: 0, y: 0, width: 620, height: 400)
        table.autoresizingMask = [.width]
        table.style = .fullWidth
        table.rowHeight = 24
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .controlBackgroundColor
        table.gridStyleMask = []
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnSelection = false
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = NSTableHeaderView()
        table.target = self
        table.doubleAction = #selector(tableDoubleClicked(_:))
        table.dataSource = self
        table.delegate = self

        let nameColumn = NSTableColumn(identifier: ColumnID.name)
        nameColumn.title = "Name"
        nameColumn.width = 300
        nameColumn.minWidth = 160
        nameColumn.resizingMask = [.userResizingMask, .autoresizingMask]
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortField.name.rawValue, ascending: true)

        let dateColumn = NSTableColumn(identifier: ColumnID.date)
        dateColumn.title = "Date Modified"
        dateColumn.width = 150
        dateColumn.minWidth = 110
        dateColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortField.dateModified.rawValue, ascending: true)

        let sizeColumn = NSTableColumn(identifier: ColumnID.size)
        sizeColumn.title = "Size"
        sizeColumn.width = 84
        sizeColumn.minWidth = 64
        sizeColumn.headerCell.alignment = .right
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortField.size.rawValue, ascending: true)

        let kindColumn = NSTableColumn(identifier: ColumnID.kind)
        kindColumn.title = "Kind"
        kindColumn.width = 130
        kindColumn.minWidth = 90
        kindColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortField.kind.rawValue, ascending: true)

        table.addTableColumn(nameColumn)
        table.addTableColumn(dateColumn)
        table.addTableColumn(sizeColumn)
        table.addTableColumn(kindColumn)

        listScroll.documentView = table
        rootView.addSubview(listScroll)

        table.onActivate = { [weak self] in self?.onActivate?() }
        table.onSpace = { [weak self] in self?.toggleQuickLook() }
        table.onReturn = { [weak self] in self?.beginRenameSelection() }
        table.onContextClick = { [weak self] in
            guard let self else { return }
            self.onActivate?()
            self.syncSelectionFromTable()
        }
    }

    private func buildIconScroll() {
        iconScroll.translatesAutoresizingMaskIntoConstraints = false
        iconScroll.hasVerticalScroller = true
        iconScroll.hasHorizontalScroller = false
        iconScroll.autohidesScrollers = true
        iconScroll.borderType = .noBorder
        iconScroll.drawsBackground = true
        iconScroll.backgroundColor = .controlBackgroundColor
        iconScroll.scrollerStyle = .overlay

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 112, height: 132)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        layout.scrollDirection = .vertical

        collectionView.frame = NSRect(x: 0, y: 0, width: 620, height: 400)
        collectionView.autoresizingMask = [.width]
        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.register(FileCollectionViewItem.self, forItemWithIdentifier: FileCollectionViewItem.identifier)
        collectionView.dataSource = self
        collectionView.delegate = self

        iconScroll.documentView = collectionView
        rootView.addSubview(iconScroll)

        collectionView.onActivate = { [weak self] in self?.onActivate?() }
        collectionView.onSpace = { [weak self] in self?.toggleQuickLook() }
        collectionView.onReturn = { [weak self] in self?.beginRenameSelection() }
        collectionView.onDoubleClickIndex = { [weak self] index in
            guard let self, self.model.items.indices.contains(index) else { return }
            self.open(self.model.items[index])
        }
        collectionView.onContextClick = { [weak self] in
            guard let self else { return }
            self.onActivate?()
            self.syncSelectionFromCollection()
        }
    }

    private func buildStatusBar() {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.material = .headerView
        statusBar.blendingMode = .withinWindow
        statusBar.state = .active
        rootView.addSubview(statusBar)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.usesSingleLineMode = true
        statusLabel.maximumNumberOfLines = 1
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusBar.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            statusBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -8),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])
    }

    private func buildStateView() {
        stateStack.translatesAutoresizingMaskIntoConstraints = false
        stateStack.orientation = .vertical
        stateStack.alignment = .centerX
        stateStack.spacing = 8
        stateStack.setHuggingPriority(.required, for: .horizontal)
        stateStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel("Loading")

        stateIcon.translatesAutoresizingMaskIntoConstraints = false
        stateIcon.imageScaling = .scaleProportionallyUpOrDown
        stateIcon.contentTintColor = .tertiaryLabelColor

        stateLabel.alignment = .center
        stateLabel.font = .systemFont(ofSize: 13)
        stateLabel.textColor = .secondaryLabelColor
        stateLabel.maximumNumberOfLines = 4
        stateLabel.lineBreakMode = .byWordWrapping

        retryButton.target = self
        retryButton.action = #selector(refreshClicked(_:))
        retryButton.bezelStyle = .rounded

        stateStack.addArrangedSubview(spinner)
        stateStack.addArrangedSubview(stateIcon)
        stateStack.addArrangedSubview(stateLabel)
        stateStack.addArrangedSubview(retryButton)
        rootView.addSubview(stateStack)

        NSLayoutConstraint.activate([
            spinner.widthAnchor.constraint(equalToConstant: 22),
            spinner.heightAnchor.constraint(equalToConstant: 22),
            stateIcon.widthAnchor.constraint(equalToConstant: 40),
            stateIcon.heightAnchor.constraint(equalToConstant: 40),
            stateLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 330),
            stateStack.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            stateStack.centerYAnchor.constraint(equalTo: listScroll.centerYAnchor, constant: 8),
            stateStack.leadingAnchor.constraint(greaterThanOrEqualTo: rootView.leadingAnchor, constant: 20),
            stateStack.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -20)
        ])
    }

    private func installConstraints() {
        NSLayoutConstraint.activate([
            listScroll.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            listScroll.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            iconScroll.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            iconScroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            iconScroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            iconScroll.bottomAnchor.constraint(equalTo: statusBar.topAnchor)
        ])
    }

    // MARK: Bindings

    private func bindModel() {
        model.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadItemsUI() }
            .store(in: &cancellables)

        model.$selectedIDs
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncSelectionToViews()
                self.updateStatus()
                self.refreshQuickLookIfOwned()
            }
            .store(in: &cancellables)

        model.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOverlay()
                self?.updateStatus()
            }
            .store(in: &cancellables)

        model.$currentURL
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] url in
                guard let self else { return }
                // The volume list can change while it is on screen.
                if url.path == "/Volumes" { self.invalidateDriveCache() }
                self.updatePathBar()
                self.focusFileViewAfterNavigation()
            }
            .store(in: &cancellables)

        model.$canGoBack
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateNavigationButtons() }
            .store(in: &cancellables)
        model.$canGoForward
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateNavigationButtons() }
            .store(in: &cancellables)

        model.$viewMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateVisibleView()
                self?.focusFileViewAfterNavigation()
            }
            .store(in: &cancellables)

        model.$isSearching
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOverlay()
                self?.updateStatus()
            }
            .store(in: &cancellables)

        model.$searchSummary
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatus() }
            .store(in: &cancellables)

        model.$filterText
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOverlay()
                self?.updateStatus()
            }
            .store(in: &cancellables)

        model.$sortOrder
            .receive(on: RunLoop.main)
            .sink { [weak self] order in self?.syncSortDescriptor(order) }
            .store(in: &cancellables)

        context.settings.$pathStyle
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updatePathBar() }
            .store(in: &cancellables)

        reloadItemsUI()
        updatePathBar()
    }

    private func reloadItemsUI() {
        guard isViewLoaded else { return }
        updateNavigationButtons()
        syncSortDescriptor(model.sortOrder)

        isSyncingSelection = true
        table.reloadData()
        collectionView.reloadData()
        isSyncingSelection = false
        syncSelectionToViews()
        updateVisibleView(reload: false)
        updateStatus()
        updateOverlay()
        updateCollectionFrameSoon()
    }

    private func syncSortDescriptor(_ order: FileSortOrder) {
        let key = order.field.rawValue
        if let first = table.sortDescriptors.first, first.key == key, first.ascending == order.ascending {
            return
        }
        table.sortDescriptors = [NSSortDescriptor(key: key, ascending: order.ascending)]
        updateHeaderSortIndicator()
    }

    private func updateHeaderSortIndicator() {
        for column in table.tableColumns {
            let matches = column.identifier.rawValue == model.sortOrder.field.rawValue
            table.setIndicatorImage(matches ? NSImage(named: model.sortOrder.ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: column)
        }
    }

    private func syncSelectionToViews() {
        guard isViewLoaded else { return }
        isSyncingSelection = true
        let ids = model.selectedIDs
        let tableRows = IndexSet(model.items.enumerated().compactMap { ids.contains($0.element.id) ? $0.offset : nil })
        table.selectRowIndexes(tableRows, byExtendingSelection: false)
        let paths = Set(model.items.enumerated().compactMap { ids.contains($0.element.id) ? IndexPath(item: $0.offset, section: 0) : nil })
        collectionView.selectionIndexPaths = paths
        isSyncingSelection = false
    }

    private func syncSelectionFromTable() {
        guard !isSyncingSelection else { return }
        let selected = table.selectedRowIndexes.compactMap { index -> String? in
            model.items.indices.contains(index) ? model.items[index].id : nil
        }
        let newIDs = Set(selected)
        if model.selectedIDs != newIDs {
            model.selectedIDs = newIDs
        }
    }

    private func syncSelectionFromCollection() {
        guard !isSyncingSelection else { return }
        let selected = collectionView.selectionIndexPaths.compactMap { indexPath -> String? in
            model.items.indices.contains(indexPath.item) ? model.items[indexPath.item].id : nil
        }
        let newIDs = Set(selected)
        if model.selectedIDs != newIDs {
            model.selectedIDs = newIDs
        }
    }

    private func updateVisibleView(reload: Bool = true) {
        guard isViewLoaded else { return }
        let showIcons = model.viewMode == .icons
        listScroll.isHidden = showIcons
        iconScroll.isHidden = !showIcons
        if reload {
            if showIcons {
                collectionView.reloadData()
                syncSelectionToViews()
                updateCollectionFrameSoon()
            } else {
                isSyncingSelection = true
                table.reloadData()
                isSyncingSelection = false
                syncSelectionToViews()
            }
        }
    }

    private func updateCollectionFrameSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.updateCollectionFrame()
        }
    }

    private func updateCollectionFrame() {
        guard isViewLoaded, model.viewMode == .icons else { return }
        let available = iconScroll.contentSize
        guard available.width > 1 else { return }
        // Match the scroll view width first, then ask the flow layout how tall
        // the grid is at that width. This keeps the last row reachable.
        if abs(collectionView.frame.width - available.width) > 0.5 {
            collectionView.frame.size.width = available.width
        }
        collectionView.layoutSubtreeIfNeeded()
        let contentHeight = collectionView.collectionViewLayout?.collectionViewContentSize.height ?? 0
        let height = max(available.height, contentHeight)
        let target = NSRect(x: 0, y: 0, width: available.width, height: height)
        if collectionView.frame != target {
            collectionView.frame = target
            collectionView.layoutSubtreeIfNeeded()
        }
    }

    private func updatePathBar() {
        guard isViewLoaded else { return }
        let url = model.currentURL
        let usesWindowsStyle = context.settings.pathStyle == .windows

        pathControl.url = url
        pathControl.toolTip = url.path
        pathControl.setAccessibilityLabel("Path: \(url.path)")
        pathControl.isHidden = usesWindowsStyle
        windowsPathField.isHidden = !usesWindowsStyle

        pathStyleButton.title = usesWindowsStyle ? "C:\\" : "/"
        let styleTip = usesWindowsStyle
            ? "Path style: Windows-style. Click to use the Mac breadcrumb bar."
            : "Path style: Mac path. Click to use a Windows-style path."
        pathStyleButton.toolTip = styleTip
        pathStyleButton.setAccessibilityLabel(styleTip)

        if usesWindowsStyle {
            let windowsText = WindowsPath.windowsPath(for: url, drives: driveTable())
            if windowsPathField.currentEditor() == nil {
                windowsPathField.stringValue = windowsText
            }
            windowsPathField.toolTip = "Windows-style path: \(windowsText)\nEdit it and press Return to go to another folder. Mac path: \(url.path)"
            windowsPathField.setAccessibilityLabel("Windows-style path, \(windowsText)")
        } else {
            windowsPathField.stringValue = url.path
        }
    }

    /// The current folder as path text in the chosen style.
    var currentPathText: String {
        switch context.settings.pathStyle {
        case .windows:
            return WindowsPath.windowsPath(for: model.currentURL, drives: driveTable())
        case .macOS:
            return model.currentURL.path
        }
    }

    /// Reuses the mounted-volume table briefly so path updates do not scan
    /// /Volumes on every keystroke or selection change.
    private func driveTable() -> [WindowsDrive] {
        let now = ProcessInfo.processInfo.systemUptime
        if let cache = driveCache, now - cache.date < 5 {
            return cache.drives
        }
        let table = WindowsPath.drives()
        driveCache = (table, now)
        return table
    }

    func invalidateDriveCache() {
        driveCache = nil
    }

    private func updateNavigationButtons() {
        guard isViewLoaded else { return }
        backButton.isEnabled = model.canGoBack
        forwardButton.isEnabled = model.canGoForward
        upButton.isEnabled = model.canGoUp
    }

    private func updateActiveAppearance() {
        guard isViewLoaded else { return }
        rootView.layer?.borderWidth = 2
        rootView.layer?.borderColor = isActivePane
            ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
            : NSColor.clear.cgColor
    }

    private func updateOverlay() {
        guard isViewLoaded else { return }
        if !model.items.isEmpty {
            stateStack.isHidden = true
            spinner.stopAnimation(nil)
            return
        }

        stateStack.isHidden = false
        retryButton.isHidden = true
        stateIcon.isHidden = true
        spinner.isHidden = true
        spinner.stopAnimation(nil)

        switch model.state {
        case .idle, .loading:
            spinner.isHidden = false
            spinner.startAnimation(nil)
            stateLabel.stringValue = "Loading…"
        case .failed(let message):
            stateIcon.isHidden = false
            stateIcon.image = SystemSymbol.image("exclamationmark.triangle", accessibilityDescription: nil, pointSize: 30)
            stateLabel.stringValue = message
            retryButton.isHidden = false
        case .loaded:
            if model.isSearching {
                spinner.isHidden = false
                spinner.startAnimation(nil)
                stateLabel.stringValue = "Searching…"
            } else if model.isFiltering {
                stateIcon.isHidden = false
                stateIcon.image = SystemSymbol.image("magnifyingglass", accessibilityDescription: nil, pointSize: 28)
                if model.isRecursiveSearch {
                    stateLabel.stringValue = model.searchSummary ?? "No matches"
                } else {
                    stateLabel.stringValue = "No matches in this folder.\nPress Return to search subfolders."
                }
            } else {
                stateIcon.isHidden = false
                stateIcon.image = SystemSymbol.image("folder", accessibilityDescription: nil, pointSize: 30)
                stateLabel.stringValue = "Folder is Empty"
            }
        }
    }

    private func updateStatus() {
        guard isViewLoaded else { return }
        if case .loading = model.state, model.items.isEmpty {
            statusLabel.stringValue = "Loading…"
            return
        }
        if case .failed = model.state, model.items.isEmpty {
            statusLabel.stringValue = "Could not load this folder"
            return
        }

        var parts: [String] = []
        if let summary = model.searchSummary, model.isRecursiveSearch {
            parts.append(summary)
        }
        let count = model.items.count
        parts.append("\(count) \(count == 1 ? "item" : "items")")

        let selected = model.selectedItems
        if !selected.isEmpty {
            var selection = "\(selected.count) selected"
            if selected.allSatisfy({ $0.size != nil }) {
                let total = selected.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
                selection += " · \(DisplayFormat.bytes(total))"
            }
            parts.append(selection)
        }
        statusLabel.stringValue = parts.joined(separator: " · ")
    }

    // MARK: Actions from the pane bar

    @objc private func backClicked(_ sender: Any?) {
        onActivate?()
        model.goBack()
        focusFileViewAfterNavigation()
    }

    @objc private func forwardClicked(_ sender: Any?) {
        onActivate?()
        model.goForward()
        focusFileViewAfterNavigation()
    }

    @objc private func upClicked(_ sender: Any?) {
        onActivate?()
        model.goUp()
        focusFileViewAfterNavigation()
    }

    @objc private func refreshClicked(_ sender: Any?) {
        onActivate?()
        invalidateDriveCache()
        updatePathBar()
        model.refresh()
        focusFileViewAfterNavigation()
    }

    @objc private func pathControlClicked(_ sender: NSPathControl) {
        onActivate?()
        guard let url = sender.clickedPathItem?.url else { return }
        model.navigate(to: url)
        focusFileViewAfterNavigation()
    }

    @objc private func tableDoubleClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, model.items.indices.contains(row) else { return }
        open(model.items[row])
    }

    @objc private func togglePathStyleClicked(_ sender: Any?) {
        togglePathStyle()
    }

    /// Switches between Windows-style paths and the Mac breadcrumb bar.
    func togglePathStyle() {
        onActivate?()
        view.window?.makeFirstResponder(model.viewMode == .icons ? collectionView : table)
        context.settings.pathStyle = context.settings.pathStyle == .windows ? .macOS : .windows
        updatePathBar()
        focusFileViewAfterNavigation()
    }

    private func commitWindowsPathInput(_ raw: String) {
        onActivate?()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            updatePathBar()
            return
        }
        guard let target = PathInputResolver.resolve(trimmed, relativeTo: model.currentURL) else {
            NSSound.beep()
            presentError(title: "Path Not Found", message: "“\(trimmed)” is not a valid path.")
            return
        }
        // The typed drive letter was read from a fresh volume list.
        invalidateDriveCache()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            presentError(title: "Path Not Found", message: "“\(target.path)” does not exist.")
            return
        }
        if isDirectory.boolValue {
            model.navigate(to: target)
        } else {
            model.revealInFolder(target.deletingLastPathComponent(), selecting: target.path)
        }
        focusFileViewAfterNavigation()
    }

    // MARK: Keyboard focus

    /// Moves keyboard focus to the visible file view so arrow keys, Space and
    /// Return act on files after navigation, pane switching or closing a prompt.
    func focusFileView() {
        guard isViewLoaded, editingItemID == nil, let window = view.window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(model.viewMode == .icons ? collectionView : table)
    }

    func focusFileViewAfterNavigation() {
        DispatchQueue.main.async { [weak self] in
            self?.focusFileView()
        }
    }

    // MARK: Actions used by menus and toolbar

    func open(_ item: FileItem) {
        if item.isBrowsableDirectory {
            model.navigate(to: item.url)
            return
        }
        if !NSWorkspace.shared.open(item.url) {
            presentError(title: "Couldn’t Open “\(item.name)”", message: "No application can open this item, or it is no longer available.")
        }
    }

    func openSelection() {
        let items = model.selectedItems
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        if items.count == 1 {
            open(items[0])
            return
        }
        var firstFolder: FileItem?
        for item in items {
            if item.isBrowsableDirectory {
                if firstFolder == nil { firstFolder = item }
            } else {
                _ = NSWorkspace.shared.open(item.url)
            }
        }
        if let firstFolder {
            model.navigate(to: firstFolder.url)
        }
    }

    func copySelection() {
        let urls = model.selectedItems.map(\.url)
        guard !urls.isEmpty else {
            NSSound.beep()
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let writers = urls.map { $0 as NSURL as NSPasteboardWriting }
        if !pasteboard.writeObjects(writers) {
            NSSound.beep()
        }
    }

    @discardableResult
    func pasteFromPasteboard(move: Bool) -> Bool {
        guard let objects = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [NSURL] else {
            NSSound.beep()
            return false
        }
        let urls = objects.map { $0 as URL }.filter { $0.isFileURL }
        guard !urls.isEmpty else {
            NSSound.beep()
            return false
        }
        let id = context.transfers.enqueue(
            sources: urls,
            destination: model.currentURL,
            operation: move ? .move : .copy,
            verifyContents: context.settings.copyVerifiesContents
        )
        return id != nil
    }

    func selectAllItems() {
        model.selectAllVisible()
    }

    func newFolder() {
        let parent = model.currentURL
        let base = parent.appendingPathComponent("untitled folder", isDirectory: true)
        let candidateName = LocalFileSystem.uniqueDestination(for: base, isDirectory: true).lastPathComponent
        Task { [weak self] in
            guard let self else { return }
            guard let name = await self.promptForText(
                title: "New Folder",
                message: "Create a folder in “\(self.model.displayName)”.",
                defaultValue: candidateName,
                confirmTitle: "Create"
            ) else {
                self.focusFileViewAfterNavigation()
                return
            }

            do {
                let created = try await Task.detached(priority: .userInitiated) {
                    try LocalFileSystem.createFolder(named: name, in: parent)
                }.value
                self.model.refresh(selecting: created.standardizedFileURL.path)
            } catch {
                self.presentError(title: "Couldn’t Create Folder", message: error.localizedDescription)
            }
            self.focusFileViewAfterNavigation()
        }
    }

    func beginRenameSelection() {
        guard model.selectedItems.count == 1, let item = model.selectedItems.first else {
            NSSound.beep()
            return
        }
        if model.viewMode == .icons {
            Task { [weak self] in
                guard let self else { return }
                guard let newName = await self.promptForText(
                    title: "Rename “\(item.name)”",
                    message: "Enter a new name for this item.",
                    defaultValue: item.name,
                    confirmTitle: "Rename"
                ) else {
                    self.focusFileViewAfterNavigation()
                    return
                }
                self.commitRename(item: item, newName: newName)
                self.focusFileViewAfterNavigation()
            }
            return
        }

        guard editingCell == nil else {
            NSSound.beep()
            return
        }
        guard let row = model.items.firstIndex(where: { $0.id == item.id }) else { return }
        table.scrollRowToVisible(row)
        guard let cell = table.view(atColumn: table.column(withIdentifier: ColumnID.name), row: row, makeIfNecessary: true) as? NameCellView else { return }

        editingItemID = item.id
        editingCell = cell
        cell.beginEditing()
        cell.title.delegate = self
        view.window?.makeFirstResponder(cell.title)

        let nsName = item.name as NSString
        var selectionLength = nsName.length
        let ext = nsName.pathExtension
        if !item.isDirectory, !ext.isEmpty {
            selectionLength = max(0, nsName.length - ext.count - 1)
        }
        if let editor = cell.title.currentEditor() as? NSTextView {
            editor.selectedRange = NSRange(location: 0, length: selectionLength)
        }
    }

    private func finishInlineEditing() {
        editingCell?.endEditing()
        editingCell = nil
        editingItemID = nil
    }

    private func commitRename(item: FileItem, newName: String) {
        guard newName != item.name else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let newURL = try await Task.detached(priority: .userInitiated) {
                    try LocalFileSystem.rename(at: item.url, to: newName)
                }.value
                self.model.refresh(selecting: newURL.standardizedFileURL.path)
            } catch {
                self.model.refresh()
                self.presentError(title: "Couldn’t Rename “\(item.name)”", message: error.localizedDescription)
            }
            self.focusFileViewAfterNavigation()
        }
    }

    func duplicateSelection() {
        let items = model.selectedItems
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let created = try await Task.detached(priority: .userInitiated) { () throws -> [URL] in
                    var results: [URL] = []
                    for item in items {
                        results.append(try LocalFileSystem.duplicate(at: item.url, isDirectory: item.isDirectory))
                    }
                    return results
                }.value
                self.model.refresh(selecting: created.last?.standardizedFileURL.path)
            } catch {
                self.model.refresh()
                self.presentError(title: "Couldn’t Duplicate", message: error.localizedDescription)
            }
        }
    }

    func moveSelectionToTrash() {
        let items = model.selectedItems
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        // A search can select both a folder and an item inside it. Trash only
        // the outer folder so the inner item does not fail with “not found”.
        let urls = TransferService.normalizedTopLevelSources(items.map(\.url))
        Task { [weak self] in
            guard let self else { return }
            let failures = await Task.detached(priority: .userInitiated) { () -> [String] in
                var failures: [String] = []
                for url in urls {
                    do {
                        _ = try LocalFileSystem.moveToTrash(at: url)
                    } catch {
                        failures.append("“\(url.lastPathComponent)”: \(error.localizedDescription)")
                    }
                }
                return failures
            }.value
            self.model.refresh()
            if !failures.isEmpty {
                self.presentError(title: "Some Items Were Not Moved to Trash", message: failures.joined(separator: "\n"))
            }
        }
    }

    func copySelectedPaths() {
        copyPaths(useWindowsStyle: context.settings.pathStyle == .windows)
    }

    func copySelectedPathsAsWindows() {
        copyPaths(useWindowsStyle: true)
    }

    private func copyPaths(useWindowsStyle: Bool) {
        let items = model.selectedItems
        let paths: [String]
        if useWindowsStyle {
            let table = driveTable()
            paths = items.map { WindowsPath.windowsPath(for: $0.url, drives: table) }
        } else {
            paths = items.map(\.url.path)
        }
        guard !paths.isEmpty else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    func revealSelectionInFinder() {
        let urls = model.selectedItems.map(\.url)
        guard !urls.isEmpty else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func showEnclosingFolderOfSelection() {
        guard let item = model.selectedItems.first else {
            NSSound.beep()
            return
        }
        model.revealInFolder(item.parentURL, selecting: item.id)
    }

    func showInfoForSelection() {
        let selected = model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .informational
        var lines: [String] = []

        if selected.count == 1 {
            let item = selected[0]
            alert.messageText = item.name
            lines.append("Kind: \(item.kind)")
            if item.isDirectory && !item.isPackage {
                lines.append("Size: —")
            } else {
                lines.append("Size: \(DisplayFormat.bytes(item.size))")
            }
            lines.append("Where: \(item.parentURL.path)")
            lines.append("Modified: \(DisplayFormat.preciseDate(item.modificationDate))")
            lines.append("Created: \(DisplayFormat.preciseDate(item.creationDate))")
            if !item.isWritable { lines.append("Access: Read-only") }
            if !item.tags.isEmpty { lines.append("Tags: \(item.tags.joined(separator: ", "))") }
            if item.isSymbolicLink { lines.append("This item is a symbolic link.") }
        } else {
            alert.messageText = "\(selected.count) Items Selected"
            let fileSizes = selected.compactMap(\.size)
            if fileSizes.count == selected.count {
                let total = fileSizes.reduce(Int64(0), +)
                lines.append("Total Size: \(DisplayFormat.bytes(total))")
            }
            lines.append("Items: \(selected.prefix(6).map(\.name).joined(separator: ", "))\(selected.count > 6 ? ", …" : "")")
        }
        if let free = LocalFileSystem.freeSpace(at: model.currentURL) {
            lines.append("Available Space: \(DisplayFormat.bytes(free))")
        }
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Path")

        let responseHandler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .alertSecondButtonReturn {
                self?.copySelectedPaths()
            }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: responseHandler)
        } else {
            responseHandler(alert.runModal())
        }
    }

    // MARK: Quick Look

    private var quickLookSelectedItems: [FileItem] {
        model.selectedItems
    }

    func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            if let source = panel.dataSource as? FilePaneViewController, source === self {
                panel.orderOut(nil)
                return
            }
        }
        let selected = model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    private func refreshQuickLookIfOwned() {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible,
              let source = panel.dataSource as? FilePaneViewController, source === self else { return }
        if model.selectedItems.isEmpty {
            panel.orderOut(nil)
            return
        }
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
    }

    private func stopQuickLookIfOwned() {
        guard let panel = QLPreviewPanel.shared(),
              let source = panel.dataSource as? FilePaneViewController, source === self else { return }
        panel.orderOut(nil)
        panel.dataSource = nil
        panel.delegate = nil
    }

    // MARK: Dialogs

    private func promptForText(title: String, message: String, defaultValue: String, confirmTitle: String) async -> String? {
        guard let window = view.window else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = "Name"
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

    func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = view.window {
            if window.attachedSheet != nil {
                alert.runModal()
            } else {
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        } else {
            alert.runModal()
        }
    }

    // MARK: Menu helpers

    private func makeMenuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: "")
    }
}

// MARK: - Table data source and delegate

extension FilePaneViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        model.items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard model.items.indices.contains(row), let tableColumn else { return nil }
        let item = model.items[row]

        switch tableColumn.identifier {
        case ColumnID.name:
            let cell = (tableView.makeView(withIdentifier: NameCellView.identifier, owner: self) as? NameCellView)
                ?? NameCellView(frame: .zero)
            cell.configure(item: item, iconImage: context.thumbnails.icon(for: item))
            if model.isRecursiveSearch, let relative = DisplayFormat.relativeParent(of: item.url, under: model.currentURL) {
                cell.title.toolTip = "\(relative) › \(item.name)"
            } else {
                cell.title.toolTip = item.url.path
            }
            return cell

        case ColumnID.date:
            let cell = textCell(tableView, identifier: NSUserInterfaceItemIdentifier("Aster.DateCell"), alignment: .left)
            cell.configure(DisplayFormat.date(item.modificationDate))
            return cell

        case ColumnID.size:
            let cell = textCell(tableView, identifier: NSUserInterfaceItemIdentifier("Aster.SizeCell"), alignment: .right)
            let sizeText = (item.isDirectory && !item.isPackage) ? "—" : DisplayFormat.bytes(item.size)
            cell.configure(sizeText)
            return cell

        case ColumnID.kind:
            let cell = textCell(tableView, identifier: NSUserInterfaceItemIdentifier("Aster.KindCell"), alignment: .left)
            cell.configure(item.kind)
            return cell

        default:
            return nil
        }
    }

    private func textCell(_ tableView: NSTableView, identifier: NSUserInterfaceItemIdentifier, alignment: NSTextAlignment) -> TextCellView {
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? TextCellView {
            return reused
        }
        let cell = TextCellView(alignment: alignment)
        cell.identifier = identifier
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        syncSelectionFromTable()
        onActivate?()
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key,
              let field = SortField(rawValue: key) else { return }
        var order = model.sortOrder
        order.field = field
        order.ascending = descriptor.ascending
        if order != model.sortOrder {
            model.sortOrder = order
        }
        updateHeaderSortIndicator()
    }
}

// MARK: - Collection data source and delegate

extension FilePaneViewController: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        model.items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: FileCollectionViewItem.identifier, for: indexPath)
        guard let cell = item as? FileCollectionViewItem else { return item }
        if model.items.indices.contains(indexPath.item) {
            cell.configure(item: model.items[indexPath.item], thumbnailService: context.thumbnails)
        }
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard !isSyncingSelection else { return }
        syncSelectionFromCollection()
        onActivate?()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        guard !isSyncingSelection else { return }
        syncSelectionFromCollection()
    }
}

// MARK: - Inline rename delegate

extension FilePaneViewController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ notification: Notification) {
        // Leaving the Windows-style path field without pressing Return
        // restores the current folder path.
        if let field = notification.object as? NSTextField, field === windowsPathField {
            updatePathBar()
            return
        }
        guard let field = notification.object as? NSTextField, let editingID = editingItemID else { return }
        let rawMovement = (notification.userInfo?["NSTextMovement"] as? Int) ?? NSTextMovement.other.rawValue
        let movement = NSTextMovement(rawValue: rawMovement)
        let newName = field.stringValue
        finishInlineEditing()
        // Clicking another control also ends editing; do not steal its focus.
        if movement != .other {
            focusFileViewAfterNavigation()
        }
        if movement == .cancel { return }
        guard let item = model.items.first(where: { $0.id == editingID }) else { return }
        commitRename(item: item, newName: newName)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === windowsPathField else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitWindowsPathInput(textView.string)
            return true
        }
        return false
    }
}

// MARK: - Context menu

extension FilePaneViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard menu === contextMenu else { return }

        menu.addItem(makeMenuItem("Open", #selector(WorkspaceWindowController.openSelection(_:))))
        menu.addItem(makeMenuItem("Quick Look", #selector(WorkspaceWindowController.quickLookSelection(_:))))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Copy to Other Pane", #selector(WorkspaceWindowController.copyToOtherPane(_:))))
        menu.addItem(makeMenuItem("Move to Other Pane", #selector(WorkspaceWindowController.moveToOtherPane(_:))))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Copy", #selector(WorkspaceWindowController.copy(_:))))
        menu.addItem(makeMenuItem("Rename…", #selector(WorkspaceWindowController.renameSelection(_:))))
        menu.addItem(makeMenuItem("Duplicate", #selector(WorkspaceWindowController.duplicateSelection(_:))))
        menu.addItem(makeMenuItem("Move to Trash", #selector(WorkspaceWindowController.moveSelectionToTrash(_:))))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Get Info", #selector(WorkspaceWindowController.getInfo(_:))))
        menu.addItem(makeMenuItem("Copy Path", #selector(WorkspaceWindowController.copySelectedPaths(_:))))
        menu.addItem(makeMenuItem("Copy Windows Path", #selector(WorkspaceWindowController.copyWindowsPath(_:))))
        menu.addItem(makeMenuItem("Show Enclosing Folder", #selector(WorkspaceWindowController.showEnclosingFolder(_:))))
        menu.addItem(makeMenuItem("Reveal in Finder", #selector(WorkspaceWindowController.revealInFinder(_:))))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("New Folder", #selector(WorkspaceWindowController.newFolder(_:))))
    }
}

// MARK: - Quick Look

extension FilePaneViewController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookSelectedItems.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let items = quickLookSelectedItems
        guard items.indices.contains(index) else { return nil }
        return items[index].url as NSURL
    }
}
