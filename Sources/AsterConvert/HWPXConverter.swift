import Foundation

/// Reads the HWPX zip container, extracts the section XML and returns its text.
/// Uses only tools that ship with macOS: ditto or unzip, and XMLParser.
enum HWPXConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        progress(0.1, "Opening HWPX…")
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("aster-hwpx-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        guard extract(source: source, to: temporary) else {
            throw EngineError(
                code: "read",
                message: "“\(source.lastPathComponent)” is not a valid HWPX zip container."
            )
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.4, "Reading text…")

        let contents = temporary.appendingPathComponent("Contents", isDirectory: true)
        let children = (try? FileManager.default.contentsOfDirectory(at: contents, includingPropertiesForKeys: nil)) ?? []
        let sections = children
            .filter { $0.lastPathComponent.hasPrefix("section") && $0.pathExtension.lowercased() == "xml" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !sections.isEmpty else {
            throw EngineError(code: "read", message: "The HWPX file has no section text.")
        }

        var combined = ""
        for section in sections {
            if isCancelled() { throw EngineError.cancelled }
            guard let data = try? Data(contentsOf: section) else { continue }
            let delegate = HWPXTextParser()
            let parser = XMLParser(data: data)
            parser.delegate = delegate
            parser.shouldProcessNamespaces = true
            _ = parser.parse()
            combined += delegate.text
        }

        let text = cleanup(combined)
        progress(0.8, "Writing text…")
        let result: String
        switch targetFormatID {
        case "text", "markdown":
            result = text
        case "html":
            let title = escapeHTML(source.deletingPathExtension().lastPathComponent)
            result = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(title)</title>\n</head>\n<body>\n<pre>\(escapeHTML(text))</pre>\n</body>\n</html>\n"
        default:
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a text format.")
        }
        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The text could not be written to “\(output.lastPathComponent)”.")
        }
    }

    private static func extract(source: URL, to directory: URL) -> Bool {
        let destination = directory.path
        if run("/usr/bin/ditto", ["-x", "-k", source.path, destination]) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Contents").path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return true
            }
        }
        return run("/usr/bin/unzip", ["-qq", "-o", source.path, "-d", destination])
            && FileManager.default.fileExists(atPath: directory.appendingPathComponent("Contents").path)
    }

    private static func run(_ executable: String, _ arguments: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func cleanup(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n").map { line -> String in
            line.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression)
        }
        var result = lines.joined(separator: "\n")
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        result = result.trimmingCharacters(in: .newlines)
        return result.isEmpty ? "" : result + "\n"
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Collects text runs from HWPX section XML. Runs are usually `hp:t`; line
/// breaks and tabs are `hp:br` and `hp:tab`.
private final class HWPXTextParser: NSObject, XMLParserDelegate {
    private(set) var text = ""
    private var collecting = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "p":
            if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        case "t":
            collecting = true
        case "tab":
            text += "\t"
        case "br":
            text += "\n"
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting { text += string }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "t" { collecting = false }
    }
}
