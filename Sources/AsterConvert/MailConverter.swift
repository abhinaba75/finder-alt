import Foundation

/// Reads EML, MSG, MBOX and PST mail files and writes plain text or HTML.
/// Uses only Foundation. MSG and PST files are best-effort text readers for
/// export, so they never run a file in place.
enum MailConverter {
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
        progress(0.3, "Reading mail…")
        let ext = source.pathExtension.lowercased()
        let messages: [MailMessage]
        switch ext {
        case "eml":
            messages = [parseEML(data)]
        case "mbox":
            messages = parseMBOX(data)
        case "msg":
            messages = [parseBinaryMail(data, fallbackSubject: source.deletingPathExtension().lastPathComponent)]
        case "pst":
            messages = parsePST(data)
        default:
            throw EngineError(code: "unsupported", message: "\((ext.isEmpty ? "This file" : ".\(ext)")) is not a mail format.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing \(targetFormatID.uppercased())…")
        let result: String
        switch targetFormatID {
        case "text":
            result = plainText(messages)
        case "html":
            result = html(messages, title: source.deletingPathExtension().lastPathComponent)
        default:
            throw EngineError(code: "unsupported", message: "Mail cannot convert to \(targetFormatID).")
        }
        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The mail text could not be written.")
        }
    }

    private struct MailMessage {
        var subject = ""
        var from = ""
        var to = ""
        var date = ""
        var body = ""
    }

    private static func decode(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        if let latin = String(data: data, encoding: .isoLatin1) { return latin }
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseEML(_ data: Data) -> MailMessage {
        let raw = decode(data)
        return parseMailBlock(raw)
    }

    private static func parseMailBlock(_ raw: String) -> MailMessage {
        var message = MailMessage()
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.components(separatedBy: "\n\n")
        let header = parts.first ?? normalized
        let body = parts.dropFirst().joined(separator: "\n\n")
        for line in header.components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "subject": message.subject = decodeHeader(value)
            case "from": message.from = decodeHeader(value)
            case "to": message.to = decodeHeader(value)
            case "date": message.date = value
            default: break
            }
        }
        message.body = decodeBody(body)
        return message
    }

    private static func decodeHeader(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        // Join RFC 2047 encoded words when possible; keep the raw text otherwise.
        return value
            .replacingOccurrences(of: "?=\n =?", with: "?==?")
            .replacingOccurrences(of: "?= =?", with: "?==?")
    }

    private static func decodeBody(_ body: String) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("<html") || trimmed.contains("<body") {
            return stripTags(trimmed)
        }
        if trimmed.contains("Content-Transfer-Encoding: base64") {
            let lines = body.components(separatedBy: .newlines).filter { !$0.contains(":") }
            if let data = Data(base64Encoded: lines.joined().filter { !$0.isWhitespace }) {
                return decode(data)
            }
        }
        return body
            .replacingOccurrences(of: "=3D", with: "=")
            .replacingOccurrences(of: "=\n", with: "")
    }

    private static func parseMBOX(_ data: Data) -> [MailMessage] {
        let raw = decode(data).replacingOccurrences(of: "\r\n", with: "\n")
        var blocks: [String] = []
        var current: [String] = []
        for line in raw.components(separatedBy: "\n") {
            if line.hasPrefix("From ") && !current.isEmpty {
                blocks.append(current.joined(separator: "\n"))
                current = []
            } else if line.hasPrefix("From ") {
                continue
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
        return blocks.map(parseMailBlock)
    }

    private static func parseBinaryMail(_ data: Data, fallbackSubject: String) -> MailMessage {
        let strings = printableStrings(from: data, wide: true)
        var message = MailMessage()
        message.subject = fallbackSubject
        var bodyLines: [String] = []
        for text in strings {
            let lower = text.lowercased()
            if lower.hasPrefix("subject:") {
                message.subject = String(text.dropFirst("subject:".count)).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("from:") {
                message.from = String(text.dropFirst("from:".count)).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("to:") {
                message.to = String(text.dropFirst("to:".count)).trimmingCharacters(in: .whitespaces)
            } else if text.count >= 2 {
                bodyLines.append(text)
            }
        }
        message.body = bodyLines.joined(separator: "\n")
        return message
    }

    private static func parsePST(_ data: Data) -> [MailMessage] {
        let strings = printableStrings(from: data, wide: true)
        var messages: [MailMessage] = []
        var current = MailMessage()
        var body: [String] = []
        func flush() {
            guard !body.isEmpty || !current.subject.isEmpty else { return }
            current.body = body.joined(separator: "\n")
            messages.append(current)
            current = MailMessage()
            body = []
        }
        for text in strings {
            let lower = text.lowercased()
            if lower.hasPrefix("subject:") {
                flush()
                current.subject = String(text.dropFirst("subject:".count)).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("from:") {
                current.from = String(text.dropFirst("from:".count)).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("to:") {
                current.to = String(text.dropFirst("to:".count)).trimmingCharacters(in: .whitespaces)
            } else if text.count >= 4 {
                body.append(text)
            }
        }
        flush()
        if messages.isEmpty {
            let strings = printableStrings(from: data, wide: false).filter { $0.count >= 4 }
            if !strings.isEmpty {
                var message = MailMessage()
                message.subject = "Mail archive"
                message.body = strings.joined(separator: "\n")
                messages.append(message)
            }
        }
        return messages
    }

    /// Extracts readable text runs from a binary container. Wide strings are
    /// UTF-16LE runs, narrow strings are ASCII runs.
    private static func printableStrings(from data: Data, wide: Bool) -> [String] {
        var results: [String] = []
        let bytes = [UInt8](data)
        if wide {
            var units: [UInt16] = []
            func flush() {
                guard units.count >= 3, let text = String(data: Data(bytes: units, count: units.count * 2), encoding: .utf16LittleEndian) else {
                    units.removeAll()
                    return
                }
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { results.append(cleaned) }
                units.removeAll()
            }
            var index = 0
            while index + 1 < bytes.count {
                let unit = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                if unit == 9 || unit == 10 || unit == 13 || (unit >= 32 && unit < 0xD800) {
                    units.append(unit)
                } else {
                    flush()
                }
                index += 2
            }
            flush()
        } else {
            var current = ""
            for byte in bytes {
                if byte == 9 || byte == 10 || byte == 13 || (byte >= 32 && byte < 127) {
                    current.append(Character(UnicodeScalar(byte)))
                } else {
                    if current.count >= 4 { results.append(current) }
                    current = ""
                }
            }
            if current.count >= 4 { results.append(current) }
        }
        return results
    }

    private static func stripTags(_ html: String) -> String {
        var result = ""
        var inTag = false
        for ch in html {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { result.append(ch) }
        }
        return result
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }

    private static func plainText(_ messages: [MailMessage]) -> String {
        var parts: [String] = []
        for message in messages {
            var lines: [String] = []
            if !message.subject.isEmpty { lines.append("Subject: \(message.subject)") }
            if !message.from.isEmpty { lines.append("From: \(message.from)") }
            if !message.to.isEmpty { lines.append("To: \(message.to)") }
            if !message.date.isEmpty { lines.append("Date: \(message.date)") }
            if !lines.isEmpty { lines.append("") }
            lines.append(message.body.trimmingCharacters(in: .whitespacesAndNewlines))
            parts.append(lines.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n---\n\n") + "\n"
    }

    private static func html(_ messages: [MailMessage], title: String) -> String {
        let escTitle = escapeHTML(title)
        var body = ""
        for message in messages {
            body += "<article>\n"
            if !message.subject.isEmpty { body += "<h2>\(escapeHTML(message.subject))</h2>\n" }
            var headers: [String] = []
            if !message.from.isEmpty { headers.append("From: \(escapeHTML(message.from))") }
            if !message.to.isEmpty { headers.append("To: \(escapeHTML(message.to))") }
            if !message.date.isEmpty { headers.append("Date: \(escapeHTML(message.date))") }
            if !headers.isEmpty { body += "<p>" + headers.joined(separator: "<br>") + "</p>\n" }
            body += "<pre>\(escapeHTML(message.body))</pre>\n"
            body += "</article>\n"
        }
        return "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(escTitle)</title>\n</head>\n<body>\n\(body)</body>\n</html>\n"
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
