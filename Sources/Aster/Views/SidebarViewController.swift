import AppKit
import Combine
import Foundation
import AsterCore

final class SidebarNode: NSObject {
    enum Kind {
        case section
        case favorite(favoriteID: String, isBuiltIn: Bool)
        case recents
        case iCloud(URL)
        case trash
        case volume
        case tag(String)
    }

    let title: String
    let symbolName: String?
    let url: URL?
    let tagColor: NSColor?
    let kind: Kind
    var children: [SidebarNode]
    let volumeItem: VolumeItem?

    init(
        title: String,
        symbolName: String? = nil,
        url: URL? = nil,
        tagColor: NSColor? = nil,
        kind: Kind,
        children: [SidebarNode] = [],
        volumeItem: VolumeItem? = nil
    ) {
        self.title = title
        self.symbolName = symbolName
        self.url = url
        self.tagColor = tagColor
        self.kind = kind
        self.children = children
        self.volumeItem = volumeItem
    }
}

/// Destination-aware outline view. Drops are forwarded to the controller so
/// folders and the Trash can decide whether a drop is valid and highlight the
/// target row through AppKit's drop-row feedback.
final class SidebarOutlineView: NSOutlineView {
    var onDragEntered: ((NSDraggingInfo) -> NSDragOperation)?
    var onDragUpdated: ((NSDraggingInfo) -> NSDragOperation)?
    var onDragExited: (() -> Void)?
    var onDragPrepare: ((NSDraggingInfo) -> Bool)?
    var onPerformDrag: ((NSDraggingInfo) -> Bool)?
    var onDragConcluded: (() -> Void)?
    /// Row that receives an accent border and tint while a drag hovers it.
    var dropHighlightRow: Int? {
        didSet {
            guard oldValue != dropHighlightRow else { return }
            if let oldValue, oldValue >= 0, oldValue < numberOfRows {
                setNeedsDisplay(rect(ofRow: oldValue))
            }
            if let dropHighlightRow, dropHighlightRow >= 0, dropHighlightRow < numberOfRows {
                setNeedsDisplay(rect(ofRow: dropHighlightRow))
            }
        }
    }
    /// Called when the user clicks a row that was already highlighted, where
    /// no selection-change notification fires.
    var onSelectedRowClicked: ((Int) -> Void)?

