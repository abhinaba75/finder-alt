import AppKit
import AsterCore

enum DonutFace: String {
    case actions
    case progress
}

/// State drawn on the compact progress face of the donut.
struct DonutProgressState: Equatable {
    enum Phase: String, Equatable {
        case running
        case succeeded
        case failed
        case cancelled
    }

    var title: String = ""
    var detail: String = ""
    var fraction: Double?
    var phase: Phase = .running

    var isFinished: Bool { phase != .running }
}

/// Draws both faces of the donut: the format ring with slots and the
/// sub-ring for groups, and the compact progress ring with Cancel and Reveal.
/// The view is not flipped, so angles match `DonutGeometry`: 0 at 12 o'clock,
/// clockwise. Coordinates come from the scaled geometry, so placement and hit
/// testing line up with what is drawn.
@MainActor
final class DonutRingView: NSView {
    var geometry = DonutGeometry()
    var displayScale: CGFloat = 1
    var face: DonutFace = .actions
    var slots: [DonutSlot] = []
    var highlighted: DonutHit = .hub
    var openGroupIndex: Int?
    var hubTitle: String = "Convert"
    var hubSubtitle: String = "Drag to a format"
    var look = DonutLookSettings.defaultValue
    var isRightToLeft = false
    var language: ConversionLanguage = .english
    var progress = DonutProgressState()
    var onCancelTapped: (() -> Void)?
    var onRevealTapped: (() -> Void)?

