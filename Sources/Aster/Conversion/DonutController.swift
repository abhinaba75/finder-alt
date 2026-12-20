import AppKit
import AsterCore

/// Keys handled while the donut is on screen.
enum DonutKeyCommand: Equatable {
    case left
    case right
    case up
    case down
    case tab
    case escape
    case returnKey
}

/// Describes a highlight for VoiceOver and the UI audit.
enum DonutAccessibility {
    static func describe(hit: DonutHit, slots: [DonutSlot]) -> String {
        switch hit {
        case .hub:
            return "Conversion hub. Move onto a format to choose."
        case .outside:
            return "Outside formats. Release to cancel."
        case .slice(let index):
            guard slots.indices.contains(index) else { return "Conversion hub" }
            return slots[index].title
        case .groupHeader(let index):
            guard slots.indices.contains(index) else { return "Conversion hub" }
            let slot = slots[index]
            return "\(slot.title) group, \(slot.members.count) format\(slot.members.count == 1 ? "" : "s"). Pause to open."
        case .subSlice(let groupIndex, let memberIndex):
            guard slots.indices.contains(groupIndex),
                  slots[groupIndex].members.indices.contains(memberIndex) else { return "Conversion hub" }
            return "\(slots[groupIndex].members[memberIndex].title), \(slots[groupIndex].title) group"
        }
    }
}

/// Borderless panel that hosts the donut. It never takes key focus or mouse
/// events, so the pointer gesture keeps its mouse tracking in the file view
/// and the keyboard keeps working in the main window. Clicks on the progress
/// face are routed by the local event monitor in `DonutController`.
final class DonutPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 308, height: 308),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        isMovableByWindowBackground = false
        isRestorable = false
        animationBehavior = .none
        ignoresMouseEvents = true
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the donut panel and ring view, places it on the screen under the
/// cursor, and routes keyboard keys and progress button clicks.
@MainActor
final class DonutController {
    let panel = DonutPanel()
    let ringView = DonutRingView(frame: NSRect(x: 0, y: 0, width: 308, height: 308))

    private(set) var geometry = DonutGeometry()
    private(set) var displayScale: CGFloat = 1
    private(set) var placement: DonutPlacement?
    private(set) var face: DonutFace = .actions
    private(set) var slots: [DonutSlot] = []
    private(set) var highlighted: DonutHit = .hub
    private(set) var openGroupIndex: Int?
    private(set) var progress = DonutProgressState()
    private(set) var hasProgress = false

    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var lastAccessibilityAnnouncement = ""

    /// Cancels the running conversion shown on the progress face.
    var onCancelProgress: (() -> Void)?
    /// Reveals the finished output.
    var onRevealOutput: (() -> Void)?
    /// Asks the center to act on a key while the donut is visible. Returns
    /// true when the key was consumed.
    var onKey: ((DonutKeyCommand) -> Bool)?

