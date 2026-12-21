import AppKit
import AsterCore

/// Finder-style tag colours for the standard tags. Custom tags use graphite.
enum TagPalette {
    static let standardTags: [(name: String, color: NSColor)] = [
        ("Red", .systemRed),
        ("Orange", .systemOrange),
        ("Yellow", .systemYellow),
        ("Green", .systemGreen),
        ("Blue", .systemBlue),
        ("Purple", .systemPurple),
        ("Gray", .systemGray)
    ]

    static func color(for rawTag: String) -> NSColor {
        let tag = rawTag.components(separatedBy: "\n").first ?? rawTag
        switch tag.trimmingCharacters(in: .whitespaces).lowercased() {
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "gray", "grey": return .systemGray
        default: return .tertiaryLabelColor
        }
    }

    static func cleanName(_ rawTag: String) -> String {
        rawTag.components(separatedBy: "\n").first ?? rawTag
    }
}

final class TagDotsView: NSView {
    var tags: [String] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        let count = min(tags.count, 5)
        guard count > 0 else { return NSSize(width: 0, height: 10) }
        return NSSize(width: CGFloat(count) * 11 - 3, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let diameter: CGFloat = 8
        let spacing: CGFloat = 3
        for (index, tag) in tags.prefix(5).enumerated() {
            let rect = NSRect(x: CGFloat(index) * (diameter + spacing), y: (bounds.height - diameter) / 2, width: diameter, height: diameter)
            TagPalette.color(for: tag).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}

/// Root view of a pane. It registers for file URL drops and forwards the
/// AppKit dragging destination calls to the pane controller.
final class PaneRootView: NSView {
    var onDropEnter: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropUpdate: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropPrepare: ((NSDraggingInfo) -> Bool)?
    var onDropPerform: ((NSDraggingInfo) -> Bool)?
    var onDropExit: (() -> Void)?
    var onDropConclude: (() -> Void)?
    var onMouseDown: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(DraggedFileURLs.registeredTypes)
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(DraggedFileURLs.registeredTypes)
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
}

/// Table view used for list view. Delete, Return, Space and Escape are routed
/// to the owning controller so the standard responder actions still work.
final class PaneTableView: NSTableView {
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?
    var onMouseDown: (() -> Void)?
    var onConversionMouseDown: ((NSEvent) -> Bool)?
    var onConversionMouseDragged: ((NSEvent) -> Bool)?
    var onConversionMouseUp: ((NSEvent) -> Bool)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onDropEnter: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropUpdate: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropExit: (() -> Void)?
    var onDropPrepare: ((NSDraggingInfo) -> Bool)?
    var onDropPerform: ((NSDraggingInfo) -> Bool)?
    var onDropConclude: (() -> Void)?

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

    override func mouseDown(with event: NSEvent) {
        if onConversionMouseDown?(event) == true { return }
        onMouseDown?()
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if onConversionMouseDragged?(event) == true { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if onConversionMouseUp?(event) == true { return }
        super.mouseUp(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?(event) ?? super.menu(for: event)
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
            case 53:
                onEscapeKey?()
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }
}

/// Icon view collection. Individual icon items start their own drag sessions;
/// this view forwards drags that land on gaps or on the collection background.
final class FileCollectionView: NSCollectionView {
    override func setFrameSize(_ newSize: NSSize) {
        // The enclosing clip view can resize the document view directly, so
        // refresh the grid metrics for the new width before the frame changes.
        if let layout = collectionViewLayout as? AdaptiveIconFlowLayout {
            layout.applyMetrics(forWidth: newSize.width, height: newSize.height)
        }
        super.setFrameSize(newSize)
    }

    var items: [FileItem] = [] {
        didSet { reloadData() }
    }
    var onDeleteKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onQuickLookKey: (() -> Void)?
    var onMouseDown: (() -> Void)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onDoubleClickAtIndexPath: ((IndexPath) -> Void)?
    var onDropEnter: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropUpdate: ((NSDraggingInfo) -> NSDragOperation)?
    var onDropExit: (() -> Void)?
    var onDropPrepare: ((NSDraggingInfo) -> Bool)?
    var onDropPerform: ((NSDraggingInfo) -> Bool)?
    var onDropConclude: (() -> Void)?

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

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        if event.clickCount == 2 {
            let point = convert(event.locationInWindow, from: nil)
            if let indexPath = indexPathForItem(at: point) {
                onDoubleClickAtIndexPath?(indexPath)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?(event) ?? super.menu(for: event)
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

/// Root view of one icon item. It handles selection clicks and starts the drag
/// session itself, so the drag begins at the collection item with the real
/// file URLs and a drag image anchored near the pointer.
final class FileItemRootView: NSView, NSDraggingSource {
    var onClick: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onDoubleClick: ((NSEvent) -> Void)?
    var onMenu: ((NSEvent) -> NSMenu?)?
    var onDragEnded: (() -> Void)?
    var onConversionMouseDown: ((NSEvent) -> Bool)?
    var onConversionMouseDragged: ((NSEvent) -> Bool)?
    var onConversionMouseUp: ((NSEvent) -> Bool)?
    private var conversionArmed = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?(event)
            return
        }
        if onConversionMouseDown?(event) == true {
            conversionArmed = true
            return
        }
        onClick?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        if conversionArmed {
            _ = onConversionMouseDragged?(event)
            return
        }
        onDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        if conversionArmed {
            conversionArmed = false
            _ = onConversionMouseUp?(event)
            return
        }
        onMouseUp?(event)
    }

    func resetConversionState() {
        conversionArmed = false
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?(event) ?? super.menu(for: event)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded?()
    }
}

final class FileCollectionViewItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("FileCollectionViewItem")

    private let root = FileItemRootView(frame: NSRect(x: 0, y: 0, width: 112, height: 114))
    var dragSourceView: FileItemRootView { root }
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let tagDots = TagDotsView()

    var onClick: ((NSEvent) -> Void)? {
        didSet { root.onClick = onClick }
    }
    var onDrag: ((NSEvent) -> Void)? {
        didSet { root.onDrag = onDrag }
    }
    var onMouseUp: ((NSEvent) -> Void)? {
        didSet { root.onMouseUp = onMouseUp }
    }
    var onDoubleClick: ((NSEvent) -> Void)? {
        didSet { root.onDoubleClick = onDoubleClick }
    }
    var onMenu: ((NSEvent) -> NSMenu?)? {
        didSet { root.onMenu = onMenu }
    }
    var onDragEnded: (() -> Void)? {
        didSet { root.onDragEnded = onDragEnded }
    }
    var onConversionMouseDown: ((NSEvent) -> Bool)? {
        didSet { root.onConversionMouseDown = onConversionMouseDown }
    }
    var onConversionMouseDragged: ((NSEvent) -> Bool)? {
        didSet { root.onConversionMouseDragged = onConversionMouseDragged }
    }
    var onConversionMouseUp: ((NSEvent) -> Bool)? {
        didSet { root.onConversionMouseUp = onConversionMouseUp }
    }

    override func loadView() {
        root.wantsLayer = true
        root.layer?.cornerRadius = 8

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.alignment = .center
        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.cell?.isScrollable = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        tagDots.translatesAutoresizingMaskIntoConstraints = false
        tagDots.setContentCompressionResistancePriority(.required, for: .horizontal)

        root.addSubview(iconView)
        root.addSubview(nameLabel)
        root.addSubview(tagDots)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
            iconView.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),

            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 3),
            nameLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -3),
            nameLabel.heightAnchor.constraint(lessThanOrEqualToConstant: 30),

            tagDots.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
            tagDots.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            tagDots.heightAnchor.constraint(equalToConstant: 10),
            tagDots.topAnchor.constraint(greaterThanOrEqualTo: nameLabel.bottomAnchor, constant: 2)
        ])
        view = root
    }

    func configure(item: FileItem, icon: NSImage, tags: [String]) {
        iconView.image = icon
        nameLabel.stringValue = item.name
        tagDots.tags = tags
        tagDots.isHidden = tags.isEmpty
        nameLabel.toolTip = item.name
        root.toolTip = item.name
        root.setAccessibilityElement(true)
        root.setAccessibilityLabel(item.name)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconView.image = nil
        nameLabel.stringValue = ""
        tagDots.tags = []
        onClick = nil
        onDrag = nil
        onMouseUp = nil
        onDoubleClick = nil
        onMenu = nil
        onDragEnded = nil
        onConversionMouseDown = nil
        onConversionMouseDragged = nil
        onConversionMouseUp = nil
        root.resetConversionState()
    }

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet { updateSelectionAppearance() }
    }

    private func updateSelectionAppearance() {
        guard isViewLoaded else { return }
        let selected = isSelected || highlightState == .forSelection
        nameLabel.textColor = selected ? .white : .labelColor
        root.layer?.backgroundColor = selected ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        root.layer?.cornerRadius = 8
    }
}

