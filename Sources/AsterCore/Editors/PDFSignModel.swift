import Foundation

public enum PDFSignatureKind: String, CaseIterable, Codable, Sendable {
    case drawn
    case typed

    public var title: String {
        switch self {
        case .drawn: return "Draw"
        case .typed: return "Type"
        }
    }
}

/// Drawn or typed signature data. Drawn strokes are normalized to the
/// signature box so they scale without loss when placed on a page.
public struct PDFSignatureDraft: Equatable, Codable, Sendable {
    public var kind: PDFSignatureKind
    public var typedText: String
    public var strokes: [[EditorPoint]]

    public init(kind: PDFSignatureKind = .typed, typedText: String = "", strokes: [[EditorPoint]] = []) {
        self.kind = kind
        self.typedText = typedText
        self.strokes = strokes
    }

    public var isEmpty: Bool {
        switch kind {
        case .typed:
            return typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .drawn:
            return strokes.isEmpty || strokes.allSatisfy { $0.count < 2 }
        }
    }

    public var summary: String {
        switch kind {
        case .typed:
            return "Typed signature “\(typedText.trimmingCharacters(in: .whitespacesAndNewlines))”"
        case .drawn:
            return "Drawn signature (\(strokes.count) strokes)"
        }
    }
}

public struct PDFSignPreview: Equatable, Sendable {
    public let pageNumber: Int
    public let placement: EditorRect
    public let signatureKind: PDFSignatureKind
    public let signatureSummary: String
    public let flattensOnSave: Bool
    public let originalUntouched: Bool
    public let warning: String?
}

/// PDF Sign editor model: draw or type a signature, place and resize it on a
/// page, preview before write and flatten on save while keeping the original.
public struct PDFSignModel: Equatable {
    private struct State: Equatable {
        var pageIndex: Int
        var placement: EditorRect
        var draft: PDFSignatureDraft
    }

    public let sourceURL: URL
    public let pageCount: Int
    public let flattensOnSave = true
    public let hasExistingSignature: Bool

    private let initial: State
    private var history: EditorUndoStack<State>

    public init(
        sourceURL: URL,
        pageCount: Int,
        pageIndex: Int = 0,
        hasExistingSignature: Bool = false
    ) {
        let count = max(1, pageCount)
        self.sourceURL = sourceURL
        self.pageCount = count
        self.hasExistingSignature = hasExistingSignature
        let state = State(
            pageIndex: min(max(pageIndex, 0), count - 1),
            placement: EditorRect(x: 0.58, y: 0.68, width: 0.32, height: 0.14),
            draft: PDFSignatureDraft()
        )
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var pageIndex: Int { state.pageIndex }
    public var pageNumber: Int { pageIndex + 1 }
    public var placement: EditorRect { state.placement }
    public var draft: PDFSignatureDraft { state.draft }
    public var signatureKind: PDFSignatureKind { draft.kind }
    public var typedText: String { draft.typedText }
    public var strokes: [[EditorPoint]] { draft.strokes }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    @discardableResult
    public mutating func setPage(_ index: Int) -> Bool {
        guard (0..<pageCount).contains(index), index != state.pageIndex else { return false }
        var next = state
        next.pageIndex = index
        return commit(next)
    }

    @discardableResult
    public mutating func setSignatureKind(_ kind: PDFSignatureKind) -> Bool {
        var next = state
        next.draft.kind = kind
        return commit(next)
    }

    @discardableResult
    public mutating func setTypedText(_ text: String) -> Bool {
        var next = state
        next.draft.kind = .typed
        next.draft.typedText = text
        return commit(next)
    }

    @discardableResult
    public mutating func setDrawnStrokes(_ strokes: [[EditorPoint]]) -> Bool {
        var next = state
        next.draft.kind = .drawn
        next.draft.strokes = strokes
        return commit(next)
    }

    @discardableResult
    public mutating func clearSignature() -> Bool {
        var next = state
        next.draft = PDFSignatureDraft()
        return commit(next)
    }

    /// Moves the signature by its top-left corner while keeping its size and
    /// clamping it inside the page.
    @discardableResult
    public mutating func movePlacement(x: Double, y: Double) -> Bool {
        var next = state
        next.placement.x = x
        next.placement.y = y
        next.placement = next.placement.clampedUnit(minimum: 0.05)
        return commit(next)
    }

    /// Resizes from the top-left anchor and clamps to the page.
    @discardableResult
    public mutating func resizePlacement(width: Double, height: Double) -> Bool {
        var next = state
        next.placement.width = max(0.06, width)
        next.placement.height = max(0.04, height)
        next.placement = next.placement.clampedUnit(minimum: 0.04)
        return commit(next)
    }

    @discardableResult
    public mutating func setPlacement(_ rect: EditorRect) -> Bool {
        var next = state
        next.placement = rect.clampedUnit(minimum: 0.04)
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

    /// Placement in page points for the given page size.
    public func placementInPoints(pageSize: EditorPoint) -> EditorRect {
        placement.scaled(to: pageSize)
    }

    public var outputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_signed", extension: "pdf")
    }

    public var originalUntouched: Bool {
        !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL)
    }

    public var warning: String? {
        hasExistingSignature ? "This page already has a signature. Check the signed PDF before sharing." : nil
    }

    public var saveDisabledReason: String? {
        if draft.isEmpty { return "Add or type a signature first" }
        if !originalUntouched { return EditorToolAvailability.originalProtectedReason }
        return nil
    }

    public var preview: PDFSignPreview {
        PDFSignPreview(
            pageNumber: pageNumber,
            placement: placement,
            signatureKind: draft.kind,
            signatureSummary: draft.isEmpty ? "No signature yet" : draft.summary,
            flattensOnSave: flattensOnSave,
            originalUntouched: originalUntouched,
            warning: warning
        )
    }

    public var previewSummary: String {
        "Page \(pageNumber) • \(preview.signatureSummary) • flattened on save"
    }

    public static func readiness(settings: ConversionSettingsStore) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .pdfSign, settings: settings) {
            return .blocked(reason)
        }
        return .ready()
    }

    private mutating func commit(_ next: State) -> Bool {
        history.commit(next)
    }
}