    private var glassView: NSView?
    private let canvas = DonutCanvasView()
    private var accessibilityObserver: NSObjectProtocol?

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 0
            addSubview(glass)
            glassView = glass
        }
        #endif
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
        canvas.owner = self
        addSubview(canvas)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Conversion formats")
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.needsDisplay = true
            }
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

    private var center: CGPoint {
        CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            canvas.needsDisplay = newValue
            if newValue { needsLayout = true }
        }
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        updateGlassFrame()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, bounds.contains(point) else { return nil }
        return self
    }

    private func updateGlassFrame() {
        guard let glassView else { return }
        let radius: CGFloat
        switch face {
        case .actions:
            let hasGroups = slots.contains(where: \.isGroup)
            radius = CGFloat(hasGroups ? geometry.subRingOuterRadius : geometry.outerRadius) + 2
        case .progress:
            radius = 62 * displayScale
        }
        let side = max(0, radius * 2)
        glassView.frame = NSRect(x: bounds.midX - radius, y: bounds.midY - radius, width: side, height: side)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.cornerRadius = radius
        }
        #endif
    }

    // MARK: Drawing

    func drawCanvas(_ dirtyRect: NSRect) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        switch face {
        case .actions:
            drawActions()
        case .progress:
            drawProgress()
        }
    }

    private func drawActions() {
        let center = self.center
        let hasGroups = slots.contains(where: \.isGroup)
        let usesGlass = glassView != nil
        let reduceTransparency = GlassSupport.reduceTransparency
        let increaseContrast = GlassSupport.increaseContrast
        let strokeAlpha: CGFloat = increaseContrast ? 0.8 : 0.5
        let sliceStrokeAlpha: CGFloat = increaseContrast ? 0.8 : 0.4

        // Backdrop disc under the ring. On macOS 26 the glass view behind the
        // canvas supplies the surface, so only the legacy path draws a disc.
        if !usesGlass {
            let backdropRadius = CGFloat(hasGroups ? geometry.subRingOuterRadius : geometry.outerRadius) + 2
            let backdrop = NSBezierPath(ovalIn: NSRect(
                x: center.x - backdropRadius,
                y: center.y - backdropRadius,
                width: backdropRadius * 2,
                height: backdropRadius * 2
            ))
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 16
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            shadow.set()
            NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
            backdrop.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.separatorColor.withAlphaComponent(0.6).setStroke()
            backdrop.lineWidth = 1
            backdrop.stroke()
        }

        let visibleSlots = Array(slots.prefix(geometry.maxSlices))
        guard !visibleSlots.isEmpty else { return }
        let angles = geometry.sliceAngles(count: visibleSlots.count)
        let span = 360.0 / Double(visibleSlots.count)
        let gap = visibleSlots.count > 1 ? min(CGFloat(look.slotGap), CGFloat(span) * 0.3) : 0
        let restingFill: NSColor = usesGlass
            ? (reduceTransparency ? NSColor.controlBackgroundColor.withAlphaComponent(0.55) : NSColor.clear)
            : NSColor.controlBackgroundColor.withAlphaComponent(0.96)

        for (index, slot) in visibleSlots.enumerated() {
            let slice = angles[index]
            let isGroupOpen = slot.isGroup && openGroupIndex == index
            let isHighlighted: Bool
            switch highlighted {
            case .slice(let i): isHighlighted = i == index
            case .groupHeader(let i): isHighlighted = i == index
            case .subSlice(let g, _): isHighlighted = g == index
            case .hub, .outside: isHighlighted = false
            }
            let path = sectorPath(
                center: center,
                inner: CGFloat(geometry.innerRadius),
                outer: CGFloat(geometry.outerRadius),
                startDegrees: slice.start + gap,
                endDegrees: slice.end - gap
            )
            let fill = isHighlighted || isGroupOpen
                ? NSColor.controlAccentColor.withAlphaComponent(isHighlighted ? 0.92 : 0.62)
                : restingFill
            fill.setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(sliceStrokeAlpha).setStroke()
            path.lineWidth = 1
            path.stroke()

            let fontSize = max(7, min(CGFloat(look.labelSize), max(9, CGFloat(span) * 0.30)))
            let labelPoint = point(center: center, radius: CGFloat((geometry.innerRadius + geometry.outerRadius) / 2), degrees: slice.center)
            let textColor: NSColor = (isHighlighted || isGroupOpen) ? .white : .labelColor
            drawSlotContent(
                title: slot.title,
                icon: slot.icon,
                at: labelPoint,
                degrees: slice.center,
                fontSize: fontSize,
                color: textColor
            )
        }

        if let open = openGroupIndex, visibleSlots.indices.contains(open), visibleSlots[open].isGroup {
            let group = visibleSlots[open]
            if let memberAngles = geometry.memberAngles(
                groupIndex: open,
                slotCount: visibleSlots.count,
                memberCount: group.members.count
            ) {
                let memberGap = group.members.count > 1 ? min(1.2, (span / Double(group.members.count)) * 0.08) : 0
                for entry in memberAngles where entry.index < group.members.count {
                    let member = group.members[entry.index]
                    let selected: Bool
                    if case .subSlice(let g, let m) = highlighted {
                        selected = g == open && m == entry.index
                    } else {
                        selected = false
                    }
                    let path = sectorPath(
                        center: center,
                        inner: CGFloat(geometry.outerRadius + geometry.subRingGap),
                        outer: CGFloat(geometry.subRingOuterRadius),
                        startDegrees: entry.start + memberGap,
                        endDegrees: entry.end - memberGap
                    )
                    let fill = selected
                        ? NSColor.controlAccentColor.withAlphaComponent(0.92)
                        : restingFill
                    fill.setFill()
                    path.fill()
                    NSColor.separatorColor.withAlphaComponent(sliceStrokeAlpha).setStroke()
                    path.lineWidth = 1
                    path.stroke()
                    let memberSpan = entry.end - entry.start
                    let memberFont = max(7, min(CGFloat(look.labelSize), max(8, CGFloat(memberSpan) * 0.28)))
                    let memberRadius = CGFloat((geometry.outerRadius + geometry.subRingGap + geometry.subRingOuterRadius) / 2)
                    drawSlotContent(
                        title: member.title,
                        icon: member.icon,
                        at: point(center: center, radius: memberRadius, degrees: entry.center),
                        degrees: entry.center,
                        fontSize: memberFont,
                        color: selected ? NSColor.white : NSColor.labelColor
                    )
                }
            }
        }

        // Hub.
        let hubRadius = CGFloat(geometry.innerRadius) - 1
        let hub = NSBezierPath(ovalIn: NSRect(
            x: center.x - hubRadius,
            y: center.y - hubRadius,
            width: hubRadius * 2,
            height: hubRadius * 2
        ))
        if usesGlass {
            if reduceTransparency {
                NSColor.controlBackgroundColor.withAlphaComponent(0.55).setFill()
                hub.fill()
            }
        } else {
            NSColor.windowBackgroundColor.setFill()
            hub.fill()
        }
        NSColor.separatorColor.withAlphaComponent(strokeAlpha).setStroke()
        hub.lineWidth = 1
        hub.stroke()

        let hubLineHeight = hubRadius * 0.62
        let subtitle = hubSubtitle
        let title = hubTitle
        drawCentered(
            subtitle,
            at: CGPoint(x: center.x, y: center.y + hubLineHeight * 0.55),
            attributes: [
                .font: NSFont.systemFont(ofSize: max(8, min(10, hubRadius * 0.28)), weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        drawCentered(
            title,
            at: CGPoint(x: center.x, y: center.y - hubLineHeight * 0.25),
            attributes: [
                .font: NSFont.systemFont(ofSize: max(9, min(CGFloat(look.centreSize), hubRadius * 0.62)), weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
        )
    }

    private func drawProgress() {
        let center = self.center
        let scale = displayScale
        let radius = 36 * scale
        let lineWidth = 6 * scale
        let usesGlass = glassView != nil
        let reduceTransparency = GlassSupport.reduceTransparency
        let increaseContrast = GlassSupport.increaseContrast

        // Compact backdrop disc. On macOS 26 the glass view behind the canvas
        // supplies the surface, so only the legacy path draws a disc.
        if !usesGlass {
            let backdropRadius = radius + 26 * scale
            let backdrop = NSBezierPath(ovalIn: NSRect(
                x: center.x - backdropRadius,
                y: center.y - backdropRadius,
                width: backdropRadius * 2,
                height: backdropRadius * 2
            ))
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
            shadow.shadowBlurRadius = 12
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.set()
            NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
            backdrop.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.separatorColor.withAlphaComponent(0.6).setStroke()
            backdrop.lineWidth = 1
            backdrop.stroke()
        }

        // Ring track.
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360, clockwise: true)
        track.lineWidth = lineWidth
        track.lineCapStyle = .round
        let trackColor: NSColor = usesGlass
            ? NSColor.labelColor.withAlphaComponent(increaseContrast ? 0.35 : 0.18)
            : NSColor.quaternaryLabelColor
        trackColor.setStroke()
        track.stroke()

        // Progress arc, clockwise from 12 o'clock.
        let arcColor: NSColor
        let fraction: Double
        switch progress.phase {
        case .running:
            arcColor = .controlAccentColor
            fraction = min(max(progress.fraction ?? 0.12, 0), 1)
        case .succeeded:
            arcColor = .systemGreen
            fraction = 1
        case .failed:
            arcColor = .systemRed
            fraction = 1
        case .cancelled:
            arcColor = .secondaryLabelColor
            fraction = progress.fraction ?? 0
        }
        if fraction > 0.001 {
            let arc = NSBezierPath()
            let startAppKit = 90.0
            let endAppKit = 90.0 - 360.0 * fraction
            arc.appendArc(withCenter: center, radius: radius, startAngle: CGFloat(startAppKit), endAngle: CGFloat(endAppKit), clockwise: true)
            arc.lineWidth = lineWidth
            arc.lineCapStyle = .round
            arcColor.setStroke()
            arc.stroke()
        }

        // Center glyph.
        let glyph: String
        switch progress.phase {
        case .running:
            if let value = progress.fraction {
                glyph = "\(Int((value * 100).rounded()))%"
            } else {
                glyph = "…"
            }
        case .succeeded: glyph = "✓"
        case .failed: glyph = "!"
        case .cancelled: glyph = "×"
        }
        drawCentered(
            glyph,
            at: CGPoint(x: center.x, y: center.y - 1 * scale),
            attributes: [
                .font: NSFont.systemFont(ofSize: max(11, 15 * scale), weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
        )

        // Status line under the ring.
        let detail = progress.detail.isEmpty ? progress.title : progress.detail
        if !detail.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingMiddle
            let width = 168 * scale
            let height: CGFloat = 30 * scale
            let title = progress.phase == .running ? progress.title : detail
            let rect = NSRect(x: center.x - width / 2, y: center.y - radius - 30 * scale - height, width: width, height: height)
            (title as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: [
                .font: NSFont.systemFont(ofSize: max(9, 10 * scale), weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ])
        }

        // Cancel button.
        if !progress.isFinished, let cancelFrame = cancelButtonFrame() {
            let button = NSBezierPath(ovalIn: cancelFrame)
            if usesGlass {
                NSColor.controlBackgroundColor.withAlphaComponent(reduceTransparency ? 0.85 : 0.55).setFill()
            } else {
                NSColor.controlBackgroundColor.setFill()
            }
            button.fill()
            NSColor.separatorColor.withAlphaComponent(increaseContrast ? 0.9 : 0.7).setStroke()
            button.lineWidth = 1
            button.stroke()
            drawCentered(
                "✕",
                at: CGPoint(x: cancelFrame.midX, y: cancelFrame.midY),
                attributes: [
                    .font: NSFont.systemFont(ofSize: max(9, 10 * scale), weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ]
            )
        }

        // Reveal button on success.
        if progress.phase == .succeeded, let revealFrame = revealButtonFrame() {
            let button = NSBezierPath(roundedRect: revealFrame, xRadius: revealFrame.height / 2, yRadius: revealFrame.height / 2)
            NSColor.controlAccentColor.setFill()
            button.fill()
            drawCentered(
                ConversionLocalizer.text(.reveal, language: language),
                at: CGPoint(x: revealFrame.midX, y: revealFrame.midY),
                attributes: [
                    .font: NSFont.systemFont(ofSize: max(9, 11 * scale), weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
        }
    }

    // MARK: Progress button geometry

    func cancelButtonFrame() -> CGRect? {
        let scale = displayScale
        guard scale > 0 else { return nil }
        let size = 28 * scale
        // Top-right of the progress ring, outside the arc.
        let offset = 36 * scale * 0.72 + 4 * scale
        return CGRect(
            x: center.x + offset - size / 2,
            y: center.y + offset - size / 2,
            width: size,
            height: size
        )
    }

    func revealButtonFrame() -> CGRect? {
        let scale = displayScale
        guard scale > 0 else { return nil }
        let width = 78 * scale
        let height = 24 * scale
        let y = center.y - 36 * scale - 30 * scale - height - 4 * scale
        return CGRect(x: center.x - width / 2, y: y, width: width, height: height)
    }

    func cancelHitTest(_ viewPoint: CGPoint) -> Bool {
        guard let frame = cancelButtonFrame() else { return false }
        return frame.contains(viewPoint)
    }

    func revealHitTest(_ viewPoint: CGPoint) -> Bool {
        guard progress.phase == .succeeded, let frame = revealButtonFrame() else { return false }
        return frame.contains(viewPoint)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        switch face {
        case .progress:
            if progress.phase == .succeeded, revealHitTest(local) {
                onRevealTapped?()
            } else if cancelHitTest(local) {
                onCancelTapped?()
            }
        case .actions:
            break
        }
    }

    // MARK: Helpers

    private func point(center: CGPoint, radius: CGFloat, degrees: Double) -> CGPoint {
        let radians = CGFloat(degrees * .pi / 180)
        return CGPoint(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
    }

    private func sectorPath(center: CGPoint, inner: CGFloat, outer: CGFloat, startDegrees: Double, endDegrees: Double) -> NSBezierPath {
        let path = NSBezierPath()
        guard endDegrees > startDegrees, outer > inner else { return path }
        let span = endDegrees - startDegrees
        let steps = max(2, Int(ceil(span / 2.0)))
        var outerPoints: [CGPoint] = []
        var innerPoints: [CGPoint] = []
        outerPoints.reserveCapacity(steps + 1)
        innerPoints.reserveCapacity(steps + 1)
        for step in 0...steps {
            let degrees = startDegrees + span * Double(step) / Double(steps)
            outerPoints.append(point(center: center, radius: outer, degrees: degrees))
            innerPoints.append(point(center: center, radius: inner, degrees: degrees))
        }
        path.move(to: outerPoints[0])
        for p in outerPoints.dropFirst() { path.line(to: p) }
        for p in innerPoints.reversed() { path.line(to: p) }
        path.close()
        return path
    }

    private func drawSlotContent(title: String, icon: String, at point: CGPoint, degrees: Double, fontSize: CGFloat, color: NSColor) {
        let radians = degrees * .pi / 180
        let radial = CGPoint(x: CGFloat(sin(radians)), y: CGFloat(cos(radians)))
        let iconSize = max(7, fontSize + 1)
        if look.showsLabels {
            drawSymbol(
                icon,
                at: CGPoint(x: point.x + radial.x * (fontSize * 0.8), y: point.y + radial.y * (fontSize * 0.8)),
                size: iconSize,
                color: color
            )
            drawCentered(
                title,
                at: CGPoint(x: point.x - radial.x * (fontSize * 0.7), y: point.y - radial.y * (fontSize * 0.7)),
                attributes: [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: color
                ]
            )
        } else {
            drawSymbol(icon, at: point, size: iconSize + 2, color: color)
        }
    }

    private func drawSymbol(_ name: String, at point: CGPoint, size: CGFloat, color: NSColor) {
        let symbolName = DonutProfileSymbols.isAllowed(name) ? name : DonutProfileSymbols.defaultSymbol
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return }
        let config = NSImage.SymbolConfiguration(pointSize: max(7, size), weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = base.withSymbolConfiguration(config) ?? base
        let side = max(9, size + 3)
        image.draw(
            in: NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }

    private func drawCentered(_ string: String, at point: CGPoint, attributes: [NSAttributedString.Key: Any]) {
        guard !string.isEmpty else { return }
        let text = string as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2),
            withAttributes: attributes
        )
    }
}

/// Draws the ring above the glass backdrop. The canvas ignores hit testing so
/// the owning `DonutRingView` keeps its existing click and accessibility paths.
private final class DonutCanvasView: NSView {
    weak var owner: DonutRingView?

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        owner?.drawCanvas(dirtyRect)
    }
}