final class NameCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("NameCellView")

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let dots = TagDotsView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier

        icon.imageScaling = .scaleProportionallyUpOrDown

        label.lineBreakMode = .byTruncatingMiddle
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.isSelectable = false

        addSubview(icon)
        addSubview(label)
        addSubview(dots)
        self.imageView = icon
        self.textField = label
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    func configure(item: FileItem, icon image: NSImage, tags: [String]) {
        icon.image = image
        label.stringValue = item.name
        label.toolTip = item.name
        dots.tags = tags
        dots.isHidden = tags.isEmpty
        needsLayout = true
    }

    /// Frames are computed directly. Auto Layout constraints for every reused
    /// cell cost tens of milliseconds on a Retina display when a list appears.
    override func layout() {
        super.layout()
        let bounds = self.bounds
        let height = bounds.height
        let iconSize: CGFloat = 20
        icon.frame = NSRect(
            x: 4,
            y: ((height - iconSize) / 2).rounded(),
            width: iconSize,
            height: iconSize
        )
        let dotsSize = dots.isHidden ? .zero : dots.intrinsicContentSize
        let dotsWidth = min(55, max(0, dotsSize.width))
        let dotsHeight = min(12, max(10, dotsSize.height))
        let dotsX = max(icon.frame.maxX, bounds.width - 8 - dotsWidth)
        dots.frame = NSRect(
            x: dotsX,
            y: ((height - dotsHeight) / 2).rounded(),
            width: dotsWidth,
            height: dotsHeight
        )
        let labelX = icon.frame.maxX + 7
        let labelRight = dots.isHidden ? bounds.width - 8 : dotsX - 6
        let labelHeight = min(height, ceil(label.intrinsicContentSize.height))
        label.frame = NSRect(
            x: labelX,
            y: ((height - labelHeight) / 2).rounded(),
            width: max(0, labelRight - labelX),
            height: labelHeight
        )
    }
}

