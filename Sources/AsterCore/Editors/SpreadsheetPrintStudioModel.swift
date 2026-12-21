import Foundation

public enum SpreadsheetSourceKind: String, Codable, Sendable {
    case csv
    case xlsx

    public static func from(url: URL) -> SpreadsheetSourceKind {
        url.pathExtension.lowercased() == "xlsx" ? .xlsx : .csv
    }

    public var title: String {
        switch self {
        case .csv: return "CSV"
        case .xlsx: return "XLSX"
        }
    }
}

public enum PrintPageSize: String, CaseIterable, Codable, Sendable {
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

    /// Portrait page size in points.
    public var size: EditorPoint {
        switch self {
        case .a4: return EditorPoint(x: 595.28, y: 841.89)
        case .letter: return EditorPoint(x: 612, y: 792)
        case .legal: return EditorPoint(x: 612, y: 1008)
        }
    }
}

public enum PrintOrientation: String, CaseIterable, Codable, Sendable {
    case portrait
    case landscape

    public var title: String {
        switch self {
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

public struct PrintMargins: Equatable, Codable, Sendable {
    public var top: Double = 36
    public var bottom: Double = 36
    public var left: Double = 36
    public var right: Double = 36

    public init(top: Double = 36, bottom: Double = 36, left: Double = 36, right: Double = 36) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }

    public var clamped: PrintMargins {
        func value(_ raw: Double) -> Double { min(max(raw, 0), 144) }
        return PrintMargins(top: value(top), bottom: value(bottom), left: value(left), right: value(right))
    }
}

/// Minimal CSV parser that handles quoted fields, escaped quotes and embedded
/// newlines so CSV and XLSX inputs share the same print model.
public enum CSVTableParser {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = text.startIndex
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let ch = characters[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < characters.count, characters[i + 1] == "\"" {
                        field.append("\"")
                        i += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(ch)
                }
            } else {
                switch ch {
                case "\"":
                    inQuotes = true
                case ",":
                    row.append(field)
                    field = ""
                case "\r":
                    if i + 1 < characters.count, characters[i + 1] == "\n" { i += 1 }
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                case "\n":
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                default:
                    field.append(ch)
                }
            }
            i += 1
        }
        _ = index
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        // Drop a single trailing blank row produced by a final newline.
        if let last = rows.last, last.allSatisfy({ $0.isEmpty }) {
            rows.removeLast()
        }
        let width = rows.map(\.count).max() ?? 0
        return rows.map { line in
            line.count >= width ? line : line + Array(repeating: "", count: width - line.count)
        }
    }
}

public struct SpreadsheetPrintPage: Equatable, Sendable {
    public let pageIndex: Int
    public let columnBand: Int
    public let columns: [Int]
    public let headerRows: [[String]]
    public let dataRows: [[String]]
}

public struct SpreadsheetPrintPreview: Equatable, Sendable {
    public let rowCount: Int
    public let columnCount: Int
    public let headerRows: Int
    public let fitToWidth: Bool
    public let scale: Double
    public let pageWidth: Double
    public let pageHeight: Double
    public let columnsPerPage: Int
    public let dataRowsPerPage: Int
    public let pageCount: Int
    public let pages: [SpreadsheetPrintPage]
}

/// Spreadsheet Print Studio model for CSV and XLSX tables. It computes page
/// setup, repeated header rows, fit-to-width scaling and page previews.
public struct SpreadsheetPrintStudioModel: Equatable {
    private struct State: Equatable {
        var pageSize: PrintPageSize
        var orientation: PrintOrientation
        var margins: PrintMargins
        var headerRows: Int
        var fitToWidth: Bool
        var scale: Double
        var gridLines: Bool
    }

    public static let columnWidth: Double = 90
    public static let rowHeight: Double = 18

    public let sourceURL: URL
    public let sourceKind: SpreadsheetSourceKind
    public let rows: [[String]]
    private let initial: State
    private var history: EditorUndoStack<State>

    public init(sourceURL: URL, rows: [[String]], sourceKind: SpreadsheetSourceKind? = nil) {
        self.sourceURL = sourceURL
        self.rows = rows
        self.sourceKind = sourceKind ?? SpreadsheetSourceKind.from(url: sourceURL)
        let headerDefault = rows.isEmpty ? 0 : 1
        let state = State(
            pageSize: .a4,
            orientation: .portrait,
            margins: PrintMargins(),
            headerRows: min(headerDefault, rows.count),
            fitToWidth: false,
            scale: 1,
            gridLines: true
        )
        self.initial = state
        self.history = EditorUndoStack(initial: state)
    }

