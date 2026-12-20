import AppKit
import AsterCore

/// Gallery browser: large Quick Look thumbnail and metadata above a
/// horizontally scrollable filmstrip. Tiles can be selected, dragged out to
/// other apps and dropped into panes or the sidebar.
final class GalleryView: NSView {
    var onSelectItems: (([FileItem]) -> Void)?
    var onOpenItem: ((FileItem) -> Void)?
    var onContextMenu: ((FileItem?, NSEvent) -> NSMenu?)?
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onInteract: (() -> Void)?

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
    private let filmstripDocument = GalleryDocumentView()
    private let filmstripStack = NSStackView()

    private var items: [FileItem] = []
    private var tiles: [String: GalleryTileView] = [:]
    private var selectedIDs: Set<FileItem.ID> = []
    private var lastClickedID: FileItem.ID?
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = 0

    init(thumbnails: ThumbnailService) {
        self.thumbnails = thumbnails
        super.init(frame: .zero)
        configureViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var acceptsFirstResponder: Bool { true }

    private func configureViews() {
        wantsLayer = true

        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 10
        previewContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignCenter

        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.isSelectable = false

        for label in [kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byWordWrapping
            label.cell?.wraps = true
            label.isSelectable = false
        }
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 2

        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 6
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        [nameLabel, kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel].forEach { infoStack.addArrangedSubview($0) }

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

        filmstripStack.orientation = .horizontal
        filmstripStack.alignment = .centerY
        filmstripStack.spacing = 6
        filmstripStack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        filmstripStack.translatesAutoresizingMaskIntoConstraints = false

        filmstripDocument.translatesAutoresizingMaskIntoConstraints = false
        filmstripDocument.addSubview(filmstripStack)
        filmstripScroll.documentView = filmstripDocument
        addSubview(filmstripScroll)

        let infoWidth = infoStack.widthAnchor.constraint(equalToConstant: 190)
        infoWidth.priority = NSLayoutConstraint.Priority(750)

        NSLayoutConstraint.activate([
            previewContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            previewContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            previewContainer.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            previewContainer.bottomAnchor.constraint(equalTo: filmstripScroll.topAnchor, constant: -10),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 14),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 10),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -10),
            previewImageView.trailingAnchor.constraint(equalTo: infoStack.leadingAnchor, constant: -12),
            previewImageView.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),

            infoStack.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -14),
            infoStack.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
            infoStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
            infoWidth,

            filmstripScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            filmstripScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            filmstripScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            filmstripScroll.heightAnchor.constraint(equalToConstant: 120),

            filmstripStack.leadingAnchor.constraint(equalTo: filmstripDocument.leadingAnchor),
            filmstripStack.trailingAnchor.constraint(equalTo: filmstripDocument.trailingAnchor),
            filmstripStack.centerYAnchor.constraint(equalTo: filmstripDocument.centerYAnchor),
            filmstripDocument.heightAnchor.constraint(equalTo: filmstripScroll.contentView.heightAnchor)
        ])

        updatePreview()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        previewContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.6).cgColor
    }

    func configure(currentURL: URL, items: [FileItem], selectedIDs: Set<FileItem.ID>) {
        self.items = items
        self.selectedIDs = selectedIDs
        rebuildTiles()
        updatePreview()
    }

    func updateSelection(_ ids: Set<FileItem.ID>) {
        selectedIDs = ids
        applySelectionToTiles()
        updatePreview()
    }

    private func rebuildTiles() {
        for view in filmstripStack.arrangedSubviews {
            filmstripStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        tiles = [:]
        for item in items {
            let tile = GalleryTileView(item: item)
            tile.translatesAutoresizingMaskIntoConstraints = false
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
            tiles[item.id] = tile
            filmstripStack.addArrangedSubview(tile)
            NSLayoutConstraint.activate([
                tile.widthAnchor.constraint(equalToConstant: 102),
                tile.heightAnchor.constraint(equalToConstant: 98)
            ])
        }
        applySelectionToTiles()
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
        if ids.count == 1 { lastClickedID = ids.first }
        applySelectionToTiles()
        updatePreview()
        onSelectItems?(items.filter { ids.contains($0.id) })
    }

    private func applySelectionToTiles() {
        for (id, tile) in tiles {
            tile.isChosen = selectedIDs.contains(id)
        }
    }

    /// Returns the folder tile under a window point, if any.
    func folderItem(atWindowPoint windowPoint: NSPoint) -> FileItem? {
        for (_, tile) in tiles {
            let point = tile.convert(windowPoint, from: nil)
            if tile.bounds.contains(point), tile.item.isDirectory, !tile.item.isSymbolicLink {
                return tile.item
            }
        }
        return nil
    }

    /// Frame of an item label in the root view's coordinates for inline rename.
    func renameFrame(for itemID: FileItem.ID, in root: NSView) -> NSRect? {
        guard let tile = tiles[itemID] else { return nil }
        tile.scrollToVisible(tile.bounds)
        let rect = tile.convert(tile.bounds, to: root)
        return NSRect(x: rect.minX + 4, y: rect.minY + 3, width: max(80, rect.width - 8), height: 34)
    }

    private func updatePreview() {
        previewGeneration += 1
        let generation = previewGeneration
        previewTask?.cancel()

        let selected = items.filter { selectedIDs.contains($0.id) }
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

private final class GalleryDocumentView: NSView {
    override var isFlipped: Bool { true }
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

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = SystemSymbol.icon(for: item, size: 52)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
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
        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52),
            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])
        toolTip = item.name
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        let draggingItems: [NSDraggingItem] = dragged.enumerated().map { index, draggedItem in
            let draggingItem = NSDraggingItem(pasteboardWriter: draggedItem.url as NSURL)
            let image = SystemSymbol.icon(for: draggedItem, size: 48)
            let offset = CGFloat(index) * 6
            draggingItem.setDraggingFrame(
                NSRect(x: 10 + offset, y: 10 + offset, width: 48, height: 48),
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
        [.copy, .move, .generic]
    }
}
