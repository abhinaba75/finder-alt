import AppKit
import AsterCore

/// Small floating label shown inside the workspace window during a drag. It is
/// a normal subview of the content view so window captures include it, and it
/// ignores mouse events so it never blocks a drop.
final class DragHUDView: NSView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var currentAllowed = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor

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
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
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
        layer?.backgroundColor = base.withAlphaComponent(0.96).cgColor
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
