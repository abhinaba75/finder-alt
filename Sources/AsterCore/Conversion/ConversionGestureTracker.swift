import Foundation

public enum ConversionGestureModifier: String, CaseIterable, Codable, Sendable {
    case option
    case control
    case command
    case shift

    public var title: String {
        switch self {
        case .option: return "Option"
        case .control: return "Control"
        case .command: return "Command"
        case .shift: return "Shift"
        }
    }

    public var symbol: String {
        switch self {
        case .option: return "⌥"
        case .control: return "⌃"
        case .command: return "⌘"
        case .shift: return "⇧"
        }
    }

    public var modifierSet: ConversionModifierSet {
        switch self {
        case .option: return .option
        case .control: return .control
        case .command: return .command
        case .shift: return .shift
        }
    }
}

public struct ConversionGestureConfiguration: Equatable, Sendable {
    public var dragThreshold: Double
    public var dwellInterval: Double
    public var modifier: ConversionGestureModifier

    public init(dragThreshold: Double = 4, dwellInterval: Double = 0.16, modifier: ConversionGestureModifier = .option) {
        self.dragThreshold = dragThreshold
        self.dwellInterval = dwellInterval
        self.modifier = modifier
    }
}

public enum ConversionGestureCancelReason: String, Equatable, Sendable {
    case escape
    case modifierReleased
    case releasedOutside
    case viewLost
    case tooSmall
    case cancelled
}

public enum ConversionGestureOutcome: Equatable, Sendable {
    case committed(DonutSelection)
    case cancelled(ConversionGestureCancelReason)
    /// The mouse went up before the drag threshold: an ordinary click.
    case click
}

public enum ConversionGesturePhase: Equatable, Sendable {
    case idle
    case tracking
    case donut
    case finished(ConversionGestureOutcome)
}

/// Pure pointer state for the Option-drag donut gesture. It records the drag
/// start point, the current point, direction changes, dwell time on a group
/// slot, and the commit and cancel rules. It does no AppKit work, so mouse
/// paths can be tested with fake points and timestamps.
public struct ConversionGestureTracker: Sendable {
    public let configuration: ConversionGestureConfiguration
    public private(set) var phase: ConversionGesturePhase = .idle
    public private(set) var anchor: ConversionPoint?
    public private(set) var current: ConversionPoint = .zero
    /// Number of times the pointer reversed direction by more than 90 degrees.
    public private(set) var directionChanges = 0
    /// Timestamp passed to `update` when the donut opened.
    public private(set) var openedAt: Double?

    private var lastVector: ConversionPoint?
    private var dwellSlot: Int?
    private var dwellStart: Double?

    public init(configuration: ConversionGestureConfiguration = ConversionGestureConfiguration()) {
        self.configuration = configuration
    }

    public var isActive: Bool {
        phase == .tracking || phase == .donut
    }

    public var isDonutOpen: Bool {
        phase == .donut
    }

    /// Arms the gesture on mouse-down. The modifier must be down at mouse-down.
    @discardableResult
    public mutating func begin(at point: ConversionPoint, modifierHeld: Bool) -> Bool {
        guard modifierHeld, phase == .idle else { return false }
        anchor = point
        current = point
        directionChanges = 0
        openedAt = nil
        lastVector = nil
        resetDwell()
        phase = .tracking
        return true
    }

    /// Opens the donut straight away for the keyboard command.
    @discardableResult
    public mutating func openKeyboard(at point: ConversionPoint) -> Bool {
        guard phase == .idle else { return false }
        anchor = point
        current = point
        directionChanges = 0
        openedAt = 0
        lastVector = nil
        resetDwell()
        phase = .donut
        return true
    }

    /// Feeds a pointer move. Returns true on the update that opens the donut.
    @discardableResult
    public mutating func update(point: ConversionPoint, timestamp: Double = 0) -> Bool {
        switch phase {
        case .tracking:
            guard let anchor else { return false }
            current = point
            if anchor.distance(to: point) > configuration.dragThreshold {
                phase = .donut
                openedAt = timestamp
                lastVector = ConversionPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                return true
            }
            return false
        case .donut:
            current = point
            guard let anchor else { return false }
            let vector = ConversionPoint(x: point.x - anchor.x, y: point.y - anchor.y)
            if let last = lastVector {
                let lastLength = hypot(last.x, last.y)
                let newLength = hypot(vector.x, vector.y)
                if lastLength > 0.001, newLength > 0.001 {
                    let dot = last.x * vector.x + last.y * vector.y
                    if dot < 0 {
                        directionChanges += 1
                    }
                    lastVector = vector
                }
            } else {
                lastVector = vector
            }
            return false
        case .idle, .finished:
            return false
        }
    }

    /// Group dwell rule: returns true when the pointer has stayed on the same
    /// group slot for at least `dwellInterval`.
    public mutating func dwellOpen(forGroupAt index: Int, timestamp: Double) -> Bool {
        if dwellSlot != index {
            dwellSlot = index
            dwellStart = timestamp
            return false
        }
        guard let start = dwellStart else {
            dwellStart = timestamp
            return false
        }
        return timestamp - start >= configuration.dwellInterval - 0.000000001
    }

    public mutating func resetDwell() {
        dwellSlot = nil
        dwellStart = nil
    }

    /// Ends the pointer gesture. A release before the threshold is a click.
    /// In the donut, a release without the modifier cancels, a release over a
    /// valid slice commits, and any other release cancels as outside.
    @discardableResult
    public mutating func end(at point: ConversionPoint, modifierHeld: Bool, selection: DonutSelection?) -> ConversionGestureOutcome {
        current = point
        let outcome: ConversionGestureOutcome
        switch phase {
        case .tracking:
            outcome = .click
        case .donut:
            if !modifierHeld {
                outcome = .cancelled(.modifierReleased)
            } else if let selection {
                outcome = .committed(selection)
            } else {
                outcome = .cancelled(.releasedOutside)
            }
        case .finished(let existing):
            outcome = existing
        case .idle:
            outcome = .click
        }
        phase = .finished(outcome)
        return outcome
    }

    @discardableResult
    public mutating func cancel(_ reason: ConversionGestureCancelReason) -> ConversionGestureOutcome? {
        guard isActive else { return nil }
        let outcome = ConversionGestureOutcome.cancelled(reason)
        phase = .finished(outcome)
        return outcome
    }

    @discardableResult
    public mutating func commit(_ selection: DonutSelection) -> ConversionGestureOutcome? {
        guard phase == .donut else { return nil }
        let outcome = ConversionGestureOutcome.committed(selection)
        phase = .finished(outcome)
        return outcome
    }

    public mutating func reset() {
        phase = .idle
        anchor = nil
        current = .zero
        directionChanges = 0
        openedAt = nil
        lastVector = nil
        resetDwell()
    }
}