final class TextCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("TextCellView")
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 12)
        addSubview(label)
        textField = label
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    func configure(text: String, alignment: NSTextAlignment = .left, tint: NSColor = .secondaryLabelColor) {
        label.stringValue = text
        label.alignment = alignment
        label.textColor = tint
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let bounds = self.bounds
        let height = min(bounds.height, ceil(label.intrinsicContentSize.height))
        label.frame = NSRect(
            x: 4,
            y: ((bounds.height - height) / 2).rounded(),
            width: max(0, bounds.width - 8),
            height: height
        )
    }
}

final class TagsCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("TagsCellView")
    private let dots = TagDotsView()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(dots)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    func configure(tags: [String]) {
        dots.tags = tags
        dots.isHidden = tags.isEmpty
        let names = tags.map { TagPalette.cleanName($0) }.joined(separator: ", ")
        label.stringValue = names
        label.isHidden = names.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let bounds = self.bounds
        let dotsSize = dots.isHidden ? .zero : dots.intrinsicContentSize
        let dotsWidth = min(55, max(0, dotsSize.width))
        let dotsHeight = min(12, max(10, bounds.height))
        dots.frame = NSRect(
            x: 4,
            y: ((bounds.height - dotsHeight) / 2).rounded(),
            width: dotsWidth,
            height: dotsHeight
        )
        let labelX = dots.isHidden ? 4 : dots.frame.maxX + 6
        let labelHeight = min(bounds.height, ceil(label.intrinsicContentSize.height))
        label.frame = NSRect(
            x: labelX,
            y: ((bounds.height - labelHeight) / 2).rounded(),
            width: max(0, bounds.width - labelX - 4),
            height: labelHeight
        )
    }
}