    private var state: State { history.current }
    public var pageSize: PrintPageSize { state.pageSize }
    public var orientation: PrintOrientation { state.orientation }
    public var margins: PrintMargins { state.margins }
    public var headerRows: Int { state.headerRows }
    public var fitToWidth: Bool { state.fitToWidth }
    public var scale: Double { state.scale }
    public var gridLines: Bool { state.gridLines }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.map(\.count).max() ?? 0 }
    public var dataRowCount: Int { max(0, rowCount - headerRows) }

    @discardableResult
    public mutating func setPageSize(_ value: PrintPageSize) -> Bool {
        var next = state
        next.pageSize = value
        return commit(next)
    }

    @discardableResult
    public mutating func setOrientation(_ value: PrintOrientation) -> Bool {
        var next = state
        next.orientation = value
        return commit(next)
    }

    @discardableResult
    public mutating func setMargins(_ value: PrintMargins) -> Bool {
        var next = state
        next.margins = value.clamped
        return commit(next)
    }

    @discardableResult
    public mutating func setHeaderRows(_ value: Int) -> Bool {
        var next = state
        next.headerRows = min(max(value, 0), rowCount)
        return commit(next)
    }

    @discardableResult
    public mutating func setFitToWidth(_ value: Bool) -> Bool {
        var next = state
        next.fitToWidth = value
        return commit(next)
    }

    @discardableResult
    public mutating func setScale(_ value: Double) -> Bool {
        var next = state
        next.scale = min(max(value, 0.5), 2.0)
        return commit(next)
    }

    @discardableResult
    public mutating func setGridLines(_ value: Bool) -> Bool {
        var next = state
        next.gridLines = value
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

    public var pageSizePoints: EditorPoint {
        let base = pageSize.size
        switch orientation {
        case .portrait: return base
        case .landscape: return EditorPoint(x: base.y, y: base.x)
        }
    }

    public var contentSize: EditorPoint {
        let page = pageSizePoints
        let clamped = margins.clamped
        return EditorPoint(
            x: max(1, page.x - clamped.left - clamped.right),
            y: max(1, page.y - clamped.top - clamped.bottom)
        )
    }

    /// Scale used for both columns and rows. Fit to width shrinks the sheet
    /// when all columns would not fit at the chosen scale.
    public var effectiveScale: Double {
        let content = contentSize
        let base = min(max(scale, 0.5), 2.0)
        guard fitToWidth, columnCount > 0 else { return base }
        let fit = content.x / (Double(columnCount) * Self.columnWidth)
        return min(base, fit)
    }

    public var columnsPerPage: Int {
        guard columnCount > 0 else { return 0 }
        if fitToWidth { return columnCount }
        let content = contentSize
        return max(1, Int(floor(content.x / (Self.columnWidth * effectiveScale))))
    }

    public var rowsPerPage: Int {
        let content = contentSize
        return max(1, Int(floor(content.y / (Self.rowHeight * effectiveScale))))
    }

    public var dataRowsPerPage: Int {
        max(1, rowsPerPage - headerRows)
    }

    public var columnPageCount: Int {
        guard columnsPerPage > 0 else { return 0 }
        return (columnCount + columnsPerPage - 1) / columnsPerPage
    }

    public var dataPageCount: Int {
        guard rowCount > 0 else { return 0 }
        guard dataRowCount > 0 else { return 1 }
        return (dataRowCount + dataRowsPerPage - 1) / dataRowsPerPage
    }

    public var pageCount: Int {
        columnPageCount * dataPageCount
    }

    public func page(at index: Int) -> SpreadsheetPrintPage? {
        guard pageCount > 0, index >= 0, index < pageCount, columnsPerPage > 0 else { return nil }
        let columnBand = index / dataPageCount
        let dataPage = index % dataPageCount
        let columnStart = columnBand * columnsPerPage
        let columnEnd = min(columnCount, columnStart + columnsPerPage)
        let columns = Array(columnStart..<columnEnd)
        func slice(_ row: [String]) -> [String] {
            columns.map { $0 < row.count ? row[$0] : "" }
        }
        let headers = rows.prefix(headerRows).map(slice)
        let dataStart = headerRows + dataPage * dataRowsPerPage
        let dataEnd = min(rowCount, dataStart + dataRowsPerPage)
        let data = dataStart < dataEnd ? rows[dataStart..<dataEnd].map(slice) : []
        return SpreadsheetPrintPage(
            pageIndex: index,
            columnBand: columnBand,
            columns: columns,
            headerRows: headers,
            dataRows: data
        )
    }

    public var pages: [SpreadsheetPrintPage] {
        (0..<pageCount).compactMap { page(at: $0) }
    }

    public var preview: SpreadsheetPrintPreview {
        let size = pageSizePoints
        return SpreadsheetPrintPreview(
            rowCount: rowCount,
            columnCount: columnCount,
            headerRows: headerRows,
            fitToWidth: fitToWidth,
            scale: effectiveScale,
            pageWidth: size.x,
            pageHeight: size.y,
            columnsPerPage: columnsPerPage,
            dataRowsPerPage: dataRowsPerPage,
            pageCount: pageCount,
            pages: pages
        )
    }

    public var previewSummary: String {
        let sheetLabel = pageCount == 1 ? "1 page" : "\(pageCount) pages"
        let fit = fitToWidth ? "fits to width" : "\(columnsPerPage) columns per page"
        let header = headerRows == 1 ? "1 header row repeated" : "\(headerRows) header rows repeated"
        return "\(rowCount) rows × \(columnCount) columns → \(sheetLabel) • \(fit) • \(header)"
    }

    public var outputURL: URL {
        EditorOutputNaming.sibling(of: sourceURL, suffix: "_print", extension: "pdf")
    }

    public var originalUntouched: Bool {
        !EditorOutputNaming.isProtectedSource(source: sourceURL, output: outputURL)
    }

    public static func readiness(
        settings: ConversionSettingsStore,
        rowCount: Int
    ) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .printStudio, settings: settings) {
            return .blocked(reason)
        }
        guard rowCount > 0 else { return .blocked("This spreadsheet has no rows") }
        return .ready()
    }

    private mutating func commit(_ next: State) -> Bool {
        history.commit(next)
    }
}
