import AppKit
import QuartzCore
import AsterCore

/// A plain view that makes its pane active on a click in an empty area.
@MainActor
final class PaneRootView: NSView {
    var onActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }
}

@MainActor
final class ActivatingVisualEffectView: NSVisualEffectView {
    var onActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }
}

@MainActor
final class PaneTableView: NSTableView {
    var onActivate: (() -> Void)?
    var onSpace: (() -> Void)?
    var onReturn: (() -> Void)?
    var onContextClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.keyCode == 49 {
            onSpace?()
            return
        }
        if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        if clicked >= 0, !selectedRowIndexes.contains(clicked) {
            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        onActivate?()
        onContextClick?()
        return menu
    }
}

@MainActor
final class FileCollectionView: NSCollectionView {
    var onActivate: (() -> Void)?
    var onSpace: (() -> Void)?
    var onReturn: (() -> Void)?
    var onDoubleClickIndex: ((Int) -> Void)?
    var onContextClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            let point = convert(event.locationInWindow, from: nil)
            if let indexPath = indexPathForItem(at: point) {
                onDoubleClickIndex?(indexPath.item)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.keyCode == 49 {
            onSpace?()
            return
        }
        if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        if let indexPath = indexPathForItem(at: point), !selectionIndexPaths.contains(indexPath) {
            selectionIndexPaths = [indexPath]
        }
        onActivate?()
        onContextClick?()
        return menu
    }
}

/// Name column cell with an icon and a single line of text.
@MainActor
final class NameCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("Aster.NameCell")

    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.imageAlignment = .alignCenter
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(icon)

        title.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingMiddle
        title.usesSingleLineMode = true
        title.maximumNumberOfLines = 1
        title.font = .systemFont(ofSize: 13)
        title.textColor = .labelColor
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(title)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        imageView = icon
        textField = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: FileItem, iconImage: NSImage) {
        icon.image = iconImage
        title.stringValue = item.name
        title.isEditable = false
        title.isSelectable = false
        title.isBordered = false
        title.drawsBackground = false
        title.delegate = nil
        title.textColor = .labelColor
        title.toolTip = item.url.path
        icon.setAccessibilityElement(false)
        title.setAccessibilityLabel(item.name)
    }

    func beginEditing() {
        title.isEditable = true
        title.isSelectable = true
        title.isBordered = false
        title.drawsBackground = true
        title.backgroundColor = .textBackgroundColor
        title.textColor = .textColor
        title.focusRingType = .default
    }

    func endEditing() {
        title.isEditable = false
        title.isSelectable = false
        title.drawsBackground = false
        title.focusRingType = .none
        title.delegate = nil
    }
}

/// A compact cell for date, size and kind columns.
@MainActor
final class TextCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("Aster.TextCell")
    let label = NSTextField(labelWithString: "")

    init(alignment: NSTextAlignment) {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingMiddle
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        textField = label
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ text: String) {
        label.stringValue = text
        label.textColor = .secondaryLabelColor
    }
}

@MainActor
final class SidebarCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("Aster.SidebarCell")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        icon.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(icon)

        title.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingTail
        title.usesSingleLineMode = true
        title.maximumNumberOfLines = 1
        title.font = .systemFont(ofSize: 13)
        title.textColor = .labelColor
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(title)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        imageView = icon
        textField = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title text: String, symbolName: String, toolTip: String) {
        title.stringValue = text
        title.toolTip = toolTip
        icon.image = SystemSymbol.image(symbolName, accessibilityDescription: nil, pointSize: 13)
    }
}

@MainActor
final class SidebarSectionCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("Aster.SidebarSection")
    let title = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.usesSingleLineMode = true
        addSubview(title)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
        textField = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// One grid item: a large thumbnail above a two-line name.
@MainActor
final class FileCollectionViewItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("Aster.FileGridItem")

    private var representedID: String?
    private var thumbnailTask: Task<Void, Never>?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 112, height: 132))
        root.wantsLayer = true
        root.layer?.cornerRadius = 8

        let thumb = NSImageView()
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.imageAlignment = .alignCenter
        root.addSubview(thumb)

        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 2
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        label.isSelectable = false
        label.isEditable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        root.addSubview(label)

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            thumb.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 84),
            thumb.heightAnchor.constraint(equalToConstant: 84),
            label.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 6),
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4)
        ])

        view = root
        imageView = thumb
        textField = label
    }

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    private func updateSelectionAppearance() {
        view.layer?.backgroundColor = isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            : NSColor.clear.cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        representedID = nil
        imageView?.image = nil
        textField?.stringValue = ""
    }

    func configure(item: FileItem, thumbnailService: ThumbnailService) {
        thumbnailTask?.cancel()
        representedID = item.id

        let label = textField
        label?.stringValue = item.name
        label?.toolTip = item.url.path
        label?.setAccessibilityLabel(item.name)
        view.toolTip = item.url.path
        imageView?.image = SystemSymbol.icon(for: item, size: 64)
        updateSelectionAppearance()

        guard !item.isDirectory, !item.isSymbolicLink else { return }
        let expectedID = item.id
        thumbnailTask = Task { @MainActor [weak self] in
            let preview = await thumbnailService.thumbnail(for: item, size: CGSize(width: 84, height: 84))
            guard let self, !Task.isCancelled, self.representedID == expectedID, let preview else { return }
            self.imageView?.image = preview
        }
    }
}
