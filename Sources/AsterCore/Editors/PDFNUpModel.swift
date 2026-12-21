import Foundation

public enum PDFNUpSheetSize: String, CaseIterable, Codable, Sendable {
    case a4
    case letter
    case legal

    public var title: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "US Letter"
        case .legal: return "US Legal"
        }
    }

    /// Portrait sheet size in PDF points.
    public var size: EditorPoint {
        switch self {
        case .a4: return EditorPoint(x: 595.28, y: 841.89)
        case .letter: return EditorPoint(x: 612, y: 792)
        case .legal: return EditorPoint(x: 612, y: 1008)
        }
    }
}

public enum PDFNUpPagesPerSheet: Int, CaseIterable, Codable, Sendable {
    case one = 1
    case two = 2
    case four = 4
    case six = 6
    case eight = 8
    case nine = 9
    case sixteen = 16

    public var columns: Int {
        switch self {
        case .one: return 1
        case .two: return 2
        case .four: return 2
        case .six: return 2
        case .eight: return 2
        case .nine: return 3
        case .sixteen: return 4
        }
    }

    public var rows: Int {
        rawValue / columns
    }
}

public enum PDFNUpOrder: String, CaseIterable, Codable, Sendable {
    case rowMajor
    case columnMajor
    case reverseRow
    case reverseColumn

    public var title: String {
        switch self {
        case .rowMajor: return "Rows, left to right"
        case .columnMajor: return "Columns, top to bottom"
        case .reverseRow: return "Rows, right to left"
        case .reverseColumn: return "Columns, bottom to top"
        }
    }
}

public struct PDFNUpSlot: Equatable, Sendable {
    public let slotIndex: Int
    public let pageIndex: Int?
    /// Slot rectangle in sheet points, measured from the top-left corner.
    public let rect: EditorRect
}

public struct PDFNUpCutLine: Equatable, Sendable {
    public let start: EditorPoint
    public let end: EditorPoint
}

public struct PDFNUpSheet: Equatable, Sendable {
    public let sheetIndex: Int
    public let slots: [PDFNUpSlot]
    public let cutLines: [PDFNUpCutLine]
}

public struct PDFNUpPreview: Equatable, Sendable {
    public let pageCount: Int
    public let pagesPerSheet: Int
    public let sheetCount: Int
    public let order: PDFNUpOrder
    public let margin: Double
    public let cutMarks: Bool
    public let sheetSize: EditorPoint
    public let sheets: [PDFNUpSheet]
}

/// PDF N-up and Print Studio model. It computes sheet slots, page order, cut
/// marks and sheet count in points so the print preview and writer agree.
public struct PDFNUpModel: Equatable {
    private struct State: Equatable {
        var pagesPerSheet: PDFNUpPagesPerSheet
        var order: PDFNUpOrder
        var margin: Double
        var cutMarks: Bool
        var sheetSize: PDFNUpSheetSize
    }

    public let sourceURL: URL
    public let pageCount: Int
    private let initial: State
    private var history: EditorUndoStack<State>

