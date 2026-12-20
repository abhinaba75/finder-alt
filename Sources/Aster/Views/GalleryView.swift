import AppKit
import AsterCore

/// Gallery browser: large Quick Look thumbnail and metadata above a
/// virtually scrolled filmstrip. Only the visible filmstrip tiles exist,
/// so large folders do not create thousands of views when the mode opens.
final class GalleryView: NSView, NSCollectionViewDataSource {
    var onSelectItems: (([FileItem]) -> Void)?
    var onOpenItem: ((FileItem) -> Void)?
    var onContextMenu: ((FileItem?, NSEvent) -> NSMenu?)? 
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onInteract: (() -> Void)?
    var onDropEnter: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropUpdate: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropExit: (() -> Void)?
    var onDropPrepare: ((NSDraggingInfo) -> Bool)?
    var onDropPerform: ((NSDraggingInfo) -> Bool)?
    var onDropConclude: (() -> Void)?

    private let thumbnails: ThumbnailService
    private let previewContainer = NSView()
    private let previewImageView = NSImageView()
    private let infoStack = NSStackView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let kindLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let modifiedLabel = NSTextField(labelWithString: "")
    private let tagsLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    private let filmstripScroll = NSScrollView()
    private let filmstripCollection = NSCollectionView()
    private let filmstripLayout = GalleryFilmstripLayout()

    private var infoWidthConstraint: NSLayoutConstraint!
    private var imageTrailingToInfo: NSLayoutConstraint!
    private var imageTrailingToContainer: NSLayoutConstraint!
    private var filmstripHeightConstraint: NSLayoutConstraint!
    private var lastLayoutSize = NSSize.zero

    private var items: [FileItem] = []
    private var indexByID: [FileItem.ID: Int] = [:]
    private var indexNeedsRebuild = false
    private var selectedIDs: Set<FileItem.ID> = []
    private var lastConfiguredURL: URL?
    private var filmstripReloadScheduled = false
    private var hasPendingFilmstripReload = false
    private var pendingFolderScrollReset = false
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = 0