    override func drawRow(_ row: Int, clipRect: NSRect) {
        super.drawRow(row, clipRect: clipRect)
        guard row == dropHighlightRow else { return }
        let rect = rect(ofRow: row).insetBy(dx: 6, dy: 1)
        let fill = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        fill.fill()
        let stroke = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        stroke.lineWidth = 1.5
        NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
        stroke.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let wasSelected = clickedRow >= 0 && selectedRowIndexes.contains(clickedRow)
        super.mouseDown(with: event)
        if wasSelected, row(at: point) == clickedRow {
            onSelectedRowClicked?(clickedRow)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragEntered?(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragUpdated?(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragPrepare?(sender) ?? false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDrag?(sender) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDragConcluded?()
    }
}

@MainActor
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    var onOpen: ((URL) -> Void)?
    var onShowRecents: (() -> Void)?
    var onShowTag: ((String) -> Void)?
    var onEjectVolume: ((VolumeItem) -> Void)?

    /// Validates a drop without side effects. Parameters: source URLs,
    /// destination folder URL, modifier, and whether the target is the Trash.
    var onValidateDrop: (([URL], URL, DropModifier, Bool) -> DropDecision)?
    /// Performs a validated drop. Same parameters as `onValidateDrop`.
    var onPerformDrop: (([URL], URL, DropModifier, Bool) -> Bool)?

    private let favoritesStore: FavoritesStore
    private let dragFeedback: DragFeedbackPresenter
    private let volumeCenter: VolumeCenter
    private let effectView = NSVisualEffectView()
    private let scrollView = NSScrollView()
    private let outlineView = SidebarOutlineView()
    private let contextMenu = NSMenu()

    private var sections: [SidebarNode] = []
    private var volumes: [VolumeItem] = []
    private var ejectingVolumeIDs: Set<String> = []
    private var volumeIcons: [String: NSImage] = [:]
    private var pendingVolumeIcons = Set<String>()
    private var lastSectionsSignature: String?
    private var cancellables = Set<AnyCancellable>()
    private var isProgrammaticSelection = false
    private var auditMenuRowOverride: Int?

    init(favorites: FavoritesStore, dragFeedback: DragFeedbackPresenter, volumeCenter: VolumeCenter) {
        self.favoritesStore = favorites
        self.dragFeedback = dragFeedback
        self.volumeCenter = volumeCenter
        self.volumes = volumeCenter.volumes
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        view = effectView

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        effectView.addSubview(scrollView)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        column.width = 200
        column.minWidth = 120
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.selectionHighlightStyle = .regular
        outlineView.backgroundColor = .clear
        outlineView.rowHeight = 28
        outlineView.intercellSpacing = NSSize(width: 0, height: 1)
        outlineView.allowsEmptySelection = true
        outlineView.allowsMultipleSelection = false
        outlineView.floatsGroupRows = false
        outlineView.indentationPerLevel = 10
        outlineView.indentationMarkerFollowsCell = true
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.setAccessibilityLabel("Sidebar")
        outlineView.autoresizingMask = [.width]
        outlineView.registerForDraggedTypes(DraggedFileURLs.registeredTypes)
        outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        outlineView.draggingDestinationFeedbackStyle = .sourceList

        outlineView.onDragEntered = { [weak self] info in self?.handleDrag(info, entered: true) ?? [] }
        outlineView.onDragUpdated = { [weak self] info in self?.handleDrag(info, entered: false) ?? [] }
        outlineView.onDragExited = { [weak self] in
            self?.clearDropFeedback()
            self?.dragFeedback.hide()
        }
        outlineView.onDragPrepare = { [weak self] info in self?.prepareDrop(info) ?? false }
        outlineView.onPerformDrag = { [weak self] info in self?.performDrop(info) ?? false }
        outlineView.onDragConcluded = { [weak self] in
            self?.clearDropFeedback()
            self?.dragFeedback.hide()
        }
        outlineView.onSelectedRowClicked = { [weak self] row in
            guard let self, let node = self.outlineView.item(atRow: row) as? SidebarNode else { return }
            self.open(node)
        }

        scrollView.documentView = outlineView
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: effectView.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])

        contextMenu.delegate = self
        contextMenu.autoenablesItems = false
        outlineView.menu = contextMenu
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        favoritesStore.$favorites
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildSections() }
            .store(in: &cancellables)

        volumeCenter.$volumes
            .receive(on: RunLoop.main)
            .sink { [weak self] mounted in
                guard let self, mounted != self.volumes else { return }
                self.volumes = mounted
                self.rebuildSections()
            }
            .store(in: &cancellables)
        volumeCenter.$ejectingIDs
            .receive(on: RunLoop.main)
            .sink { [weak self] ids in
                self?.updateEjectingAppearance(ids)
            }
            .store(in: &cancellables)
        volumeCenter.$lastEjectedVolume
            .receive(on: RunLoop.main)
            .sink { [weak self] volume in
                guard let self, let volume else { return }
                self.volumeIcons.removeValue(forKey: volume.url.standardizedFileURL.path)
                self.refreshVolumeRows()
            }
            .store(in: &cancellables)

