import Foundation

public enum OCROutputFormat: String, CaseIterable, Codable, Sendable {
    case text
    case searchablePDF

    public var title: String {
        switch self {
        case .text: return "Text"
        case .searchablePDF: return "Searchable PDF"
        }
    }

    public var outputExtension: String {
        switch self {
        case .text: return "txt"
        case .searchablePDF: return "pdf"
        }
    }

    public var outputSuffix: String {
        switch self {
        case .text: return "_ocr"
        case .searchablePDF: return "_searchable"
        }
    }
}

public enum OCREngineKind: String, Codable, Sendable {
    case tesseract
    case vision

    public var title: String {
        switch self {
        case .tesseract: return "Tesseract"
        case .vision: return "Vision"
        }
    }
}

public enum OCRSourceKind: String, Codable, Sendable {
    case image
    case pdf

    public static func from(url: URL) -> OCRSourceKind {
        url.pathExtension.lowercased() == "pdf" ? .pdf : .image
    }

    public var title: String {
        switch self {
        case .image: return "Image"
        case .pdf: return "PDF"
        }
    }
}

public struct OCRPreview: Equatable, Sendable {
    public let sourceKind: OCRSourceKind
    public let pageCount: Int
    public let pageRangeText: String
    public let outputFormat: OCROutputFormat
    public let selectedEngine: OCREngineKind
    public let fallbackUsed: Bool
    public let tesseractAvailable: Bool
    public let outputName: String
    public let keepsOriginal: Bool
    public let summary: String
}

/// OCR tool model: reads a PDF or image, selects Tesseract when installed and
/// falls back to Vision for text. Searchable PDF needs Tesseract and reports
/// the exact missing-engine reason when it is absent.
public struct OCRToolModel: Equatable {
    private struct State: Equatable {
        var outputFormat: OCROutputFormat
        var pageStart: Int
        var pageEnd: Int
    }

    public let sourceURL: URL
    public let sourceKind: OCRSourceKind
    public let pageCount: Int
    private let initial: State
    private var history: EditorUndoStack<State>

    public init(sourceURL: URL, pageCount: Int? = nil, sourceKind: OCRSourceKind? = nil) {
        let kind = sourceKind ?? OCRSourceKind.from(url: sourceURL)
        let count = kind == .pdf ? max(0, pageCount ?? 1) : 1
        self.sourceURL = sourceURL
        self.sourceKind = kind
        self.pageCount = count
        let state = State(outputFormat: .text, pageStart: 0, pageEnd: max(0, count - 1))
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var outputFormat: OCROutputFormat { state.outputFormat }
    public var pageStart: Int { state.pageStart }
    public var pageEnd: Int { state.pageEnd }
    public var selectedPageCount: Int { pageEnd >= pageStart ? pageEnd - pageStart + 1 : 0 }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    @discardableResult
    public mutating func setOutputFormat(_ format: OCROutputFormat) -> Bool {
        var next = state
        next.outputFormat = format
        return commit(next)
    }

    /// Page range is inclusive and zero-based. Image inputs always stay on page 1.
    @discardableResult
    public mutating func setPageRange(start: Int, end: Int) -> Bool {
        var next = state
        if sourceKind == .image || pageCount == 1 {
            next.pageStart = 0
            next.pageEnd = max(0, pageCount - 1)
        } else {
            let lower = min(max(start, 0), max(0, pageCount - 1))
            let upper = min(max(end, lower), max(0, pageCount - 1))
            next.pageStart = lower
            next.pageEnd = upper
        }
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

    public var pageRangeText: String {
        guard pageCount > 0 else { return "No pages" }
        if selectedPageCount == 1 { return "Page \(pageStart + 1)" }
        return "Pages \(pageStart + 1)–\(pageEnd + 1)"
    }

    /// Tesseract is used when installed; Vision is the fallback for text output.
    public func selectedEngine(tesseractAvailable: Bool) -> OCREngineKind {
        tesseractAvailable ? .tesseract : .vision
    }

    public func outputURL(for format: OCROutputFormat? = nil) -> URL {
        let target = format ?? outputFormat
        return EditorOutputNaming.sibling(of: sourceURL, suffix: target.outputSuffix, extension: target.outputExtension)
    }

    public var outputURL: URL {
        outputURL(for: outputFormat)
    }

    public var originalUntouched: Bool {
        OCROutputFormat.allCases.allSatisfy {
            !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL(for: $0))
        }
    }

    public var preview: OCRPreview {
        OCRPreview(
            sourceKind: sourceKind,
            pageCount: selectedPageCount,
            pageRangeText: pageRangeText,
            outputFormat: outputFormat,
            selectedEngine: .vision,
            fallbackUsed: outputFormat == .text,
            tesseractAvailable: false,
            outputName: outputURL.lastPathComponent,
            keepsOriginal: originalUntouched,
            summary: ""
        )
    }

    public func preview(tesseractAvailable: Bool) -> OCRPreview {
        let engine = selectedEngine(tesseractAvailable: tesseractAvailable)
        let fallback = outputFormat == .text && engine == .vision
        let summary = "\(sourceKind.title) → \(outputFormat.title) • \(pageRangeText) • \(engine.title)\(fallback ? " fallback" : "")"
        return OCRPreview(
            sourceKind: sourceKind,
            pageCount: selectedPageCount,
            pageRangeText: pageRangeText,
            outputFormat: outputFormat,
            selectedEngine: engine,
            fallbackUsed: fallback,
            tesseractAvailable: tesseractAvailable,
            outputName: outputURL.lastPathComponent,
            keepsOriginal: originalUntouched,
            summary: summary
        )
    }

    public var previewSummary: String {
        preview(tesseractAvailable: false).summary
    }

    public func readiness(
        settings: ConversionSettingsStore,
        tesseractAvailable: Bool
    ) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .ocr, settings: settings) {
            return .blocked(reason)
        }
        guard pageCount > 0 else { return .blocked("This file has no pages") }
        if outputFormat == .searchablePDF, !tesseractAvailable {
            return .missingEngine(EditorToolAvailability.missingEngineReason(engineID: ConversionEngineID.tesseract))
        }
        return .ready()
    }

    public func saveDisabledReason(
        settings: ConversionSettingsStore,
        tesseractAvailable: Bool
    ) -> String? {
        if let reason = readiness(settings: settings, tesseractAvailable: tesseractAvailable).reason {
            return reason
        }
        if !originalUntouched { return EditorToolAvailability.originalProtectedReason }
        return nil
    }

    /// Tesseract arguments for one rendered page image. `outputBase` has no
    /// extension; Tesseract appends `.txt` or `.pdf` based on `format`.
    public func tesseractArguments(pageImage: URL, outputBase: URL, format: OCROutputFormat? = nil) -> [String] {
        let target = format ?? outputFormat
        var args = [pageImage.path, outputBase.path]
        if target == .searchablePDF {
            args.append("pdf")
        }
        return args
    }

    private mutating func commit(_ next: State) -> Bool {
        history.commit(next)
    }
}