    init(thumbnails: ThumbnailService) {
        self.thumbnails = thumbnails
        super.init(frame: .zero)
        registerForDraggedTypes(DraggedFileURLs.registeredTypes)
        configureViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var acceptsFirstResponder: Bool { true }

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

    private func configureViews() {
        wantsLayer = true
        layer?.masksToBounds = true

        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 10
        previewContainer.layer?.masksToBounds = true
        previewContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignCenter
        previewImageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        previewImageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.isSelectable = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        for label in [kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.cell?.usesSingleLineMode = true
            label.cell?.wraps = false
            label.isSelectable = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        }
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 2
        pathLabel.cell?.usesSingleLineMode = false
        pathLabel.cell?.wraps = true

        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 4
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        [nameLabel, kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel].forEach {
            infoStack.addArrangedSubview($0)
            $0.widthAnchor.constraint(lessThanOrEqualTo: infoStack.widthAnchor).isActive = true
        }

        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(infoStack)
        addSubview(previewContainer)

        filmstripScroll.translatesAutoresizingMaskIntoConstraints = false
        filmstripScroll.hasHorizontalScroller = true
        filmstripScroll.hasVerticalScroller = false
        filmstripScroll.autohidesScrollers = true
        filmstripScroll.drawsBackground = false
        filmstripScroll.borderType = .noBorder
        filmstripScroll.scrollerStyle = .overlay

        filmstripCollection.collectionViewLayout = filmstripLayout
        filmstripCollection.dataSource = self
        filmstripCollection.isSelectable = false
        filmstripCollection.allowsMultipleSelection = false
        filmstripCollection.backgroundColors = [.clear]
        filmstripCollection.register(GalleryTileItem.self, forItemWithIdentifier: GalleryTileItem.identifier)
        filmstripCollection.autoresizingMask = []
        filmstripCollection.frame = NSRect(x: 0, y: 0, width: 300, height: 106)
        filmstripScroll.documentView = filmstripCollection
        addSubview(filmstripScroll)

        infoWidthConstraint = infoStack.widthAnchor.constraint(equalToConstant: 190)
        imageTrailingToInfo = previewImageView.trailingAnchor.constraint(equalTo: infoStack.leadingAnchor, constant: -10)
        imageTrailingToContainer = previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -12)
        filmstripHeightConstraint = filmstripScroll.heightAnchor.constraint(equalToConstant: 127)
        let imageMinimumWidth = previewImageView.widthAnchor.constraint(greaterThanOrEqualToConstant: 60)
        imageMinimumWidth.priority = .defaultHigh
        let infoCenterY = infoStack.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor)
        infoCenterY.priority = NSLayoutConstraint.Priority(750)
        let infoTop = infoStack.topAnchor.constraint(greaterThanOrEqualTo: previewContainer.topAnchor, constant: 6)
        infoTop.priority = NSLayoutConstraint.Priority(999)
        let infoBottom = infoStack.bottomAnchor.constraint(lessThanOrEqualTo: previewContainer.bottomAnchor, constant: -6)
        infoBottom.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            previewContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            previewContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            previewContainer.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            previewContainer.bottomAnchor.constraint(equalTo: filmstripScroll.topAnchor, constant: -8),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 12),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 8),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -8),
            infoWidthConstraint,
            infoStack.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -12),
            infoCenterY,
            infoTop,
            infoBottom,
            imageMinimumWidth,
            imageTrailingToInfo,

            filmstripScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            filmstripScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            filmstripScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            filmstripHeightConstraint
        ])

        updatePreview()
    }

    override func layout() {
        super.layout()
        guard !isHiddenOrHasHiddenAncestor, bounds.width > 0 else { return }
        if abs(bounds.width - lastLayoutSize.width) > 0.5 || abs(bounds.height - lastLayoutSize.height) > 0.5 {
            applyResponsiveLayout()
        }
        updateFilmstripFrame()
    }

    private func applyResponsiveLayout() {
        guard infoWidthConstraint != nil else { return }
        let layout = LayoutMath.galleryLayout(width: Double(bounds.width), height: Double(bounds.height))
        let showMetadata = layout.showsMetadata
        if showMetadata {
            imageTrailingToContainer.isActive = false
            imageTrailingToInfo.isActive = true
        } else {
            imageTrailingToInfo.isActive = false
            imageTrailingToContainer.isActive = true
        }
        infoStack.isHidden = !showMetadata
        infoWidthConstraint.constant = CGFloat(layout.metadataWidth)
        // The scroll view height includes room for a legacy horizontal
        // scroller (15 pt), so the clip view still gives the tiles their full
        // content height when the system shows scroll bars permanently.
        filmstripHeightConstraint.constant = CGFloat(layout.filmstripHeight) + 15
        lastLayoutSize = bounds.size
        needsLayout = true
    }

    private func updateFilmstripFrame() {
        let clipHeight = filmstripScroll.contentView.bounds.height
        let height = max(98, clipHeight > 0 ? clipHeight : 106)
        let width = filmstripLayout.contentWidth(forCount: items.count, minimumWidth: filmstripScroll.contentView.bounds.width)
        let target = NSRect(x: 0, y: 0, width: width, height: height)
        if abs(filmstripCollection.frame.width - target.width) > 0.5 || abs(filmstripCollection.frame.height - target.height) > 0.5 {
            filmstripCollection.frame = target
            filmstripLayout.invalidateLayout()
            filmstripCollection.needsLayout = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        previewContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor
    }

    func configure(currentURL: URL, items: [FileItem], selectedIDs: Set<FileItem.ID>) {
        let phase = PerformanceProbe.shared.beginPhase("GalleryConfigure", detail: "\(items.count) items")
        defer { PerformanceProbe.shared.endPhase(phase) }
        let folderChanged = lastConfiguredURL?.standardizedFileURL != currentURL.standardizedFileURL
            || lastConfiguredURL == nil
        let indexPhase = PerformanceProbe.shared.beginPhase("GalleryIndex", detail: "\(items.count) items")
        let previousItems = self.items
        let sameItems = !folderChanged
            && items.count == previousItems.count
            && zip(previousItems, items).allSatisfy { $0.id == $1.id }
        let listChanged = !sameItems
        self.items = items
        self.selectedIDs = selectedIDs
        if listChanged {
            indexByID.removeAll(keepingCapacity: false)
            indexNeedsRebuild = true
        }
        PerformanceProbe.shared.endPhase(indexPhase)
        lastConfiguredURL = currentURL
        if listChanged {
            // Building the filmstrip tiles is the expensive part of the first
            // gallery switch. Let the gallery shell and preview paint first,
            // then reload the filmstrip on the next run loop turn.
            hasPendingFilmstripReload = true
            if folderChanged { pendingFolderScrollReset = true }
            scheduleFilmstripReload()
        } else {
            applySelectionToTiles()
        }
        updatePreview()
    }

    private func scheduleFilmstripReload() {
        guard !filmstripReloadScheduled else { return }
        filmstripReloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.filmstripReloadScheduled = false
            self.performScheduledFilmstripReload()
        }
    }

    private func performScheduledFilmstripReload() {
        guard hasPendingFilmstripReload, !isHiddenOrHasHiddenAncestor else { return }
        hasPendingFilmstripReload = false
        let reloadPhase = PerformanceProbe.shared.beginPhase("GalleryReload", detail: "\(items.count) items")
        defer { PerformanceProbe.shared.endPhase(reloadPhase) }
        filmstripCollection.reloadData()
        updateFilmstripFrame()
        if pendingFolderScrollReset {
            pendingFolderScrollReset = false
            filmstripScroll.contentView.scroll(to: .zero)
            filmstripScroll.reflectScrolledClipView(filmstripScroll.contentView)
        }
        applySelectionToTiles()
    }

    private func ensureIndex() {
        guard indexNeedsRebuild else { return }
        indexByID.removeAll(keepingCapacity: true)
        indexByID.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            indexByID[item.id] = index
        }
        indexNeedsRebuild = false
    }

    private func index(for id: FileItem.ID) -> Int? {
        ensureIndex()
        return indexByID[id]
    }

    private func firstIndex(of id: FileItem.ID) -> Int? {
        items.firstIndex(where: { $0.id == id })
    }

    /// Releases filmstrip state while another view mode is showing. This keeps
    /// a hidden 10,000 item collection from participating in window layout.
    func clearHiddenState() {
        hasPendingFilmstripReload = false
        pendingFolderScrollReset = false
        guard !items.isEmpty else { return }
        previewTask?.cancel()
        previewTask = nil
        previewGeneration += 1
        items = []
        selectedIDs = []
        indexByID = [:]
        indexNeedsRebuild = false
        lastConfiguredURL = nil
        filmstripCollection.reloadData()
        let clip = filmstripScroll.contentView.bounds
        filmstripCollection.frame = NSRect(x: 0, y: 0, width: max(1, clip.width), height: max(98, clip.height))
        filmstripLayout.invalidateLayout()
        filmstripCollection.needsLayout = true
    }

    func updateSelection(_ ids: Set<FileItem.ID>) {
        let phase = PerformanceProbe.shared.beginPhase("GalleryConfigure", detail: "selection")
        defer { PerformanceProbe.shared.endPhase(phase) }
        guard ids != selectedIDs else { return }
        selectedIDs = ids
        applySelectionToTiles()
        updatePreview()
    }

    // MARK: Filmstrip data source

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: GalleryTileItem.identifier, for: indexPath) as! GalleryTileItem
        guard indexPath.item < items.count else { return cell }
        let item = items[indexPath.item]
        let tile = GalleryTileView(item: item)
        tile.isChosen = selectedIDs.contains(item.id)
        tile.onSelect = { [weak self] extend in
            guard let self else { return }
            self.onInteract?()
            self.window?.makeFirstResponder(self)
            self.handleTileSelection(item: item, extending: extend)
        }
        tile.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.onOpenItem?(item)
        }
        tile.onDragItems = { [weak self] in
            guard let self else { return [item] }
            if self.selectedIDs.contains(item.id) {
                return self.items.filter { self.selectedIDs.contains($0.id) }
            }
            return [item]
        }
        tile.onMenu = { [weak self] event in
            guard let self else { return nil }
            if !self.selectedIDs.contains(item.id) {
                self.setSelection([item.id], extending: event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift))
            }
            return self.onContextMenu?(item, event)
        }
        cell.configure(with: tile)
        return cell
    }

    private func applySelectionToTiles() {
        let visible = filmstripLayout.visibleIndexRange(in: filmstripScroll.contentView.bounds, count: items.count)
        guard let visible else { return }
        for index in visible {
            let indexPath = IndexPath(item: index, section: 0)
            guard let cell = filmstripCollection.item(at: indexPath) as? GalleryTileItem else { continue }
            cell.tileView?.isChosen = selectedIDs.contains(items[index].id)
        }
    }

    private func handleTileSelection(item: FileItem, extending: Bool) {
        if extending {
            var next = selectedIDs
            if next.contains(item.id) {
                next.remove(item.id)
            } else {
                next.insert(item.id)
            }
            setSelection(next, extending: false)
        } else {
            setSelection([item.id], extending: false)
        }
    }

    private func setSelection(_ ids: Set<FileItem.ID>, extending: Bool) {
        selectedIDs = ids
        applySelectionToTiles()
        updatePreview()
        let selected: [FileItem]
        if ids.count == 1, let id = ids.first, let index = firstIndex(of: id) {
            selected = [items[index]]
        } else {
            selected = items.filter { ids.contains($0.id) }
        }
        onSelectItems?(selected)
    }

    /// Returns the folder tile under a window point, if any.
    func folderItem(atWindowPoint windowPoint: NSPoint) -> FileItem? {
        folderDropTarget(atWindowPoint: windowPoint)?.item
    }

    /// Folder tile under a window point and its rectangle in this view.
    func folderDropTarget(atWindowPoint windowPoint: NSPoint) -> (item: FileItem, rect: NSRect)? {
        guard !items.isEmpty else { return nil }
        let local = filmstripCollection.convert(windowPoint, from: nil)
        guard let indexPath = filmstripLayout.indexPath(at: local, count: items.count),
              indexPath.item < items.count,
              let attributes = filmstripLayout.layoutAttributesForItem(at: indexPath) else { return nil }
        let item = items[indexPath.item]
        guard item.isDirectory, !item.isSymbolicLink,
              item.url.pathExtension.lowercased() != "app" else { return nil }
        let rect = filmstripCollection.convert(attributes.frame, to: self)
        return (item, rect)
    }

    /// Window point for a tile, scrolling the filmstrip if needed.
    func windowPoint(forItemID id: FileItem.ID) -> NSPoint? {
        guard let index = index(for: id) else { return nil }
        let indexPath = IndexPath(item: index, section: 0)
        updateFilmstripFrame()
        filmstripCollection.scrollToItems(at: [indexPath], scrollPosition: .centeredHorizontally)
        layoutSubtreeIfNeeded()
        filmstripCollection.layoutSubtreeIfNeeded()
        guard let frame = filmstripLayout.frameForItem(at: index) else { return nil }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return filmstripCollection.convert(center, to: nil)
    }

    func dragURLs(forItemID id: FileItem.ID) -> [URL] {
        guard let index = index(for: id) else { return [] }
        if selectedIDs.contains(id) {
            return items.filter { selectedIDs.contains($0.id) }.map { $0.url.standardizedFileURL }
        }
        return [items[index].url.standardizedFileURL]
    }

    /// Frame of an item label in the root view's coordinates for inline rename.
    func renameFrame(for itemID: FileItem.ID, in root: NSView) -> NSRect? {
        guard let index = index(for: itemID) else { return nil }
        let indexPath = IndexPath(item: index, section: 0)
        updateFilmstripFrame()
        filmstripCollection.scrollToItems(at: [indexPath], scrollPosition: .centeredHorizontally)
        layoutSubtreeIfNeeded()
        filmstripCollection.layoutSubtreeIfNeeded()
        guard let frame = filmstripLayout.frameForItem(at: index) else { return nil }
        let rect = filmstripCollection.convert(frame, to: root)
        return NSRect(x: rect.minX + 4, y: rect.minY + 3, width: max(80, rect.width - 8), height: 34)
    }

    private func updatePreview() {
        let phase = PerformanceProbe.shared.beginPhase("PreviewUpdate", detail: "gallery")
        defer { PerformanceProbe.shared.endPhase(phase) }
        previewGeneration += 1
        let generation = previewGeneration
        previewTask?.cancel()

        let selected: [FileItem]
        if selectedIDs.count == 1, let id = selectedIDs.first, let index = firstIndex(of: id) {
            selected = [items[index]]
        } else {
            selected = items.filter { selectedIDs.contains($0.id) }
        }
        if selected.isEmpty {
            previewImageView.image = SystemSymbol.image("photo.on.rectangle.angled", pointSize: 72, weight: .ultraLight)
            previewImageView.contentTintColor = .tertiaryLabelColor
            nameLabel.stringValue = "No Selection"
            kindLabel.stringValue = items.isEmpty ? "This folder is empty." : "Select an item to preview it."
            sizeLabel.stringValue = ""
            modifiedLabel.stringValue = ""
            tagsLabel.stringValue = ""
            pathLabel.stringValue = ""
            return
        }
        if selected.count > 1 {
            previewImageView.image = SystemSymbol.image("square.stack.3d.up", pointSize: 72, weight: .ultraLight)
            previewImageView.contentTintColor = .secondaryLabelColor
            nameLabel.stringValue = "\(selected.count) Items Selected"
            kindLabel.stringValue = "Drag to copy or move, or press Space for Quick Look."
            sizeLabel.stringValue = ""
            modifiedLabel.stringValue = ""
            tagsLabel.stringValue = ""
            pathLabel.stringValue = ""
            return
        }

        let item = selected[0]
        previewImageView.contentTintColor = nil
        previewImageView.image = SystemSymbol.icon(for: item, size: 256)
        nameLabel.stringValue = item.name
        kindLabel.stringValue = item.kind
        sizeLabel.stringValue = item.isDirectory ? "Folder" : DisplayFormat.bytes(item.size)
        modifiedLabel.stringValue = "Modified \(DisplayFormat.date(item.modificationDate))"
        let tagNames = item.tags.map { TagPalette.cleanName($0) }
        tagsLabel.stringValue = tagNames.isEmpty ? "" : "Tags: " + tagNames.joined(separator: ", ")
        pathLabel.stringValue = item.url.path
        pathLabel.toolTip = item.url.path

        guard !item.isDirectory else { return }
        previewTask = Task { [weak self] in
            guard let self else { return }
            let image = await self.thumbnails.thumbnail(for: item, size: CGSize(width: 720, height: 520))
            guard !Task.isCancelled, self.previewGeneration == generation, let image else { return }
            self.previewImageView.image = image
        }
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
}

