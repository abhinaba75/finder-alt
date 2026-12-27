import SwiftUI
import AppKit
import PDFKit
import AsterCore

/// Spreadsheet Print Studio for CSV and XLSX files with page setup, repeated
/// header rows, fit to width and a page preview before PDF export.
@MainActor
struct SpreadsheetPrintStudioView: View {
    let url: URL
    let center: ConversionCenter

    @State private var model: SpreadsheetPrintStudioModel
    @State private var loadError: String? = nil
    @State private var status: String?

    init(url: URL, center: ConversionCenter) {
        self.url = url
        self.center = center
        let loaded = SpreadsheetTableLoader.load(url: url)
        switch loaded {
        case .success(let rows):
            _model = State(initialValue: SpreadsheetPrintStudioModel(sourceURL: url, rows: rows))
        case .failure(let error):
            _model = State(initialValue: SpreadsheetPrintStudioModel(sourceURL: url, rows: []))
            _loadError = State(initialValue: error.message)
        }
    }

    private var readiness: EditorReadiness {
        if let loadError { return .blocked(loadError) }
        return SpreadsheetPrintStudioModel.readiness(settings: center.settings, rowCount: model.rowCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                Text(model.sourceKind.title)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer()
                Button("Undo") { model.undo() }
                    .disabled(!model.canUndo)
                Button("Reset") { model.reset() }
                    .disabled(!model.canUndo)
            }
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Print Preview")
                        .font(.headline)
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(model.pages, id: \.pageIndex) { page in
                                pagePreview(page)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                    }
                    .asterGlassSurface(
                        in: RoundedRectangle(cornerRadius: 8),
                        fallbackFill: Color(nsColor: .underPageBackgroundColor),
                        fallbackStroke: nil
                    )
                    Text(model.previewSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Print preview summary")
                }
                .frame(minWidth: 300)

                VStack(alignment: .leading, spacing: 10) {
                    GroupBox("Page Setup") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Paper", selection: Binding(
                                get: { model.pageSize },
                                set: { _ = model.setPageSize($0) }
                            )) {
                                ForEach(PrintPageSize.allCases, id: \.self) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            Picker("Orientation", selection: Binding(
                                get: { model.orientation },
                                set: { _ = model.setOrientation($0) }
                            )) {
                                ForEach(PrintOrientation.allCases, id: \.self) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            .pickerStyle(.segmented)
                            Stepper("Header rows: \(model.headerRows)", value: Binding(
                                get: { model.headerRows },
                                set: { _ = model.setHeaderRows($0) }
                            ), in: 0...max(0, model.rowCount))
                            Toggle("Fit to width", isOn: Binding(
                                get: { model.fitToWidth },
                                set: { _ = model.setFitToWidth($0) }
                            ))
                            Toggle("Grid lines", isOn: Binding(
                                get: { model.gridLines },
                                set: { _ = model.setGridLines($0) }
                            ))
                            HStack {
                                Text("Scale")
                                Slider(value: Binding(
                                    get: { model.scale },
                                    set: { _ = model.setScale($0) }
                                ), in: 0.5...2.0)
                                Text("\(Int(model.effectiveScale * 100))%")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .frame(width: 42, alignment: .trailing)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("Margins") {
                        VStack(alignment: .leading, spacing: 6) {
                            marginRow("Top", value: model.margins.top) { value in
                                var margins = model.margins; margins.top = value; _ = model.setMargins(margins)
                            }
                            marginRow("Bottom", value: model.margins.bottom) { value in
                                var margins = model.margins; margins.bottom = value; _ = model.setMargins(margins)
                            }
                            marginRow("Left", value: model.margins.left) { value in
                                var margins = model.margins; margins.left = value; _ = model.setMargins(margins)
                            }
                            marginRow("Right", value: model.margins.right) { value in
                                var margins = model.margins; margins.right = value; _ = model.setMargins(margins)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .frame(minWidth: 270)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Export Print PDF…") { save() }
                    .disabled(readiness.reason != nil || !model.originalUntouched)
                    .help(readiness.reason ?? "Write the print-ready PDF and keep the original")
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 740, minHeight: 580)
    }

    private func marginRow(_ title: String, value: Double, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
                .frame(width: 48, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: 0...144)
            Text("\(Int(value)) pt")
                .font(.caption)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func pagePreview(_ page: SpreadsheetPrintPage) -> some View {
        let size = model.pageSizePoints
        let aspect = CGFloat(max(0.2, size.x / size.y))
        return VStack(spacing: 4) {
            Text("Page \(page.pageIndex + 1) of \(model.pageCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = width / aspect
                let sx = width / CGFloat(size.x)
                let margin = model.margins.clamped
                let cellWidth = CGFloat(SpreadsheetPrintStudioModel.columnWidth * model.effectiveScale) * sx
                let cellHeight = CGFloat(SpreadsheetPrintStudioModel.rowHeight * model.effectiveScale) * sx
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(page.headerRows.enumerated()), id: \.offset) { _, row in
                            previewRow(row, width: cellWidth, height: cellHeight, isHeader: true)
                        }
                        ForEach(Array(page.dataRows.enumerated()), id: \.offset) { _, row in
                            previewRow(row, width: cellWidth, height: cellHeight, isHeader: false)
                        }
                    }
                    .offset(x: CGFloat(margin.left) * sx, y: CGFloat(margin.top) * sx)
                }
                .frame(width: width, height: height)
                .clipped()
            }
            .aspectRatio(aspect, contentMode: .fit)
        }
    }

    private func previewRow(_ row: [String], width: CGFloat, height: CGFloat, isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .font(.system(size: max(5, height * 0.45), weight: isHeader ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 2)
                    .frame(width: width, height: height, alignment: .leading)
                    .overlay(alignment: .trailing) {
                        if model.gridLines {
                            Rectangle().fill(Color.gray.opacity(0.35)).frame(width: 0.5)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if model.gridLines {
                            Rectangle().fill(Color.gray.opacity(0.35)).frame(height: 0.5)
                        }
                    }
            }
        }
    }

    private func save() {
        guard readiness.reason == nil else {
            status = readiness.reason
            return
        }
        guard let rendered = SpreadsheetPrintRenderer.render(model: model) else {
            status = "Could not build the print PDF."
            return
        }
        let output = EditorOutputNaming.availableURL(model.outputURL) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !EditorOutputNaming.isProtectedSource(source: url, output: output) else {
            status = EditorToolAvailability.originalProtectedReason
            return
        }
        guard rendered.write(to: output) else {
            status = "Could not write \(output.lastPathComponent)."
            return
        }
        status = "Saved \(output.lastPathComponent) with \(model.pageCount) pages. The original is unchanged."
    }
}

enum SpreadsheetTableLoader {
    static func load(url: URL) -> Result<[[String]], EditorProcessError> {
        switch SpreadsheetSourceKind.from(url: url) {
        case .csv:
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                return .failure(EditorProcessError(message: "Could not read the CSV file."))
            }
            let rows = CSVTableParser.parse(text)
            return rows.isEmpty ? .failure(EditorProcessError(message: "This spreadsheet has no rows")) : .success(rows)
        case .xlsx:
            return XLSXTableReader.read(url: url)
        }
    }
}

/// Reads the first worksheet of an XLSX file with the system unzip tool and
/// Foundation XML parsing. No third-party dependency is used.
enum XLSXTableReader {
    static func read(url: URL) -> Result<[[String]], EditorProcessError> {
        let shared = unzip(url: url, entry: "xl/sharedStrings.xml")
        let sheet = unzip(url: url, entry: "xl/worksheets/sheet1.xml")
        guard let sheetData = sheet else {
            return .failure(EditorProcessError(message: "Could not read the first XLSX worksheet."))
        }
        let sharedStrings = shared.map { SharedStringsParser.parse($0) } ?? []
        let rows = SheetParser.parse(sheetData, sharedStrings: sharedStrings)
        return rows.isEmpty ? .failure(EditorProcessError(message: "This spreadsheet has no rows")) : .success(rows)
    }

