import AppKit
import Combine
import Foundation
import Quartz
import UniformTypeIdentifiers
import AsterCore

/// One browser pane: header, list/icon/column/gallery content, drag and drop,
/// inline rename, context menus, quick look, status bar and a calm empty state.
@MainActor
final class FilePaneViewController: NSViewController, NSMenuItemValidation, NSTextFieldDelegate {
    let model: PaneModel
    let context: AppContext
    let paneTitle: String

    var onActivate: (() -> Void)?
    var onSelectionChanged: (([FileItem]) -> Void)?
    var onPathChanged: ((URL) -> Void)?
    var onVirtualTitleChanged: ((String?) -> Void)?
    var onRequestClearSearch: (() -> Void)?
    var onRequestEjectVolume: ((VolumeItem) -> Void)?

    var isActivePane = false {
        didSet { updateActiveAppearance() }
    }

    private let rootView = PaneRootView(frame: .zero)
    private let activeBar = NSView()
    private let headerView = NSView()
    private let paneTitleLabel = NSTextField(labelWithString: "")
    private let searchSummaryLabel = NSTextField(labelWithString: "")
    private let scopePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let loadingIndicator = NSProgressIndicator()
    private let ejectButton = NSButton()
    private let ejectSpinner = NSProgressIndicator()
    private let transferIndicator = NSProgressIndicator()
    private let cancelTransferButton = NSButton()
    private let contentView = NSView()
    private let listScroll = NSScrollView()
    private let listTable = PaneTableView()
    private let nameColumn: NSTableColumn = {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Name"
        column.width = 200
        column.minWidth = 60
        column.maxWidth = 2000
        column.resizingMask = []
        return column
    }()
    private let dateColumn: NSTableColumn = {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        column.title = "Date Modified"
        column.width = 142
        column.minWidth = 120
        column.resizingMask = []
        return column
    }()
    private let sizeColumn: NSTableColumn = {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        column.title = "Size"
        column.width = 68
        column.minWidth = 56
        column.resizingMask = []
        return column
    }()
    private let kindColumn: NSTableColumn = {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("kind"))
        column.title = "Kind"
        column.width = 78
        column.minWidth = 64
        column.resizingMask = []
        return column
    }()
    private let iconScroll = NSScrollView()
    private let iconCollection = FileCollectionView()
    private var iconViewConfigured = false
    private var columnBrowserBuilt = false
    private var galleryViewBuilt = false
    private lazy var columnBrowser: ColumnBrowserView = {
        let browser = ColumnBrowserView()
        browser.translatesAutoresizingMaskIntoConstraints = false
        browser.setAccessibilityLabel("\(paneTitle) columns")
        browser.onInteract = { [weak self] in self?.activate() }
        browser.onSelectItems = { [weak self] items in
            guard let self else { return }
            self.activate()
            self.model.selectedIDs = Set(items.map(\.id))
        }
        browser.onOpenItem = { [weak self] item in
            self?.activate()
            self?.open(item)
        }
        browser.onNavigateToFolder = { [weak self] url in
            self?.activate()
            self?.model.navigate(to: url)
            self?.focusFileViewAfterNavigation()
        }
        browser.onContextMenu = { [weak self] item, event in
            guard let self else { return nil }
            self.activate()
            if let item, self.model.index(for: item.id) != nil, !self.model.selectedIDs.contains(item.id) {
                self.model.selectedIDs = [item.id]
            }
            return self.contextMenu(for: item, event: event)
        }
        browser.onDeleteKey = { [weak self] in self?.moveSelectionToTrash() }
        browser.onRenameKey = { [weak self] in self?.beginRenameSelection() }
        browser.onQuickLookKey = { [weak self] in self?.toggleQuickLook() }
        browser.conversionModifierMatches = { [weak self] event in
            self?.auditGestureModifierMatches(event.modifierFlags) ?? false
        }
        browser.onConversionMouseDown = { [weak self] event, items in
            self?.handleColumnConversionMouseDown(event, items: items) ?? false
        }
        browser.onConversionMouseDragged = { [weak self] event in
            self?.handleConversionDrag(event) ?? false
        }
        browser.onConversionMouseUp = { [weak self] event in
            self?.handleConversionEnd(event) ?? false
        }
        browser.onDropEnter = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        browser.onDropUpdate = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        browser.onDropExit = { [weak self] in self?.clearPaneDropFeedback() }
        browser.onDropPrepare = { [weak self] info in self?.preparePaneDrag(info) ?? false }
        browser.onDropPerform = { [weak self] info in self?.performPaneDrag(info) ?? false }
        browser.onDropConclude = { [weak self] in self?.clearPaneDropFeedback() }
        contentView.addSubview(browser)
        pin(browser)
        return browser
    }()
    private lazy var galleryView: GalleryView = {
        let gallery = GalleryView(thumbnails: context.thumbnails)
        gallery.translatesAutoresizingMaskIntoConstraints = false
        gallery.setAccessibilityLabel("\(paneTitle) gallery")
        gallery.onInteract = { [weak self] in self?.activate() }
        gallery.onSelectItems = { [weak self] items in
            guard let self else { return }
            self.activate()
            self.model.selectedIDs = Set(items.map(\.id))
        }
        gallery.onOpenItem = { [weak self] item in
            self?.activate()
            self?.open(item)
        }
        gallery.onContextMenu = { [weak self] item, event in
            self?.activate()
            return self?.contextMenu(for: item, event: event)
        }
        gallery.onDeleteKey = { [weak self] in self?.moveSelectionToTrash() }
        gallery.onRenameKey = { [weak self] in self?.beginRenameSelection() }
        gallery.onQuickLookKey = { [weak self] in self?.toggleQuickLook() }
        gallery.conversionModifierMatches = { [weak self] event in
            self?.auditGestureModifierMatches(event.modifierFlags) ?? false
        }
        gallery.onConversionMouseDown = { [weak self] event, pressed, selected in
            self?.handleGalleryConversionMouseDown(event, pressed: pressed, selected: selected) ?? false
        }
        gallery.onConversionMouseDragged = { [weak self] event in
            self?.handleConversionDrag(event) ?? false
        }
        gallery.onConversionMouseUp = { [weak self] event in
            self?.handleConversionEnd(event) ?? false
        }
        gallery.onDropEnter = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        gallery.onDropUpdate = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        gallery.onDropExit = { [weak self] in self?.clearPaneDropFeedback() }
        gallery.onDropPrepare = { [weak self] info in self?.preparePaneDrag(info) ?? false }
        gallery.onDropPerform = { [weak self] info in self?.performPaneDrag(info) ?? false }
        gallery.onDropConclude = { [weak self] in self?.clearPaneDropFeedback() }
        contentView.addSubview(gallery)
        pin(gallery)
        return gallery
    }()
    private let overlayView = PaneEmptyStateView()
    private let dropOverlay = PaneDropOverlayView()
    private let renameField = NSTextField()
    private let statusBar = NSView()
    private let statusSeparator = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var headerGlass: GlassBackground?
    private var statusGlass: NSView?

    // Header layout constraints are swapped when the pane is narrow.
    private var rightLeadingToTitle: NSLayoutConstraint!
    private var rightLeadingToHeader: NSLayoutConstraint!
    private var headerScopeIsRequested = false
    private var lastHeaderWidth: CGFloat = 0

    // Custom icon drag state.
    private var iconPressedItemID: FileItem.ID?
    private var iconMouseDownPoint: NSPoint?
    private var iconAnchorID: FileItem.ID?
    private var iconPendingCollapseID: FileItem.ID?
    private var iconDragStarted = false
    private var iconDragActive = false
    private var conversionPendingCollapseID: FileItem.ID?

    private var cancellables = Set<AnyCancellable>()
    private var isSyncingSelection = false
    private var iconThumbnails: [String: NSImage] = [:]
    private var thumbnailRequests = Set<String>()
    private var pendingRenameID: String?
    private var renamingItem: FileItem?
    private var isFinishingRename = false
    private var freeSpacePath = ""
    private var freeSpaceText = ""
    private var freeSpaceTask: Task<Void, Never>?
    private var freeSpaceRequestID = 0
    private var lastLoadState: PaneLoadState = .idle

    // What the visible views currently contain. This lets small folder changes
    // apply as insert/remove diffs instead of reloading every row.
    private var renderedItems: [FileItem] = []
    private var renderedMode: PaneViewMode?
    private var renderedLocationKey = ""
    // What the (possibly hidden) list table currently holds. Switching view
    // modes reuses those rows when the folder and items did not change.
    private var renderedListRevision = -1
    private var renderedListLocationKey = ""

    private struct RefreshFlags: OptionSet {
        let rawValue: Int
        static let items = RefreshFlags(rawValue: 1 << 0)
        static let state = RefreshFlags(rawValue: 1 << 1)
        static let selection = RefreshFlags(rawValue: 1 << 2)
        static let viewMode = RefreshFlags(rawValue: 1 << 3)
        static let status = RefreshFlags(rawValue: 1 << 4)
        static let location = RefreshFlags(rawValue: 1 << 5)
        static let search = RefreshFlags(rawValue: 1 << 6)
        static let transfer = RefreshFlags(rawValue: 1 << 7)
    }
    private var pendingRefresh: RefreshFlags = []
    private var refreshScheduled = false
    private var collectionFrameScheduled = false
    private var lastListLayoutWidth: CGFloat = 0
    private var infoControllers: [InfoPanelController] = []

    // Drag and drop state
    private var dropStatusText: String?
    private var springTask: Task<Void, Never>?
    private var springTargetPath: String?

    init(model: PaneModel, context: AppContext, title: String) {
        self.model = model
        self.context = context
        self.paneTitle = title
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view = rootView
        buildInterface()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        bindModel()
        updateVisibleView(reload: true)
        refreshVolumeControls()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let phase = PerformanceProbe.shared.beginPhase("PaneLayout", detail: "pane")
        defer { PerformanceProbe.shared.endPhase(phase) }
        if fitListColumns() {
            scheduleListColumnFit()
        }
        if model.viewMode == .icons {
            ensureIconView()
            updateCollectionFrame()
        }
        if abs(view.bounds.width - lastHeaderWidth) > 0.5 {
            lastHeaderWidth = view.bounds.width
            updateHeaderVisibility()
        }
    }

    private var listFitScheduled = false

    /// Re-fits after AppKit finishes updating scroller reservation so the last
    /// column never remains a few points wider than the clip view.
    private func scheduleListColumnFit() {
        guard !listFitScheduled else { return }
        listFitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.listFitScheduled = false
            self.fitListColumns()
        }
    }

    /// Fits list columns to the pane. Low-value columns yield as the pane gets
    /// narrower and Name always uses the remaining width, so there is no
    /// horizontal scrolling or spill outside the pane.
    @discardableResult
    private func fitListColumns() -> Bool {
        let available = listScroll.contentSize.width
        guard available > 1 else { return false }
        let changed = abs(available - lastListLayoutWidth) > 0.5
        lastListLayoutWidth = available
        let phase = PerformanceProbe.shared.beginPhase("ListColumnFit", detail: "\(listTable.numberOfRows) rows")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let visibility = LayoutMath.listColumns(availableWidth: Double(available))
        var desired: [NSTableColumn] = [nameColumn]
        if visibility.showsDate { desired.append(dateColumn) }
        if visibility.showsSize { desired.append(sizeColumn) }
        if visibility.showsKind { desired.append(kindColumn) }
        let currentIDs = listTable.tableColumns.map(\.identifier)
        let desiredIDs = desired.map(\.identifier)
        var layoutChanged = changed
        if currentIDs != desiredIDs {
            for column in listTable.tableColumns {
                listTable.removeTableColumn(column)
            }
            desired.forEach { listTable.addTableColumn($0) }
            layoutChanged = true
        }
        if dateColumn.width != 142 { dateColumn.width = 142 }
        if sizeColumn.width != 68 { sizeColumn.width = 68 }
        if kindColumn.width != 78 { kindColumn.width = 78 }
        let fixedWidth = desired.dropFirst().reduce(CGFloat(0)) { $0 + $1.width }
        let target = max(nameColumn.minWidth, available - fixedWidth)
        if abs(nameColumn.width - target) > 0.5 {
            nameColumn.width = target
            layoutChanged = true
        }
        let totalWidth = target + fixedWidth
        let before = listTable.frame.width
        if abs(before - totalWidth) > 0.5 {
            var frame = listTable.frame
            frame.size.width = totalWidth
            listTable.frame = frame
        }
        return layoutChanged
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopQuickLookIfOwned()
    }

    // MARK: Interface

    private func buildInterface() {
        let phase = PerformanceProbe.shared.beginPhase("PaneBuild", detail: paneTitle)
        defer { PerformanceProbe.shared.endPhase(phase) }
        activeBar.translatesAutoresizingMaskIntoConstraints = false
        activeBar.wantsLayer = true
        activeBar.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        activeBar.isHidden = !isActivePane
        rootView.addSubview(activeBar)

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerGlass = GlassBackground(
            host: headerView,
            cornerRadius: 15,
            insets: NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        )

        paneTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        paneTitleLabel.stringValue = paneTitle
        paneTitleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        paneTitleLabel.textColor = .secondaryLabelColor
        paneTitleLabel.lineBreakMode = .byTruncatingTail
        paneTitleLabel.maximumNumberOfLines = 1
        paneTitleLabel.cell?.usesSingleLineMode = true
        paneTitleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        paneTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerView.addSubview(paneTitleLabel)

        searchSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        searchSummaryLabel.font = .systemFont(ofSize: 11)
        searchSummaryLabel.textColor = .secondaryLabelColor
        searchSummaryLabel.lineBreakMode = .byTruncatingTail
        searchSummaryLabel.isHidden = true
        searchSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchSummaryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        loadingIndicator.isHidden = true

        transferIndicator.translatesAutoresizingMaskIntoConstraints = false
        transferIndicator.style = .bar
        transferIndicator.controlSize = .small
        transferIndicator.isIndeterminate = false
        transferIndicator.minValue = 0
        transferIndicator.maxValue = 100
        transferIndicator.isHidden = true
        transferIndicator.setContentHuggingPriority(.required, for: .horizontal)

        scopePopup.translatesAutoresizingMaskIntoConstraints = false
        scopePopup.controlSize = .small
        scopePopup.font = .systemFont(ofSize: 11)
        scopePopup.bezelStyle = .rounded
        scopePopup.addItems(withTitles: ["Folder", "Subfolders", "This Mac"])
        scopePopup.selectItem(at: 0)
        scopePopup.target = self
        scopePopup.action = #selector(scopeControlChanged(_:))
        scopePopup.toolTip = "Choose where to search: this folder, its subfolders, or this Mac"
        scopePopup.isHidden = true
        scopePopup.setAccessibilityLabel("Search Scope")
        scopePopup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        scopePopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        scopePopup.widthAnchor.constraint(equalToConstant: 104).isActive = true

        ejectButton.translatesAutoresizingMaskIntoConstraints = false
        ejectButton.isBordered = false
        ejectButton.setButtonType(.momentaryChange)
        ejectButton.imagePosition = .imageOnly
        ejectButton.target = self
        ejectButton.action = #selector(ejectButtonPressed)
        let ejectConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ejectButton.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: "Eject")?
            .withSymbolConfiguration(ejectConfig)
        ejectButton.contentTintColor = .secondaryLabelColor
        ejectButton.toolTip = "Eject"
        ejectButton.setAccessibilityLabel("Eject volume")
        ejectButton.isHidden = true

        ejectSpinner.translatesAutoresizingMaskIntoConstraints = false
        ejectSpinner.style = .spinning
        ejectSpinner.controlSize = .small
        ejectSpinner.isDisplayedWhenStopped = false
        ejectSpinner.isHidden = true

        let rightStack = NSStackView(views: [ejectButton, ejectSpinner, loadingIndicator, searchSummaryLabel, scopePopup])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 6
        rightStack.detachesHiddenViews = true
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.setHuggingPriority(.defaultLow, for: .horizontal)
        headerView.addSubview(rightStack)

        rightLeadingToTitle = rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: paneTitleLabel.trailingAnchor, constant: 6)
        rightLeadingToHeader = rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: headerView.leadingAnchor, constant: 8)
        NSLayoutConstraint.activate([
            paneTitleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            paneTitleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            rightStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            rightLeadingToTitle,
            loadingIndicator.widthAnchor.constraint(equalToConstant: 14),
            loadingIndicator.heightAnchor.constraint(equalToConstant: 14),
            ejectButton.widthAnchor.constraint(equalToConstant: 20),
            ejectButton.heightAnchor.constraint(equalToConstant: 20),
            ejectSpinner.widthAnchor.constraint(equalToConstant: 14),
            ejectSpinner.heightAnchor.constraint(equalToConstant: 14)
        ])
        rootView.addSubview(headerView)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(contentView)

        buildListScroll()

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.onAction = { [weak self] in self?.overlayActionTriggered() }
        contentView.addSubview(overlayView)
        NSLayoutConstraint.activate([
            overlayView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: contentView.topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        dropOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dropOverlay)
        pin(dropOverlay)

        buildStatusBar()

        renameField.translatesAutoresizingMaskIntoConstraints = true
        renameField.isBordered = true
        renameField.bezelStyle = .roundedBezel
        renameField.font = .systemFont(ofSize: 13)
        renameField.drawsBackground = true
        renameField.backgroundColor = .textBackgroundColor
        renameField.delegate = self
        renameField.isHidden = true
        rootView.addSubview(renameField)

        NSLayoutConstraint.activate([
            activeBar.topAnchor.constraint(equalTo: rootView.topAnchor),
            activeBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            activeBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            activeBar.heightAnchor.constraint(equalToConstant: 3),

            headerView.topAnchor.constraint(equalTo: activeBar.bottomAnchor),
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 36),

            contentView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 28),

            statusSeparator.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            statusSeparator.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            statusSeparator.topAnchor.constraint(equalTo: statusBar.topAnchor),
            statusSeparator.heightAnchor.constraint(equalToConstant: 1)
        ])

        rootView.onMouseDown = { [weak self] in self?.activate() }
        rootView.onDropEnter = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        rootView.onDropUpdate = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        rootView.onDropExit = { [weak self] in self?.clearPaneDropFeedback() }
        rootView.onDropPrepare = { [weak self] info in self?.preparePaneDrag(info) ?? false }
        rootView.onDropPerform = { [weak self] info in self?.performPaneDrag(info) ?? false }
        rootView.onDropConclude = { [weak self] in self?.clearPaneDropFeedback() }
    }

    private func buildListScroll() {
        listTable.translatesAutoresizingMaskIntoConstraints = false
        listTable.dataSource = self
        listTable.delegate = self
        listTable.allowsMultipleSelection = true
        listTable.allowsColumnReordering = false
        listTable.allowsColumnResizing = false
        listTable.style = .plain
        listTable.rowHeight = 28
        listTable.intercellSpacing = NSSize(width: 0, height: 2)
        listTable.gridStyleMask = []
        listTable.usesAlternatingRowBackgroundColors = false
        listTable.backgroundColor = .clear
        listTable.selectionHighlightStyle = .regular
        listTable.columnAutoresizingStyle = .noColumnAutoresizing
        listTable.headerView = NSTableHeaderView()
        listTable.registerForDraggedTypes(DraggedFileURLs.registeredTypes)
        listTable.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        listTable.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        listTable.setAccessibilityLabel("\(paneTitle) list")
        listTable.target = self
        listTable.doubleAction = #selector(tableDoubleClicked(_:))

        // Tags appear as coloured dots inside the name cell; a separate Tags
        // column would push Size and Kind out of the pane in a two-pane layout.
        [nameColumn, dateColumn, sizeColumn, kindColumn].forEach { listTable.addTableColumn($0) }

        listTable.onDropEnter = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        listTable.onDropUpdate = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        listTable.onDropExit = { [weak self] in self?.clearPaneDropFeedback() }
        listTable.onDropPrepare = { [weak self] info in self?.preparePaneDrag(info) ?? false }
        listTable.onDropPerform = { [weak self] info in self?.performPaneDrag(info) ?? false }
        listTable.onDropConclude = { [weak self] in self?.clearPaneDropFeedback() }

        listTable.onDeleteKey = { [weak self] in self?.moveSelectionToTrash() }
        listTable.onRenameKey = { [weak self] in self?.beginRenameSelection() }
        listTable.onQuickLookKey = { [weak self] in self?.toggleQuickLook() }
        listTable.onEscapeKey = { [weak self] in self?.deselectAll() }
        listTable.onMouseDown = { [weak self] in self?.activate() }
        listTable.onConversionMouseDown = { [weak self] event in
            self?.handleListConversionMouseDown(event) ?? false
        }
        listTable.onConversionMouseDragged = { [weak self] event in
            self?.handleConversionDrag(event) ?? false
        }
        listTable.onConversionMouseUp = { [weak self] event in
            self?.handleConversionEnd(event) ?? false
        }
        listTable.onMenu = { [weak self] event in
            guard let self else { return nil }
            let point = self.listTable.convert(event.locationInWindow, from: nil)
            let row = self.listTable.row(at: point)
            if row >= 0, row < self.model.items.count {
                let item = self.model.items[row]
                if !self.model.selectedIDs.contains(item.id) {
                    self.model.selectedIDs = [item.id]
                }
                return self.contextMenu(for: item, event: event)
            }
            return self.contextMenu(for: nil, event: event)
        }

        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.hasVerticalScroller = true
        listScroll.hasHorizontalScroller = false
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder
        listScroll.documentView = listTable
        contentView.addSubview(listScroll)
        pin(listScroll)
    }

    private func ensureIconView() {
        guard !iconViewConfigured else { return }
        iconViewConfigured = true
        let phase = PerformanceProbe.shared.beginPhase("PaneIconViewBuild", detail: paneTitle)
        defer { PerformanceProbe.shared.endPhase(phase) }
        iconScroll.scrollerStyle = .overlay
        let layout = AdaptiveIconFlowLayout()
        layout.applyMetrics(forWidth: 300, height: 300)

        iconCollection.collectionViewLayout = layout
        iconCollection.dataSource = self
        iconCollection.delegate = self
        iconCollection.isSelectable = true
        iconCollection.allowsMultipleSelection = true
        iconCollection.allowsEmptySelection = true
        iconCollection.backgroundColors = [.clear]
        iconCollection.register(FileCollectionViewItem.self, forItemWithIdentifier: FileCollectionViewItem.identifier)
        iconCollection.registerForDraggedTypes(DraggedFileURLs.registeredTypes)
        iconCollection.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        iconCollection.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        iconCollection.setAccessibilityLabel("\(paneTitle) icons")
        iconCollection.frame = NSRect(x: 0, y: 0, width: 300, height: 300)

        iconCollection.onDropEnter = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        iconCollection.onDropUpdate = { [weak self] info in self?.validatePaneDrag(info) ?? [] }
        iconCollection.onDropExit = { [weak self] in self?.clearPaneDropFeedback() }
        iconCollection.onDropPrepare = { [weak self] info in self?.preparePaneDrag(info) ?? false }
        iconCollection.onDropPerform = { [weak self] info in self?.performPaneDrag(info) ?? false }
        iconCollection.onDropConclude = { [weak self] in self?.clearPaneDropFeedback() }

        iconCollection.onDeleteKey = { [weak self] in self?.moveSelectionToTrash() }
        iconCollection.onRenameKey = { [weak self] in self?.beginRenameSelection() }
        iconCollection.onQuickLookKey = { [weak self] in self?.toggleQuickLook() }
        iconCollection.onMouseDown = { [weak self] in self?.activate() }
        iconCollection.onDoubleClickAtIndexPath = { [weak self] indexPath in
            guard let self, indexPath.item < self.model.items.count else { return }
            self.open(self.model.items[indexPath.item])
        }
        iconCollection.onMenu = { [weak self] event in
            guard let self else { return nil }
            let point = self.iconCollection.convert(event.locationInWindow, from: nil)
            if let indexPath = self.iconCollection.indexPathForItem(at: point), indexPath.item < self.model.items.count {
                let item = self.model.items[indexPath.item]
                if !self.model.selectedIDs.contains(item.id) {
                    self.model.selectedIDs = [item.id]
                }
                return self.contextMenu(for: item, event: event)
            }
            return self.contextMenu(for: nil, event: event)
        }

        iconScroll.translatesAutoresizingMaskIntoConstraints = false
        iconScroll.hasVerticalScroller = true
        iconScroll.hasHorizontalScroller = false
        iconScroll.autohidesScrollers = true
        iconScroll.drawsBackground = false
        iconScroll.borderType = .noBorder
        iconScroll.documentView = iconCollection
        contentView.addSubview(iconScroll, positioned: .below, relativeTo: overlayView)
        pin(iconScroll)
    }

    private func buildStatusBar() {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusGlass = GlassSurface.install(
            in: statusBar,
            cornerRadius: 12,
            insets: NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        )

        statusSeparator.translatesAutoresizingMaskIntoConstraints = false
        statusSeparator.wantsLayer = true
        statusSeparator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        statusSeparator.isHidden = statusGlass != nil

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setAccessibilityLabel("\(paneTitle) status")

        transferIndicator.translatesAutoresizingMaskIntoConstraints = false
        transferIndicator.style = .bar
        transferIndicator.controlSize = .small
        transferIndicator.isIndeterminate = false
        transferIndicator.minValue = 0
        transferIndicator.maxValue = 100
        transferIndicator.isHidden = true
        transferIndicator.widthAnchor.constraint(equalToConstant: 48).isActive = true
        transferIndicator.heightAnchor.constraint(equalToConstant: 6).isActive = true

        cancelTransferButton.translatesAutoresizingMaskIntoConstraints = false
        cancelTransferButton.title = "Cancel"
        cancelTransferButton.bezelStyle = .rounded
        cancelTransferButton.controlSize = .small
        cancelTransferButton.font = .systemFont(ofSize: 11)
        cancelTransferButton.target = self
        cancelTransferButton.action = #selector(cancelActiveTransfer(_:))
        cancelTransferButton.toolTip = "Stop the active transfer safely"
        cancelTransferButton.isHidden = true
        cancelTransferButton.setAccessibilityLabel("Cancel Transfer")

        let rightStack = NSStackView(views: [transferIndicator, cancelTransferButton])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 6
        rightStack.detachesHiddenViews = true
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(statusSeparator)
        statusBar.addSubview(statusLabel)
        statusBar.addSubview(rightStack)
        rootView.addSubview(statusBar)

        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -6),
            rightStack.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -8),
            rightStack.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])
    }

    @objc private func cancelActiveTransfer(_ sender: Any?) {
        guard let job = context.transfers.jobs.first(where: { $0.state.isActive }) else { return }
        context.transfers.cancelJob(job.id)
        updateTransferProgress()
        updateStatus()
    }

    private func pin(_ child: NSView) {
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            child.topAnchor.constraint(equalTo: contentView.topAnchor),
            child.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    // MARK: Model bindings

    private func bindModel() {
        model.$items
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.items) }
            .store(in: &cancellables)
        model.$state
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.state) }
            .store(in: &cancellables)
        model.$selectedIDs
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.selection) }
            .store(in: &cancellables)
        model.$viewMode
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.viewMode) }
            .store(in: &cancellables)
        model.$sortOrder
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.status) }
            .store(in: &cancellables)
        model.$currentURL
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.location) }
            .store(in: &cancellables)
        model.$filterText
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.search) }
            .store(in: &cancellables)
        model.$searchScope
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.search) }
            .store(in: &cancellables)
        model.$searchSummary
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.search) }
            .store(in: &cancellables)
        model.$isRecursiveSearch
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.search) }
            .store(in: &cancellables)
        model.$isSearching
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.search) }
            .store(in: &cancellables)
        model.$virtualTitle
            .dropFirst()
            .sink { [weak self] _ in self?.requestRefresh(.location) }
            .store(in: &cancellables)
        context.transfers.$jobs
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.requestRefresh(.transfer) }
            .store(in: &cancellables)
    }

    /// Coalesces the many @Published changes that happen in one turn of the
    /// run loop (navigate, load finish, selection sync) into a single UI pass.
    private func requestRefresh(_ flags: RefreshFlags) {
        pendingRefresh.formUnion(flags)
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushRefresh()
        }
    }

    private func flushRefresh() {
        refreshScheduled = false
        guard isViewLoaded else {
            pendingRefresh = []
            return
        }
        let flags = pendingRefresh
        pendingRefresh = []
        guard !flags.isEmpty else { return }
        if flags.contains(.location) {
            locationDidChange()
        }
        if flags.contains(.viewMode) {
            updateVisibleView(reload: true)
        } else {
            if flags.contains(.state) { stateDidChange() }
            if flags.contains(.search) { searchStateDidChange() }
            if flags.contains(.items) { reloadItemsUI() }
            if flags.contains(.selection) { selectionDidChange() }
            if flags.contains(.status) { updateStatus() }
        }
        if flags.contains(.transfer) {
            updateTransferProgress()
            updateStatus()
        }
    }

    // MARK: State updates

    private var currentLocationKey: String {
        if let virtual = model.virtualTitle { return "virtual:\(virtual)" }
        let url = model.loadedFolderURL ?? model.currentURL
        return "folder:\(url.standardizedFileURL.path)"
    }

    private func reloadItemsUI() {
        guard isViewLoaded else { return }
        let phase = PerformanceProbe.shared.beginPhase("ReloadItems", detail: "\(model.items.count) items \(model.viewMode.rawValue)")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let newLocationKey = currentLocationKey
        let locationChanged = renderedLocationKey != newLocationKey
        let modeChanged = renderedMode != model.viewMode
        let diff: ItemListDiff
        let metadataChanged: Bool
        if !locationChanged && !modeChanged {
            let oldIDs = renderedItems.map(\.id)
            let newIDs = model.items.map(\.id)
            diff = ItemListDiff.make(old: oldIDs, new: newIDs)
            metadataChanged = diff.isEmpty && renderedItems != model.items
        } else {
            diff = .unchanged
            metadataChanged = false
        }

        switch model.viewMode {
        case .list:
            let listStale = renderedListLocationKey != newLocationKey
                || renderedListRevision != model.itemsRevision
            if listStale {
                if modeChanged || locationChanged || diff.requiresReload || (diff.isEmpty && metadataChanged) {
                    let reloadToken = PerformanceProbe.shared.beginPhase("ReloadTable", detail: "\(model.items.count) rows")
                    listTable.reloadData()
                    PerformanceProbe.shared.endPhase(reloadToken)
                } else if diff.canApplyIncrementally {
                    let reloadToken = PerformanceProbe.shared.beginPhase("ReloadTable", detail: "incremental")
                    listTable.beginUpdates()
                    if !diff.removedOldIndexes.isEmpty {
                        listTable.removeRows(at: IndexSet(diff.removedOldIndexes), withAnimation: [])
                    }
                    if !diff.insertedNewIndexes.isEmpty {
                        listTable.insertRows(at: IndexSet(diff.insertedNewIndexes), withAnimation: [])
                    }
                    listTable.endUpdates()
                    PerformanceProbe.shared.endPhase(reloadToken)
                }
            }
            fitListColumns()
            if locationChanged || renderedListLocationKey != newLocationKey {
                listScroll.contentView.scroll(to: .zero)
                listScroll.reflectScrolledClipView(listScroll.contentView)
            } else {
                scheduleListColumnFit()
            }
            renderedListRevision = model.itemsRevision
            renderedListLocationKey = newLocationKey
        case .icons:
            ensureIconView()
            if modeChanged || locationChanged || diff.requiresReload || (diff.isEmpty && metadataChanged) {
                iconCollection.reloadData()
            } else if diff.canApplyIncrementally {
                let removed = Set(diff.removedOldIndexes.map { IndexPath(item: $0, section: 0) })
                let inserted = Set(diff.insertedNewIndexes.map { IndexPath(item: $0, section: 0) })
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    self.iconCollection.performBatchUpdates({
                        if !removed.isEmpty { self.iconCollection.deleteItems(at: removed) }
                        if !inserted.isEmpty { self.iconCollection.insertItems(at: inserted) }
                    }, completionHandler: nil)
                }
            }
            if locationChanged {
                iconThumbnails.removeAll()
                thumbnailRequests.removeAll()
                iconScroll.contentView.scroll(to: .zero)
                iconScroll.reflectScrolledClipView(iconScroll.contentView)
            }
            updateCollectionFrameSoon()
            requestIconThumbnails()
        case .columns:
            columnBrowser.configure(currentURL: model.currentURL, items: model.items, selectedIDs: model.selectedIDs)
        case .gallery:
            galleryView.configure(currentURL: model.currentURL, items: model.items, selectedIDs: model.selectedIDs)
        }
        renderedItems = model.items
        renderedMode = model.viewMode
        renderedLocationKey = newLocationKey
        let auxToken = PerformanceProbe.shared.beginPhase("ReloadAux", detail: "\(model.items.count) items")
        syncSelectionToViews()
        updateOverlay()
        updateStatus()
        updateHeader()
        PerformanceProbe.shared.endPhase(auxToken)

        if let pending = pendingRenameID, model.items.contains(where: { $0.id == pending }) {
            pendingRenameID = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.items.contains(where: { $0.id == pending }) else { return }
                self.model.selectedIDs = [pending]
                self.syncSelectionToViews()
                self.beginRenameSelection()
            }
        }
    }

    private func updateVisibleView(reload: Bool) {
        guard isViewLoaded else { return }
        let phase = PerformanceProbe.shared.beginPhase("ViewModeSwitch", detail: model.viewMode.rawValue)
        defer { PerformanceProbe.shared.endPhase(phase) }
        if model.viewMode == .list { fitListColumns() }
        if model.viewMode == .icons { ensureIconView() }
        listScroll.isHidden = model.viewMode != .list
        if iconViewConfigured { iconScroll.isHidden = model.viewMode != .icons }
        if model.viewMode == .columns, !columnBrowserBuilt {
            columnBrowserBuilt = true
            _ = columnBrowser
        }
        if model.viewMode == .gallery, !galleryViewBuilt {
            galleryViewBuilt = true
            _ = galleryView
        }
        if columnBrowserBuilt { columnBrowser.isHidden = model.viewMode != .columns }
        if galleryViewBuilt {
            galleryView.isHidden = model.viewMode != .gallery
            if model.viewMode == .gallery {
                galleryView.needsLayout = true
            } else {
                galleryView.clearHiddenState()
            }
        }
        if reload {
            reloadItemsUI()
        } else {
            syncSelectionToViews()
        }
    }

    private func stateDidChange() {
        if lastLoadState != model.state, model.state == .loaded {
            freeSpacePath = ""
        }
        lastLoadState = model.state
        updateHeader()
        updateOverlay()
        updateStatus()
    }

    private func selectionDidChange() {
        let phase = PerformanceProbe.shared.beginPhase("SelectionChange", detail: "\(model.selectedIDs.count) selected")
        defer { PerformanceProbe.shared.endPhase(phase) }
        syncSelectionToViews()
        updateStatus()
        let selected = model.selectedItems
        onSelectionChanged?(selected)
        refreshQuickLookIfOwned()
        if renamingItem != nil, !selected.contains(where: { $0.id == renamingItem?.id }) {
            cancelRename()
        }
    }

    private func locationDidChange() {
        iconThumbnails.removeAll()
        thumbnailRequests.removeAll()
        freeSpacePath = ""
        freeSpaceText = ""
        freeSpaceTask?.cancel()
        freeSpaceTask = nil
        cancelRename()
        updateHeader()
        updateStatus()
        refreshVolumeControls()
        onPathChanged?(model.currentURL)
        onVirtualTitleChanged?(model.virtualTitle)
    }

    private func searchStateDidChange() {
        updateHeader()
        updateOverlay()
        updateStatus()
    }

    // MARK: Volume eject controls

    private func ejectableVolumeForPane() -> VolumeItem? {
        context.volumes.ejectableVolume(containing: model.currentURL)
    }

    func refreshVolumeControls() {
        guard isViewLoaded else { return }
        guard let volume = ejectableVolumeForPane() else {
            if !ejectButton.isHidden { ejectButton.isHidden = true }
            if !ejectSpinner.isHidden {
                ejectSpinner.stopAnimation(nil)
                ejectSpinner.isHidden = true
            }
            updateHeaderGlassVisibility()
            return
        }
        if context.volumes.isEjecting(volume) {
            if !ejectButton.isHidden { ejectButton.isHidden = true }
            if ejectSpinner.isHidden {
                ejectSpinner.isHidden = false
                ejectSpinner.startAnimation(nil)
            }
            ejectSpinner.toolTip = "Ejecting “\(volume.name)”…"
            ejectSpinner.setAccessibilityLabel("Ejecting \(volume.name)")
        } else {
            if !ejectSpinner.isHidden {
                ejectSpinner.stopAnimation(nil)
                ejectSpinner.isHidden = true
            }
            if ejectButton.isHidden { ejectButton.isHidden = false }
            ejectButton.toolTip = "Eject “\(volume.name)”"
            ejectButton.setAccessibilityLabel("Eject \(volume.name)")
        }
        updateHeaderGlassVisibility()
    }

    @objc private func ejectButtonPressed() {
        guard let volume = ejectableVolumeForPane() else { return }
        if let onRequestEjectVolume {
            onRequestEjectVolume(volume)
        } else {
            context.volumes.eject(volume)
        }
    }

    private func updateActiveAppearance() {
        activeBar.isHidden = !isActivePane
        paneTitleLabel.textColor = isActivePane ? .controlAccentColor : .secondaryLabelColor
        paneTitleLabel.font = .systemFont(ofSize: 12, weight: isActivePane ? .bold : .medium)
    }

    private func updateHeaderVisibility() {
        guard isViewLoaded else { return }
        let width = Double(view.bounds.width)
        let showTitle = LayoutMath.showsHeaderTitle(paneWidth: width)
        if paneTitleLabel.isHidden != !showTitle {
            paneTitleLabel.isHidden = !showTitle
            rightLeadingToTitle.isActive = showTitle
            rightLeadingToHeader.isActive = !showTitle
        }
        let showScope = headerScopeIsRequested && LayoutMath.showsSearchScope(paneWidth: width)
        if scopePopup.isHidden != !showScope {
            scopePopup.isHidden = !showScope
        }
        updateHeaderGlassVisibility()
    }

    private func updateHeaderGlassVisibility() {
        guard let headerGlass else { return }
        let hasContent = !paneTitleLabel.isHidden
            || !scopePopup.isHidden
            || !ejectButton.isHidden
            || !ejectSpinner.isHidden
            || !loadingIndicator.isHidden
            || !searchSummaryLabel.isHidden
        headerGlass.setVisible(hasContent)
    }

    private func updateHeader() {
        let phase = PerformanceProbe.shared.beginPhase("PaneHeader", detail: model.searchQuery)
        defer { PerformanceProbe.shared.endPhase(phase) }
        let scopeIndex = PaneSearchScope.allCases.firstIndex(of: model.searchScope) ?? 0
        if scopePopup.indexOfSelectedItem != scopeIndex {
            scopePopup.selectItem(at: scopeIndex)
        }
        scopePopup.isEnabled = !model.isVirtual
        headerScopeIsRequested = !model.searchQuery.isEmpty || model.isSearching || model.isRecursiveSearch

        let folderLoading = model.state == .loading
        let showSpinner = model.isSearching || folderLoading
        if showSpinner {
            if loadingIndicator.isHidden {
                loadingIndicator.isHidden = false
                loadingIndicator.startAnimation(nil)
            }
            loadingIndicator.toolTip = folderLoading ? "Loading folder…" : "Searching…"
        } else {
            if !loadingIndicator.isHidden {
                loadingIndicator.stopAnimation(nil)
                loadingIndicator.isHidden = true
            }
        }
        if model.isSearching {
            searchSummaryLabel.stringValue = model.searchSummary ?? "Searching…"
            searchSummaryLabel.isHidden = false
        } else {
            if model.isRecursiveSearch, let summary = model.searchSummary {
                searchSummaryLabel.stringValue = summary
                searchSummaryLabel.isHidden = false
            } else if !model.searchQuery.isEmpty {
                let count = model.items.count
                searchSummaryLabel.stringValue = "\(count) \(count == 1 ? "match" : "matches") for “\(model.searchQuery)”"
                searchSummaryLabel.isHidden = false
            } else {
                searchSummaryLabel.stringValue = ""
                searchSummaryLabel.isHidden = true
            }
        }
        updateHeaderVisibility()
    }

    private func updateTransferProgress() {
        guard let job = context.transfers.jobs.first(where: { $0.state.isActive }) else {
            transferIndicator.isHidden = true
            transferIndicator.doubleValue = 0
            cancelTransferButton.isHidden = true
            cancelTransferButton.isEnabled = true
            return
        }
        transferIndicator.isHidden = false
        cancelTransferButton.isHidden = false
        cancelTransferButton.isEnabled = !job.isStopping
        cancelTransferButton.title = job.isStopping ? "Stopping…" : "Cancel"
        cancelTransferButton.toolTip = "Stop \(job.title) safely"
        if job.state == .preparing || job.progress.totalBytes <= 0 {
            transferIndicator.isIndeterminate = true
            transferIndicator.startAnimation(nil)
        } else {
            transferIndicator.stopAnimation(nil)
            transferIndicator.isIndeterminate = false
            transferIndicator.doubleValue = (job.progress.fractionCompleted ?? 0) * 100
        }
        transferIndicator.toolTip = job.title
    }

    private func updateOverlay() {
        if case .failed(let message) = model.state {
            overlayView.show(
                symbol: "exclamationmark.triangle",
                title: "Can’t Open This Folder",
                subtitle: message,
                actionTitle: "Try Again",
                showsSpinner: false
            )
            overlayView.isHidden = false
            return
        }

        if model.state == .loading && model.items.isEmpty {
            overlayView.show(
                symbol: nil,
                title: "Loading…",
                subtitle: "",
                actionTitle: nil,
                showsSpinner: true
            )
            overlayView.isHidden = false
            return
        }

        if model.items.isEmpty {
            if model.isSearching {
                overlayView.show(
                    symbol: nil,
                    title: "Searching…",
                    subtitle: model.searchSummary ?? "Looking for matching items.",
                    actionTitle: nil,
                    showsSpinner: true
                )
                overlayView.isHidden = false
                return
            }
            if !model.searchQuery.isEmpty || model.isRecursiveSearch {
                let scopeText: String
                switch model.searchScope {
                case .folder: scopeText = "this folder"
                case .subfolders: scopeText = "this folder and its subfolders"
                case .thisMac: scopeText = "this Mac"
                }
                let title = model.isRecursiveSearch && model.searchSummary == "No matches" ? "No Matches" : "No Matches"
                overlayView.show(
                    symbol: "magnifyingglass",
                    title: title,
                    subtitle: "Nothing matches “\(model.searchQuery)” in \(scopeText).",
                    actionTitle: "Clear Search",
                    showsSpinner: false
                )
                overlayView.isHidden = false
                return
            }
            if let virtual = model.virtualTitle {
                if virtual == "Recents" {
                    overlayView.show(
                        symbol: "clock",
                        title: "No Recent Items",
                        subtitle: "Files and folders you open will appear here.",
                        actionTitle: nil,
                        showsSpinner: false
                    )
                } else {
                    overlayView.show(
                        symbol: "tag",
                        title: "No Tagged Items",
                        subtitle: "Assign the “\(virtual)” tag to files in Finder, and they will appear here.",
                        actionTitle: nil,
                        showsSpinner: false
                    )
                }
                overlayView.isHidden = false
                return
            }
            overlayView.show(
                symbol: "folder",
                title: "This Folder Is Empty",
                subtitle: "Drag files here, or create a new folder with ⇧⌘N.",
                actionTitle: "New Folder",
                showsSpinner: false
            )
            overlayView.isHidden = false
            return
        }

        overlayView.isHidden = true
    }

    private func overlayActionTriggered() {
        if case .failed = model.state {
            model.refresh()
            return
        }
        if !model.searchQuery.isEmpty || model.isRecursiveSearch {
            onRequestClearSearch?()
            return
        }
        if !model.isVirtual {
            newFolder()
        }
    }

    private func updateStatus() {
        let phase = PerformanceProbe.shared.beginPhase("PaneStatus", detail: "\(model.items.count) items")
        defer { PerformanceProbe.shared.endPhase(phase) }
        if let dropText = dropStatusText {
            statusLabel.stringValue = dropText
            statusLabel.toolTip = dropText
            statusLabel.textColor = .controlAccentColor
            return
        }
        statusLabel.textColor = .secondaryLabelColor

        if let job = context.transfers.jobs.first(where: { $0.state.isActive }) {
            let stateText: String
            switch job.state {
            case .preparing: stateText = job.title
            case .waiting: stateText = "\(job.title) · waiting for your decision"
            default:
                if let fraction = job.progress.fractionCompleted {
                    stateText = "\(job.title) · \(Int((fraction * 100).rounded()))%"
                } else {
                    stateText = job.title
                }
            }
            statusLabel.stringValue = stateText
            return
        }

        if model.state == .loading && model.items.isEmpty {
            statusLabel.stringValue = "Loading…"
            return
        }
        if case .failed = model.state {
            statusLabel.stringValue = "Folder unavailable"
            return
        }

        let path = model.currentURL.standardizedFileURL.path
        if freeSpacePath != path {
            requestFreeSpace(for: model.currentURL, path: path)
        }

        var parts: [String] = []
        let total = model.items.count
        if model.isRecursiveSearch, let summary = model.searchSummary {
            parts.append(summary)
        } else {
            parts.append("\(total) \(total == 1 ? "item" : "items")")
        }
        let selectedCount = model.selectedIDs.count
        if selectedCount > 0 {
            parts.append("\(selectedCount) selected")
        }
        if !freeSpaceText.isEmpty {
            parts.append(freeSpaceText)
        }
        statusLabel.stringValue = parts.joined(separator: " · ")
        statusLabel.toolTip = statusLabel.stringValue
    }

    private func requestFreeSpace(for url: URL, path: String) {
        freeSpacePath = path
        freeSpaceText = ""
        freeSpaceTask?.cancel()
        freeSpaceRequestID += 1
        let request = freeSpaceRequestID
        let target = url
        freeSpaceTask = Task { [weak self] in
            let free = await Task.detached(priority: .utility) {
                LocalFileSystem.freeSpace(at: target)
            }.value
            guard let self, !Task.isCancelled, self.freeSpaceRequestID == request, self.freeSpacePath == path else { return }
            self.freeSpaceText = free.map { "\(DisplayFormat.bytes($0)) available" } ?? ""
            self.updateStatus()
        }
    }

    private func updateCollectionFrameSoon() {
        guard !collectionFrameScheduled else { return }
        collectionFrameScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.collectionFrameScheduled = false
            self?.updateCollectionFrame()
        }
    }

    private func updateCollectionFrame() {
        guard isViewLoaded, iconViewConfigured, iconScroll.contentSize.width > 1 else { return }
        let phase = PerformanceProbe.shared.beginPhase("PaneLayout", detail: "collection")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let availableWidth = iconScroll.contentSize.width
        let availableHeight = iconScroll.contentSize.height
        guard let layout = iconCollection.collectionViewLayout as? AdaptiveIconFlowLayout else { return }
        let widthChanged = abs(iconCollection.frame.width - availableWidth) > 0.5
        if widthChanged {
            var resized = iconCollection.frame
            resized.size.width = availableWidth
            iconCollection.frame = resized
        }
        let metricsChanged = layout.applyMetrics(forWidth: availableWidth, height: availableHeight)
        if widthChanged || metricsChanged {
            layout.invalidateLayout()
        }
        let content = layout.collectionViewContentSize
        let height = max(availableHeight, content.height)
        let target = NSRect(x: 0, y: 0, width: availableWidth, height: height)
        if abs(iconCollection.frame.height - target.height) > 0.5 || abs(iconCollection.frame.width - target.width) > 0.5 {
            iconCollection.frame = target
        }
    }

    // MARK: Selection

    private func syncSelectionToViews() {
        guard isViewLoaded else { return }
        let phase = PerformanceProbe.shared.beginPhase("SelectionSync", detail: "\(model.selectedIDs.count) selected")
        defer { PerformanceProbe.shared.endPhase(phase) }
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        let visible = model.items
        let _ = visible
        switch model.viewMode {
        case .list:
            var indexes = IndexSet()
            for id in model.selectedIDs {
                if let index = model.index(for: id) { indexes.insert(index) }
            }
            if listTable.selectedRowIndexes != indexes {
                listTable.selectRowIndexes(indexes, byExtendingSelection: false)
                if let first = indexes.first {
                    let visibleRows = listTable.rows(in: listTable.visibleRect)
                    if first < visibleRows.location || first >= visibleRows.location + visibleRows.length {
                        listTable.scrollRowToVisible(first)
                    }
                }
            }
        case .icons:
            ensureIconView()
            var indexPaths = Set<IndexPath>()
            for id in model.selectedIDs {
                if let index = model.index(for: id) {
                    indexPaths.insert(IndexPath(item: index, section: 0))
                }
            }
            if iconCollection.selectionIndexPaths != indexPaths {
                iconCollection.selectionIndexPaths = indexPaths
            }
        case .columns:
            columnBrowser.updateSelection(model.selectedIDs)
        case .gallery:
            galleryView.updateSelection(model.selectedIDs)
        }
    }

    private func selectionFromList() -> Set<FileItem.ID> {
        Set(listTable.selectedRowIndexes.compactMap { row in
            row < model.items.count ? model.items[row].id : nil
        })
    }

    private func selectionFromCollection() -> Set<FileItem.ID> {
        Set(iconCollection.selectionIndexPaths.compactMap { indexPath in
            indexPath.item < model.items.count ? model.items[indexPath.item].id : nil
        })
    }

    func selectAllItems() {
        guard !model.items.isEmpty else { return }
        activate()
        model.selectAllVisible()
    }

    func deselectAll() {
        if !model.selectedIDs.isEmpty {
            model.selectedIDs = []
        }
    }

    // MARK: Focus and activation

    func activate() {
        onActivate?()
    }

    func focusFileView() {
        guard isViewLoaded, let window = view.window else { return }
        switch model.viewMode {
        case .list:
            window.makeFirstResponder(listTable)
        case .icons:
            window.makeFirstResponder(iconCollection)
        case .columns:
            columnBrowser.focusFinalColumn()
        case .gallery:
            window.makeFirstResponder(galleryView)
        }
    }

    func focusFileViewAfterNavigation() {
        DispatchQueue.main.async { [weak self] in
            self?.focusFileView()
        }
    }

    // MARK: Icon thumbnails

    private func requestIconThumbnails() {
        guard model.viewMode == .icons, !model.items.isEmpty else { return }
        let total = model.items.count
        var candidateIndexes = Set<Int>()
        if let layout = iconCollection.collectionViewLayout as? AdaptiveIconFlowLayout {
            let visible = layout.visibleItemIndexes(in: iconScroll.contentView.bounds.insetBy(dx: 0, dy: -layout.itemSize.height))
            candidateIndexes.formUnion(visible.prefix(160))
        }
        if candidateIndexes.isEmpty {
            candidateIndexes.formUnion(0..<min(total, 80))
        }
        let expectedPath = model.currentURL.standardizedFileURL.path
        for index in candidateIndexes.sorted() {
            guard index < model.items.count else { continue }
            let item = model.items[index]
            guard !item.isDirectory, !item.isSymbolicLink else { continue }
            guard iconThumbnails[item.id] == nil, !thumbnailRequests.contains(item.id) else { continue }
            thumbnailRequests.insert(item.id)
            let itemID = item.id
            Task { [weak self] in
                guard let self else { return }
                let image = await self.context.thumbnails.thumbnail(for: item, size: CGSize(width: 128, height: 128))
                self.thumbnailRequests.remove(itemID)
                guard !Task.isCancelled, self.model.currentURL.standardizedFileURL.path == expectedPath else { return }
                if let image {
                    self.iconThumbnails[itemID] = image
                    if self.model.viewMode == .icons,
                       let index = self.model.index(for: itemID) {
                        let layout = self.iconCollection.collectionViewLayout as? AdaptiveIconFlowLayout
                        let visible = layout?.visibleItemIndexes(in: self.iconScroll.contentView.bounds) ?? []
                        if visible.contains(index) {
                            self.iconCollection.reloadItems(at: Set([IndexPath(item: index, section: 0)]))
                        }
                    }
                }
            }
        }
    }

    // MARK: Navigation and opening

    func open(_ item: FileItem) {
        guard !model.isShowingStaleContent else { return }
        if item.isBrowsableDirectory {
            model.navigate(to: item.url)
        } else {
            context.recents.note(item.url)
            NSWorkspace.shared.open(item.url)
        }
    }

    func openSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        if selected.count == 1 {
            open(selected[0])
            return
        }
        for item in selected where !item.isDirectory {
            context.recents.note(item.url)
            NSWorkspace.shared.open(item.url)
        }
    }

    @objc private func tableDoubleClicked(_ sender: Any?) {
        guard !model.isShowingStaleContent else { return }
        let row = listTable.clickedRow >= 0 ? listTable.clickedRow : listTable.selectedRow
        guard row >= 0, row < model.items.count else { return }
        activate()
        open(model.items[row])
    }

    // MARK: Clipboard and file actions

    func copySelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        writeURLsToPasteboard(selected.map(\.url))
        context.clipboard.clearCut()
    }

    func cutSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let urls = selected.map(\.url)
        writeURLsToPasteboard(urls)
        context.clipboard.markCut(urls)
    }

    private func writeURLsToPasteboard(_ urls: [URL]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    func copySelectedPaths(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let text = selected.map { $0.url.path }.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func readFileURLsFromPasteboard() -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        return (urls ?? []).map(\.standardizedFileURL)
    }

    func canPasteFromPasteboard() -> Bool {
        if !readFileURLsFromPasteboard().isEmpty { return true }
        if let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    @discardableResult
    func pasteFromPasteboard(move: Bool) -> Bool {
        let urls = readFileURLsFromPasteboard()
        if urls.isEmpty {
            if let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let result = PathInputResolver.resolve(
                    text,
                    relativeTo: model.currentURL,
                    homeDirectory: FileManager.default.homeDirectoryForCurrentUser
                )
                switch result {
                case .success(let url):
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                        if isDirectory.boolValue {
                            model.navigate(to: url)
                            focusFileViewAfterNavigation()
                        } else {
                            model.revealInFolder(url.deletingLastPathComponent(), selecting: url.standardizedFileURL.path)
                            focusFileViewAfterNavigation()
                        }
                    } else {
                        presentError(title: "Can’t Paste Path", message: "No item exists at \(url.path).")
                    }
                    return true
                case .failure(let error):
                    presentError(title: "Can’t Paste Path", message: error.errorDescription ?? "That path is not valid.")
                    return false
                }
            }
            NSSound.beep()
            return false
        }
        guard !model.isVirtual else {
            NSSound.beep()
            return false
        }
        let shouldMove = move || context.clipboard.consumeCutIfMatching(urls)
        let operation: TransferOperation = shouldMove ? .move : .copy
        guard let id = context.transfers.enqueue(
            sources: urls,
            destination: model.currentURL,
            operation: operation,
            verifyContents: context.settings.copyVerifiesContents
        ) else {
            NSSound.beep()
            return false
        }
        _ = id
        return true
    }

    func newFolder() {
        guard !model.isVirtual else {
            NSSound.beep()
            return
        }
        do {
            var name = "untitled folder"
            var counter = 2
            while FileManager.default.fileExists(atPath: model.currentURL.appendingPathComponent(name).path) {
                name = "untitled folder \(counter)"
                counter += 1
            }
            let created = try LocalFileSystem.createFolder(named: name, in: model.currentURL)
            context.undo.register(title: "New Folder") {
                let contents = (try? FileManager.default.contentsOfDirectory(atPath: created.path)) ?? []
                guard contents.isEmpty else {
                    throw FileSystemError.cannotModify("The folder is no longer empty.")
                }
                _ = try LocalFileSystem.moveToTrash(at: created)
            }
            pendingRenameID = created.standardizedFileURL.path
            model.refresh(selecting: created.standardizedFileURL.path)
            focusFileViewAfterNavigation()
        } catch {
            presentError(title: "Couldn’t Create Folder", message: error.localizedDescription)
        }
    }

    func duplicateSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        var created: [URL] = []
        var firstError: Error?
        for item in selected {
            do {
                created.append(try LocalFileSystem.duplicate(at: item.url, isDirectory: item.isDirectory))
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if !created.isEmpty {
            context.undo.register(title: created.count == 1 ? "Duplicate “\(selected[0].name)”" : "Duplicate \(created.count) Items") {
                for url in created where FileManager.default.fileExists(atPath: url.path) {
                    _ = try LocalFileSystem.moveToTrash(at: url)
                }
            }
            let lastPath = created.last?.standardizedFileURL.path
            if let lastPath, created.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL == model.currentURL.standardizedFileURL }) {
                model.refresh(selecting: lastPath)
            } else {
                model.refresh()
            }
        }
        if let firstError {
            presentError(title: "Couldn’t Duplicate", message: firstError.localizedDescription)
        }
    }

    func moveSelectionToTrash(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        moveURLsToTrash(selected.map(\.url))
    }

    func moveURLsToTrash(_ urls: [URL]) {
        var pairs: [(original: URL, trashed: URL)] = []
        var firstError: Error?
        let trashPrefix = FavoritesStore.trashURL.standardizedFileURL.path + "/"
        for url in urls {
            let normalized = url.standardizedFileURL
            if normalized.path.hasPrefix(trashPrefix) {
                // Already in the Trash; nothing to move.
                continue
            }
            do {
                if let trashed = try LocalFileSystem.moveToTrash(at: normalized) {
                    pairs.append((normalized, trashed))
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if !pairs.isEmpty {
            context.undo.register(title: pairs.count == 1 ? "Move “\(pairs[0].original.lastPathComponent)” to Trash" : "Move \(pairs.count) Items to Trash") {
                var undoError: Error?
                for pair in pairs {
                    guard FileManager.default.fileExists(atPath: pair.trashed.path) else { continue }
                    guard !FileManager.default.fileExists(atPath: pair.original.path) else {
                        if undoError == nil {
                            undoError = FileSystemError.alreadyExists(pair.original.lastPathComponent)
                        }
                        continue
                    }
                    do {
                        try FileManager.default.moveItem(at: pair.trashed, to: pair.original)
                    } catch {
                        if undoError == nil { undoError = error }
                    }
                }
                if let undoError { throw undoError }
            }
            model.refresh()
            onSelectionChanged?([])
            NotificationCenter.default.post(name: .asterFileSystemDidChange, object: nil)
        }
        if let firstError {
            presentError(title: "Couldn’t Move to Trash", message: firstError.localizedDescription)
        }
    }

    func deleteImmediately(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = selected.count == 1
            ? "Delete “\(selected[0].name)” immediately?"
            : "Delete \(selected.count) items immediately?"
        alert.informativeText = "These items will be removed permanently. This action cannot be undone."
        let deleteButton = alert.addButton(withTitle: "Delete")
        deleteButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        let performDelete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            var firstError: Error?
            for item in selected {
                do {
                    try FileManager.default.removeItem(at: item.url)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if self.model.isVirtual {
                self.model.refresh()
            } else {
                self.model.refresh()
            }
            if let firstError {
                self.presentError(title: "Couldn’t Delete Items", message: firstError.localizedDescription)
            }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: performDelete)
        } else {
            performDelete(alert.runModal())
        }
    }

    func compressSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let destinationDirectory = model.currentURL.standardizedFileURL
        guard !model.isVirtual else {
            NSSound.beep()
            return
        }
        let stem = selected.count == 1 ? selected[0].name : "Archive"
        let baseZip = destinationDirectory.appendingPathComponent("\(stem).zip")
        let destination = LocalFileSystem.uniqueDestination(for: baseZip, isDirectory: false)
        let items = selected
        let allInCurrent = items.allSatisfy { $0.parentURL.standardizedFileURL == destinationDirectory }

        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    if items.count == 1 {
                        try Self.runProcess(
                            "/usr/bin/ditto",
                            ["-c", "-k", "--sequesterRsrc", "--keepParent", items[0].url.path, destination.path],
                            currentDirectory: nil
                        )
                    } else if allInCurrent {
                        try Self.runProcess(
                            "/usr/bin/zip",
                            ["-r", "-q", "-y", destination.lastPathComponent] + items.map(\.name),
                            currentDirectory: destinationDirectory
                        )
                    } else {
                        try Self.runProcess(
                            "/usr/bin/zip",
                            ["-r", "-q", "-j", "-y", destination.lastPathComponent] + items.map(\.url.path),
                            currentDirectory: destinationDirectory
                        )
                    }
                }.value

                guard let self else { return }
                self.context.undo.register(title: "Compress \(items.count == 1 ? "“\(items[0].name)”" : "\(items.count) Items")") {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        _ = try LocalFileSystem.moveToTrash(at: destination)
                    }
                }
                self.model.refresh(selecting: destination.path)
                self.onSelectionChanged?(self.model.selectedItems)
            } catch {
                guard let self else { return }
                self.presentError(title: "Couldn’t Compress Items", message: error.localizedDescription)
            }
        }
    }

    nonisolated private static func runProcess(_ launchPath: String, _ arguments: [String], currentDirectory: URL?) throws {
        let result = try ProcessRunner.run(
            executable: URL(fileURLWithPath: launchPath),
            arguments: arguments,
            currentDirectory: currentDirectory
        )
        guard result.terminationStatus == 0 else {
            let message = String(data: result.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ArchiveError(message: message.isEmpty ? "The archive could not be created." : message)
        }
    }

    nonisolated private struct ArchiveError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func revealSelectionInFinder(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        let url = selected.isEmpty ? model.currentURL : nil
        if let url {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(selected.map(\.url))
        }
    }

    func getInfoSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let controller = InfoPanelController(items: selected)
        infoControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func openWithApp(_ appURL: URL, items: [FileItem]? = nil) {
        let urls = (items ?? model.selectedItems).map(\.url)
        guard !urls.isEmpty else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            if let error {
                DispatchQueue.main.async {
                    self?.presentError(title: "Couldn’t Open Items", message: error.localizedDescription)
                }
            }
        }
    }

    func chooseApplicationForSelection(items: [FileItem]? = nil) {
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.prompt = "Open"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let appURL = panel.url else { return }
            self?.openWithApp(appURL, items: selected)
        }
        if let window = view.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    // MARK: Sorting actions

    private func applySortOrder(_ order: FileSortOrder) {
        if model.isVirtual {
            model.sortOrder = order
        } else {
            model.sortOrder = order
        }
    }

    @objc func sortFieldChosen(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let field = SortField(rawValue: raw) else { return }
        var order = model.sortOrder
        order.field = field
        applySortOrder(order)
    }

    @objc func sortAscendingChosen(_ sender: Any?) {
        var order = model.sortOrder
        order.ascending = true
        applySortOrder(order)
    }

    @objc func sortDescendingChosen(_ sender: Any?) {
        var order = model.sortOrder
        order.ascending = false
        applySortOrder(order)
    }

    @objc func sortFoldersFirstToggled(_ sender: Any?) {
        context.settings.foldersFirst.toggle()
    }

    @objc func sortUseAsDefaultChosen(_ sender: Any?) {
        context.settings.setDefaultSortOrder(model.sortOrder)
    }

    @objc private func showViewOptionsAction(_ sender: Any?) {
        (view.window?.windowController as? WorkspaceWindowController)?.showViewOptions(sender)
    }

    @objc private func scopeControlChanged(_ sender: NSPopUpButton) {
        let scopes = PaneSearchScope.allCases
        let index = min(max(sender.indexOfSelectedItem, 0), scopes.count - 1)
        activate()
        model.setSearchScope(scopes[index])
    }

    // MARK: Inline rename

    func beginRenameSelection(items: [FileItem]? = nil) {
        guard !model.isShowingStaleContent else { return }
        let selected = items ?? model.selectedItems
        guard selected.count == 1, let item = selected.first else {
            NSSound.beep()
            return
        }
        if model.index(for: item.id) == nil {
            pendingRenameID = item.id
            model.revealInFolder(item.parentURL, selecting: item.id)
            focusFileViewAfterNavigation()
            return
        }
        guard let rawFrame = renameFrame(for: item) else {
            NSSound.beep()
            return
        }
        renamingItem = item
        renameField.frame = clampedRenameFrame(rawFrame)
        renameField.stringValue = item.name
        renameField.isHidden = false
        view.window?.makeFirstResponder(renameField)
        if let editor = renameField.currentEditor() {
            let nsName = item.name as NSString
            let base = nsName.deletingPathExtension.isEmpty ? item.name : nsName.deletingPathExtension
            let length = base.isEmpty ? nsName.length : (base as NSString).length
            editor.selectedRange = NSRange(location: 0, length: length)
        } else {
            renameField.selectText(nil)
        }
    }

    private func clampedRenameFrame(_ rect: NSRect) -> NSRect {
        let container = contentView.frame
        guard container.width > 1, container.height > 1 else { return rect }
        let inset = container.insetBy(dx: 4, dy: 4)
        let width = min(max(rect.width, 80), max(40, inset.width))
        let height = min(max(rect.height, 22), max(18, inset.height))
        let x = min(max(rect.minX, inset.minX), max(inset.minX, inset.maxX - width))
        let y = min(max(rect.minY, inset.minY), max(inset.minY, inset.maxY - height))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func renameFrame(for item: FileItem) -> NSRect? {
        guard let index = model.items.firstIndex(where: { $0.id == item.id }) else { return nil }
        switch model.viewMode {
        case .list:
            listTable.scrollRowToVisible(index)
            let cell = listTable.frameOfCell(atColumn: 0, row: index)
            let rect = listTable.convert(cell, to: rootView)
            return NSRect(x: rect.minX + 30, y: rect.midY - 11, width: max(90, rect.width - 36), height: 22)
        case .icons:
            let indexPath = IndexPath(item: index, section: 0)
            iconCollection.scrollToItems(at: Set([indexPath]), scrollPosition: [])
            iconCollection.layoutSubtreeIfNeeded()
            guard let attributes = iconCollection.layoutAttributesForItem(at: indexPath) else { return nil }
            let rect = iconCollection.convert(attributes.frame, to: rootView)
            return NSRect(x: rect.minX + 6, y: rect.minY + 5, width: max(80, rect.width - 12), height: 26)
        case .columns:
            return columnBrowser.renameFrame(for: item.id, in: rootView)
        case .gallery:
            return galleryView.renameFrame(for: item.id, in: rootView)
        }
    }

    private func commitRename() {
        guard !isFinishingRename, let item = renamingItem else { return }
        isFinishingRename = true
        let newName = renameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if newName.isEmpty || newName == item.name {
            isFinishingRename = false
            cancelRename()
            return
        }
        do {
            let renamed = try LocalFileSystem.rename(at: item.url, to: newName)
            let oldName = item.name
            let renamedURL = renamed.standardizedFileURL
            context.undo.register(title: "Rename “\(oldName)”") {
                guard FileManager.default.fileExists(atPath: renamedURL.path) else {
                    throw FileSystemError.notFound(renamedURL.path)
                }
                _ = try LocalFileSystem.rename(at: renamedURL, to: oldName)
            }
            isFinishingRename = false
            renamingItem = nil
            renameField.isHidden = true
            if model.isVirtual {
                model.refresh()
            } else {
                model.refresh(selecting: renamedURL.path)
            }
            view.window?.makeFirstResponder(nil)
            focusFileViewAfterNavigation()
        } catch {
            isFinishingRename = false
            cancelRename()
            presentError(title: "Couldn’t Rename “\(item.name)”", message: error.localizedDescription)
        }
    }

    private func cancelRename() {
        renamingItem = nil
        renameField.isHidden = true
        renameField.stringValue = ""
        if view.window?.firstResponder === renameField.currentEditor() || view.window?.firstResponder === renameField {
            view.window?.makeFirstResponder(nil)
        }
        focusFileViewAfterNavigation()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === renameField, renamingItem != nil else { return }
        commitRename()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === renameField else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitRename()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelRename()
            return true
        }
        return false
    }

    // MARK: Context menu

    private struct ContextMenuTarget {
        let items: [FileItem]
        let payload: Any?
    }

    private func contextItems(from sender: Any?) -> [FileItem]? {
        ((sender as? NSMenuItem)?.representedObject as? ContextMenuTarget)?.items
    }

    private func contextPayload(from sender: Any?) -> Any? {
        ((sender as? NSMenuItem)?.representedObject as? ContextMenuTarget)?.payload
    }

    func contextMenu(for item: FileItem?, event: NSEvent) -> NSMenu? {
        guard !model.isShowingStaleContent else { return nil }
        let menu = NSMenu(title: "Context")
        menu.autoenablesItems = false
        let selected = model.selectedItems
        let targets: [FileItem]
        if let item, !selected.contains(where: { $0.id == item.id }) {
            targets = [item]
        } else {
            targets = selected
        }
        let count = targets.count

        func add(_ title: String, _ action: Selector, represented: Any? = nil, enabled: Bool = true, destructive: Bool = false) {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = represented
            menuItem.isEnabled = enabled
            if destructive { menuItem.isAlternate = false }
            menu.addItem(menuItem)
        }

        func addItem(_ title: String, _ action: Selector, enabled: Bool = true, destructive: Bool = false) {
            add(title, action, represented: ContextMenuTarget(items: targets, payload: nil), enabled: enabled, destructive: destructive)
        }

        if item != nil {
            addItem(count > 1 ? "Open \(count) Items" : "Open", #selector(openItemAction(_:)))

            let apps = NSWorkspace.shared.urlsForApplications(toOpen: (item ?? selected.first)?.url ?? model.currentURL)
                .sorted { $0.deletingPathExtension().lastPathComponent.localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending }
            let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: "Open With")
            submenu.autoenablesItems = false
            for app in apps.prefix(10) {
                let appItem = NSMenuItem(title: app.deletingPathExtension().lastPathComponent, action: #selector(openWithAppAction(_:)), keyEquivalent: "")
                appItem.target = self
                appItem.representedObject = ContextMenuTarget(items: targets, payload: app)
                submenu.addItem(appItem)
            }
            if !apps.isEmpty { submenu.addItem(.separator()) }
            let other = NSMenuItem(title: "Other…", action: #selector(chooseApplicationAction(_:)), keyEquivalent: "")
            other.target = self
            other.representedObject = ContextMenuTarget(items: targets, payload: nil)
            submenu.addItem(other)
            openWith.submenu = submenu
            menu.addItem(openWith)
            if let convertItem = convertMenuItem(targets: targets) {
                menu.addItem(convertItem)
            }

            menu.addItem(.separator())
            addItem("Get Info", #selector(getInfoAction(_:)))
            addItem("Rename", #selector(renameAction(_:)), enabled: count == 1)
            addItem("Duplicate", #selector(duplicateAction(_:)))
            addItem(count > 1 ? "Compress \(count) Items" : "Compress “\(item?.name ?? "")”", #selector(compressAction(_:)))
            addItem("Quick Look", #selector(quickLookAction(_:)))
            menu.addItem(.separator())
            addItem(count > 1 ? "Copy \(count) Selected Items" : "Copy", #selector(copySelectionAction(_:)))
            addItem("Cut", #selector(cutSelectionAction(_:)))
            let hasFilesOnPasteboard = canPasteFromPasteboard() && !model.isVirtual
            add("Paste Items", #selector(pasteAction(_:)), enabled: hasFilesOnPasteboard)
            add("Move Items Here", #selector(pasteMoveAction(_:)), enabled: hasFilesOnPasteboard)
            addItem(count > 1 ? "Copy \(count) Paths" : "Copy Path", #selector(copyPathAction(_:)))
            menu.addItem(.separator())
            addItem("Move to Trash", #selector(trashAction(_:)))
            addItem("Delete Immediately…", #selector(deleteImmediatelyAction(_:)), destructive: true)
            menu.addItem(.separator())
            addItem("Reveal in Finder", #selector(revealAction(_:)))
        } else {
            add("New Folder", #selector(newFolderAction(_:)), enabled: !model.isVirtual)
            if let convertItem = convertMenuItem(targets: targets) {
                menu.addItem(convertItem)
            }
            let hasFilesOnPasteboard = canPasteFromPasteboard() && !model.isVirtual
            add("Paste Items", #selector(pasteAction(_:)), enabled: hasFilesOnPasteboard)
            add("Move Items Here", #selector(pasteMoveAction(_:)), enabled: hasFilesOnPasteboard)
            menu.addItem(.separator())
            let sortItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
            sortItem.submenu = SortMenuBuilder.build(
                order: model.sortOrder,
                target: self,
                fieldAction: #selector(sortFieldChosen(_:)),
                ascendingAction: #selector(sortAscendingChosen(_:)),
                descendingAction: #selector(sortDescendingChosen(_:)),
                foldersFirstAction: #selector(sortFoldersFirstToggled(_:)),
                defaultAction: #selector(sortUseAsDefaultChosen(_:)),
                viewOptionsAction: #selector(showViewOptionsAction(_:))
            )
            menu.addItem(sortItem)
            add("Show View Options…", #selector(showViewOptionsAction(_:)))
            add("Reveal in Finder", #selector(revealAction(_:)), enabled: true)
        }
        if let volume = ejectableVolumeForPane() {
            menu.addItem(.separator())
            let ejecting = context.volumes.isEjecting(volume)
            add(
                ejecting ? "Ejecting “\(volume.name)”…" : "Eject “\(volume.name)”",
                #selector(ejectVolumeFromMenuAction(_:)),
                represented: volume.id,
                enabled: !ejecting
            )
        }
        return menu
    }

    // MARK: Conversion

    /// Sources for the Convert to menu item that is being shown. The context
    /// menu uses the selection; the entry points and Finder Service set their
    /// own file list.
    private var convertMenuSources: [URL] = []

    private func buildConvertSubmenu(plan: ConversionMenuPlan, title: String, targets: [FileItem]) -> NSMenu {
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        let language = context.conversion.conversionLanguage
        submenu.userInterfaceLayoutDirection = context.conversion.conversionIsRightToLeft ? .rightToLeft : .leftToRight
        if plan.targets.isEmpty {
            let placeholder = NSMenuItem(
                title: plan.sources.isEmpty
                    ? ConversionLocalizer.text(.selectFilesToConvert, language: language)
                    : ConversionLocalizer.text(.noSupportedConversions, language: language),
                action: nil,
                keyEquivalent: ""
            )
            placeholder.isEnabled = false
            submenu.addItem(placeholder)
        } else {
            for target in plan.targets where target.presetID == nil {
                let targetItem = NSMenuItem(title: target.title, action: #selector(convertToAction(_:)), keyEquivalent: "")
                targetItem.target = self
                targetItem.representedObject = ContextMenuTarget(items: targets, payload: target.formatID)
                submenu.addItem(targetItem)
            }
            let presets = plan.targets.filter { $0.presetID != nil }
            if !presets.isEmpty {
                if !submenu.items.isEmpty {
                    submenu.addItem(.separator())
                }
                for target in presets {
                    let presetItem = NSMenuItem(title: target.title, action: #selector(applyPresetAction(_:)), keyEquivalent: "")
                    presetItem.target = self
                    presetItem.representedObject = ContextMenuTarget(items: targets, payload: target.presetID)
                    submenu.addItem(presetItem)
                }
            }
        }
        return submenu
    }

    /// Builds the Convert to submenu from the catalogue and the Filee
    /// switches. Returns nil when the entry point is turned off.
    private func convertMenuItem(targets: [FileItem]) -> NSMenuItem? {
        let sources = targets.map(\.url)
        guard let plan = context.conversion.menuPlan(for: sources) else { return nil }
        convertMenuSources = plan.sources
        let title = ConversionLocalizer.text(.convertToEllipsis, language: context.conversion.conversionLanguage)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = buildConvertSubmenu(plan: plan, title: title, targets: targets)
        item.isEnabled = !plan.targets.isEmpty
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let count = contextItems(from: menuItem)?.count ?? model.selectedItems.count
        switch menuItem.action {
        case #selector(copySelectionAction(_:)),
             #selector(cutSelectionAction(_:)),
             #selector(duplicateAction(_:)),
             #selector(compressAction(_:)),
             #selector(revealAction(_:)),
             #selector(getInfoAction(_:)),
             #selector(trashAction(_:)),
             #selector(deleteImmediatelyAction(_:)),
             #selector(quickLookAction(_:)),
             #selector(openItemAction(_:)),
             #selector(openWithAppAction(_:)),
             #selector(copyPathAction(_:)):
            return count > 0
        case #selector(renameAction(_:)):
            return count == 1
        case #selector(chooseApplicationAction(_:)):
            return count > 0
        case #selector(pasteAction(_:)), #selector(pasteMoveAction(_:)):
            return canPasteFromPasteboard() && !model.isVirtual
        case #selector(newFolderAction(_:)):
            return !model.isVirtual
        default:
            return true
        }
    }

    @objc private func openItemAction(_ sender: Any?) { openSelection(items: contextItems(from: sender)) }
    @objc private func openWithAppAction(_ sender: NSMenuItem) {
        guard let appURL = contextPayload(from: sender) as? URL else { return }
        openWithApp(appURL, items: contextItems(from: sender))
    }
    @objc private func chooseApplicationAction(_ sender: Any?) { chooseApplicationForSelection(items: contextItems(from: sender)) }
    @objc private func getInfoAction(_ sender: Any?) { getInfoSelection(items: contextItems(from: sender)) }
    @objc private func renameAction(_ sender: Any?) { beginRenameSelection(items: contextItems(from: sender)) }
    @objc private func duplicateAction(_ sender: Any?) { duplicateSelection(items: contextItems(from: sender)) }
    @objc private func compressAction(_ sender: Any?) { compressSelection(items: contextItems(from: sender)) }
    @objc private func quickLookAction(_ sender: Any?) { toggleQuickLook(items: contextItems(from: sender)) }
    @objc private func copySelectionAction(_ sender: Any?) { copySelection(items: contextItems(from: sender)) }
    @objc private func cutSelectionAction(_ sender: Any?) { cutSelection(items: contextItems(from: sender)) }
    @objc private func pasteAction(_ sender: Any?) { _ = pasteFromPasteboard(move: false) }
    @objc private func pasteMoveAction(_ sender: Any?) { _ = pasteFromPasteboard(move: true) }
    @objc private func copyPathAction(_ sender: Any?) { copySelectedPaths(items: contextItems(from: sender)) }
    @objc private func trashAction(_ sender: Any?) { moveSelectionToTrash(items: contextItems(from: sender)) }
    @objc private func deleteImmediatelyAction(_ sender: Any?) { deleteImmediately(items: contextItems(from: sender)) }
    @objc private func revealAction(_ sender: Any?) { revealSelectionInFinder(items: contextItems(from: sender)) }
    private func convertSources(for sender: NSMenuItem) -> [URL] {
        let targetURLs = contextItems(from: sender)?.map(\.url) ?? []
        return convertMenuSources.isEmpty ? targetURLs : convertMenuSources
    }

    @objc private func convertToAction(_ sender: NSMenuItem) {
        guard let formatID = contextPayload(from: sender) as? String else { return }
        let sources = convertSources(for: sender)
        convertMenuSources = []
        context.conversion.enqueue(sources: sources, targetFormatID: formatID)
    }

    @objc private func applyPresetAction(_ sender: NSMenuItem) {
        guard let presetID = contextPayload(from: sender) as? String else { return }
        let sources = convertSources(for: sender)
        convertMenuSources = []
        context.conversion.applyPreset(id: presetID, sources: sources)
    }
    @objc private func newFolderAction(_ sender: Any?) { newFolder() }
    @objc private func ejectVolumeFromMenuAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let volume = context.volumes.volume(id: id) else { return }
        if let onRequestEjectVolume {
            onRequestEjectVolume(volume)
        } else {
            context.volumes.eject(volume)
        }
    }

    // MARK: Drag and drop

    private struct PaneDropTarget {
        let destination: URL
        let hovered: FileItem?
        let highlightRect: NSRect?
        let insertionLineY: CGFloat?
        let lineLeading: CGFloat
        let lineTrailing: CGFloat
    }

    private func isDropFolder(_ item: FileItem) -> Bool {
        item.isDirectory && !item.isSymbolicLink && item.url.pathExtension.lowercased() != "app"
    }

    private func dropModifier(for info: NSDraggingInfo) -> DropModifier {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        let mask = info.draggingSourceOperationMask
        let hasCopy = mask.contains(.copy)
        let hasMove = mask.contains(.move)
        if hasCopy && !hasMove { return .copy }
        if hasMove && !hasCopy { return .move }
        return .none
    }

    private func paneDropTarget(for info: NSDraggingInfo) -> PaneDropTarget? {
        guard !model.isVirtual, model.state == .loaded else { return nil }
        let windowPoint = info.draggingLocation
        let fallback = PaneDropTarget(
            destination: model.currentURL,
            hovered: nil,
            highlightRect: nil,
            insertionLineY: nil,
            lineLeading: 0,
            lineTrailing: 0
        )
        switch model.viewMode {
        case .list:
            let local = listTable.convert(windowPoint, from: nil)
            let row = listTable.row(at: local)
            let visible = listTable.visibleRect
            let leading = dropOverlay.convert(NSPoint(x: visible.minX + 6, y: visible.minY), from: listTable).x
            let trailing = dropOverlay.convert(NSPoint(x: visible.maxX - 6, y: visible.minY), from: listTable).x
            if row >= 0, row < model.items.count {
                let item = model.items[row]
                let rowRect = listTable.rect(ofRow: row)
                if isDropFolder(item) {
                    let rect = listTable.convert(rowRect, to: dropOverlay).insetBy(dx: 3, dy: 1)
                    return PaneDropTarget(
                        destination: item.url,
                        hovered: item,
                        highlightRect: rect,
                        insertionLineY: nil,
                        lineLeading: leading,
                        lineTrailing: trailing
                    )
                }
                let localY = local.y < rowRect.midY ? rowRect.minY : rowRect.maxY
                let overlayY = dropOverlay.convert(NSPoint(x: rowRect.minX, y: localY), from: listTable).y
                let lineY = min(max(dropOverlay.bounds.minY + 2, overlayY), dropOverlay.bounds.maxY - 2)
                return PaneDropTarget(
                    destination: model.currentURL,
                    hovered: nil,
                    highlightRect: nil,
                    insertionLineY: lineY,
                    lineLeading: leading,
                    lineTrailing: trailing
                )
            }
            let overlayPoint = dropOverlay.convert(local, from: listTable)
            let lineY = min(max(dropOverlay.bounds.minY + 2, overlayPoint.y), dropOverlay.bounds.maxY - 2)
            return PaneDropTarget(
                destination: model.currentURL,
                hovered: nil,
                highlightRect: nil,
                insertionLineY: lineY,
                lineLeading: leading,
                lineTrailing: trailing
            )
        case .icons:
            let local = iconCollection.convert(windowPoint, from: nil)
            if let indexPath = iconCollection.indexPathForItem(at: local), indexPath.item < model.items.count {
                let item = model.items[indexPath.item]
                if isDropFolder(item), let attributes = iconCollection.layoutAttributesForItem(at: indexPath) {
                    let rect = dropOverlay.convert(attributes.frame, from: iconCollection).insetBy(dx: 3, dy: 2)
                    return PaneDropTarget(
                        destination: item.url,
                        hovered: item,
                        highlightRect: rect,
                        insertionLineY: nil,
                        lineLeading: 0,
                        lineTrailing: 0
                    )
                }
            }
            return fallback
        case .columns:
            if let target = columnBrowser.dropTarget(atWindowPoint: windowPoint) {
                let rect = columnBrowser.convert(target.rect, to: dropOverlay).insetBy(dx: 2, dy: 1)
                return PaneDropTarget(
                    destination: target.item.url,
                    hovered: target.item,
                    highlightRect: rect,
                    insertionLineY: nil,
                    lineLeading: 0,
                    lineTrailing: 0
                )
            }
            return fallback
        case .gallery:
            if let target = galleryView.folderDropTarget(atWindowPoint: windowPoint) {
                let rect = galleryView.convert(target.rect, to: dropOverlay).insetBy(dx: 2, dy: 2)
                return PaneDropTarget(
                    destination: target.item.url,
                    hovered: target.item,
                    highlightRect: rect,
                    insertionLineY: nil,
                    lineLeading: 0,
                    lineTrailing: 0
                )
            }
            return fallback
        }
    }

    /// Validates a drop and returns the operation plus the user-facing message.
    func dropDecision(urls: [URL], destination: URL, modifier: DropModifier, toTrash: Bool) -> DropDecision {
        let validation = DropValidationRules.validate(
            urls: urls,
            destination: destination,
            destinationName: DisplayFormat.folderName(for: destination),
            modifier: modifier,
            toTrash: toTrash,
            trashDirectory: FavoritesStore.trashURL
        )
        return DropDecision(validation)
    }

    func validateDrop(urls: [URL], destination: URL, modifier: DropModifier, toTrash: Bool) -> NSDragOperation {
        dropDecision(urls: urls, destination: destination, modifier: modifier, toTrash: toTrash).operation
    }

    @discardableResult
    func performDrop(urls: [URL], destination: URL, modifier: DropModifier, toTrash: Bool) -> Bool {
        let decision = dropDecision(urls: urls, destination: destination, modifier: modifier, toTrash: toTrash)
        guard decision.isAllowed else { return false }
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return false }
        if toTrash {
            let trashPrefix = FavoritesStore.trashURL.standardizedFileURL.path + "/"
            let candidates = existing.filter { !$0.standardizedFileURL.path.hasPrefix(trashPrefix) }
            guard !candidates.isEmpty else { return false }
            moveURLsToTrash(candidates)
            return true
        }
        guard let plan = try? DropPlanner.plan(
            sources: existing,
            destinationDirectory: destination,
            modifier: modifier
        ), !plan.actions.isEmpty else { return false }
        let copies = plan.actions.filter { $0.operation == .copy }.map(\.source)
        let moves = plan.actions.filter { $0.operation == .move }.map(\.source)
        let verify = context.settings.copyVerifiesContents
        var enqueued = false
        if !copies.isEmpty {
            if context.transfers.enqueue(sources: copies, destination: destination, operation: .copy, verifyContents: verify) != nil {
                enqueued = true
            }
        }
        if !moves.isEmpty {
            if context.transfers.enqueue(sources: moves, destination: destination, operation: .move, verifyContents: verify) != nil {
                enqueued = true
            }
        }
        if enqueued {
            updateTransferProgress()
            updateStatus()
        }
        return enqueued
    }

    private func validatePaneDrag(_ info: NSDraggingInfo) -> NSDragOperation {
        let urls = DraggedFileURLs.read(from: info.draggingPasteboard)
        return paneHover(urls: urls, at: info.draggingLocation, modifier: dropModifier(for: info))
    }

    private func preparePaneDrag(_ info: NSDraggingInfo) -> Bool {
        let urls = DraggedFileURLs.read(from: info.draggingPasteboard)
        return panePrepare(urls: urls, at: info.draggingLocation, modifier: dropModifier(for: info))
    }

    private func performPaneDrag(_ info: NSDraggingInfo) -> Bool {
        let urls = DraggedFileURLs.read(from: info.draggingPasteboard)
        return panePerform(urls: urls, at: info.draggingLocation, modifier: dropModifier(for: info))
    }

    private func paneDropTarget(at windowPoint: NSPoint) -> PaneDropTarget? {
        guard !model.isVirtual, model.state == .loaded else { return nil }
        let fallback = PaneDropTarget(
            destination: model.currentURL,
            hovered: nil,
            highlightRect: nil,
            insertionLineY: nil,
            lineLeading: 0,
            lineTrailing: 0
        )
        switch model.viewMode {
        case .list:
            let local = listTable.convert(windowPoint, from: nil)
            let row = listTable.row(at: local)
            let visible = listTable.visibleRect
            let leading = dropOverlay.convert(NSPoint(x: visible.minX + 6, y: visible.minY), from: listTable).x
            let trailing = dropOverlay.convert(NSPoint(x: visible.maxX - 6, y: visible.minY), from: listTable).x
            if row >= 0, row < model.items.count {
                let item = model.items[row]
                let rowRect = listTable.rect(ofRow: row)
                if isDropFolder(item) {
                    let rect = listTable.convert(rowRect, to: dropOverlay).insetBy(dx: 3, dy: 1)
                    return PaneDropTarget(
                        destination: item.url,
                        hovered: item,
                        highlightRect: rect,
                        insertionLineY: nil,
                        lineLeading: leading,
                        lineTrailing: trailing
                    )
                }
                let localY = local.y < rowRect.midY ? rowRect.minY : rowRect.maxY
                let overlayY = dropOverlay.convert(NSPoint(x: rowRect.minX, y: localY), from: listTable).y
                let lineY = min(max(dropOverlay.bounds.minY + 2, overlayY), dropOverlay.bounds.maxY - 2)
                return PaneDropTarget(
                    destination: model.currentURL,
                    hovered: nil,
                    highlightRect: nil,
                    insertionLineY: lineY,
                    lineLeading: leading,
                    lineTrailing: trailing
                )
            }
            let overlayPoint = dropOverlay.convert(local, from: listTable)
            let lineY = min(max(dropOverlay.bounds.minY + 2, overlayPoint.y), dropOverlay.bounds.maxY - 2)
            return PaneDropTarget(
                destination: model.currentURL,
                hovered: nil,
                highlightRect: nil,
                insertionLineY: lineY,
                lineLeading: leading,
                lineTrailing: trailing
            )
        case .icons:
            let local = iconCollection.convert(windowPoint, from: nil)
            if let indexPath = iconCollection.indexPathForItem(at: local), indexPath.item < model.items.count {
                let item = model.items[indexPath.item]
                if isDropFolder(item), let attributes = iconCollection.layoutAttributesForItem(at: indexPath) {
                    let rect = dropOverlay.convert(attributes.frame, from: iconCollection).insetBy(dx: 3, dy: 2)
                    return PaneDropTarget(
                        destination: item.url,
                        hovered: item,
                        highlightRect: rect,
                        insertionLineY: nil,
                        lineLeading: 0,
                        lineTrailing: 0
                    )
                }
            }
            return fallback
        case .columns:
            if let target = columnBrowser.dropTarget(atWindowPoint: windowPoint) {
                let rect = columnBrowser.convert(target.rect, to: dropOverlay).insetBy(dx: 2, dy: 1)
                return PaneDropTarget(
                    destination: target.item.url,
                    hovered: target.item,
                    highlightRect: rect,
                    insertionLineY: nil,
                    lineLeading: 0,
                    lineTrailing: 0
                )
            }
            return fallback
        case .gallery:
            if let target = galleryView.folderDropTarget(atWindowPoint: windowPoint) {
                let rect = galleryView.convert(target.rect, to: dropOverlay).insetBy(dx: 2, dy: 2)
                return PaneDropTarget(
                    destination: target.item.url,
                    hovered: target.item,
                    highlightRect: rect,
                    insertionLineY: nil,
                    lineLeading: 0,
                    lineTrailing: 0
                )
            }
            return fallback
        }
    }

    private func paneHover(urls: [URL], at windowPoint: NSPoint, modifier: DropModifier) -> NSDragOperation {
        guard let window = view.window else { return [] }
        if model.isVirtual {
            cancelSpringLoad()
            showRejectedFeedback(
                message: "This is a saved view. Open a folder to drop items",
                at: windowPoint,
                window: window
            )
            return []
        }
        guard model.state == .loaded else {
            cancelSpringLoad()
            showRejectedFeedback(
                message: "This folder is not ready for drops yet",
                at: windowPoint,
                window: window
            )
            return []
        }
        guard let target = paneDropTarget(at: windowPoint) else { return [] }
        let decision = dropDecision(urls: urls, destination: target.destination, modifier: modifier, toTrash: false)
        guard decision.isAllowed, !decision.operation.isEmpty else {
            cancelSpringLoad()
            showRejectedFeedback(message: decision.message, at: windowPoint, window: window)
            return []
        }
        setPaneDropFeedback(target: target, decision: decision, at: windowPoint, window: window)
        scheduleSpringLoad(hovered: target.hovered)
        return decision.operation
    }

    private func panePrepare(urls: [URL], at windowPoint: NSPoint, modifier: DropModifier) -> Bool {
        guard model.state == .loaded, !model.isVirtual, let target = paneDropTarget(at: windowPoint) else { return false }
        let decision = dropDecision(urls: urls, destination: target.destination, modifier: modifier, toTrash: false)
        return decision.isAllowed && !decision.operation.isEmpty
    }

    private func panePerform(urls: [URL], at windowPoint: NSPoint, modifier: DropModifier) -> Bool {
        guard model.state == .loaded, !model.isVirtual, let target = paneDropTarget(at: windowPoint) else {
            clearPaneDropFeedback()
            return false
        }
        let decision = dropDecision(urls: urls, destination: target.destination, modifier: modifier, toTrash: false)
        clearPaneDropFeedback()
        guard decision.isAllowed else { return false }
        return performDrop(urls: urls, destination: target.destination, modifier: modifier, toTrash: false)
    }

    private func setPaneDropFeedback(target: PaneDropTarget, decision: DropDecision, at windowPoint: NSPoint, window: NSWindow) {
        rootView.layer?.borderWidth = 2
        rootView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        if let blended = NSColor.windowBackgroundColor.blended(withFraction: 0.10, of: .controlAccentColor) {
            rootView.layer?.backgroundColor = blended.cgColor
        }
        dropOverlay.feedback = PaneDropOverlayView.Feedback(
            highlightRect: target.highlightRect,
            insertionLineY: target.insertionLineY,
            lineLeading: target.lineLeading,
            lineTrailing: target.lineTrailing,
            tint: .controlAccentColor
        )
        dropStatusText = decision.message
        updateStatus()
        context.dragFeedback.show(message: decision.message, allowed: true, at: windowPoint, in: window)
    }

    private func showRejectedFeedback(message: String, at windowPoint: NSPoint, window: NSWindow) {
        highlightPaneOnly()
        dropOverlay.feedback = nil
        dropStatusText = message
        updateStatus()
        context.dragFeedback.show(message: message, allowed: false, at: windowPoint, in: window)
    }

    private func highlightPaneOnly() {
        rootView.layer?.borderWidth = 0
        rootView.layer?.borderColor = nil
        rootView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    private func clearPaneDropHighlight() {
        guard isViewLoaded else { return }
        highlightPaneOnly()
        dropOverlay.feedback = nil
        dropStatusText = nil
        cancelSpringLoad()
        updateStatus()
    }

    private func clearPaneDropFeedback() {
        guard isViewLoaded else { return }
        clearPaneDropHighlight()
        if let window = view.window {
            context.dragFeedback.hide(in: window)
        } else {
            context.dragFeedback.hide()
        }
    }

    private func scheduleSpringLoad(hovered: FileItem?) {
        guard let hovered, hovered.isDirectory, !hovered.isSymbolicLink else {
            cancelSpringLoad()
            return
        }
        let path = hovered.url.standardizedFileURL.path
        if path == model.currentURL.standardizedFileURL.path {
            cancelSpringLoad()
            return
        }
        if springTargetPath == path { return }
        cancelSpringLoad()
        springTargetPath = path
        springTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, !Task.isCancelled else { return }
            self.springTask = nil
            self.springTargetPath = nil
            guard !self.model.isVirtual, FileManager.default.fileExists(atPath: path) else { return }
            self.model.navigate(to: URL(fileURLWithPath: path, isDirectory: true))
            self.focusFileViewAfterNavigation()
        }
    }

    private func cancelSpringLoad() {
        springTask?.cancel()
        springTask = nil
        springTargetPath = nil
    }

    // MARK: Quick Look

    private var quickLookItems: [FileItem]?

    private var quickLookSelectedItems: [FileItem] {
        quickLookItems ?? model.selectedItems
    }

    func toggleQuickLook(items: [FileItem]? = nil) {
        guard !model.isShowingStaleContent else { return }
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            if let source = panel.dataSource as? FilePaneViewController, source === self {
                quickLookItems = nil
                panel.orderOut(nil)
                return
            }
        }
        let selected = items ?? model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        quickLookItems = items
        activate()
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    private func refreshQuickLookIfOwned() {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible,
              let source = panel.dataSource as? FilePaneViewController, source === self else { return }
        if quickLookItems == nil, model.selectedItems.isEmpty {
            panel.orderOut(nil)
            return
        }
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
    }

    private func stopQuickLookIfOwned() {
        guard let panel = QLPreviewPanel.shared(),
              let source = panel.dataSource as? FilePaneViewController, source === self else { return }
        quickLookItems = nil
        panel.orderOut(nil)
        panel.dataSource = nil
        panel.delegate = nil
    }
}

// MARK: - Automation hooks

extension FilePaneViewController {
    func auditResolveModifier(sourceMask: NSDragOperation, override: DropModifier?) -> DropModifier {
        if let override { return override }
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        let hasCopy = sourceMask.contains(.copy)
        let hasMove = sourceMask.contains(.move)
        if hasCopy && !hasMove { return .copy }
        if hasMove && !hasCopy { return .move }
        return .none
    }

    func auditIconCell(forItemID id: FileItem.ID) -> FileCollectionViewItem? {
        guard model.viewMode == .icons,
              let index = model.items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: index, section: 0)
        view.layoutSubtreeIfNeeded()
        iconCollection.scrollToItems(at: Set([indexPath]), scrollPosition: [])
        iconCollection.layoutSubtreeIfNeeded()
        return iconCollection.item(at: indexPath) as? FileCollectionViewItem
    }

    func auditColumnContextMenu(forItemID id: FileItem.ID) -> NSMenu? {
        guard model.viewMode == .columns else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let point = columnBrowser.auditWindowPoint(forItemID: id),
              let event = NSEvent.mouseEvent(
                  with: .rightMouseDown,
                  location: point,
                  modifierFlags: [],
                  timestamp: 0,
                  windowNumber: view.window?.windowNumber ?? 0,
                  context: nil,
                  eventNumber: 0,
                  clickCount: 1,
                  pressure: 0
              ) else { return nil }
        return columnBrowser.auditMenu(for: event)
    }

    func auditColumnItemID(named name: String) -> FileItem.ID? {
        columnBrowser.auditItemID(named: name)
    }

    func auditContextConvertSources(forItemID id: FileItem.ID, targetTitle: String) -> [URL]? {
        guard let item = model.items.first(where: { $0.id == id }),
              let event = NSEvent.mouseEvent(
                  with: .rightMouseDown,
                  location: NSPoint(x: 10, y: 10),
                  modifierFlags: [],
                  timestamp: 0,
                  windowNumber: view.window?.windowNumber ?? 0,
                  context: nil,
                  eventNumber: 0,
                  clickCount: 1,
                  pressure: 0
              ),
              let menu = contextMenu(for: item, event: event),
              let convertItem = menu.items.first(where: { $0.submenu != nil && $0.title.hasPrefix("Convert to") }),
              let targetItem = convertItem.submenu?.items.first(where: { $0.title == targetTitle }) else { return nil }
        return convertSources(for: targetItem)
    }

    func auditWindowPoint(forItemID id: FileItem.ID) -> NSPoint? {
        guard let index = model.items.firstIndex(where: { $0.id == id }) else { return nil }
        view.layoutSubtreeIfNeeded()
        switch model.viewMode {
        case .list:
            listTable.scrollRowToVisible(index)
            view.layoutSubtreeIfNeeded()
            let rect = listTable.rect(ofRow: index)
            guard rect.height > 0 else { return nil }
            return listTable.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        case .icons:
            let indexPath = IndexPath(item: index, section: 0)
            iconCollection.scrollToItems(at: Set([indexPath]), scrollPosition: [])
            iconCollection.layoutSubtreeIfNeeded()
            guard let attributes = iconCollection.layoutAttributesForItem(at: indexPath) else { return nil }
            return iconCollection.convert(NSPoint(x: attributes.frame.midX, y: attributes.frame.midY), to: nil)
        case .columns:
            return columnBrowser.windowPoint(forItemID: id)
        case .gallery:
            return galleryView.windowPoint(forItemID: id)
        }
    }

    func auditHoverDrop(
        urls: [URL],
        at windowPoint: NSPoint,
        sourceMask: NSDragOperation = [.copy, .move],
        modifier: DropModifier? = nil
    ) -> NSDragOperation {
        paneHover(urls: urls, at: windowPoint, modifier: auditResolveModifier(sourceMask: sourceMask, override: modifier))
    }

    func auditPrepareDrop(
        urls: [URL],
        at windowPoint: NSPoint,
        sourceMask: NSDragOperation = [.copy, .move],
        modifier: DropModifier? = nil
    ) -> Bool {
        panePrepare(urls: urls, at: windowPoint, modifier: auditResolveModifier(sourceMask: sourceMask, override: modifier))
    }

    func auditPerformDrop(
        urls: [URL],
        at windowPoint: NSPoint,
        sourceMask: NSDragOperation = [.copy, .move],
        modifier: DropModifier? = nil
    ) -> Bool {
        panePerform(urls: urls, at: windowPoint, modifier: auditResolveModifier(sourceMask: sourceMask, override: modifier))
    }

    func auditExitDrop() {
        clearPaneDropFeedback()
    }

    func auditDropDestinationView() -> NSView {
        switch model.viewMode {
        case .list: return listTable
        case .icons: return iconCollection
        case .columns: return columnBrowser
        case .gallery: return galleryView
        }
    }

    func auditDestinationAcceptsFileURLs() -> Bool {
        rootView.registeredDraggedTypes.contains(.fileURL)
            && auditDropDestinationView().registeredDraggedTypes.contains(.fileURL)
    }

    func auditSourceURLsForSelection() -> [URL] {
        switch model.viewMode {
        case .list:
            return listTable.selectedRowIndexes.compactMap { row in
                guard row >= 0, row < model.items.count else { return nil }
                guard let writer = self.tableView(listTable, pasteboardWriterForRow: row) as? NSURL else { return nil }
                return (writer as URL).standardizedFileURL
            }
        case .icons:
            guard let pressedID = model.items.first(where: { model.selectedIDs.contains($0.id) })?.id else { return [] }
            return iconDraggedItems(forPressedID: pressedID).map { $0.url.standardizedFileURL }
        case .columns:
            guard let firstID = model.items.first(where: { model.selectedIDs.contains($0.id) })?.id else { return [] }
            return columnBrowser.finalColumnPasteboardURLs(forItemID: firstID)
        case .gallery:
            guard let firstID = model.items.first(where: { model.selectedIDs.contains($0.id) })?.id else { return [] }
            return galleryView.dragURLs(forItemID: firstID)
        }
    }

    func auditSetSelection(_ ids: Set<FileItem.ID>) {
        model.selectedIDs = ids
        syncSelectionToViews()
    }

    func auditDropOverlayHasFeedback() -> Bool {
        !dropOverlay.isHidden && dropOverlay.feedback != nil
    }

    func auditDropOverlayHasCellHighlight() -> Bool {
        dropOverlay.feedback?.highlightRect != nil
    }

    func auditDropOverlayHasInsertionLine() -> Bool {
        dropOverlay.feedback?.insertionLineY != nil
    }

    func auditPaneBorderIsHighlighted() -> Bool {
        (rootView.layer?.borderWidth ?? 0) >= 1.5
    }

    func auditClearIconDragState() {
        iconDragStarted = false
        iconDragActive = false
        iconPressedItemID = nil
        iconMouseDownPoint = nil
        iconPendingCollapseID = nil
    }

    func auditTransferControlsVisible() -> Bool {
        !transferIndicator.isHidden && !cancelTransferButton.isHidden
    }

    func auditCancelActiveTransfer() {
        cancelActiveTransfer(nil)
    }

    func auditStatusText() -> String {
        statusLabel.stringValue
    }

    func auditFileViewIsFirstResponder() -> Bool {
        guard let responder = view.window?.firstResponder else { return false }
        switch model.viewMode {
        case .list:
            return responder === listTable
        case .icons:
            return responder === iconCollection
        case .columns:
            return responder === columnBrowser
        case .gallery:
            return responder === galleryView
        }
    }

    func auditRenderedMatchesModel() -> Bool {
        guard isViewLoaded else { return false }
        return renderedItems == model.items
            && renderedMode == model.viewMode
            && renderedLocationKey == currentLocationKey
    }

    func auditOverlayTitle() -> String? {
        overlayView.isHidden ? nil : overlayView.auditTitle()
    }

    @discardableResult
    func auditRenameSelection(to newName: String) -> Bool {
        guard model.selectedItems.count == 1 else { return false }
        beginRenameSelection()
        guard renamingItem != nil, !renameField.isHidden else { return false }
        renameField.stringValue = newName
        commitRename()
        return true
    }

    func auditEjectButtonVisible() -> Bool {
        !ejectButton.isHidden
    }

    func auditEjectSpinnerVisible() -> Bool {
        !ejectSpinner.isHidden
    }

    func auditContextMenuHasEject() -> Bool {
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) else { return false }
        guard let menu = contextMenu(for: nil, event: event) else { return false }
        return menu.items.contains { $0.action == #selector(ejectVolumeFromMenuAction(_:)) }
    }

    /// Scroll range of the list view for the performance audit. The audit
    /// scrolls the real scroll view and forces a display pass per step.
    func auditListScrollRange() -> (maxY: CGFloat, documentHeight: CGFloat, viewportHeight: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let viewport = listScroll.contentView.bounds.height
        let document = max(listTable.frame.height, listTable.intrinsicContentSize.height)
        return (max(0, document - viewport), document, viewport)
    }

    @discardableResult
    func auditScrollList(fraction: CGFloat) -> Bool {
        let range = auditListScrollRange()
        guard range.maxY > 0 else { return false }
        let clamped = min(1, max(0, fraction))
        listScroll.contentView.scroll(to: NSPoint(x: 0, y: range.maxY * clamped))
        listScroll.reflectScrolledClipView(listScroll.contentView)
        return true
    }

    func auditIconScrollRange() -> (maxY: CGFloat, documentHeight: CGFloat, viewportHeight: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let viewport = iconScroll.contentView.bounds.height
        let content = (iconCollection.collectionViewLayout as? AdaptiveIconFlowLayout)?.collectionViewContentSize.height ?? iconCollection.frame.height
        let document = max(content, iconCollection.frame.height)
        return (max(0, document - viewport), document, viewport)
    }

    @discardableResult
    func auditScrollIcons(fraction: CGFloat) -> Bool {
        let range = auditIconScrollRange()
        guard range.maxY > 0 else { return false }
        let clamped = min(1, max(0, fraction))
        iconScroll.contentView.scroll(to: NSPoint(x: 0, y: range.maxY * clamped))
        iconScroll.reflectScrolledClipView(iconScroll.contentView)
        return true
    }

    func auditLayoutViolations() -> [String] {
        var problems: [String] = []
        if model.viewMode == .list {
            fitListColumns()
        }
        let paneBounds = view.bounds
        func check(_ v: NSView, _ name: String) {
            guard !v.isHidden else { return }
            let rect = v.convert(v.bounds, to: view)
            if rect.minX < -1.5 || rect.minY < -1.5 || rect.maxX > paneBounds.maxX + 1.5 || rect.maxY > paneBounds.maxY + 1.5 {
                problems.append("\(name) frame \(NSStringFromRect(rect)) exceeds pane \(NSStringFromRect(paneBounds))")
            }
        }
        check(headerView, "header")
        check(contentView, "content")
        check(statusBar, "statusBar")
        check(dropOverlay, "dropOverlay")
        if model.viewMode == .list {
            let columns = listTable.tableColumns
            let total = columns.reduce(CGFloat(0)) { $0 + $1.width }
            if total > listTable.bounds.width + 1.5 {
                problems.append("list columns total \(Int(total)) exceeds table width \(Int(listTable.bounds.width))")
            }
            if listTable.frame.width > listScroll.contentSize.width + 1.5 {
                problems.append("list table width \(Int(listTable.frame.width)) exceeds scroll content \(Int(listScroll.contentSize.width)) (pane \(Int(paneBounds.width)), scroll \(Int(listScroll.frame.width)), clip \(Int(listScroll.contentView.bounds.width)), columns \(columns.map { Int($0.width) }))")
            }
            if let header = listTable.headerView, !header.isHidden {
                let headerRect = header.convert(header.bounds, to: view)
                if headerRect.maxX > paneBounds.maxX + 1.5 {
                    problems.append("list header exceeds pane width (header \(NSStringFromRect(headerRect)), pane \(NSStringFromRect(paneBounds)))")
                }
            }
        }
        if model.viewMode == .icons, iconViewConfigured {
            if iconCollection.frame.width > iconScroll.contentSize.width + 1.5 {
                problems.append("icon collection width \(Int(iconCollection.frame.width)) exceeds scroll content \(Int(iconScroll.contentSize.width))")
            }
        }
        return problems
    }
}

// MARK: - Table view

extension FilePaneViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        model.items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, row >= 0, row < model.items.count else { return nil }
        let item = model.items[row]
        switch tableColumn.identifier.rawValue {
        case "name":
            let cell = (tableView.makeView(withIdentifier: NameCellView.identifier, owner: nil) as? NameCellView) ?? NameCellView(frame: .zero)
            cell.configure(item: item, icon: context.thumbnails.icon(for: item), tags: item.tags)
            return cell
        case "date":
            let cell = textCell(tableView)
            cell.configure(text: DisplayFormat.date(item.modificationDate))
            return cell
        case "size":
            let cell = textCell(tableView)
            cell.configure(text: item.isDirectory ? "--" : DisplayFormat.bytes(item.size), alignment: .right)
            return cell
        case "kind":
            let cell = textCell(tableView)
            cell.configure(text: item.kind)
            return cell
        case "tags":
            let cell = (tableView.makeView(withIdentifier: TagsCellView.identifier, owner: nil) as? TagsCellView) ?? TagsCellView(frame: .zero)
            cell.configure(tags: item.tags)
            return cell
        default:
            return nil
        }
    }

    private func textCell(_ tableView: NSTableView) -> TextCellView {
        (tableView.makeView(withIdentifier: TextCellView.identifier, owner: nil) as? TextCellView) ?? TextCellView(frame: .zero)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let ids = selectionFromList()
        if ids != model.selectedIDs {
            activate()
            model.selectedIDs = ids
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0, row < model.items.count else { return nil }
        return model.items[row].url as NSURL
    }
}

// MARK: - Collection view

extension FilePaneViewController: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        model.items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = model.items[indexPath.item]
        let itemID = item.id
        let cell = collectionView.makeItem(withIdentifier: FileCollectionViewItem.identifier, for: indexPath)
        if let fileCell = cell as? FileCollectionViewItem {
            let image = iconThumbnails[item.id] ?? context.thumbnails.icon(for: item)
            fileCell.configure(item: item, icon: image, tags: item.tags)
            fileCell.onClick = { [weak self] event in
                self?.handleIconClick(itemID: itemID, event: event)
            }
            fileCell.onDoubleClick = { [weak self] _ in
                guard let self, let current = self.model.items.first(where: { $0.id == itemID }) else { return }
                self.activate()
                self.open(current)
            }
            fileCell.onDrag = { [weak self] event in
                self?.handleIconDrag(event: event, sourceView: fileCell.dragSourceView)
            }
            fileCell.onMouseUp = { [weak self] _ in
                self?.handleIconMouseUp()
            }
            fileCell.onMenu = { [weak self] event in
                guard let self, let current = self.model.items.first(where: { $0.id == itemID }) else { return nil }
                self.activate()
                if !self.model.selectedIDs.contains(current.id) {
                    self.model.selectedIDs = [current.id]
                    self.iconAnchorID = current.id
                }
                return self.contextMenu(for: current, event: event)
            }
            fileCell.onDragEnded = { [weak self] in
                self?.iconDragActive = false
                self?.iconDragStarted = false
                self?.iconPressedItemID = nil
            }
            fileCell.onConversionMouseDown = { [weak self] event in
                self?.handleIconConversionMouseDown(itemID: itemID, event: event) ?? false
            }
            fileCell.onConversionMouseDragged = { [weak self] event in
                self?.handleConversionDrag(event) ?? false
            }
            fileCell.onConversionMouseUp = { [weak self] event in
                self?.handleConversionEnd(event) ?? false
            }
        }
        return cell
    }

    private func handleIconClick(itemID: FileItem.ID, event: NSEvent) {
        guard let index = model.index(for: itemID), model.items.indices.contains(index) else { return }
        activate()
        view.window?.makeFirstResponder(iconCollection)
        let item = model.items[index]
        let id = item.id
        iconPressedItemID = id
        iconMouseDownPoint = event.locationInWindow
        iconDragStarted = false
        iconDragActive = false
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            var next = model.selectedIDs
            if next.contains(id) {
                next.remove(id)
                if iconAnchorID == id { iconAnchorID = nil }
            } else {
                next.insert(id)
                iconAnchorID = id
            }
            iconPendingCollapseID = nil
            model.selectedIDs = next
        } else if flags.contains(.shift), let anchorID = iconAnchorID,
                  let anchorIndex = model.items.firstIndex(where: { $0.id == anchorID }) {
            let low = min(anchorIndex, index)
            let high = max(anchorIndex, index)
            iconPendingCollapseID = nil
            model.selectedIDs = Set(model.items[low...high].map(\.id))
        } else {
            if model.selectedIDs.contains(id) {
                iconPendingCollapseID = id
                iconAnchorID = id
            } else {
                iconPendingCollapseID = nil
                iconAnchorID = id
                model.selectedIDs = [id]
            }
        }
    }

    private func handleIconMouseUp() {
        let shouldCollapse = !iconDragActive && !iconDragStarted
        let pending = iconPendingCollapseID
        iconMouseDownPoint = nil
        iconPressedItemID = nil
        iconPendingCollapseID = nil
        iconDragStarted = false
        iconDragActive = false
        guard shouldCollapse, let pending, model.selectedIDs.count > 1 else { return }
        model.selectedIDs = [pending]
        iconAnchorID = pending
    }

    private func iconDraggedItems(forPressedID pressedID: FileItem.ID) -> [FileItem] {
        if model.selectedIDs.contains(pressedID) {
            return model.selectedItems
        }
        if let item = model.items.first(where: { $0.id == pressedID }) {
            return [item]
        }
        return []
    }

    private func handleIconDrag(event: NSEvent, sourceView: FileItemRootView) {
        guard !iconDragStarted,
              let start = iconMouseDownPoint,
              let pressedID = iconPressedItemID else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        guard dx * dx + dy * dy > 16 else { return }
        iconDragStarted = true
        iconDragActive = true
        iconPendingCollapseID = nil
        let dragged = iconDraggedItems(forPressedID: pressedID)
        guard !dragged.isEmpty else { return }
        let local = sourceView.convert(event.locationInWindow, from: nil)
        let draggingItems: [NSDraggingItem] = dragged.enumerated().map { index, draggedItem in
            let draggingItem = NSDraggingItem(pasteboardWriter: draggedItem.url as NSURL)
            let image = iconThumbnails[draggedItem.id] ?? context.thumbnails.icon(for: draggedItem)
            let offset = CGFloat(index) * 6
            draggingItem.setDraggingFrame(
                NSRect(x: local.x - 28 + offset, y: local.y - 28 + offset, width: 56, height: 56),
                contents: image
            )
            return draggingItem
        }
        sourceView.beginDraggingSession(with: draggingItems, event: event, source: sourceView)
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard !isSyncingSelection else { return }
        let ids = selectionFromCollection()
        if ids != model.selectedIDs {
            activate()
            model.selectedIDs = ids
        }
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        guard !isSyncingSelection else { return }
        let ids = selectionFromCollection()
        if ids != model.selectedIDs {
            activate()
            model.selectedIDs = ids
        }
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < model.items.count else { return nil }
        return model.items[indexPath.item].url as NSURL
    }
}

// MARK: - Quick Look panel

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

// MARK: - Empty state view

/// Grid layout for the icon view. It computes item frames directly instead of
/// relying on NSCollectionViewFlowLayout, whose width validation warns during
/// transient pane widths and under reserved scroll bar space.
final class AdaptiveIconFlowLayout: NSCollectionViewLayout {
    private(set) var itemSize = NSSize(width: 112, height: 114)
    private(set) var sectionInset = NSEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
    private(set) var interitemSpacing: CGFloat = 10
    private(set) var lineSpacing: CGFloat = 10

    private(set) var columnCount = 1
    private var itemCount = 0
    private var contentSize = NSSize.zero
    private var layoutWidth: CGFloat = -1
    private var needsPrepare = true
    private var gridWidth: CGFloat = 0
    private var originX: CGFloat = 0

    private func recomputeItemSize(forWidth width: CGFloat, height: CGFloat) -> Bool {
        let oldSize = itemSize
        let oldInset = sectionInset
        let oldSpacing = interitemSpacing
        if width > 1 {
            let metrics = LayoutMath.iconItemLayout(
                availableWidth: Double(width),
                availableHeight: Double(height)
            )
            itemSize = NSSize(width: metrics.width, height: metrics.height)
            sectionInset = NSEdgeInsets(
                top: metrics.verticalInset,
                left: metrics.horizontalInset,
                bottom: metrics.verticalInset,
                right: metrics.horizontalInset
            )
            interitemSpacing = metrics.spacing
            lineSpacing = 10
        } else {
            itemSize = NSSize(width: 1, height: 1)
            sectionInset = NSEdgeInsets()
        }
        return oldSize != itemSize || oldInset.top != sectionInset.top || oldInset.left != sectionInset.left
            || oldSpacing != interitemSpacing
    }

    @discardableResult
    func applyMetrics(forWidth width: CGFloat, height: CGFloat) -> Bool {
        let changed = recomputeItemSize(forWidth: width, height: height)
        if changed {
            needsPrepare = true
        }
        return changed
    }

    override func prepare() {
        super.prepare()
        recomputeGeometry()
    }

    private func recomputeGeometry() {
        needsPrepare = false
        guard let collectionView else {
            contentSize = .zero
            layoutWidth = -1
            itemCount = 0
            columnCount = 1
            return
        }
        let width = collectionView.bounds.width
        layoutWidth = width
        itemCount = collectionView.numberOfItems(inSection: 0)
        let inset = sectionInset
        let available = max(1, width - inset.left - inset.right)
        let itemWidth = max(1, min(itemSize.width, available - 1))
        let itemHeight = itemSize.height
        columnCount = max(1, Int(floor((available + interitemSpacing) / (itemWidth + interitemSpacing))))
        let rows = itemCount == 0 ? 0 : Int(ceil(Double(itemCount) / Double(columnCount)))
        gridWidth = CGFloat(columnCount) * itemWidth + CGFloat(max(0, columnCount - 1)) * interitemSpacing
        originX = inset.left + max(0, (available - gridWidth) / 2)
        let contentHeight: CGFloat
        if itemCount == 0 {
            contentHeight = 0
        } else {
            contentHeight = inset.top + CGFloat(rows) * itemHeight
                + CGFloat(max(0, rows - 1)) * lineSpacing + inset.bottom
        }
        contentSize = NSSize(width: width, height: contentHeight)
    }

    private func ensureGeometry() {
        if needsPrepare || abs((collectionView?.bounds.width ?? 0) - layoutWidth) > 0.01 {
            recomputeGeometry()
        }
    }

    private func itemWidthForLayout() -> CGFloat {
        let available = max(1, layoutWidth - sectionInset.left - sectionInset.right)
        return max(1, min(itemSize.width, available - 1))
    }

    private func frame(for index: Int) -> NSRect {
        let itemWidth = itemWidthForLayout()
        let row = index / columnCount
        let column = index % columnCount
        return NSRect(
            x: originX + CGFloat(column) * (itemWidth + interitemSpacing),
            y: sectionInset.top + CGFloat(row) * (itemSize.height + lineSpacing),
            width: itemWidth,
            height: itemSize.height
        )
    }

    override var collectionViewContentSize: NSSize {
        ensureGeometry()
        return contentSize
    }

    /// Item indexes intersecting a rect in collection coordinates. Used for
    /// thumbnail requests without enumerating all items.
    func visibleItemIndexes(in rect: NSRect) -> [Int] {
        ensureGeometry()
        guard itemCount > 0 else { return [] }
        let rowPitch = itemSize.height + lineSpacing
        guard rowPitch > 1 else { return [] }
        let firstRow = max(0, Int(floor((rect.minY - sectionInset.top) / rowPitch)))
        let lastRow = min(max(0, Int(ceil((rect.maxY - sectionInset.top) / rowPitch))), (itemCount - 1) / columnCount)
        guard firstRow <= lastRow else { return [] }
        var indexes: [Int] = []
        indexes.reserveCapacity((lastRow - firstRow + 1) * columnCount)
        for row in firstRow...lastRow {
            let base = row * columnCount
            for column in 0..<columnCount {
                let index = base + column
                guard index < itemCount else { break }
                if frame(for: index).intersects(rect) {
                    indexes.append(index)
                }
            }
        }
        return indexes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        ensureGeometry()
        let indexes = visibleItemIndexes(in: rect)
        var result: [NSCollectionViewLayoutAttributes] = []
        result.reserveCapacity(indexes.count)
        for index in indexes {
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
            attributes.frame = frame(for: index)
            result.append(attributes)
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        ensureGeometry()
        guard indexPath.item >= 0, indexPath.item < itemCount else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: indexPath.item, section: 0))
        attributes.frame = frame(for: indexPath.item)
        return attributes
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: NSCollectionView.SupplementaryElementKind,
        at indexPath: IndexPath
    ) -> NSCollectionViewLayoutAttributes? {
        nil
    }

    override func layoutAttributesForDecorationView(
        ofKind elementKind: NSCollectionView.DecorationElementKind,
        at indexPath: IndexPath
    ) -> NSCollectionViewLayoutAttributes? {
        nil
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - layoutWidth) > 0.01
    }

    override func invalidateLayout() {
        super.invalidateLayout()
        needsPrepare = true
    }
}

final class PaneEmptyStateView: NSView {
    var onAction: (() -> Void)?

    func auditTitle() -> String {
        titleLabel.stringValue
    }

    private let spinner = NSProgressIndicator()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let actionButton = NSButton(title: "Action", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .tertiaryLabelColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.textColor = .labelColor
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.cell?.wraps = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.alignment = .center
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.maximumNumberOfLines = 3
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.cell?.wraps = true
        subtitleLabel.preferredMaxLayoutWidth = 300
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.bezelStyle = .rounded
        actionButton.target = self
        actionButton.action = #selector(actionClicked)

        let stack = NSStackView(views: [spinner, iconView, titleLabel, subtitleLabel, actionButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),
            spinner.widthAnchor.constraint(equalToConstant: 24),
            spinner.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    func show(symbol: String?, title: String, subtitle: String, actionTitle: String?, showsSpinner: Bool) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        if showsSpinner {
            spinner.isHidden = false
            spinner.startAnimation(nil)
            iconView.isHidden = true
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = symbol == nil
            if let symbol {
                iconView.image = SystemSymbol.image(symbol, pointSize: 40, weight: .ultraLight)
            }
        }
        if let actionTitle {
            actionButton.title = actionTitle
            actionButton.isHidden = false
        } else {
            actionButton.isHidden = true
        }
    }

    @objc private func actionClicked() {
        onAction?()
    }
}

// MARK: - Conversion donut gesture

extension FilePaneViewController {
    private func conversionScreenPoint(for event: NSEvent) -> NSPoint {
        if let window = event.window ?? view.window {
            return window.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }

    private func isGestureModifier(_ event: NSEvent) -> Bool {
        auditGestureModifierMatches(event.modifierFlags)
    }

    private func modifierFlag(for modifier: ConversionGestureModifier) -> NSEvent.ModifierFlags {
        switch modifier {
        case .option: return .option
        case .control: return .control
        case .command: return .command
        case .shift: return .shift
        }
    }

    /// Checks the modifier picker: the chosen modifier must be down and no
    /// other chord modifier may be held.

    private func beginConversionGesture(at screenPoint: NSPoint, sources: [URL]) -> Bool {
        activate()
        return context.conversion.beginDonutGesture(sources: sources, atScreenPoint: screenPoint, modifierHeld: true)
    }

    func handleListConversionMouseDown(_ event: NSEvent) -> Bool {
        guard let window = view.window, isGestureModifier(event) else { return false }
        let point = listTable.convert(event.locationInWindow, from: nil)
        let row = listTable.row(at: point)
        guard row >= 0, row < model.items.count else { return false }
        let item = model.items[row]
        let alreadySelected = model.selectedIDs.contains(item.id)
        let sources: [URL]
        if alreadySelected {
            sources = model.selectedItems.map(\.url)
            conversionPendingCollapseID = model.selectedIDs.count > 1 ? item.id : nil
        } else {
            conversionPendingCollapseID = nil
            model.selectedIDs = [item.id]
            sources = [item.url]
        }
        window.makeFirstResponder(listTable)
        guard beginConversionGesture(at: conversionScreenPoint(for: event), sources: sources) else { return false }
        return true
    }

    func handleIconConversionMouseDown(itemID: FileItem.ID, event: NSEvent) -> Bool {
        guard let window = view.window, isGestureModifier(event),
              let item = model.items.first(where: { $0.id == itemID }) else { return false }
        activate()
        window.makeFirstResponder(iconCollection)
        let alreadySelected = model.selectedIDs.contains(item.id)
        if !alreadySelected {
            model.selectedIDs = [item.id]
            iconAnchorID = item.id
            conversionPendingCollapseID = nil
        } else {
            conversionPendingCollapseID = model.selectedIDs.count > 1 ? item.id : nil
        }
        let sources = iconDraggedItems(forPressedID: item.id).map(\.url)
        guard beginConversionGesture(at: conversionScreenPoint(for: event), sources: sources) else { return false }
        iconPressedItemID = item.id
        iconMouseDownPoint = event.locationInWindow
        iconDragStarted = false
        iconDragActive = false
        iconPendingCollapseID = nil
        return true
    }

    func handleColumnConversionMouseDown(_ event: NSEvent, items: [FileItem]) -> Bool {
        guard let window = view.window, isGestureModifier(event), let first = items.first else { return false }
        window.makeFirstResponder(columnBrowser)
        conversionPendingCollapseID = items.count > 1 ? first.id : nil
        return beginConversionGesture(at: conversionScreenPoint(for: event), sources: items.map(\.url))
    }

    func handleGalleryConversionMouseDown(_ event: NSEvent, pressed: FileItem, selected: [FileItem]) -> Bool {
        guard let window = view.window, isGestureModifier(event) else { return false }
        window.makeFirstResponder(galleryView)
        conversionPendingCollapseID = selected.count > 1 ? pressed.id : nil
        let sources = selected.isEmpty ? [pressed.url] : selected.map(\.url)
        return beginConversionGesture(at: conversionScreenPoint(for: event), sources: sources)
    }

    func handleConversionDrag(_ event: NSEvent) -> Bool {
        guard context.conversion.isDonutGestureActive else { return false }
        context.conversion.updateDonutGesture(atScreenPoint: conversionScreenPoint(for: event))
        return true
    }

    func handleConversionEnd(_ event: NSEvent) -> Bool {
        guard context.conversion.isDonutGestureActive else {
            conversionPendingCollapseID = nil
            auditClearIconDragState()
            return false
        }
        let outcome = context.conversion.endDonutGesture(
            atScreenPoint: conversionScreenPoint(for: event),
            modifierHeld: isGestureModifier(event)
        )
        finishConversionGesture(outcome)
        auditClearIconDragState()
        return true
    }

    private func finishConversionGesture(_ outcome: ConversionGestureOutcome) {
        if case .click = outcome, let pending = conversionPendingCollapseID,
           model.selectedIDs.count > 1, model.selectedIDs.contains(pending) {
            model.selectedIDs = [pending]
            if model.viewMode == .icons { iconAnchorID = pending }
        }
        conversionPendingCollapseID = nil
    }

    /// True when the event flags contain the configured gesture modifier and
    /// no other chord modifier.
    func auditGestureModifierMatches(_ flags: NSEvent.ModifierFlags) -> Bool {
        let modifier = context.conversion.options.gestureModifier
        let cleaned = flags.intersection(.deviceIndependentFlagsMask)
        let required = modifierFlag(for: modifier)
        guard cleaned.contains(required) else { return false }
        let others: [NSEvent.ModifierFlags] = [.option, .control, .command, .shift]
        return !others.contains { $0 != required && cleaned.contains($0) }
    }

    enum ConvertEntryKind: String {
        case donut
        case menu
        case none
    }

    /// Decides what the File menu, toolbar and shortcut do for the given
    /// files: open the donut when it is on, otherwise show Convert to.
    func convertEntryKind(for sources: [URL]) -> ConvertEntryKind {
        guard context.conversion.isSwitchOn("enabled"),
              context.conversion.isSwitchOn("entry.menuAndToolbar"),
              !sources.isEmpty,
              let plan = context.conversion.actionPlan(for: sources),
              plan.isEnabled else { return .none }
        if context.conversion.isSwitchOn("entry.dragGesture") {
            let slots = DonutBuilder.slots(for: plan, groupsEnabled: context.conversion.isSwitchOn("ui.groups"))
            if !slots.isEmpty { return .donut }
        }
        return .menu
    }

    func auditConvertEntryKind() -> String {
        convertEntryKind(for: model.selectedItems.map(\.url)).rawValue
    }

    /// Runs the File menu, toolbar or shortcut entry for the selection.
    func performConvertEntry() {
        guard view.window != nil else { return }
        activate()
        let sources = model.selectedItems.map(\.url)
        switch convertEntryKind(for: sources) {
        case .donut:
            openConversionDonut()
        case .menu:
            presentConvertMenu(for: sources, at: nil)
        case .none:
            NSSound.beep()
        }
    }

    /// Shows the Convert to menu for an explicit file list. Used when the
    /// donut is off and by the Finder Service handler.
    func presentConvertMenu(for sources: [URL], at screenPoint: NSPoint?) {
        guard context.conversion.isSwitchOn("enabled"),
              context.conversion.isSwitchOn("entry.menuAndToolbar") || screenPoint != nil,
              let plan = context.conversion.actionPlan(for: sources),
              plan.isEnabled else {
            NSSound.beep()
            return
        }
        convertMenuSources = plan.sources
        let title = ConversionLocalizer.text(.convertToEllipsis, language: context.conversion.conversionLanguage)
        let menu = buildConvertSubmenu(plan: plan, title: title, targets: [])
        guard !menu.items.isEmpty else { return }
        let origin: NSPoint
        if let screenPoint, let window = view.window {
            origin = view.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        } else {
            origin = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        }
        menu.popUp(positioning: nil, at: origin, in: view)
    }

    /// Audit helper: builds the Convert to menu the entry point would show
    /// without opening a modal menu.
    func auditConvertMenuTitles(for sources: [URL]) -> [String]? {
        guard context.conversion.isSwitchOn("enabled"),
              let plan = context.conversion.actionPlan(for: sources),
              plan.isEnabled else { return nil }
        return buildConvertSubmenu(plan: plan, title: "Convert to…", targets: []).items.map(\.title)
    }

    /// Audit helper: layout direction of the Convert to menu for a selection.
    func auditConvertMenuLayoutDirection(for sources: [URL]) -> String? {
        guard context.conversion.isSwitchOn("enabled"),
              let plan = context.conversion.actionPlan(for: sources) else { return nil }
        let title = ConversionLocalizer.text(.convertToEllipsis, language: context.conversion.conversionLanguage)
        let menu = buildConvertSubmenu(plan: plan, title: title, targets: [])
        return menu.userInterfaceLayoutDirection == .rightToLeft ? "rtl" : "ltr"
    }

    /// Audit helper: localized placeholder or menu title for a selection.
    func auditConvertMenuTitle(for sources: [URL]) -> String? {
        guard context.conversion.isSwitchOn("enabled"),
              let plan = context.conversion.actionPlan(for: sources) else { return nil }
        let language = context.conversion.conversionLanguage
        return ConversionLocalizer.text(.convertToEllipsis, language: language)
            + "|" + buildConvertSubmenu(plan: plan, title: ConversionLocalizer.text(.convertToEllipsis, language: language), targets: []).title
    }

    /// Opens the donut for the current selection from the keyboard command.
    func openConversionDonut() {
        guard view.window != nil else { return }
        activate()
        let sources = model.selectedItems.map(\.url)
        guard !sources.isEmpty else {
            NSSound.beep()
            return
        }
        let anchorWindow = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let screen = view.window?.convertPoint(toScreen: anchorWindow) ?? NSEvent.mouseLocation
        if !context.conversion.openDonutKeyboard(sources: sources, anchorScreenPoint: screen) {
            NSSound.beep()
        }
    }

    func auditConversionAnchorPoint() -> NSPoint? {
        guard let window = view.window else { return nil }
        let anchorWindow = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        return window.convertPoint(toScreen: anchorWindow)
    }

    func auditResetConversionGesture() {
        context.conversion.cancelDonutGesture(.cancelled)
        conversionPendingCollapseID = nil
        auditClearIconDragState()
    }
}
