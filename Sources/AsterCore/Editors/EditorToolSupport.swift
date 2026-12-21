import Foundation

/// Native editor tools added in slice 10. The raw value is the switch key in
/// the Filee switch catalogue.
public enum EditorToolID: String, CaseIterable, Codable, Sendable {
    case mergeOrder = "tools.mergeOrder"
    case videoClip = "tools.videoClip"
    case videoCrop = "tools.videoCrop"
    case pdfSign = "tools.pdfSign"
    case pdfPages = "tools.pdfPages"
    case pdfNup = "tools.pdfNup"
    case pdfFinishing = "tools.pdfFinishing"
    case printStudio = "tools.printStudio"
    case ocr = "tools.ocr"

    public var toggleKey: String { rawValue }

    public var title: String {
        switch self {
        case .mergeOrder: return "Merge Order"
        case .videoClip: return "Video Clip"
        case .videoCrop: return "Video Crop"
        case .pdfSign: return "PDF Sign"
        case .pdfPages: return "PDF Page Editor"
        case .pdfNup: return "PDF N-up and Print Studio"
        case .pdfFinishing: return "PDF Finishing"
        case .printStudio: return "Spreadsheet Print Studio"
        case .ocr: return "Text Recognition"
        }
    }

    public var menuTitle: String {
        switch self {
        case .mergeOrder: return "Edit Merge Order…"
        case .videoClip, .videoCrop: return "Clip and Crop Video…"
        case .pdfSign: return "Sign PDF…"
        case .pdfPages: return "Edit PDF Pages…"
        case .pdfNup: return "PDF N-up and Print Studio…"
        case .pdfFinishing: return "Finish PDF…"
        case .printStudio: return "Spreadsheet Print Studio…"
        case .ocr: return "Recognize Text…"
        }
    }

    /// Optional external engine this tool needs. Nil means built in.
    public var requiredEngineID: String? {
        switch self {
        case .videoClip, .videoCrop: return ConversionEngineID.ffmpeg
        case .pdfFinishing: return ConversionEngineID.ghostscript
        case .ocr: return ConversionEngineID.tesseract
        default: return nil
        }
    }
}

/// Shared switch and engine gating for every editor tool. The reason strings
/// are stable so menus, panels and audit show the same text.
public enum EditorToolAvailability {
    public static let switchOffReason = "Tool switch is off"
    public static let masterSwitchOffReason = "Filee tools switch is off"
    public static let emptySelectionReason = "Select a file first"
    public static let unsupportedSelectionReason = "This selection is not supported"
    public static let originalProtectedReason = "The original file is kept unchanged"
    public static let visionFallbackAvailable = true

    /// Nil when the tool is enabled; otherwise the exact reason it is disabled.
    public static func reason(
        for tool: EditorToolID,
        settings: ConversionSettingsStore,
        engineAvailable: Bool = true
    ) -> String? {
        guard settings.isMasterEnabled else { return masterSwitchOffReason }
        guard settings.isOn(key: tool.toggleKey) else { return switchOffReason }
        guard let engineID = tool.requiredEngineID, !engineAvailable else { return nil }
        return ConversionAvailabilityReason.install(engineID: engineID)
    }

    public static func isEnabled(_ tool: EditorToolID, settings: ConversionSettingsStore) -> Bool {
        reason(for: tool, settings: settings) == nil
    }

    /// Tools that have a visible menu or toolbar entry.
    public static func visibleTools(settings: ConversionSettingsStore) -> [EditorToolID] {
        EditorToolID.allCases.filter { settings.isMasterEnabled && settings.isOn(key: $0.toggleKey) }
    }

    /// Missing engine reason used by an individual operation.
    public static func missingEngineReason(engineID: String) -> String {
        ConversionAvailabilityReason.install(engineID: engineID)
    }
}

/// Readiness snapshot shared by editor panels.
public struct EditorReadiness: Equatable, Sendable {
    public let enabled: Bool
    public let canRun: Bool
    public let reason: String?

    public init(enabled: Bool, canRun: Bool, reason: String?) {
        self.enabled = enabled
        self.canRun = canRun
        self.reason = reason
    }

    public static func ready() -> EditorReadiness {
        EditorReadiness(enabled: true, canRun: true, reason: nil)
    }

    public static func blocked(_ reason: String) -> EditorReadiness {
        EditorReadiness(enabled: false, canRun: false, reason: reason)
    }

    /// The switch is on but a required engine is missing: the panel is visible
    /// and previews still work, while Save is disabled with the exact reason.
    public static func missingEngine(_ reason: String) -> EditorReadiness {
        EditorReadiness(enabled: true, canRun: false, reason: reason)
    }
}

/// Small undo and redo stack used by the editor models and the UI audit.
public struct EditorUndoStack<State: Equatable>: Equatable {
    public private(set) var current: State
    private var past: [State] = []
    private var future: [State] = []

    public init(initial: State) {
        self.current = initial
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var undoCount: Int { past.count }
    public var redoCount: Int { future.count }

    @discardableResult
    public mutating func commit(_ next: State) -> Bool {
        guard next != current else { return false }
        past.append(current)
        current = next
        future.removeAll()
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = past.popLast() else { return false }
        future.append(current)
        current = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = future.popLast() else { return false }
        past.append(current)
        current = next
        return true
    }

    public mutating func reset(to state: State) {
        current = state
        past.removeAll()
        future.removeAll()
    }
}

/// Pure point and rectangle values used by editor previews without AppKit or
/// CoreGraphics types so the models run on every platform.
public struct EditorPoint: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct EditorRect: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let unit = EditorRect(x: 0, y: 0, width: 1, height: 1)

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var center: EditorPoint { EditorPoint(x: x + width / 2, y: y + height / 2) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func clampedUnit(minimum: Double = 0.02) -> EditorRect {
        let w = min(max(width, minimum), 1)
        let h = min(max(height, minimum), 1)
        let nx = min(max(x, 0), 1 - w)
        let ny = min(max(y, 0), 1 - h)
        return EditorRect(x: nx, y: ny, width: w, height: h)
    }

    public func scaled(to size: EditorPoint) -> EditorRect {
        EditorRect(x: x * size.x, y: y * size.y, width: width * size.x, height: height * size.y)
    }
}

/// Output naming helper shared by every editor. The source is never reused as
/// the output path, and an existing output is never overwritten silently.
public enum EditorOutputNaming {
    public static func sibling(of source: URL, suffix: String, extension newExtension: String? = nil) -> URL {
        let directory = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = newExtension ?? source.pathExtension
        let name = ext.isEmpty ? "\(base)\(suffix)" : "\(base)\(suffix).\(ext)"
        return directory.appendingPathComponent(name)
    }

    public static func availableURL(_ proposed: URL, fileExists: (URL) -> Bool) -> URL {
        guard fileExists(proposed) else { return proposed }
        let directory = proposed.deletingLastPathComponent()
        let base = proposed.deletingPathExtension().lastPathComponent
        let ext = proposed.pathExtension
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !fileExists(candidate) { return candidate }
            index += 1
        }
    }

    public static func isProtectedSource(source: URL, output: URL) -> Bool {
        source.standardizedFileURL == output.standardizedFileURL
    }
}