// MARK: - Filmstrip layout and items

/// Fixed horizontal strip layout. Frame maths is closed-form, so any item's
/// frame is computed directly and only visible cells are created.
final class GalleryFilmstripLayout: NSCollectionViewLayout {
    let itemSize = NSSize(width: 102, height: 98)
    let spacing: CGFloat = 6
    let insets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

    private var itemCount = 0
    private var boundsSize = NSSize.zero

    func contentWidth(forCount count: Int, minimumWidth: CGFloat = 0) -> CGFloat {
        let itemsWidth = CGFloat(count) * itemSize.width + CGFloat(max(0, count - 1)) * spacing
        return max(minimumWidth, insets.left + insets.right + itemsWidth)
    }

    override func prepare() {
        super.prepare()
        // A reload can leave the document view at the clip width. Grow it to
        // the full filmstrip width before item frames are calculated so no
        // tile ever sits past the collection view's trailing edge.
        if let collectionView {
            let count = collectionView.numberOfItems(inSection: 0)
            let minimum = collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
            let needed = contentWidth(forCount: count, minimumWidth: minimum)
            if abs(collectionView.frame.width - needed) > 0.5 {
                var frame = collectionView.frame
                frame.size.width = needed
                collectionView.frame = frame
            }
        }
        refreshGeometry()
    }