    public init(sourceURL: URL, pageCount: Int) {
        let count = max(0, pageCount)
        self.sourceURL = sourceURL
        self.pageCount = count
        let state = State(
            pagesPerSheet: .four,
            order: .rowMajor,
            margin: 24,
            cutMarks: false,
            sheetSize: .a4
        )
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var pagesPerSheet: PDFNUpPagesPerSheet { state.pagesPerSheet }
    public var order: PDFNUpOrder { state.order }
    public var margin: Double { state.margin }
    public var cutMarks: Bool { state.cutMarks }
    public var sheetSize: PDFNUpSheetSize { state.sheetSize }
    public var sheetPointSize: EditorPoint { sheetSize.size }
    public var slotsPerSheet: Int { pagesPerSheet.rawValue }
    public var sheetCount: Int {
        guard pageCount > 0 else { return 0 }
        return (pageCount + slotsPerSheet - 1) / slotsPerSheet
    }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    @discardableResult
    public mutating func setPagesPerSheet(_ value: PDFNUpPagesPerSheet) -> Bool {
        var next = state
        next.pagesPerSheet = value
        return commit(next)
    }

    @discardableResult
    public mutating func setOrder(_ value: PDFNUpOrder) -> Bool {
        var next = state
        next.order = value
        return commit(next)
    }

    @discardableResult
    public mutating func setMargin(_ value: Double) -> Bool {
        var next = state
        next.margin = min(max(value, 0), 120)
        return commit(next)
    }

    @discardableResult
    public mutating func setCutMarks(_ value: Bool) -> Bool {
        var next = state
        next.cutMarks = value
        return commit(next)
    }

    @discardableResult
    public mutating func setSheetSize(_ value: PDFNUpSheetSize) -> Bool {
        var next = state
        next.sheetSize = value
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

    public var contentRect: EditorRect {
        let size = sheetPointSize
        let safeMargin = min(margin, min(size.x, size.y) / 3)
        return EditorRect(
            x: safeMargin,
            y: safeMargin,
            width: size.x - safeMargin * 2,
            height: size.y - safeMargin * 2
        )
    }

    public var cellSize: EditorPoint {
        let content = contentRect
        return EditorPoint(
            x: content.width / Double(pagesPerSheet.columns),
            y: content.height / Double(pagesPerSheet.rows)
        )
    }

    /// Slot index (row-major position) for a page offset on a sheet.
    public func slotIndex(forOffset offset: Int) -> Int {
        let columns = pagesPerSheet.columns
        let rows = pagesPerSheet.rows
        switch order {
        case .rowMajor:
            return offset
        case .columnMajor:
            let column = offset / rows
            let row = offset % rows
            return row * columns + column
        case .reverseRow:
            let row = offset / columns
            let column = columns - 1 - (offset % columns)
            return row * columns + column
        case .reverseColumn:
            let column = offset / rows
            let row = rows - 1 - (offset % rows)
            return row * columns + column
        }
    }

    public func slotRect(forSlotIndex index: Int) -> EditorRect {
        let columns = pagesPerSheet.columns
        let content = contentRect
        let cell = cellSize
        let column = index % columns
        let row = index / columns
        return EditorRect(
            x: content.x + Double(column) * cell.x,
            y: content.y + Double(row) * cell.y,
            width: cell.x,
            height: cell.y
        )
    }

    public func slotRect(forOffset offset: Int) -> EditorRect {
        slotRect(forSlotIndex: slotIndex(forOffset: offset))
    }

    /// Page index for the slot at a row-major slot position on one sheet.
    public func pageIndex(forSlotIndex slotIndex: Int, sheet: Int) -> Int? {
        let offset = (0..<slotsPerSheet).first { self.slotIndex(forOffset: $0) == slotIndex }
        guard let offset else { return nil }
        let page = sheet * slotsPerSheet + offset
        return page < pageCount ? page : nil
    }

    public func cutLines(forSheet sheet: Int) -> [PDFNUpCutLine] {
        guard cutMarks else { return [] }
        let content = contentRect
        let cell = cellSize
        var lines: [PDFNUpCutLine] = []
        for column in 1..<max(1, pagesPerSheet.columns) {
            let x = content.x + Double(column) * cell.x
            lines.append(PDFNUpCutLine(
                start: EditorPoint(x: x, y: content.y),
                end: EditorPoint(x: x, y: content.maxY)
            ))
        }
        for row in 1..<max(1, pagesPerSheet.rows) {
            let y = content.y + Double(row) * cell.y
            lines.append(PDFNUpCutLine(
                start: EditorPoint(x: content.x, y: y),
                end: EditorPoint(x: content.maxX, y: y)
            ))
        }
        return lines
    }

    public func sheet(_ sheetIndex: Int) -> PDFNUpSheet? {
        guard sheetIndex >= 0, sheetIndex < sheetCount else { return nil }
        let slots = (0..<slotsPerSheet).map { slotIndex in
            PDFNUpSlot(
                slotIndex: slotIndex,
                pageIndex: pageIndex(forSlotIndex: slotIndex, sheet: sheetIndex),
                rect: slotRect(forSlotIndex: slotIndex)
            )
        }
        return PDFNUpSheet(sheetIndex: sheetIndex, slots: slots, cutLines: cutLines(forSheet: sheetIndex))
    }

    public var preview: PDFNUpPreview {
        let sheets = (0..<sheetCount).compactMap { sheet($0) }
        return PDFNUpPreview(
            pageCount: pageCount,
            pagesPerSheet: slotsPerSheet,
            sheetCount: sheetCount,
            order: order,
            margin: margin,
            cutMarks: cutMarks,
            sheetSize: sheetPointSize,
            sheets: sheets
        )
    }

    public var previewSummary: String {
        let sheetLabel = sheetCount == 1 ? "1 sheet" : "\(sheetCount) sheets"
        return "\(pageCount) pages → \(sheetLabel) • \(slotsPerSheet) per sheet • \(order.title)"
    }

    public var outputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_nup", extension: "pdf")
    }

    public var originalUntouched: Bool {
        !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL)
    }

    public struct Readiness: Equatable, Sendable {
        public let enabled: Bool
        public let canSave: Bool
        public let reason: String?
    }

    public static func readiness(settings: ConversionSettingsStore, pageCount: Int) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .pdfNup, settings: settings) {
            return .blocked(reason)
        }
        guard pageCount > 0 else { return .blocked("This PDF has no pages") }
        return .ready()
    }

    private mutating func commit(_ next: State) -> Bool {
        history.commit(next)
    }
}
