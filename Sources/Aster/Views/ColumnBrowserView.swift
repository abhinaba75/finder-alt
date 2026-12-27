import AppKit
import AsterCore

/// Finder-style column browser. Ancestor folders appear as columns on the
/// left, the current folder is the rightmost column, and clicking a folder in
/// any column navigates the pane to that folder.
final class ColumnBrowserView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onSelectItems: (([FileItem]) -> Void)?
    var onOpenItem: ((FileItem) -> Void)?
    var onContextMenu: ((FileItem?, NSEvent) -> NSMenu?)?
    var onNavigateToFolder: ((URL) -> Void)?
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onInteract: (() -> Void)?
    var conversionModifierMatches: ((NSEvent) -> Bool)?
    var onConversionMouseDown: ((NSEvent, [FileItem]) -> Bool)?
    var onConversionMouseDragged: ((NSEvent) -> Bool)?
    var onConversionMouseUp: ((NSEvent) -> Bool)?
    var onDropEnter: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropUpdate: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropExit: (() -> Void)?
    var onDropPrepare: ((NSDraggingInfo) -> Bool)?
    var onDropPerform: ((NSDraggingInfo) -> Bool)?
    var onDropConclude: (() -> Void)?

    private let scrollView = NSScrollView()
    private let stack = NSStackView()
    private var columns: [ColumnTableView] = []
    private var columnFolders: [URL] = []
    private(set) var currentItems: [FileItem] = []
    private(set) var currentFolder: URL?
    private var selectedIDs: Set<FileItem.ID> = []
    private var loadGeneration = 0
    private var ancestorCache: [String: [FileItem]] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(DraggedFileURLs.registeredTypes)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = ColumnDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scrollView.documentView = document
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropEnter?(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropUpdate?(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropExit?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropExit?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropPrepare?(sender) ?? false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropPerform?(sender) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDropConclude?()
    }

    func configure(currentURL: URL, items: [FileItem], selectedIDs: Set<FileItem.ID>) {
        let phase = PerformanceProbe.shared.beginPhase("ColumnConfigure", detail: "\(items.count) items")
        defer { PerformanceProbe.shared.endPhase(phase) }
        loadGeneration += 1
        let generation = loadGeneration
        let folder = currentURL.standardizedFileURL
        self.currentFolder = folder
        self.currentItems = items
        self.selectedIDs = selectedIDs

        let ancestors = Self.ancestorFolders(of: folder)
        let commonPrefix = zip(columnFolders, ancestors).prefix { $0 == $1 }.count
        let keep = min(commonPrefix, columns.count, ancestors.count, columnFolders.count)
        if keep < columns.count {
            for column in columns[keep...] {
                let view = column.enclosingScrollView ?? column
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            columns.removeSubrange(keep...)
        }
        if keep > 0, keep - 1 < columns.count, keep - 1 < ancestors.count {
            let wasFinalColumn = keep == columnFolders.count
            let lastKeptIsFinal = keep == ancestors.count
            if wasFinalColumn {
                configureColumnHandlers(
                    columns[keep - 1],
                    isFinal: lastKeptIsFinal,
                    folder: ancestors[keep - 1]
                )
            }
        }
        var index = keep
        while index < ancestors.count {
            let isFinal = index == ancestors.count - 1
            let built = makeColumn(isFinal: isFinal, folder: ancestors[index])
            columns.append(built.column)
            stack.addArrangedSubview(built.scroll)
            built.scroll.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
            index += 1
        }
        columnFolders = ancestors

        guard let finalColumn = columns.last else { return }
        if let finalIndex = columns.firstIndex(where: { $0 === finalColumn }), finalIndex < ancestors.count {
            configureColumnHandlers(finalColumn, isFinal: true, folder: ancestors[finalIndex])
        }
        finalColumn.items = items
        finalColumn.loadedFolder = folder
        finalColumn.select(ids: selectedIDs, notify: false)
        loadAncestorContents(ancestors: ancestors, generation: generation)
    }

    func updateSelection(_ ids: Set<FileItem.ID>) {
        selectedIDs = ids
        guard let last = columns.last else { return }
        last.select(ids: ids, notify: false)
    }

    private static func ancestorFolders(of url: URL) -> [URL] {
        var result: [URL] = []
        var cursor = url.standardizedFileURL
        while true {
            result.append(cursor)
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path || cursor.path == "/" { break }
            cursor = parent
        }
        return result.reversed()
    }

    private func makeColumn(isFinal: Bool, folder: URL) -> (column: ColumnTableView, scroll: NSScrollView) {
        let column = ColumnTableView()
        configureColumnHandlers(column, isFinal: isFinal, folder: folder)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = column
        scroll.widthAnchor.constraint(equalToConstant: 210).isActive = true
        return (column, scroll)
    }

    private func configureColumnHandlers(_ column: ColumnTableView, isFinal: Bool, folder: URL) {
        column.allowsMultipleSelection = isFinal
        column.headerView = nil
        column.rowHeight = 26
        column.intercellSpacing = NSSize(width: 0, height: 2)
        column.gridStyleMask = []
        column.backgroundColor = .clear
        column.selectionHighlightStyle = .regular
        column.usesAlternatingRowBackgroundColors = false
        column.style = .fullWidth
        column.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if column.tableColumns.isEmpty {
            column.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
        }
        column.dataSource = self
        column.delegate = self
        column.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        column.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        column.onDeleteKey = { [weak self] in self?.onDeleteKey?() }
        column.onRenameKey = { [weak self] in self?.onRenameKey?() }
        column.onQuickLookKey = { [weak self] in self?.onQuickLookKey?() }
        column.onSelect = { [weak self] selected in
            self?.handleSelection(selected, isFinal: isFinal)
        }
        column.onDoubleClick = { [weak self] selected in
            guard let self, let item = selected.first else { return }
            if item.isDirectory {
                self.onNavigateToFolder?(item.url)
            } else {
                self.onOpenItem?(item)
            }
        }
        column.onContextMenu = { [weak self, weak column] event in
            guard let self, let column else { return nil }
            let point = column.convert(event.locationInWindow, from: nil)
            let row = column.row(at: point)
            guard row >= 0, row < column.items.count else {
                return self.onContextMenu?(nil, event)
            }
            let item = column.items[row]
            if !column.selectedRowIndexes.contains(row) {
                column.select(rows: IndexSet(integer: row), notify: false)
            }
            return self.onContextMenu?(item, event)
        }
        column.onMouseDown = { [weak self] in self?.onInteract?() }
        column.onConversionMouseDown = { [weak self, weak column] event in
            guard let self, let column, isFinal else { return false }
            let point = column.convert(event.locationInWindow, from: nil)
            let row = column.row(at: point)
            guard row >= 0, row < column.items.count else { return false }
            guard self.conversionModifierMatches?(event) ?? false else { return false }
            if !column.selectedRowIndexes.contains(row) {
                column.select(rows: IndexSet(integer: row), notify: true)
            }
            return self.onConversionMouseDown?(event, column.selectedItems) ?? false
        }
        column.onConversionMouseDragged = { [weak self] event in
            self?.onConversionMouseDragged?(event) ?? false
        }
        column.onConversionMouseUp = { [weak self] event in
            self?.onConversionMouseUp?(event) ?? false
        }
    }

    /// Returns the folder row under a window point, if any. Used for drop
    /// targeting and spring-loaded folders.
    func folderItem(atWindowPoint windowPoint: NSPoint) -> FileItem? {
        dropTarget(atWindowPoint: windowPoint)?.item
    }

    /// Folder row and its rectangle in this view's coordinate system.
    func dropTarget(atWindowPoint windowPoint: NSPoint) -> (item: FileItem, rect: NSRect)? {
        for column in columns {
            let point = column.convert(windowPoint, from: nil)
            let row = column.row(at: point)
            guard row >= 0, row < column.items.count else { continue }
            let item = column.items[row]
            if item.isDirectory, !item.isSymbolicLink, item.url.pathExtension.lowercased() != "app" {
                let rect = column.convert(column.rect(ofRow: row), to: self)
                return (item, rect)
            }
        }
        return nil
    }

    /// Window point at the center of the row for an item in the final column.
    func windowPoint(forItemID id: FileItem.ID) -> NSPoint? {
        guard let column = columns.last,
              let row = column.items.firstIndex(where: { $0.id == id }) else { return nil }
        column.scrollRowToVisible(row)
        let rect = column.rect(ofRow: row)
        let point = NSPoint(x: rect.midX, y: rect.midY)
        return column.convert(point, to: nil)
    }

    func selectFinalColumnItem(_ id: FileItem.ID) {
        guard let column = columns.last,
              let row = column.items.firstIndex(where: { $0.id == id }) else { return }
        column.select(rows: IndexSet(integer: row), notify: false)
    }

    /// Routes a context-menu request to the column under the event point.
    func auditMenu(for event: NSEvent) -> NSMenu? {
        for column in columns {
            let point = column.convert(event.locationInWindow, from: nil)
            let row = column.row(at: point)
            if row >= 0, row < column.items.count {
                return column.menu(for: event)
            }
        }
        return nil
    }

    /// Window point at the center of an item row in any column.
    func auditWindowPoint(forItemID id: FileItem.ID) -> NSPoint? {
        for column in columns {
            guard let row = column.items.firstIndex(where: { $0.id == id }) else { continue }
            column.scrollRowToVisible(row)
            let rect = column.rect(ofRow: row)
            let point = NSPoint(x: rect.midX, y: rect.midY)
            return column.convert(point, to: nil)
        }
        return nil
    }

    /// Identifier of an item with the given name in any column.
    func auditItemID(named name: String) -> FileItem.ID? {
        for column in columns {
            if let item = column.items.first(where: { $0.name == name }) {
                return item.id
            }
        }
        return nil
    }

    func finalColumnPasteboardURLs(forItemID id: FileItem.ID) -> [URL] {
        guard let column = columns.last,
              let row = column.items.firstIndex(where: { $0.id == id }) else { return [] }
        let indexes = column.selectedRowIndexes.contains(row) ? column.selectedRowIndexes : IndexSet(integer: row)
        return indexes.compactMap { r in
            guard r < column.items.count,
                  let writer = tableView(column, pasteboardWriterForRow: r) else { return nil }
            if let nsURL = writer as? NSURL { return (nsURL as URL).standardizedFileURL }
            if let url = writer as? URL { return url.standardizedFileURL }
            return nil
        }
    }

    /// Frame of an item name in the root view's coordinates for inline rename.
    func renameFrame(for itemID: FileItem.ID, in root: NSView) -> NSRect? {
        guard let column = columns.last,
              let row = column.items.firstIndex(where: { $0.id == itemID }) else { return nil }
        column.scrollRowToVisible(row)
        let cell = column.frameOfCell(atColumn: 0, row: row)
        let rect = column.convert(cell, to: root)
        return NSRect(x: rect.minX + 30, y: rect.midY - 11, width: max(80, rect.width - 34), height: 22)
    }

    func focusFinalColumn() {
        if let last = columns.last {
            window?.makeFirstResponder(last)
        }
    }

    private func loadAncestorContents(ancestors: [URL], generation: Int) {
        for (index, folder) in ancestors.enumerated() where index < ancestors.count - 1 && index < columns.count {
            let column = columns[index]
            let normalized = folder.standardizedFileURL
            let path = normalized.path
            if column.loadedFolder?.standardizedFileURL == normalized || column.loadedFolder?.standardizedFileURL.path == path {
                continue
            }
            if let cached = ancestorCache[path] {
                column.items = cached
                column.loadedFolder = normalized
                selectNextChild(in: column, ancestors: ancestors, index: index)
                continue
            }
            Task.detached(priority: .userInitiated) { [weak self] in
                let token = PerformanceProbe.shared.beginPhase("ColumnAncestors", detail: normalized.lastPathComponent)
                defer { PerformanceProbe.shared.endPhase(token) }
                let includeHidden = UserDefaults.standard.bool(forKey: "aster.settings.showHiddenFiles")
                let children = (try? LocalFileSystem.contents(of: normalized, includeHidden: includeHidden)) ?? []
                await MainActor.run { [weak self] in
                    guard let self, self.loadGeneration == generation, index < self.columns.count else { return }
                    self.ancestorCache[path] = children
                    let column = self.columns[index]
                    column.items = children
                    column.loadedFolder = normalized
                    self.selectNextChild(in: column, ancestors: ancestors, index: index)
                }
            }
        }
    }

    private func selectNextChild(in column: ColumnTableView, ancestors: [URL], index: Int) {
        guard index + 1 < ancestors.count else { return }
        let nextPath = ancestors[index + 1].standardizedFileURL.path
        if let row = column.items.firstIndex(where: { $0.url.standardizedFileURL.path == nextPath }) {
            column.select(rows: IndexSet(integer: row), notify: false)
            column.scrollRowToVisible(row)
        }
    }

    private func handleSelection(_ selected: [FileItem], isFinal: Bool) {
        if isFinal {
            onSelectItems?(selected)
            // Finder-style columns: clicking a single folder in the rightmost
            // column opens it and appends its contents as the new final column.
            if selected.count == 1, let item = selected.first, item.isDirectory {
                onNavigateToFolder?(item.url)
            }
            return
        }
        guard let item = selected.first else { return }
        if item.isDirectory {
            onNavigateToFolder?(item.url)
        } else {
            onSelectItems?(selected)
        }
    }

    // MARK: Table data source

    func numberOfRows(in tableView: NSTableView) -> Int {
        (tableView as? ColumnTableView)?.items.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableView as? ColumnTableView, row < column.items.count else { return nil }
        let item = column.items[row]
        let cell: NameCellView
        if let reused = tableView.makeView(withIdentifier: NameCellView.identifier, owner: nil) as? NameCellView {
            cell = reused
        } else {
            cell = NameCellView(frame: .zero)
        }
        let icon = SystemSymbol.icon(for: item, size: 18)
        cell.configure(item: item, icon: icon, tags: item.tags)
        return cell
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        26
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let column = notification.object as? ColumnTableView else { return }
        guard !column.isProgrammaticSelection else { return }
        column.onSelect?(column.selectedItems)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let column = tableView as? ColumnTableView, row >= 0, row < column.items.count else { return nil }
        return column.items[row].url as NSURL
    }
}

/// Table used inside one column of the column browser.
final class ColumnTableView: NSTableView {
    var loadedFolder: URL?
    private var indexByID: [FileItem.ID: Int] = [:]
    var items: [FileItem] = [] {
        didSet {
            let same = oldValue.count == items.count && zip(oldValue, items).allSatisfy { old, new in
                old.id == new.id && old.name == new.name && old.size == new.size
                    && old.isDirectory == new.isDirectory && old.modificationDate == new.modificationDate
            }
            if !same {
                indexByID.removeAll(keepingCapacity: true)
                indexByID.reserveCapacity(items.count)
                for (index, item) in items.enumerated() {
                    indexByID[item.id] = index
                }
                reloadData()
            }
        }
    }
    var onSelect: (([FileItem]) -> Void)?
    var onDoubleClick: (([FileItem]) -> Void)?
    var onContextMenu: ((NSEvent) -> NSMenu?)?
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onMouseDown: (() -> Void)?
    var onConversionMouseDown: ((NSEvent) -> Bool)?
    var onConversionMouseDragged: ((NSEvent) -> Bool)?
    var onConversionMouseUp: ((NSEvent) -> Bool)?
    var isProgrammaticSelection = false

    var selectedItems: [FileItem] {
        selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    func select(ids: Set<FileItem.ID>, notify: Bool) {
        var indexes = IndexSet()
        for id in ids {
            if let index = indexByID[id] { indexes.insert(index) }
        }
        if indexes != selectedRowIndexes {
            select(rows: indexes, notify: false)
        }
        if notify {
            onSelect?(selectedItems)
        }
    }

    func select(rows: IndexSet, notify: Bool) {
        isProgrammaticSelection = true
        selectRowIndexes(rows, byExtendingSelection: false)
        isProgrammaticSelection = false
        if notify {
            onSelect?(selectedItems)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if onConversionMouseDown?(event) == true { return }
        onMouseDown?()
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            onDoubleClick?(selectedItems)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if onConversionMouseDragged?(event) == true { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if onConversionMouseUp?(event) == true { return }
        super.mouseUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        if modifiers.isEmpty {
            switch event.keyCode {
            case 51, 117:
                onDeleteKey?()
                return
            case 36, 76:
                onRenameKey?()
                return
            case 49:
                onQuickLookKey?()
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?(event) ?? super.menu(for: event)
    }
}

private final class ColumnDocumentView: NSView {
    override var isFlipped: Bool { true }
}