    private func refreshGeometry() {
        itemCount = collectionView?.numberOfItems(inSection: 0) ?? 0
        boundsSize = collectionView?.bounds.size ?? .zero
    }

    private func ensureGeometry() {
        refreshGeometry()
    }

    override var collectionViewContentSize: NSSize {
        ensureGeometry()
        let height = max(itemSize.height + insets.top + insets.bottom, boundsSize.height)
        return NSSize(width: contentWidth(forCount: itemCount, minimumWidth: boundsSize.width), height: height)
    }

    private func verticalOrigin() -> CGFloat {
        let height = max(itemSize.height + insets.top + insets.bottom, boundsSize.height)
        return max(insets.top, floor((height - itemSize.height) / 2))
    }

    private var effectiveItemWidth: CGFloat {
        let available = boundsSize.width - insets.left - insets.right
        guard available > 0 else { return itemSize.width }
        return max(40, min(itemSize.width, available))
    }

    private func frame(for index: Int) -> NSRect {
        let width = effectiveItemWidth
        let x = insets.left + CGFloat(index) * (width + spacing)
        return NSRect(x: x, y: verticalOrigin(), width: width, height: itemSize.height)
    }

    func frameForItem(at index: Int) -> NSRect? {
        ensureGeometry()
        guard index >= 0, index < itemCount else { return nil }
        return frame(for: index)
    }

