import AppKit
import AsterCore

/// Result of validating a drag over one destination. It carries both the
/// operation offered to AppKit and the short text shown in the floating label.
struct DropDecision: Equatable {
    let operation: NSDragOperation
    let message: String
    let isAllowed: Bool
    let actionCount: Int

    init(operation: NSDragOperation, message: String, isAllowed: Bool, actionCount: Int) {
        self.operation = operation
        self.message = message
        self.isAllowed = isAllowed
        self.actionCount = actionCount
    }

    static func rejected(_ message: String) -> DropDecision {
        DropDecision(operation: [], message: message, isAllowed: false, actionCount: 0)
    }

    init(_ validation: DropValidation) {
        var operation: NSDragOperation = []
        if validation.isAllowed {
            if validation.hasCopy { operation.insert(.copy) }
            if validation.hasMove { operation.insert(.move) }
        }
        self.init(
            operation: operation,
            message: validation.message,
            isAllowed: validation.isAllowed,
            actionCount: validation.actionCount
        )
    }
}

/// Reads file URLs from a dragging pasteboard, including the older filename
/// list type that some apps still write.
enum DraggedFileURLs {
    static let filenameType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let registeredTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, filenameType]

    static func read(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        var urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
        if urls.isEmpty, let names = pasteboard.propertyList(forType: filenameType) as? [String] {
            urls = names.map { URL(fileURLWithPath: $0) }
        }
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls where url.isFileURL {
            let normalized = url.standardizedFileURL
            if seen.insert(normalized.path).inserted {
                result.append(normalized)
            }
        }
        return result
    }
}

/// Small floating label shown inside the workspace window during a drag. It is
/// a normal subview of the content view so window captures include it, and it
/// ignores mouse events so it never blocks a drop.
final class DragHUDView: NSView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var currentAllowed = true
    private var glassView: NSView?
    private let tintView = NSView()
    private var accessibilityObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        glassView = GlassSurface.install(in: self, cornerRadius: 16)

        tintView.translatesAutoresizingMaskIntoConstraints = false
        tintView.wantsLayer = true
        tintView.layer?.cornerRadius = 16
        tintView.layer?.masksToBounds = true
        tintView.isHidden = glassView == nil
        addSubview(tintView)
        NSLayoutConstraint.activate([
            tintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintView.topAnchor.constraint(equalTo: topAnchor),
            tintView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .white

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addSubview(iconView)
        addSubview(label)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateColor()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    deinit {
        if let accessibilityObserver {
            NotificationCenter.default.removeObserver(accessibilityObserver)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        let base: NSColor = currentAllowed ? .controlAccentColor : .systemRed
        if glassView != nil {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.cornerRadius = 16
            layer?.borderWidth = 0
            layer?.borderColor = nil
            let alpha: CGFloat = GlassSupport.reduceTransparency ? 0.88 : 0.68
            tintView.layer?.backgroundColor = base.withAlphaComponent(alpha).cgColor
            label.textColor = .labelColor
            iconView.contentTintColor = .labelColor
            return
        }
        layer?.backgroundColor = base.withAlphaComponent(0.96).cgColor
        label.textColor = .white
        iconView.contentTintColor = .white
    }

    func configure(message: String, allowed: Bool, maxWidth: CGFloat) {
        currentAllowed = allowed
        let symbol = allowed ? "arrow.right.circle.fill" : "nosign"
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: allowed ? "Allowed" : "Not allowed")
        label.stringValue = message
        label.toolTip = message
        setAccessibilityLabel(message)
        let textWidth = ceil(label.intrinsicContentSize.width)
        let preferred = 10 + 16 + 6 + textWidth + 12
        let width = min(max(132, maxWidth), max(100, preferred))
        frame.size = NSSize(width: width, height: 32)
        label.preferredMaxLayoutWidth = max(40, width - 44)
        updateColor()
    }
}

/// Owns the single drag label for a workspace window. Panes and the sidebar
/// update the same label while a drag crosses destination boundaries.
@MainActor
final class DragFeedbackPresenter {
    private weak var hostWindow: NSWindow?
    private var hudView: DragHUDView?
    private(set) var lastMessage: String?
    private(set) var lastAllowed: Bool?

    func show(message: String, allowed: Bool, at windowPoint: NSPoint, in window: NSWindow) {
        guard let content = window.contentView else { return }
        if hostWindow !== window {
            hide()
            hostWindow = window
        }
        let hud = hudView ?? DragHUDView(frame: .zero)
        hudView = hud
        lastMessage = message
        lastAllowed = allowed
        let maxWidth = max(100, content.bounds.width - 16)
        hud.configure(message: message, allowed: allowed, maxWidth: maxWidth)
        let local = content.convert(windowPoint, from: nil)
        let maxX = max(8, content.bounds.width - hud.frame.width - 8)
        let maxY = max(8, content.bounds.height - hud.frame.height - 8)
        let origin = NSPoint(
            x: min(max(8, local.x + 14), maxX),
            y: min(max(8, local.y + 18), maxY)
        )
        hud.setFrameOrigin(origin)
        content.addSubview(hud, positioned: .above, relativeTo: nil)
    }

    func hide() {
        hudView?.removeFromSuperview()
        hudView = nil
        hostWindow = nil
        lastMessage = nil
        lastAllowed = nil
    }

    func hide(in window: NSWindow) {
        if hostWindow === window || hostWindow == nil {
            hide()
        }
    }
}

/// Transparent overlay above the file content. It draws a drop indicator line
/// between list rows or an accent highlight on the hovered folder cell.
final class PaneDropOverlayView: NSView {
    struct Feedback {
        var highlightRect: NSRect?
        var insertionLineY: CGFloat?
        var lineLeading: CGFloat = 0
        var lineTrailing: CGFloat = 0
        var tint: NSColor = .controlAccentColor
    }

    var feedback: Feedback? {
        didSet {
            isHidden = feedback == nil
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let feedback else { return }
        let tint = feedback.tint
        if let rawRect = feedback.highlightRect {
            let rect = rawRect.intersection(bounds.insetBy(dx: 1, dy: 1))
            if !rect.isNull, rect.width > 4, rect.height > 4 {
                let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
                tint.withAlphaComponent(0.20).setFill()
                path.fill()
                tint.withAlphaComponent(0.95).setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        }
        if let y = feedback.insertionLineY, y >= bounds.minY - 1, y <= bounds.maxY + 1 {
            let leading = max(bounds.minX + 8, feedback.lineLeading)
            let trailing = min(bounds.maxX - 8, feedback.lineTrailing)
            guard trailing > leading + 4 else { return }
            let line = NSBezierPath()
            line.move(to: NSPoint(x: leading, y: y))
            line.line(to: NSPoint(x: trailing, y: y))
            line.lineWidth = 2.5
            line.lineCapStyle = .round
            tint.withAlphaComponent(0.95).setStroke()
            line.stroke()
            let dot = NSBezierPath(ovalIn: NSRect(x: leading - 2.5, y: y - 2.5, width: 5, height: 5))
            tint.setFill()
            dot.fill()
        }
    }
}
