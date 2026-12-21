import Foundation

/// Reads CSV, TSV and XLSX tables and writes CSV, JSON or HTML. Uses only
/// Foundation and the system unzip tool to read the XLSX container.
enum SpreadsheetConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        progress(0.2, "Reading table…")
        let ext = source.pathExtension.lowercased()
        let rows: [[String]]
        switch ext {
        case "csv":
            rows = parseDelimited(decode(try readData(source)), separator: ",")
        case "tsv":
            rows = parseDelimited(decode(try readData(source)), separator: "\t")
        case "xlsx", "xlsm", "xltx", "xltm", "xlsb":
            rows = try readXLSX(source)
        default:
            throw EngineError(code: "unsupported", message: "“\(source.lastPathComponent)” is not a table this helper can read.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing \(targetFormatID.uppercased())…")
        let result: String
        switch targetFormatID {
        case "csv":
            result = writeCSV(rows)
        case "json":
            result = writeJSON(rows)
        case "html":
            result = writeHTML(rows, title: source.deletingPathExtension().lastPathComponent)
        default:
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a table format.")
        }
        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The table could not be written.")
        }
    }

    private static func readData(_ url: URL) throws -> Data {
        guard let data = try? Data(contentsOf: url) else {
            throw EngineError(code: "read", message: "“\(url.lastPathComponent)” cannot be read.")
        }
        return data
    }

    private static func decode(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - CSV and TSV

    private static func parseDelimited(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if inQuotes {
                if ch == "\"" {
                    if index + 1 < chars.count, chars[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == separator {
                row.append(field)
                field = ""
            } else if ch == "\n" || ch == "\r" {
                if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                    index += 1
                }
                row.append(field)
                field = ""
                rows.append(row)
                row = []
            } else {
                field.append(ch)
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        if rows.count == 1, rows[0].count == 1, rows[0][0].isEmpty {
            return []
        }
        return rows
    }

    private static func writeCSV(_ rows: [[String]]) -> String {
        var lines: [String] = []
        for row in rows {
            lines.append(row.map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func writeJSON(_ rows: [[String]]) -> String {
        let array = rows.map { row in row.map { $0 as Any } }
        guard let data = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return "[]\n"
        }
        return text + "\n"
    }

    private static func writeHTML(_ rows: [[String]], title: String) -> String {
        var body = "<table>\n"
        for (index, row) in rows.enumerated() {
            let tag = index == 0 ? "th" : "td"
            body += "<tr>" + row.map { "<\(tag)>\(escapeHTML($0))</\(tag)>" }.joined() + "</tr>\n"
        }
        body += "</table>\n"
        return "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(escapeHTML(title))</title>\n</head>\n<body>\n\(body)</body>\n</html>\n"
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - XLSX

    private static func readXLSX(_ source: URL) throws -> [[String]] {
        let sharedData = unzipEntry(source, "xl/sharedStrings.xml")
        let shared = sharedData.map(parseSharedStrings) ?? []
        let workbookData = try unzipRequired(source, "xl/workbook.xml")
        let sheetInfo = try parseWorkbook(workbookData)
        guard !sheetInfo.isEmpty else {
            throw EngineError(code: "read", message: "The workbook has no worksheets.")
        }
        let relsData = unzipEntry(source, "xl/_rels/workbook.xml.rels")
        let rels = relsData.map(parseRelationships) ?? [:]
        let selected = sheetInfo[0]
        var path = selected.relationshipID.flatMap { rels[$0] } ?? "worksheets/sheet1.xml"
        if !path.hasPrefix("xl/") {
            path = "xl/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let sheetData = try unzipRequired(source, path)
        return parseWorksheet(sheetData, sharedStrings: shared)
    }

    private static func unzipEntry(_ source: URL, _ entry: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", source.path, entry]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }

    private static func unzipRequired(_ source: URL, _ entry: String) throws -> Data {
        guard let data = unzipEntry(source, entry) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” is not a valid workbook.")
        }
        return data
    }

    private final class SharedStringsDelegate: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inText = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            if elementName == "si" {
                current = ""
            } else if elementName == "t" {
                inText = true
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if elementName == "t" {
                inText = false
            } else if elementName == "si" {
                strings.append(current)
                current = ""
            }
        }
    }

    private static func parseSharedStrings(_ data: Data) -> [String] {
        let delegate = SharedStringsDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.strings
    }

    private final class WorkbookDelegate: NSObject, XMLParserDelegate {
        var sheets: [(name: String, relationshipID: String?)] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            guard elementName == "sheet" else { return }
            let relID = attributeDict["r:id"] ?? attributeDict.first(where: { $0.key.hasSuffix(":id") })?.value
            sheets.append((attributeDict["name"] ?? "Sheet", relID))
        }
    }

    private static func parseWorkbook(_ data: Data) throws -> [(name: String, relationshipID: String?)] {
        let delegate = WorkbookDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.sheets
    }

    private final class RelationshipsDelegate: NSObject, XMLParserDelegate {
        var map: [String: String] = [:]

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            guard elementName == "Relationship", let id = attributeDict["Id"], let target = attributeDict["Target"] else { return }
            map[id] = target
        }
    }

    private static func parseRelationships(_ data: Data) -> [String: String] {
        let delegate = RelationshipsDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.map
    }

    private final class WorksheetDelegate: NSObject, XMLParserDelegate {
        let sharedStrings: [String]
        var rows: [[String]] = []
        private var currentRow: [String] = []
        private var cellType = ""
        private var cellColumn = 0
        private var valueText = ""
        private var inlineText = ""
        private var inValue = false
        private var inInline = false

        init(sharedStrings: [String]) {
            self.sharedStrings = sharedStrings
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            switch elementName {
            case "row":
                currentRow = []
                cellColumn = 0
            case "c":
                cellType = attributeDict["t"] ?? ""
                cellColumn = columnIndex(attributeDict["r"]) ?? cellColumn
                valueText = ""
                inlineText = ""
            case "v":
                inValue = true
            case "t":
                inInline = true
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inValue { valueText += string }
            if inInline { inlineText += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName {
            case "v":
                inValue = false
            case "t":
                inInline = false
            case "c":
                let value: String
                if cellType == "s" {
                    if let index = Int(valueText.trimmingCharacters(in: .whitespacesAndNewlines)), sharedStrings.indices.contains(index) {
                        value = sharedStrings[index]
                    } else {
                        value = valueText
                    }
                } else if cellType == "inlineStr" {
                    value = inlineText
                } else if cellType == "b" {
                    value = valueText == "1" ? "TRUE" : "FALSE"
                } else {
                    value = valueText
                }
                while currentRow.count < cellColumn { currentRow.append("") }
                if currentRow.count == cellColumn {
                    currentRow.append(value)
                } else {
                    currentRow[cellColumn] = value
                }
                cellColumn += 1
            case "row":
                if currentRow.contains(where: { !$0.isEmpty }) {
                    rows.append(currentRow)
                }
                currentRow = []
            default:
                break
            }
        }

        private func columnIndex(_ reference: String?) -> Int? {
            guard let reference else { return nil }
            var value = 0
            var sawLetter = false
            for ch in reference.uppercased() {
                guard let ascii = ch.asciiValue, ascii >= 65, ascii <= 90 else { break }
                sawLetter = true
                value = value * 26 + Int(ascii - 64)
            }
            return sawLetter ? value - 1 : nil
        }
    }

    private static func parseWorksheet(_ data: Data, sharedStrings: [String]) -> [[String]] {
        let delegate = WorksheetDelegate(sharedStrings: sharedStrings)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.rows
    }
}