    func indexRange(for rect: NSRect, count: Int) -> ClosedRange<Int>? {
        guard count > 0 else { return nil }
        ensureGeometry()
        let pitch = effectiveItemWidth + spacing
        let first = max(0, Int(floor((rect.minX - insets.left) / pitch)))
        let last = min(count - 1, Int(floor((rect.maxX - insets.left) / pitch)) + 1)
        guard first <= last else { return nil }
        return first...last
    }

    func visibleIndexRange(in rect: NSRect, count: Int) -> ClosedRange<Int>? {
        indexRange(for: rect, count: count)
    }

    func indexPath(at point: NSPoint, count: Int) -> IndexPath? {
        guard count > 0 else { return nil }
        ensureGeometry()
        let y = verticalOrigin()
        guard point.y >= y, point.y <= y + itemSize.height else { return nil }
        let width = effectiveItemWidth
        let pitch = width + spacing
        let raw = Int(floor((point.x - insets.left) / pitch))
        guard raw >= 0, raw < count else { return nil }
        let x = insets.left + CGFloat(raw) * pitch
        guard point.x >= x, point.x <= x + width else { return nil }
        return IndexPath(item: raw, section: 0)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        ensureGeometry()
        guard let range = indexRange(for: rect, count: itemCount) else { return [] }
        var result: [NSCollectionViewLayoutAttributes] = []
        result.reserveCapacity(min(24, range.count))
        for index in range {
            let itemFrame = frame(for: index)
            guard itemFrame.intersects(rect) else { continue }
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
            attributes.frame = itemFrame
            result.append(attributes)
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        ensureGeometry()
        guard indexPath.item >= 0, indexPath.item < itemCount else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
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
        abs(newBounds.width - boundsSize.width) > 0.01 || abs(newBounds.height - boundsSize.height) > 0.01
    }

    override func invalidateLayout() {
        super.invalidateLayout()
    }
}

private final class GalleryTileItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GalleryTileItem")
    private(set) var tileView: GalleryTileView?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 102, height: 98))
    }

    func configure(with tile: GalleryTileView) {
        tileView?.removeFromSuperview()
        tileView = tile
        tile.frame = view.bounds
        tile.autoresizingMask = [.width, .height]
        view.addSubview(tile)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        tileView?.removeFromSuperview()
        tileView = nil
    }
}

