import Foundation

/// One page in the PDF page editor, with its original page index, clockwise
/// rotation and normalized crop rectangle.
public struct PDFPageEditItem: Equatable, Codable, Sendable, Identifiable {
    public let originalIndex: Int
    public var rotation: Int
    public var crop: EditorRect

    public init(originalIndex: Int, rotation: Int = 0, crop: EditorRect = .unit) {
        self.originalIndex = originalIndex
        self.rotation = rotation
        self.crop = crop
    }

    public var id: Int { originalIndex }

    public var rotationLabel: String {
        "\(rotation)°"
    }

    public var isCropped: Bool {
        crop != .unit
    }
}

public struct PDFPagePreview: Equatable, Sendable {
    public let originalIndex: Int
    public let label: String
    public let rotation: Int
    public let crop: EditorRect
    public let selectedForExtract: Bool
}

/// PDF page editor model: reorder, delete, rotate, extract and crop pages with
/// undo, per-page previews and safe output names.
public struct PDFPageEditModel: Equatable {
    public let sourceURL: URL
    public let pageCount: Int
    private let initialPages: [PDFPageEditItem]
    private var pagesHistory: EditorUndoStack<[PDFPageEditItem]>
    private var selectionHistory: EditorUndoStack<Set<Int>>

    public init(sourceURL: URL, pageCount: Int) {
        let count = max(1, pageCount)
        self.sourceURL = sourceURL
        self.pageCount = count
        let items = (0..<count).map { PDFPageEditItem(originalIndex: $0) }
        self.initialPages = items
        self.pagesHistory = EditorUndoStack(initial: items)
        self.selectionHistory = EditorUndoStack(initial: [])
    }

    public var pages: [PDFPageEditItem] { pagesHistory.current }
    public var pageCountNow: Int { pages.count }
    public var selectedForExtract: Set<Int> { selectionHistory.current }
    public var canUndo: Bool { pagesHistory.canUndo || selectionHistory.canUndo }
    public var canRedo: Bool { pagesHistory.canRedo || selectionHistory.canRedo }

    public var previews: [PDFPagePreview] {
        pages.enumerated().map { index, item in
            let parts = ["Page \(index + 1)", "source \(item.originalIndex + 1)", item.rotationLabel]
            let cropText = item.isCropped ? "cropped" : "full frame"
            return PDFPagePreview(
                originalIndex: item.originalIndex,
                label: parts.joined(separator: " • ") + " • " + cropText,
                rotation: item.rotation,
                crop: item.crop,
                selectedForExtract: selectedForExtract.contains(item.originalIndex)
            )
        }
    }

    public var previewSummary: String {
        let rotationCount = pages.filter { $0.rotation != 0 }.count
        let cropCount = pages.filter(\.isCropped).count
        return "\(pages.count) pages • \(rotationCount) rotated • \(cropCount) cropped"
    }

    public var deleteDisabledReason: String? {
        pages.count <= 1 ? "Keep at least one page" : nil
    }

    public var extractDisabledReason: String? {
        extractedItems.isEmpty ? "Select at least one page to extract" : nil
    }

    @discardableResult
    public mutating func movePage(from: Int, to: Int) -> Bool {
        let current = pages
        guard current.indices.contains(from), to >= 0, to < current.count, from != to else { return false }
        var next = current
        let item = next.remove(at: from)
        next.insert(item, at: min(to, next.count))
        return commitPages(next)
    }

    @discardableResult
    public mutating func movePageUp(_ index: Int) -> Bool {
        movePage(from: index, to: index - 1)
    }

    @discardableResult
    public mutating func movePageDown(_ index: Int) -> Bool {
        movePage(from: index, to: index + 1)
    }

    @discardableResult
    public mutating func deletePage(at index: Int) -> Bool {
        let current = pages
        guard current.indices.contains(index), current.count > 1 else { return false }
        var next = current
        let removed = next.remove(at: index)
        var nextSelection = selectedForExtract
        nextSelection.remove(removed.originalIndex)
        selectionHistory.commit(nextSelection)
        return commitPages(next)
    }

    @discardableResult
    public mutating func rotatePage(at index: Int) -> Bool {
        let current = pages
        guard current.indices.contains(index) else { return false }
        var next = current
        next[index].rotation = (next[index].rotation + 90) % 360
        return commitPages(next)
    }

    @discardableResult
    public mutating func setPageCrop(at index: Int, crop: EditorRect) -> Bool {
        let current = pages
        guard current.indices.contains(index) else { return false }
        var next = current
        next[index].crop = crop.clampedUnit(minimum: 0.05)
        return commitPages(next)
    }

    @discardableResult
    public mutating func cropAll(_ crop: EditorRect) -> Bool {
        var next = pages
        let clamped = crop.clampedUnit(minimum: 0.05)
        for index in next.indices { next[index].crop = clamped }
        return commitPages(next)
    }

    @discardableResult
    public mutating func toggleExtractSelection(_ originalIndex: Int) -> Bool {
        guard pages.contains(where: { $0.originalIndex == originalIndex }) else { return false }
        var next = selectedForExtract
        if next.contains(originalIndex) {
            next.remove(originalIndex)
        } else {
            next.insert(originalIndex)
        }
        return selectionHistory.commit(next)
    }

    @discardableResult
    public mutating func selectAllForExtract() -> Bool {
        let all = Set(pages.map(\.originalIndex))
        return selectionHistory.commit(all)
    }

    @discardableResult
    public mutating func clearExtractSelection() -> Bool {
        selectionHistory.commit([])
    }

    /// Pages selected for extraction, in the editor's current page order.
    public var extractedItems: [PDFPageEditItem] {
        pages.filter { selectedForExtract.contains($0.originalIndex) }
    }

    @discardableResult
    public mutating func undo() -> Bool {
        if pagesHistory.canUndo {
            let currentPages = pagesHistory.current
            let currentSelection = selectionHistory.current
            pagesHistory.undo()
            // Drop extraction selection for pages that no longer exist after undo.
            let valid = Set(pagesHistory.current.map(\.originalIndex))
            let filtered = currentSelection.intersection(valid)
            if filtered != currentSelection {
                selectionHistory = EditorUndoStack(initial: currentSelection)
                _ = selectionHistory.commit(filtered)
            }
            return pagesHistory.current != currentPages || selectionHistory.current != currentSelection
        }
        return selectionHistory.undo()
    }

    @discardableResult
    public mutating func redo() -> Bool {
        if pagesHistory.canRedo {
            return pagesHistory.redo()
        }
        return selectionHistory.redo()
    }

    @discardableResult
    public mutating func reset() -> Bool {
        selectionHistory.commit([])
        return pagesHistory.commit(initialPages)
    }

    public var outputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_pages", extension: "pdf")
    }

    public var extractOutputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_extracted", extension: "pdf")
    }

    public var originalUntouched: Bool {
        !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL)
            && !EditorOutputNaming.isProtectedSource(source: sourceURL, output: extractOutputURL)
    }

    public static func readiness(settings: ConversionSettingsStore) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .pdfPages, settings: settings) {
            return .blocked(reason)
        }
        return .ready()
    }

    private mutating func commitPages(_ next: [PDFPageEditItem]) -> Bool {
        pagesHistory.commit(next)
    }
}