    init() {
        panel.contentView = ringView
        ringView.autoresizingMask = [.width, .height]
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, let command = Self.command(for: event) else { return event }
                return self.onKey?(command) == true ? nil : event
            }
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, self.face == .progress else { return event }
                let screenPoint = NSEvent.mouseLocation
                let frame = self.panel.frame
                guard frame.contains(screenPoint) else { return event }
                let local = CGPoint(x: screenPoint.x - frame.minX, y: screenPoint.y - frame.minY)
                if self.ringView.progress.phase == .succeeded, self.ringView.revealHitTest(local) {
                    self.onRevealOutput?()
                } else if self.ringView.cancelHitTest(local) {
                    self.onCancelProgress?()
                }
                return nil
            }
        }
        ringView.onCancelTapped = { [weak self] in
            MainActor.assumeIsolated { _ = self?.onCancelProgress?() }
        }
        ringView.onRevealTapped = { [weak self] in
            MainActor.assumeIsolated { _ = self?.onRevealOutput?() }
        }
    }

    var isVisible: Bool { panel.isVisible }

    /// Screen point at the center of the ring.
    var ringCenter: ConversionPoint? { placement?.center }

    // MARK: Presentation

    /// Places the actions face around the cursor on the screen that holds the
    /// cursor. Returns false when the panel does not fit at 0.6× or more.
    @discardableResult
    func showActions(slots: [DonutSlot], cursor: ConversionPoint) -> Bool {
        let base = DonutGeometry()
        let hasGroups = slots.contains(where: \.isGroup)
        let panelSize = base.panelSize(hasGroups: hasGroups)
        let screens = NSScreen.screens
        let frames = screens.map { screen in
            ConversionRect(
                x: Double(screen.frame.origin.x),
                y: Double(screen.frame.origin.y),
                width: Double(screen.frame.width),
                height: Double(screen.frame.height)
            )
        }
        let screenIndex = DonutGeometry.screenIndex(containing: cursor, in: frames)
        let screen = screenIndex.flatMap { screens.indices.contains($0) ? screens[$0] : nil } ?? NSScreen.main ?? screens.first
        guard let screen else { return false }
        let visible = ConversionRect(
            x: Double(screen.visibleFrame.origin.x),
            y: Double(screen.visibleFrame.origin.y),
            width: Double(screen.visibleFrame.width),
            height: Double(screen.visibleFrame.height)
        )
        guard let placement = base.place(cursor: cursor, panelSize: panelSize, visibleFrame: visible) else {
            return false
        }
        self.placement = placement
        self.geometry = base.scaled(by: placement.scale)
        self.displayScale = CGFloat(placement.scale)
        self.slots = Array(slots.prefix(base.maxSlices))
        self.highlighted = .hub
        self.openGroupIndex = nil
        self.face = .actions
        self.hasProgress = false
        ringView.geometry = geometry
        ringView.displayScale = displayScale
        ringView.slots = self.slots
        ringView.highlighted = .hub
        ringView.openGroupIndex = nil
        ringView.face = .actions
        ringView.hubTitle = "Convert"
        ringView.hubSubtitle = "Drag to a format"
        ringView.needsDisplay = true
        panel.setFrame(NSRect(x: placement.frame.x, y: placement.frame.y, width: placement.frame.width, height: placement.frame.height), display: true)
        panel.orderFrontRegardless()
        lastAccessibilityAnnouncement = ""
        setAccessibilityLabel(Self.ringSummary(slots: self.slots), announce: false)
        return true
    }

    func hide() {
        panel.orderOut(nil)
        placement = nil
        hasProgress = false
        face = .actions
        ringView.face = .actions
        ringView.progress = DonutProgressState()
    }

    // MARK: Actions face

    func setHighlight(_ hit: DonutHit, openGroupIndex: Int?) {
        self.highlighted = hit
        self.openGroupIndex = openGroupIndex
        ringView.highlighted = hit
        ringView.openGroupIndex = openGroupIndex
        ringView.hubSubtitle = "Convert to"
        ringView.hubTitle = Self.targetTitle(for: hit, slots: slots)
        ringView.needsDisplay = true
        let label = DonutAccessibility.describe(hit: hit, slots: slots)
        setAccessibilityLabel(label, announce: false)
    }

    /// Hit tests a screen point against the placed ring.
    func hitTest(screenPoint: ConversionPoint) -> DonutHit {
        guard let placement else { return .outside }
        return geometry.hitTest(
            point: screenPoint,
            center: placement.center,
            slots: slots,
            openGroupIndex: openGroupIndex
        )
    }

    /// Screen point for an angle and radius fraction (1 = outer radius).
    func screenPoint(angle: Double, radiusFraction: Double) -> ConversionPoint? {
        guard let center = placement?.center else { return nil }
        let radians = angle * .pi / 180
        let radius = geometry.outerRadius * radiusFraction
        return ConversionPoint(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
    }

    /// Screen point at a member's sub-ring center.
    func screenPoint(groupIndex: Int, memberIndex: Int) -> ConversionPoint? {
        guard let center = placement?.center,
              slots.indices.contains(groupIndex),
              slots[groupIndex].isGroup,
              let angles = geometry.memberAngles(
                groupIndex: groupIndex,
                slotCount: slots.count,
                memberCount: slots[groupIndex].members.count
              ),
              angles.indices.contains(memberIndex) else { return nil }
        let radians = angles[memberIndex].center * .pi / 180
        let radius = geometry.outerRadius + geometry.subRingGap + geometry.subRingDepth / 2
        return ConversionPoint(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
    }

    // MARK: Progress face

    func showProgress(title: String, detail: String) {
        hasProgress = true
        progress = DonutProgressState(title: title, detail: detail, fraction: 0, phase: .running)
        ringView.progress = progress
        ringView.face = .progress
        face = .progress
        ringView.needsDisplay = true
        setAccessibilityLabel("\(title). \(detail)", announce: true)
    }

    func updateProgress(fraction: Double?, phase: DonutProgressState.Phase, detail: String) {
        guard hasProgress else { return }
        let changedPhase = progress.phase != phase
        progress.fraction = fraction ?? progress.fraction
        progress.phase = phase
        progress.detail = detail
        ringView.progress = progress
        ringView.needsDisplay = true
        switch phase {
        case .running:
            if changedPhase {
                setAccessibilityLabel("Converting. \(detail)", announce: true)
            }
        case .succeeded:
            if changedPhase { setAccessibilityLabel("Conversion finished. \(detail). Reveal button available.", announce: true) }
        case .failed:
            if changedPhase { setAccessibilityLabel("Conversion failed. \(detail)", announce: true) }
        case .cancelled:
            if changedPhase { setAccessibilityLabel("Conversion cancelled.", announce: true) }
        }
    }

    func setFace(_ newFace: DonutFace) {
        guard newFace != face else { return }
        face = newFace
        ringView.face = newFace
        ringView.needsDisplay = true
        switch newFace {
        case .actions:
            setAccessibilityLabel(DonutAccessibility.describe(hit: highlighted, slots: slots), announce: true)
        case .progress:
            setAccessibilityLabel("Conversion progress. \(progress.detail)", announce: true)
        }
    }

    /// Flips between the actions face and the progress face when a progress
    /// job exists. Returns false when there is nothing to flip to.
    @discardableResult
    func flipFace() -> Bool {
        switch face {
        case .actions:
            guard hasProgress else { return false }
            setFace(.progress)
        case .progress:
            setFace(.actions)
        }
        return true
    }

    // MARK: Accessibility

    private func setAccessibilityLabel(_ text: String, announce: Bool) {
        let label: String
        if face == .progress {
            label = text
        } else {
            label = "Conversion formats. \(text)"
        }
        ringView.setAccessibilityLabel(label)
        guard announce, label != lastAccessibilityAnnouncement else { return }
        lastAccessibilityAnnouncement = label
        self.announce(label)
    }

    func announce(_ text: String) {
        guard !text.isEmpty else { return }
        NSAccessibility.post(
            element: ringView,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    func announceHighlightIfNeeded(_ text: String) {
        guard face == .actions else { return }
        if text != lastAccessibilityAnnouncement {
            lastAccessibilityAnnouncement = text
            announce(text)
        }
    }

    static func ringSummary(slots: [DonutSlot]) -> String {
        guard !slots.isEmpty else { return "No formats" }
        return slots.map { slot in
            slot.isGroup ? "\(slot.title) group of \(slot.members.count)" : slot.title
        }.joined(separator: ", ")
    }

    static func targetTitle(for hit: DonutHit, slots: [DonutSlot]) -> String {
        switch hit {
        case .slice(let index):
            return slots.indices.contains(index) ? slots[index].title : "Convert"
        case .groupHeader(let index):
            return slots.indices.contains(index) ? slots[index].title : "Convert"
        case .subSlice(let groupIndex, let memberIndex):
            guard slots.indices.contains(groupIndex),
                  slots[groupIndex].members.indices.contains(memberIndex) else { return "Convert" }
            return slots[groupIndex].members[memberIndex].title
        case .hub, .outside:
            return "—"
        }
    }

    /// Maps a key event to a donut command.
    static func command(for event: NSEvent) -> DonutKeyCommand? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.numericPad, .function, .capsLock])
        guard modifiers.isEmpty || modifiers == [.shift] || modifiers == [.numericPad] else { return nil }
        switch event.keyCode {
        case 53: return .escape
        case 36, 76: return .returnKey
        case 48: return .tab
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        default: return nil
        }
    }
}