    private static func unzip(url: URL, entry: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, entry]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 && !data.isEmpty ? data : nil
    }
}

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var current = ""
    private var inText = false

    static func parse(_ data: Data) -> [String] {
        let parser = XMLParser(data: data)
        let delegate = SharedStringsParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" { current = "" }
        if elementName == "t" { inText = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" { inText = false }
        if elementName == "si" { strings.append(current) }
    }
}

private final class SheetParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private var rows: [[String]] = []
    private var currentRow: [String] = []
    private var currentCellType = ""
    private var currentCellColumn = 0
    private var currentValue = ""
    private var inValue = false

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    static func parse(_ data: Data, sharedStrings: [String]) -> [[String]] {
        let parser = XMLParser(data: data)
        let delegate = SheetParser(sharedStrings: sharedStrings)
        parser.delegate = delegate
        parser.parse()
        let width = delegate.rows.map(\.count).max() ?? 0
        return delegate.rows.map { $0 + Array(repeating: "", count: max(0, width - $0.count)) }
    }

    private func columnIndex(_ reference: String) -> Int {
        var value = 0
        for scalar in reference.unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { break }
            value = value * 26 + Int(scalar.value - 64)
        }
        return max(0, value - 1)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            currentRow = []
        case "c":
            currentCellType = attributeDict["t"] ?? ""
            currentCellColumn = columnIndex(attributeDict["r"] ?? "")
            currentValue = ""
        case "v":
            inValue = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue { currentValue += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v":
            inValue = false
        case "c":
            let value: String
            if currentCellType == "s", let index = Int(currentValue), sharedStrings.indices.contains(index) {
                value = sharedStrings[index]
            } else {
                value = currentValue
            }
            if currentRow.count <= currentCellColumn {
                currentRow += Array(repeating: "", count: currentCellColumn - currentRow.count + 1)
            }
            currentRow[currentCellColumn] = value
        case "row":
            if !currentRow.allSatisfy({ $0.isEmpty }) {
                rows.append(currentRow)
            }
        default:
            break
        }
    }
}

