import Foundation

/// Plain text codecs between TXT, Markdown and HTML. No external tools.
enum TextCodec {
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
        guard let text = decode(data) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” is not text this Mac can read.")
        }
        let sourceKind = sourceKind(for: source)
        progress(0.4, "Converting text…")
        if isCancelled() { throw EngineError.cancelled }

        let result: String
        switch targetFormatID {
        case "text":
            result = plainText(from: text, source: sourceKind)
        case "markdown":
            result = markdown(from: text, source: sourceKind)
        case "html":
            result = html(from: text, source: sourceKind, title: source.deletingPathExtension().lastPathComponent)
        default:
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a text format.")
        }

        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The text could not be written to “\(output.lastPathComponent)”.")
        }
    }

    // MARK: Decoding

    private enum SourceKind {
        case text
        case markdown
        case html
    }

    private static func sourceKind(for url: URL) -> SourceKind {
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "mdx", "rmd": return .markdown
        case "html", "htm", "xhtml": return .html
        default: return .text
        }
    }

    private static func decode(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(data: data, encoding: .isoLatin1)
    }

    // MARK: Target formats

    private static func plainText(from text: String, source: SourceKind) -> String {
        switch source {
        case .text: return text
        case .markdown: return stripMarkdown(text)
        case .html: return stripHTML(text)
        }
    }

    private static func markdown(from text: String, source: SourceKind) -> String {
        switch source {
        case .text, .markdown: return text
        case .html: return stripHTML(text)
        }
    }

    private static func html(from text: String, source: SourceKind, title: String) -> String {
        let body: String
        switch source {
        case .text:
            body = "<pre>\(escapeHTML(text))</pre>"
        case .markdown:
            body = markdownToHTML(text)
        case .html:
            return text
        }
        let safeTitle = escapeHTML(title)
        return "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(safeTitle)</title>\n</head>\n<body>\n\(body)\n</body>\n</html>\n"
    }

    // MARK: Markdown to HTML

    private static func markdownToHTML(_ text: String) -> String {
        var html: [String] = []
        var paragraph: [String] = []
        var listKind: String?
        var inCodeBlock = false
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: " ")
            html.append("<p>\(inlineMarkdown(joined))</p>")
            paragraph.removeAll()
        }

        func closeList() {
            if let kind = listKind {
                html.append("</\(kind)>")
                listKind = nil
            }
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    let escaped = escapeHTML(codeLines.joined(separator: "\n"))
                    html.append("<pre><code>\(escaped)</code></pre>")
                    codeLines.removeAll()
                    inCodeBlock = false
                } else {
                    flushParagraph()
                    closeList()
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeLines.append(rawLine)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                closeList()
                continue
            }

            if let heading = headingMatch(trimmed) {
                flushParagraph()
                closeList()
                html.append("<h\(heading.level)>\(inlineMarkdown(heading.text))</h\(heading.level)>")
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                closeList()
                html.append("<hr>")
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                if listKind != "ul" {
                    closeList()
                    html.append("<ul>")
                    listKind = "ul"
                }
                html.append("<li>\(inlineMarkdown(String(trimmed.dropFirst(2))))</li>")
                continue
            }
            if let ordered = orderedListMatch(trimmed) {
                flushParagraph()
                if listKind != "ol" {
                    closeList()
                    html.append("<ol>")
                    listKind = "ol"
                }
                html.append("<li>\(inlineMarkdown(ordered))</li>")
                continue
            }
            if trimmed.hasPrefix("> ") {
                flushParagraph()
                closeList()
                html.append("<blockquote>\(inlineMarkdown(String(trimmed.dropFirst(2))))</blockquote>")
                continue
            }
            closeList()
            paragraph.append(trimmed)
        }

        if inCodeBlock {
            let escaped = escapeHTML(codeLines.joined(separator: "\n"))
            html.append("<pre><code>\(escaped)</code></pre>")
        }
        flushParagraph()
        closeList()
        return html.joined(separator: "\n")
    }

    private static func headingMatch(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard level >= 1, level <= 6 else { return nil }
        let rest = line.dropFirst(level)
        guard rest.hasPrefix(" ") else { return nil }
        return (level, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func orderedListMatch(_ line: String) -> String? {
        guard let dot = line.firstIndex(of: "."), dot != line.startIndex else { return nil }
        let number = line[line.startIndex..<dot]
        guard number.allSatisfy(\.isNumber) else { return nil }
        let rest = line[line.index(after: dot)...]
        guard rest.hasPrefix(" ") else { return nil }
        return String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    private static func inlineMarkdown(_ text: String) -> String {
        var result = escapeHTML(text)
        result = replace(result, pattern: "`([^`]+)`", template: "<code>$1</code>")
        result = replace(result, pattern: "\\*\\*([^*]+)\\*\\*", template: "<strong>$1</strong>")
        result = replace(result, pattern: "__([^_]+)__", template: "<strong>$1</strong>")
        result = replace(result, pattern: "~~([^~]+)~~", template: "<del>$1</del>")
        result = replace(result, pattern: "(?<![\\w*])\\*([^*]+)\\*", template: "<em>$1</em>")
        result = replace(result, pattern: "\\[([^\\]]+)\\]\\(([^)\\s]+)\\)", template: "<a href=\"$2\">$1</a>")
        return result
    }

    // MARK: Markdown and HTML to plain text

    private static func stripMarkdown(_ text: String) -> String {
        var lines: [String] = []
        var inCodeBlock = false
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock {
                lines.append(rawLine)
                continue
            }
            var line = rawLine
            if let heading = headingMatch(trimmed) {
                line = heading.text
            } else if trimmed.hasPrefix("> ") {
                line = String(trimmed.dropFirst(2))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                line = "• " + String(trimmed.dropFirst(2))
            } else if let ordered = orderedListMatch(trimmed) {
                line = ordered
            } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                continue
            }
            line = replace(line, pattern: "!\\[([^\\]]*)\\]\\([^)]*\\)", template: "$1")
            line = replace(line, pattern: "\\[([^\\]]+)\\]\\([^)]*\\)", template: "$1")
            line = replace(line, pattern: "`([^`]+)`", template: "$1")
            line = replace(line, pattern: "\\*\\*([^*]+)\\*\\*", template: "$1")
            line = replace(line, pattern: "__([^_]+)__", template: "$1")
            line = replace(line, pattern: "~~([^~]+)~~", template: "$1")
            line = replace(line, pattern: "(?<![\\w*])\\*([^*]+)\\*", template: "$1")
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static func stripHTML(_ text: String) -> String {
        var result = text
        result = replace(result, pattern: "(?is)<(script|style)[^>]*>.*?</\\1>", template: " ")
        result = replace(result, pattern: "(?i)<br\\s*/?>", template: "\n")
        result = replace(result, pattern: "(?i)</(p|div|li|h[1-6]|tr|section|article|blockquote|pre)>", template: "\n")
        result = replace(result, pattern: "(?s)<[^>]+>", template: "")
        result = result
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        let lines = result.components(separatedBy: .newlines).map { line -> String in
            line.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        result = lines.joined(separator: "\n")
        result = replace(result, pattern: "\\n{3,}", template: "\n\n")
        return result.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    // MARK: Helpers

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func replace(_ text: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}


// MARK: - Batch join

extension TextCodec {
    /// Joins several text files into one text, Markdown or HTML document.
    static func merge(
        sources: [URL],
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let total = Double(max(1, sources.count))
        var textParts: [String] = []
        var markdownParts: [String] = []
        var htmlSections: [String] = []
        for (index, source) in sources.enumerated() {
            if isCancelled() { throw EngineError.cancelled }
            progress(Double(index) / total * 0.7, "Reading \(source.lastPathComponent)…")
            guard let data = try? Data(contentsOf: source) else {
                throw EngineError(code: "read", message: "“\(source.lastPathComponent)” cannot be read.")
            }
            guard let text = decode(data) else {
                throw EngineError(code: "read", message: "“\(source.lastPathComponent)” is not text this Mac can read.")
            }
            let kind = sourceKind(for: source)
            let name = source.deletingPathExtension().lastPathComponent
            switch targetFormatID {
            case "text":
                textParts.append(plainText(from: text, source: kind))
            case "markdown":
                markdownParts.append("## \(name)\n\n\(markdown(from: text, source: kind))")
            case "html":
                htmlSections.append("<h2>\(escapeHTML(name))</h2>\n\(htmlBody(from: text, source: kind, title: name))")
            default:
                throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a text format.")
            }
        }
        if isCancelled() { throw EngineError.cancelled }
        let result: String
        switch targetFormatID {
        case "text":
            result = textParts.joined(separator: "\n\n")
        case "markdown":
            result = markdownParts.joined(separator: "\n\n")
        default:
            result = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>Joined Document</title>\n</head>\n<body>\n\(htmlSections.joined(separator: "\n"))\n</body>\n</html>\n"
        }
        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The text could not be written to “\(output.lastPathComponent)”.")
        }
    }

    private static func htmlBody(from text: String, source: SourceKind, title: String) -> String {
        let full = html(from: text, source: source, title: title)
        guard source != .html else { return full }
        if let range = full.range(of: "<body>\n"), let end = full.range(of: "\n</body>", range: range.upperBound..<full.endIndex) {
            return String(full[range.upperBound..<end.lowerBound])
        }
        return full
    }

}