/// One item in the gallery filmstrip. It acts as a drag source so items can
/// be dragged to the other pane, the sidebar or other apps.
final class GalleryTileView: NSView, NSDraggingSource {
    let item: FileItem
    var isChosen = false {
        didSet { updateAppearance() }
    }
    var onSelect: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragItems: (() -> [FileItem])?
    var onMenu: ((NSEvent) -> NSMenu?)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var mouseDownPoint: NSPoint?
    private var dragStarted = false

    init(item: FileItem) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        iconView.image = SystemSymbol.icon(for: item, size: 52)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter

        nameLabel.stringValue = item.name
        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.isSelectable = false

        addSubview(iconView)
        addSubview(nameLabel)
        toolTip = item.name
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        iconView.frame = NSRect(x: floor((width - 48) / 2), y: 5, width: 48, height: 48)
        let labelHeight = min(30, max(0, height - 61))
        nameLabel.frame = NSRect(x: 4, y: 57, width: max(0, width - 8), height: labelHeight)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func dragURLs() -> [URL] {
        let dragged = onDragItems?() ?? [item]
        return dragged.map { $0.url.standardizedFileURL }
    }

    private func updateAppearance() {
        layer?.backgroundColor = isChosen ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor : NSColor.clear.cgColor
        nameLabel.textColor = isChosen ? .white : .labelColor
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        mouseDownPoint = event.locationInWindow
        dragStarted = false
        let extending = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
        onSelect?(extending)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let start = mouseDownPoint else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        guard dx * dx + dy * dy > 16 else { return }
        dragStarted = true
        let dragged = onDragItems?() ?? [item]
        guard !dragged.isEmpty else { return }
        let local = convert(event.locationInWindow, from: nil)
        let draggingItems: [NSDraggingItem] = dragged.enumerated().map { index, draggedItem in
            let draggingItem = NSDraggingItem(pasteboardWriter: draggedItem.url as NSURL)
            let image = SystemSymbol.icon(for: draggedItem, size: 48)
            let offset = CGFloat(index) * 6
            draggingItem.setDraggingFrame(
                NSRect(x: local.x - 24 + offset, y: local.y - 24 + offset, width: 48, height: 48),
                contents: image
            )
            return draggingItem
        }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?(event) ?? super.menu(for: event)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }
}