/// Draws spreadsheet pages to images and writes them as a print-ready PDF.
enum SpreadsheetPrintRenderer {
    static func render(model: SpreadsheetPrintStudioModel) -> PDFDocument? {
        guard model.pageCount > 0 else { return nil }
        let result = PDFDocument()
        let size = model.pageSizePoints
        let margins = model.margins.clamped
        let sheetWidth = CGFloat(size.x)
        let sheetHeight = CGFloat(size.y)
        let cellWidth = CGFloat(SpreadsheetPrintStudioModel.columnWidth * model.effectiveScale)
        let cellHeight = CGFloat(SpreadsheetPrintStudioModel.rowHeight * model.effectiveScale)
        let font = NSFont.systemFont(ofSize: max(6, min(11, cellHeight * 0.5)))
        let bold = NSFont.boldSystemFont(ofSize: font.pointSize)
        for page in model.pages {
            let image = NSImage(size: NSSize(width: sheetWidth, height: sheetHeight))
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight).fill()
            var y = sheetHeight - CGFloat(margins.top) - cellHeight
            func drawRow(_ row: [String], isHeader: Bool) {
                var x = CGFloat(margins.left)
                for cell in row {
                    let rect = NSRect(x: x, y: y, width: cellWidth, height: cellHeight)
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineBreakMode = .byTruncatingTail
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: isHeader ? bold : font,
                        .foregroundColor: NSColor.black,
                        .paragraphStyle: paragraph
                    ]
                    (cell as NSString).draw(in: rect.insetBy(dx: 2, dy: 1), withAttributes: attributes)
                    if model.gridLines {
                        NSColor.gray.withAlphaComponent(0.45).setStroke()
                        let border = NSBezierPath(rect: rect)
                        border.lineWidth = 0.5
                        border.stroke()
                    }
                    x += cellWidth
                }
                y -= cellHeight
            }
            for row in page.headerRows { drawRow(row, isHeader: true) }
            for row in page.dataRows { drawRow(row, isHeader: false) }
            image.unlockFocus()
            guard let pdfPage = PDFPage(image: image) else { return nil }
            result.insert(pdfPage, at: result.pageCount)
        }
        return result
    }
}