/// Sidebar outline row: SF Symbol or file icon, title and optional tag colour.
final class SidebarCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarCellView")

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let ejectButton = NSButton()
    private let ejectSpinner = NSProgressIndicator()
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false
    private var isEjectable = false
    private var isEjecting = false
    private var isSelectedRow = false
    var onEject: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        ejectButton.translatesAutoresizingMaskIntoConstraints = false
        ejectButton.isBordered = false
        ejectButton.setButtonType(.momentaryChange)
        ejectButton.imagePosition = .imageOnly
        ejectButton.target = self
        ejectButton.action = #selector(ejectPressed)
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ejectButton.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: "Eject")?
            .withSymbolConfiguration(configuration)
        ejectButton.contentTintColor = .secondaryLabelColor
        ejectButton.toolTip = "Eject"
        ejectButton.setAccessibilityLabel("Eject")
        ejectButton.isHidden = true

        ejectSpinner.translatesAutoresizingMaskIntoConstraints = false
        ejectSpinner.style = .spinning
        ejectSpinner.controlSize = .small
        ejectSpinner.isDisplayedWhenStopped = false
        ejectSpinner.isHidden = true

        addSubview(icon)
        addSubview(label)
        addSubview(ejectButton)
        addSubview(ejectSpinner)
        imageView = icon
        textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(lessThanOrEqualTo: ejectButton.leadingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            icon.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
            ejectButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            ejectButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            ejectButton.widthAnchor.constraint(equalToConstant: 18),
            ejectButton.heightAnchor.constraint(equalToConstant: 18),
            ejectSpinner.centerXAnchor.constraint(equalTo: ejectButton.centerXAnchor),
            ejectSpinner.centerYAnchor.constraint(equalTo: ejectButton.centerYAnchor),
            ejectSpinner.widthAnchor.constraint(equalToConstant: 14),
            ejectSpinner.heightAnchor.constraint(equalToConstant: 14)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
        updateEjectAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovering = false
        updateEjectAppearance()
    }

    func configure(
        title: String,
        symbolName: String?,
        image: NSImage? = nil,
        tagColor: NSColor? = nil,
        isEjectable: Bool = false,
        isEjecting: Bool = false,
        isSelectedRow: Bool = false
    ) {
        if label.stringValue != title {
            isHovering = false
        }
        label.stringValue = title
        if let tagColor {
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            icon.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: title)?.withSymbolConfiguration(configuration)
            icon.contentTintColor = tagColor
        } else if let image {
            icon.image = image
            icon.contentTintColor = nil
        } else if let symbolName {
            let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?.withSymbolConfiguration(configuration)
            icon.contentTintColor = .controlAccentColor
        } else {
            icon.image = nil
        }
        self.isEjectable = isEjectable
        self.isEjecting = isEjecting
        self.isSelectedRow = isSelectedRow
        toolTip = title
        ejectButton.toolTip = "Eject “\(title)”"
        ejectButton.setAccessibilityLabel("Eject \(title)")
        updateEjectAppearance()
    }

    func setEjectState(isEjectable: Bool, isEjecting: Bool, isSelectedRow: Bool) {
        self.isEjectable = isEjectable
        self.isEjecting = isEjecting
        self.isSelectedRow = isSelectedRow
        updateEjectAppearance()
    }

    func setSelectedRow(_ selected: Bool) {
        guard isSelectedRow != selected else { return }
        isSelectedRow = selected
        updateEjectAppearance()
    }

    private func updateEjectAppearance() {
        let showSpinner = isEjectable && isEjecting
        let showButton = isEjectable && !isEjecting && (isHovering || isSelectedRow)
        if ejectSpinner.isHidden != !showSpinner {
            ejectSpinner.isHidden = !showSpinner
            if showSpinner {
                ejectSpinner.startAnimation(nil)
            } else {
                ejectSpinner.stopAnimation(nil)
            }
        }
        if ejectButton.isHidden != !showButton {
            ejectButton.isHidden = !showButton
        }
        ejectButton.isEnabled = showButton
        ejectButton.contentTintColor = isSelectedRow ? .labelColor : .secondaryLabelColor
    }

    @objc private func ejectPressed() {
        onEject?()
    }

    func auditEjectButtonVisible() -> Bool {
        isEjectable && !isEjecting && !ejectButton.isHidden
    }

    func auditEjectSpinnerVisible() -> Bool {
        isEjecting && !ejectSpinner.isHidden
    }

    @discardableResult
    func auditClickEjectButton() -> Bool {
        guard auditEjectButtonVisible() else { return false }
        ejectButton.performClick(nil)
        return true
    }
}