        rebuildSections()
    }

    private func sectionSignature(_ nodes: [SidebarNode]) -> String {
        nodes.map { node in
            let children = sectionSignature(node.children)
            return "\(node.title)|\(node.url?.standardizedFileURL.path ?? "")|\(node.volumeItem?.id ?? "")|\(node.volumeItem?.canEject ?? false)|\(node.volumeItem?.name ?? "-")[\(children)]"
        }.joined(separator: ";")
    }

    private func selectionKey(for node: SidebarNode) -> String? {
        switch node.kind {
        case .section:
            return nil
        case .favorite(let id, _):
            return "favorite:\(id)"
        case .recents:
            return "recents"
        case .iCloud(let url):
            return "icloud:\(url.standardizedFileURL.path)"
        case .trash:
            return "trash"
        case .volume:
            return "volume:\(node.url?.standardizedFileURL.path ?? node.title)"
        case .tag(let name):
            return "tag:\(name)"
        }
    }

    private func refreshVolumeRows() {
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? SidebarNode, node.volumeItem != nil else { continue }
            outlineView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }
    }

    private func updateEjectingAppearance(_ ids: Set<String>) {
        guard ids != ejectingVolumeIDs else { return }
        ejectingVolumeIDs = ids
        refreshVolumeRows()
        refreshSelectionAppearance()
    }

    private func refreshSelectionAppearance() {
        for row in 0..<outlineView.numberOfRows {
            guard let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCellView else { continue }
            cell.setSelectedRow(outlineView.selectedRowIndexes.contains(row))
        }
    }

    private func loadVolumeIcon(for path: String) {
        guard !pendingVolumeIcons.contains(path), volumeIcons[path] == nil else { return }
        pendingVolumeIcons.insert(path)
        Task.detached(priority: .utility) { [weak self] in
            let source = NSWorkspace.shared.icon(forFile: path)
            let image = (source.copy() as? NSImage) ?? source
            image.size = NSSize(width: 16, height: 16)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.pendingVolumeIcons.remove(path)
                self.volumeIcons[path] = image
                self.refreshVolumeRows()
                self.refreshSelectionAppearance()
            }
        }
    }

    private func rebuildSections() {
        let phase = PerformanceProbe.shared.beginPhase("SidebarReload", detail: "sections")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let oldSelectedRow = outlineView.selectedRow
        let selectedKey: String? = {
            guard oldSelectedRow >= 0, let node = outlineView.item(atRow: oldSelectedRow) as? SidebarNode else { return nil }
            return selectionKey(for: node)
        }()
        let scrollOrigin = scrollView.contentView.bounds.origin
        var built: [SidebarNode] = []

        // Favorites
        var favoriteNodes: [SidebarNode] = favoritesStore.favorites.map { favorite in
            SidebarNode(
                title: favorite.name,
                symbolName: favorite.symbolName,
                url: favorite.url,
                kind: .favorite(favoriteID: favorite.id, isBuiltIn: favorite.isBuiltIn)
            )
        }
        if let airDrop = FavoritesStore.airDropAppURL {
            favoriteNodes.append(SidebarNode(
                title: "AirDrop",
                symbolName: "dot.radiowaves.left.and.right",
                url: airDrop,
                kind: .favorite(favoriteID: "airdrop", isBuiltIn: true)
            ))
        }
        favoriteNodes.append(SidebarNode(title: "Recents", symbolName: "clock", kind: .recents))
        built.append(SidebarNode(title: "Favorites", kind: .section, children: favoriteNodes))

        // iCloud
        if let iCloud = FavoritesStore.iCloudDriveURL {
            built.append(SidebarNode(
                title: "iCloud",
                kind: .section,
                children: [SidebarNode(title: "iCloud Drive", symbolName: "icloud", url: iCloud, kind: .iCloud(iCloud))]
            ))
        }

        // Locations
        var locations: [SidebarNode] = [
            SidebarNode(title: "Trash", symbolName: "trash", url: FavoritesStore.trashURL, kind: .trash)
        ]
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        if home.path != "/" {
            locations.insert(SidebarNode(title: "Computer", symbolName: "desktopcomputer", url: URL(fileURLWithPath: "/"), kind: .volume), at: 0)
        }
        built.append(SidebarNode(title: "Locations", kind: .section, children: locations))

        // Volumes
        let volumeNodes = volumes.map { volume in
            SidebarNode(title: volume.name, symbolName: "internaldrive", url: volume.url, kind: .volume, volumeItem: volume)
        }
        if !volumeNodes.isEmpty {
            built.append(SidebarNode(title: "Volumes", kind: .section, children: volumeNodes))
        }

        // Tags
        let tagNodes = TagPalette.standardTags.map { tag in
            SidebarNode(title: tag.name, tagColor: tag.color, kind: .tag(tag.name))
        }
        built.append(SidebarNode(title: "Tags", kind: .section, children: tagNodes))

        let signature = sectionSignature(built)
        if signature == lastSectionsSignature, outlineView.numberOfRows > 0 {
            // Same rows: no reload, so selection, expansion and scroll stay put.
            return
        }
        lastSectionsSignature = signature
        sections = built
        leaveProgrammaticSelection {
            outlineView.reloadData()
            for section in sections {
                outlineView.expandItem(section)
            }
            if let selectedKey {
                for row in 0..<outlineView.numberOfRows {
                    guard let node = outlineView.item(atRow: row) as? SidebarNode,
                          selectionKey(for: node) == selectedKey else { continue }
                    outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    break
                }
            }
        }
        outlineView.layoutSubtreeIfNeeded()
        let visibleHeight = scrollView.contentView.bounds.height
        let maxY = max(0, outlineView.bounds.height - visibleHeight)
        let restored = NSPoint(x: scrollOrigin.x, y: min(max(0, scrollOrigin.y), maxY))
        scrollView.contentView.scroll(to: restored)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        refreshSelectionAppearance()
    }

    private func leaveProgrammaticSelection(_ body: () -> Void) {
        let previous = isProgrammaticSelection
        isProgrammaticSelection = true
        body()
        isProgrammaticSelection = previous
    }

    /// Highlights the sidebar entry for a real folder, choosing the deepest
    /// matching ancestor when the exact folder is not in the sidebar.
    func select(url: URL) {
        let phase = PerformanceProbe.shared.beginPhase("SidebarSelection", detail: "select URL")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let path = url.standardizedFileURL.path
        var bestRow = -1
        var bestLength = -1
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? SidebarNode, let nodeURL = node.url else { continue }
            let nodePath = nodeURL.standardizedFileURL.path
            let matches = path == nodePath || (nodePath == "/" ? path.hasPrefix("/") : path.hasPrefix(nodePath.hasSuffix("/") ? nodePath : nodePath + "/"))
            if matches, nodePath.count > bestLength {
                bestLength = nodePath.count
                bestRow = row
            }
        }
        selectRowProgrammatically(bestRow >= 0 ? bestRow : nil)
    }

    func selectVirtual(nodeID: String) {
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? SidebarNode else { continue }
            let matches: Bool
            switch (node.kind, nodeID) {
            case (.recents, "recents"):
                matches = true
            case (.tag(let name), let requested):
                matches = requested == "tag:" + name
            default:
                matches = false
            }
            if matches {
                selectRowProgrammatically(row)
                return
            }
        }
    }

    func clearSelection() {
        selectRowProgrammatically(nil)
    }

    private func selectRowProgrammatically(_ row: Int?) {
        if let row {
            guard row >= 0, row != outlineView.selectedRow else { return }
        } else {
            guard outlineView.selectedRow >= 0 else { return }
        }
        isProgrammaticSelection = true
        if let row {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            if !outlineView.visibleRect.contains(outlineView.rect(ofRow: row)) {
                outlineView.scrollRowToVisible(row)
            }
        } else {
            outlineView.deselectAll(nil)
        }
        isProgrammaticSelection = false
        refreshSelectionAppearance()
    }

    // MARK: Outline data source and delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let node = item as? SidebarNode { return node.children.count }
        return sections.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? SidebarNode { return node.children[index] }
        return sections[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        return !node.children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        if case .section = node.kind { return true }
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        if case .section = node.kind { return false }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? SidebarNode else { return 28 }
        if case .section = node.kind { return 26 }
        return 28
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        if case .section = node.kind {
            let identifier = NSUserInterfaceItemIdentifier("SidebarSectionCell")
            let cell = (outlineView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView) ?? makeSectionCell(identifier: identifier)
            cell.textField?.stringValue = node.title
            return cell
        }
        let cell = (outlineView.makeView(withIdentifier: SidebarCellView.identifier, owner: nil) as? SidebarCellView) ?? SidebarCellView(frame: .zero)
        let row = outlineView.row(forItem: node)
        let isSelectedRow = row >= 0 && outlineView.selectedRowIndexes.contains(row)
        cell.onEject = nil
        if let tagColor = node.tagColor {
            cell.configure(title: node.title, symbolName: nil, image: nil, tagColor: tagColor, isSelectedRow: isSelectedRow)
        } else if case .volume = node.kind, let url = node.url {
            let volume = node.volumeItem
            let ejectable = volume?.canEject ?? false
            let ejecting = volume.map { ejectingVolumeIDs.contains($0.id) } ?? false
            let cachedImage = volumeIcons[url.standardizedFileURL.path]
            cell.configure(
                title: node.title,
                symbolName: cachedImage == nil ? "externaldrive" : nil,
                image: cachedImage,
                isEjectable: ejectable,
                isEjecting: ejecting,
                isSelectedRow: isSelectedRow
            )
            if let volume {
                cell.onEject = { [weak self] in
                    self?.onEjectVolume?(volume)
                }
                if cachedImage == nil {
                    loadVolumeIcon(for: url.standardizedFileURL.path)
                }
            }
        } else {
            cell.configure(title: node.title, symbolName: node.symbolName, isSelectedRow: isSelectedRow)
        }
        return cell
    }

    private func makeSectionCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? SidebarNode else { return nil }
        switch node.kind {
        case .favorite, .volume, .iCloud:
            guard let url = node.url,
                  url.pathExtension.lowercased() != "app",
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url as NSURL
        case .trash, .recents, .tag, .section:
            return nil
        }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        let phase = PerformanceProbe.shared.beginPhase("SidebarSelection", detail: "row change")
        defer { PerformanceProbe.shared.endPhase(phase) }
        guard !isProgrammaticSelection else { return }
        refreshSelectionAppearance()
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode else { return }
        open(node)
    }

    private func open(_ node: SidebarNode) {
        switch node.kind {
        case .section:
            break
        case .favorite, .volume, .iCloud, .trash:
            if let url = node.url { onOpen?(url) }
        case .recents:
            onShowRecents?()
        case .tag(let name):
            onShowTag?(name)
        }
    }

    // MARK: Drag and drop

    private func dropdownTarget(for info: NSDraggingInfo) -> (node: SidebarNode, row: Int)? {
        let point = outlineView.convert(info.draggingLocation, from: nil)
        let row = outlineView.row(at: point)
        guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode else { return nil }
        return (node, row)
    }

    private func dropDestination(for node: SidebarNode) -> (url: URL, isTrash: Bool)? {
        switch node.kind {
        case .favorite, .volume, .iCloud:
            // App bundles such as AirDrop are clickable shortcuts, not drop targets.
            if let url = node.url, url.pathExtension.lowercased() != "app" { return (url, false) }
            return nil
        case .trash:
            return (FavoritesStore.trashURL, true)
        case .section, .recents, .tag:
            return nil
        }
    }

    private func draggedURLs(from info: NSDraggingInfo) -> [URL] {
        DraggedFileURLs.read(from: info.draggingPasteboard)
    }

    private func currentDropModifier() -> DropModifier {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        return .none
    }

    private func rejectionMessage(for info: NSDraggingInfo) -> String {
        let urls = draggedURLs(from: info)
        if urls.isEmpty { return "Nothing to drop" }
        guard let target = dropdownTarget(for: info) else {
            return "Drop items on a folder, a favourite or the Trash"
        }
        switch target.node.kind {
        case .section:
            return "Drop items on a folder, a favourite or the Trash"
        case .recents:
            return "Recents is a saved view. Drop items on a folder instead"
        case .tag:
            return "Tags are saved views. Drop items on a folder instead"
        case .favorite, .volume, .iCloud:
            return "This sidebar item cannot receive drops"
        case .trash:
            return "Nothing to move to the Trash"
        }
    }

    private func handleDrag(_ info: NSDraggingInfo, entered: Bool) -> NSDragOperation {
        let urls = draggedURLs(from: info)
        guard !urls.isEmpty, let target = dropdownTarget(for: info), let destination = dropDestination(for: target.node) else {
            clearDropFeedback()
            if let window = outlineView.window {
                dragFeedback.show(
                    message: rejectionMessage(for: info),
                    allowed: false,
                    at: info.draggingLocation,
                    in: window
                )
            }
            return []
        }
        let modifier = currentDropModifier()
        let decision = dropDecision(onRow: target.row, urls: urls, destination: destination, modifier: modifier)
        if let window = outlineView.window {
            return presentDropFeedback(decision, row: target.row, at: info.draggingLocation, window: window)
        }
        outlineView.dropHighlightRow = decision.isAllowed && !decision.operation.isEmpty ? target.row : nil
        return decision.operation
    }

    private func dropDecision(
        onRow row: Int,
        urls: [URL],
        destination: (url: URL, isTrash: Bool),
        modifier: DropModifier
    ) -> DropDecision {
        onValidateDrop?(urls, destination.url, modifier, destination.isTrash)
            ?? DropDecision.rejected("Nothing to drop")
    }

    /// Updates the row highlight and floating label from one decision. Shared
    /// by AppKit drag callbacks and the UI audit so both take the same path.
    @discardableResult
    private func presentDropFeedback(_ decision: DropDecision, row: Int?, at point: NSPoint, window: NSWindow) -> NSDragOperation {
        if decision.isAllowed, !decision.operation.isEmpty {
            outlineView.dropHighlightRow = row
            dragFeedback.show(message: decision.message, allowed: true, at: point, in: window)
        } else {
            outlineView.dropHighlightRow = nil
            dragFeedback.show(message: decision.message, allowed: false, at: point, in: window)
        }
        return decision.operation
    }

    private func prepareDrop(_ info: NSDraggingInfo) -> Bool {
        prepareDrop(onRow: dropdownTarget(for: info)?.row, urls: draggedURLs(from: info), modifier: currentDropModifier())
    }

    private func prepareDrop(onRow row: Int?, urls: [URL], modifier: DropModifier) -> Bool {
        guard !urls.isEmpty,
              let row,
              let node = outlineView.item(atRow: row) as? SidebarNode,
              let destination = dropDestination(for: node) else { return false }
        let decision = dropDecision(onRow: row, urls: urls, destination: destination, modifier: modifier)
        return decision.isAllowed && !decision.operation.isEmpty
    }

    private func performDrop(_ info: NSDraggingInfo) -> Bool {
        performDrop(onRow: dropdownTarget(for: info)?.row, urls: draggedURLs(from: info), modifier: currentDropModifier())
    }

    private func performDrop(onRow row: Int?, urls: [URL], modifier: DropModifier) -> Bool {
        let node = row.flatMap { outlineView.item(atRow: $0) as? SidebarNode }
        let destination = node.flatMap { dropDestination(for: $0) }
        clearDropFeedback()
        dragFeedback.hide()
        guard !urls.isEmpty, let destination else { return false }
        return onPerformDrop?(urls, destination.url, modifier, destination.isTrash) ?? false
    }

    private func clearDropFeedback() {
        outlineView.dropHighlightRow = nil
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = auditMenuRowOverride ?? outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode else { return }
        switch node.kind {
        case .favorite(let favoriteID, let isBuiltIn):
            if let url = node.url {
                let open = NSMenuItem(title: "Open \(node.title)", action: #selector(openClickedNode(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = url
                menu.addItem(open)
            }
            if !isBuiltIn {
                menu.addItem(.separator())
                let remove = NSMenuItem(title: "Remove from Sidebar", action: #selector(removeFavorite(_:)), keyEquivalent: "")
                remove.target = self
                remove.representedObject = favoriteID
                menu.addItem(remove)
            }
        case .iCloud:
            if let url = node.url {
                let open = NSMenuItem(title: "Open \(node.title)", action: #selector(openClickedNode(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = url
                menu.addItem(open)
            }
        case .volume:
            if let url = node.url {
                let open = NSMenuItem(title: "Open \(node.title)", action: #selector(openClickedNode(_:)), keyEquivalent: "")
                open.target = self
                open.representedObject = url
                menu.addItem(open)
            }
            if let volume = node.volumeItem, volume.canEject {
                menu.addItem(.separator())
                let ejecting = ejectingVolumeIDs.contains(volume.id)
                let eject = NSMenuItem(
                    title: ejecting ? "Ejecting “\(node.title)”…" : "Eject “\(node.title)”",
                    action: #selector(ejectClickedNode(_:)),
                    keyEquivalent: ""
                )
                eject.target = self
                eject.representedObject = volume.id
                eject.isEnabled = !ejecting
                menu.addItem(eject)
            }
        case .recents:
            let open = NSMenuItem(title: "Show Recents", action: #selector(showRecentsClicked), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
        case .tag(let name):
            let open = NSMenuItem(title: "Show “\(name)” Tag", action: #selector(showTagClicked(_:)), keyEquivalent: "")
            open.target = self
            open.representedObject = name
            menu.addItem(open)
        case .trash, .section:
            break
        }
    }

    @objc private func openClickedNode(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onOpen?(url)
    }

    @objc private func ejectClickedNode(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let volume = volumes.first(where: { $0.id == id }) ?? volumeCenter.volume(id: id) else { return }
        onEjectVolume?(volume)
    }

    @objc private func removeFavorite(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        favoritesStore.remove(id: id)
    }

    @objc private func showRecentsClicked() {
        onShowRecents?()
    }

    @objc private func showTagClicked(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        onShowTag?(name)
    }
}

extension SidebarViewController {
    func auditRow(matching url: URL, trash: Bool = false) -> Int? {
        let targetPath = url.standardizedFileURL.path
        for row in 0..<outlineView.numberOfRows {
            guard let node = outlineView.item(atRow: row) as? SidebarNode else { continue }
            if trash {
                if case .trash = node.kind { return row }
            } else if let nodeURL = node.url, nodeURL.standardizedFileURL.path == targetPath {
                return row
            }
        }
        return nil
    }

    func auditRowCenterInWindow(_ row: Int) -> NSPoint? {
        guard row >= 0, row < outlineView.numberOfRows else { return nil }
        outlineView.scrollRowToVisible(row)
        outlineView.layoutSubtreeIfNeeded()
        let rect = outlineView.rect(ofRow: row)
        return outlineView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    func auditHoverDrop(
        onRow row: Int,
        urls: [URL],
        at windowPoint: NSPoint,
        modifier: DropModifier = .none
    ) -> DropDecision {
        guard let node = outlineView.item(atRow: row) as? SidebarNode, let destination = dropDestination(for: node) else {
            let decision = DropDecision.rejected("This sidebar item cannot receive drops")
            if let window = outlineView.window {
                _ = presentDropFeedback(decision, row: nil, at: windowPoint, window: window)
            } else {
                clearDropFeedback()
            }
            return decision
        }
        let decision = dropDecision(onRow: row, urls: urls, destination: destination, modifier: modifier)
        if let window = outlineView.window {
            _ = presentDropFeedback(decision, row: row, at: windowPoint, window: window)
        } else if decision.isAllowed, !decision.operation.isEmpty {
            outlineView.dropHighlightRow = row
        } else {
            outlineView.dropHighlightRow = nil
        }
        return decision
    }

    func auditPrepareDrop(onRow row: Int, urls: [URL], modifier: DropModifier = .none) -> Bool {
        prepareDrop(onRow: row, urls: urls, modifier: modifier)
    }

    func auditPerformDrop(onRow row: Int, urls: [URL], modifier: DropModifier = .none) -> Bool {
        performDrop(onRow: row, urls: urls, modifier: modifier)
    }

    func auditClearDropFeedback() {
        clearDropFeedback()
        dragFeedback.hide()
    }

    func auditHighlightedRow() -> Int? {
        outlineView.dropHighlightRow
    }

    func auditRowCount() -> Int {
        outlineView.numberOfRows
    }

    /// Selects a sidebar row. With `activate` the same open handler as a
    /// click or keyboard selection runs; without it only the highlight paint
    /// path runs, which isolates sidebar selection painting from folder load.
    @discardableResult
    func auditSelectRow(_ row: Int, activate: Bool = true) -> Bool {
        guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode else { return false }
        selectRowProgrammatically(row)
        if activate { open(node) }
        return true
    }

    func auditSelectedRow() -> Int {
        outlineView.selectedRow
    }

    func auditRowTitle(_ row: Int) -> String? {
        (outlineView.item(atRow: row) as? SidebarNode)?.title
    }

    @discardableResult
    func auditFocusOutline() -> Bool {
        guard let window = outlineView.window else { return false }
        return window.makeFirstResponder(outlineView)
    }

    @discardableResult
    func auditSendMoveDownKey() -> Bool {
        guard let window = outlineView.window else { return false }
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{F701}",
            charactersIgnoringModifiers: "\u{F701}",
            isARepeat: false,
            keyCode: 125
        ) else { return false }
        outlineView.keyDown(with: event)
        return true
    }

    func auditIsSidebarDropSource(_ row: Int) -> Bool {
        guard let node = outlineView.item(atRow: row) as? SidebarNode else { return false }
        return outlineView(self.outlineView, pasteboardWriterForItem: node) != nil
    }

    func auditEjectButtonVisible(onRow row: Int) -> Bool {
        guard row >= 0, row < outlineView.numberOfRows,
              let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCellView else { return false }
        return cell.auditEjectButtonVisible()
    }

    @discardableResult
    func auditClickEjectButton(onRow row: Int) -> Bool {
        guard row >= 0, row < outlineView.numberOfRows,
              let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCellView else { return false }
        return cell.auditClickEjectButton()
    }

    func auditIsEjecting(volumeID: String) -> Bool {
        ejectingVolumeIDs.contains(volumeID)
    }

    func auditVolumeContextMenu(forRow row: Int) -> NSMenu? {
        guard row >= 0, row < outlineView.numberOfRows else { return nil }
        auditMenuRowOverride = row
        let menu = NSMenu(title: "Audit")
        menu.autoenablesItems = false
        menuNeedsUpdate(menu)
        auditMenuRowOverride = nil
        return menu
    }

}
