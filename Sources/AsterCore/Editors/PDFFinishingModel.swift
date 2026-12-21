import Foundation

public enum PDFFinishingOperation: String, CaseIterable, Codable, Sendable {
    case compress
    case flatten
    case repair

    public var title: String {
        switch self {
        case .compress: return "Compress"
        case .flatten: return "Flatten"
        case .repair: return "Repair"
        }
    }

    public var summary: String {
        switch self {
        case .compress: return "Re-encode pages to reduce the PDF file size."
        case .flatten: return "Render pages into a flat PDF without interactive layers."
        case .repair: return "Rebuild a damaged PDF with Ghostscript when it is installed."
        }
    }

    public var outputSuffix: String {
        switch self {
        case .compress: return "_compressed"
        case .flatten: return "_flat"
        case .repair: return "_repaired"
        }
    }

    /// External engine required for this operation, or nil when built in.
    public var requiredEngineID: String? {
        self == .repair ? ConversionEngineID.ghostscript : nil
    }

    public var detail: String {
        switch self {
        case .compress:
            return "Compression re-encodes each page as a JPEG image at the chosen quality. Text is no longer selectable in the compressed copy."
        case .flatten:
            return "Flattening renders each page to an image so annotations, forms and layers are fixed in place."
        case .repair:
            return "Repair uses Ghostscript to rebuild the file structure and streams. If repair fails, the original file is kept unchanged."
        }
    }
}

public struct PDFFinishingPreview: Equatable, Sendable {
    public let operation: PDFFinishingOperation
    public let outputName: String
    public let sourceBytes: Int64
    public let estimatedBytes: Int64?
    public let quality: Double
    public let dpi: Int
    public let keepsOriginal: Bool
    public let requiredEngineID: String?
    public let detail: String
}

/// PDF Finishing model for compress, flatten and repair with undo, preview and
/// exact missing-engine reasons.
public struct PDFFinishingModel: Equatable {
    private struct State: Equatable {
        var operation: PDFFinishingOperation
        var compressionQuality: Double
        var flattenDPI: Int
    }

    public let sourceURL: URL
    public let fileSizeBytes: Int64
    private let initial: State
    private var history: EditorUndoStack<State>

    public init(sourceURL: URL, fileSizeBytes: Int64) {
        self.sourceURL = sourceURL
        self.fileSizeBytes = max(0, fileSizeBytes)
        let state = State(operation: .compress, compressionQuality: 0.6, flattenDPI: 150)
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var operation: PDFFinishingOperation { state.operation }
    public var compressionQuality: Double { state.compressionQuality }
    public var flattenDPI: Int { state.flattenDPI }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    @discardableResult
    public mutating func setOperation(_ value: PDFFinishingOperation) -> Bool {
        var next = state
        next.operation = value
        return commit(next)
    }

    @discardableResult
    public mutating func setCompressionQuality(_ value: Double) -> Bool {
        var next = state
        next.compressionQuality = min(max(value, 0.1), 1.0)
        return commit(next)
    }

    @discardableResult
    public mutating func setFlattenDPI(_ value: Int) -> Bool {
        var next = state
        next.flattenDPI = min(max(value, 72), 600)
        return commit(next)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        history.undo()
    }

    @discardableResult
    public mutating func redo() -> Bool {
        history.redo()
    }

    @discardableResult
    public mutating func reset() -> Bool {
        commit(initial)
    }

    public var outputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: operation.outputSuffix, extension: "pdf")
    }

    public func outputURL(for operation: PDFFinishingOperation) -> URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: operation.outputSuffix, extension: "pdf")
    }

    public var originalUntouched: Bool {
        PDFFinishingOperation.allCases.allSatisfy {
            !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL(for: $0))
        }
    }

    public var estimatedBytes: Int64? {
        guard fileSizeBytes > 0 else { return nil }
        switch operation {
        case .compress:
            let factor = 0.25 + 0.65 * compressionQuality
            return max(1, Int64(Double(fileSizeBytes) * factor))
        case .flatten:
            return max(1, Int64(Double(fileSizeBytes) * 0.9))
        case .repair:
            return nil
        }
    }

    public var preview: PDFFinishingPreview {
        PDFFinishingPreview(
            operation: operation,
            outputName: outputURL.lastPathComponent,
            sourceBytes: fileSizeBytes,
            estimatedBytes: estimatedBytes,
            quality: compressionQuality,
            dpi: flattenDPI,
            keepsOriginal: originalUntouched,
            requiredEngineID: operation.requiredEngineID,
            detail: operation.detail
        )
    }

    public var previewSummary: String {
        switch operation {
        case .compress:
            return "Compress at \(Int(compressionQuality * 100))% quality → \(outputURL.lastPathComponent)"
        case .flatten:
            return "Flatten at \(flattenDPI) DPI → \(outputURL.lastPathComponent)"
        case .repair:
            return "Repair with Ghostscript → \(outputURL.lastPathComponent)"
        }
    }

    /// Exact switch and engine gate for the current operation.
    public func readiness(
        settings: ConversionSettingsStore,
        ghostscriptAvailable: Bool
    ) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .pdfFinishing, settings: settings) {
            return .blocked(reason)
        }
        if operation.requiredEngineID == ConversionEngineID.ghostscript, !ghostscriptAvailable {
            return .missingEngine(EditorToolAvailability.missingEngineReason(engineID: ConversionEngineID.ghostscript))
        }
        return .ready()
    }

    public func saveDisabledReason(
        settings: ConversionSettingsStore,
        ghostscriptAvailable: Bool
    ) -> String? {
        if let reason = readiness(settings: settings, ghostscriptAvailable: ghostscriptAvailable).reason {
            return reason
        }
        if !originalUntouched { return EditorToolAvailability.originalProtectedReason }
        return nil
    }

    /// Ghostscript arguments for Repair. Kept here so tests use a fake engine
    /// and the app and audit share the exact command shape.
    public func repairArguments(output: URL) -> [String] {
        ["-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite", "-sOutputFile=\(output.path)", sourceURL.path]
    }

    private mutating func commit(_ next: State) -> Bool {
        history.commit(next)
    }
}
