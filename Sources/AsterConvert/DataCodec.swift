import Foundation

/// Converts JSON, YAML, XML and property list files locally. Uses Foundation
/// serializers and a small YAML reader and writer, with no external tools.
enum DataCodec {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        guard let data = try? Data(contentsOf: source) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” cannot be read.")
        }
        progress(0.3, "Reading data…")
        let ext = source.pathExtension.lowercased()
        let value: Any
        switch ext {
        case "json", "jsonl", "jsonc", "geojsonl":
            value = try parseJSON(data)
        case "yaml", "yml":
            let text = string(data)
            value = try parseYAML(text)
        case "plist":
            value = try parsePlist(data)
        case "xml", "xsl", "xslt", "xsd":
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                value = plist
            } else {
                value = try parseXML(data)
            }
        default:
            throw EngineError(code: "unsupported", message: "“\(source.lastPathComponent)” is not a data format.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing \(targetFormatID.uppercased())…")
        let result: Data
        switch targetFormatID {
        case "json":
            result = try JSONSerialization.data(withJSONObject: jsonCompatible(value), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
        case "yaml":
            result = Data(emitYAML(value).utf8)
        case "plist":
            result = try PropertyListSerialization.data(fromPropertyList: jsonCompatible(value), format: .xml, options: 0)
        case "xml":
            result = try PropertyListSerialization.data(fromPropertyList: jsonCompatible(value), format: .xml, options: 0)
        default:
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a data format.")
        }
        do {
            try result.write(to: output, options: .atomic)
        } catch {
            throw EngineError(code: "write", message: "The data could not be written.")
        }
    }

    private static func string(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseJSON(_ data: Data) throws -> Any {
        let cleaned = string(data).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try JSONSerialization.jsonObject(with: Data(cleaned.utf8), options: [.fragmentsAllowed])
        } catch {
            throw EngineError(code: "invalid", message: "The JSON file could not be read.")
        }
    }

    private static func parsePlist(_ data: Data) throws -> Any {
        do {
            return try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw EngineError(code: "invalid", message: "The property list could not be read.")
        }
    }

    private final class XMLTreeDelegate: NSObject, XMLParserDelegate {
        var root: [String: Any] = [:]
        private var stack: [[String: Any]] = []
        private var text = ""
        private var currentKey = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            currentKey = elementName
            text = ""
            stack.append([:])
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let children = stack.popLast() ?? [:]
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let value: Any = children.isEmpty ? trimmed : children
            if stack.isEmpty {
                root[elementName] = value
            } else {
                var parent = stack.removeLast()
                if let existing = parent[elementName] {
                    if var array = existing as? [Any] {
                        array.append(value)
                        parent[elementName] = array
                    } else {
                        parent[elementName] = [existing, value]
                    }
                } else {
                    parent[elementName] = value
                }
                stack.append(parent)
            }
            text = ""
        }
    }

    private static func parseXML(_ data: Data) throws -> Any {
        let delegate = XMLTreeDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.root.isEmpty else {
            throw EngineError(code: "invalid", message: "The XML file could not be read.")
        }
        return delegate.root
    }

    private static func jsonCompatible(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, item) in dict { result[key] = jsonCompatible(item) }
            return result
        }
        if let array = value as? [Any] { return array.map(jsonCompatible) }
        if let date = value as? Date { return ISO8601DateFormatter().string(from: date) }
        if let data = value as? Data { return data.base64EncodedString() }
        return value
    }

    // MARK: - YAML

    private static func parseYAML(_ text: String) throws -> Any {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [:] }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                return json
            }
        }
        var lines = trimmed.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        lines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return [:] }
        var index = 0
        let value = try yamlBlock(lines, index: &index, indent: yamlIndent(lines[0]))
        return value
    }

    private static func yamlIndent(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 } else { break }
        }
        return count
    }

    private static func yamlBlock(_ lines: [String], index: inout Int, indent: Int) throws -> Any {
        if index >= lines.count { return [:] }
        let first = lines[index].trimmingCharacters(in: .whitespaces)
        if first.hasPrefix("- ") || first == "-" {
            var array: [Any] = []
            while index < lines.count, yamlIndent(lines[index]) == indent {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("-") else { break }
                let rest = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                index += 1
                if rest.isEmpty, index < lines.count, yamlIndent(lines[index]) > indent {
                    array.append(try yamlBlock(lines, index: &index, indent: yamlIndent(lines[index])))
                } else {
                    array.append(yamlScalar(rest))
                }
            }
            return array
        }
        var dict: [String: Any] = [:]
        while index < lines.count, yamlIndent(lines[index]) == indent {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else {
                index += 1
                continue
            }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            index += 1
            if rest.isEmpty {
                if index < lines.count, yamlIndent(lines[index]) > indent {
                    dict[key] = try yamlBlock(lines, index: &index, indent: yamlIndent(lines[index]))
                } else {
                    dict[key] = ""
                }
            } else {
                dict[key] = yamlScalar(rest)
            }
        }
        return dict
    }

    private static func yamlScalar(_ text: String) -> Any {
        if text == "true" { return true }
        if text == "false" { return false }
        if text == "null" || text == "~" { return NSNull() }
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        if text.hasPrefix("'"), text.hasSuffix("'"), text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        if let int = Int(text) { return int }
        if let double = Double(text) { return double }
        return text
    }

    private static func emitYAML(_ value: Any, indent: Int = 0) -> String {
        let pad = String(repeating: " ", count: indent)
        if let dict = value as? [String: Any] {
            if dict.isEmpty { return pad + "{}\n" }
            var lines: [String] = []
            for key in dict.keys.sorted() {
                guard let item = dict[key] else { continue }
                if item is [String: Any] || item is [Any] {
                    lines.append("\(pad)\(key):")
                    lines.append(emitYAML(item, indent: indent + 2).trimmingCharacters(in: .newlines))
                } else {
                    lines.append("\(pad)\(key): \(yamlScalarText(item))")
                }
            }
            return lines.joined(separator: "\n") + "\n"
        }
        if let array = value as? [Any] {
            if array.isEmpty { return pad + "[]\n" }
            var lines: [String] = []
            for item in array {
                if item is [String: Any] || item is [Any] {
                    lines.append("\(pad)-")
                    lines.append(emitYAML(item, indent: indent + 2).trimmingCharacters(in: .newlines))
                } else {
                    lines.append("\(pad)- \(yamlScalarText(item))")
                }
            }
            return lines.joined(separator: "\n") + "\n"
        }
        return pad + yamlScalarText(value) + "\n"
    }

    private static func yamlScalarText(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let bool = value as? Bool { return bool ? "true" : "false" }
        if let number = value as? NSNumber { return number.stringValue }
        let text = String(describing: value)
        if text.contains(": ") || text.contains("#") || text.hasPrefix(" ") || text.hasSuffix(" ") || text.isEmpty {
            return "\"" + text.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return text
    }
}
