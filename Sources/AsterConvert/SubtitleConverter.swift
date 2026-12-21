import Foundation
import AsterCore

/// Built-in subtitle conversion for SRT, WebVTT and ASS with no engine.
enum SubtitleConverter {
    struct Cue {
        var start: Int
        var end: Int
        var text: String
    }

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard ["srt", "vtt", "ass"].contains(targetFormatID) else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Subtitle conversion to \(targetFormatID) is not supported.")
        }
        progress(0.1, "Reading subtitles…")
        let data = try Data(contentsOf: source)
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The subtitle file could not be read.")
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let ext = source.pathExtension.lowercased()
        let cues: [Cue]
        if ext == "ass" || ext == "ssa" || text.contains("[Events]") {
            cues = parseASS(text)
        } else if ext == "vtt" || text.contains("WEBVTT") {
            cues = parseBlockSubtitles(text, vtt: true)
        } else {
            cues = parseBlockSubtitles(text, vtt: false)
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing subtitles…")
        let rendered: String
        switch targetFormatID {
        case "srt": rendered = writeSRT(cues)
        case "vtt": rendered = writeVTT(cues)
        default: rendered = writeASS(cues)
        }
        try Data(rendered.utf8).write(to: output, options: .atomic)
        progress(0.95, "Writing output…")
    }

    // MARK: - Parsing

    private static func parseBlockSubtitles(_ text: String, vtt: Bool) -> [Cue] {
        var cues: [Cue] = []
        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if line.isEmpty { continue }
            if vtt, line == "WEBVTT" || line.hasPrefix("NOTE") || line.hasPrefix("STYLE") || line.hasPrefix("REGION") {
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
                continue
            }
            var timingLine = line
            if !timingLine.contains("-->"), index < lines.count {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if next.contains("-->") {
                    timingLine = next
                    index += 1
                } else {
                    continue
                }
            }
            guard let arrow = timingLine.range(of: "-->") else { continue }
            let startText = String(timingLine[..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
            let endPart = String(timingLine[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
            let endToken = endPart.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? endPart
            let start = parseTimestamp(startText) ?? 0
            let end = parseTimestamp(endToken) ?? start
            var textLines: [String] = []
            while index < lines.count {
                let current = lines[index].trimmingCharacters(in: .newlines)
                if current.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if current.contains("-->") && textLines.isEmpty { break }
                textLines.append(stripTags(current))
                index += 1
            }
            if !textLines.isEmpty {
                cues.append(Cue(start: start, end: max(start, end), text: textLines.joined(separator: "\n")))
            }
        }
        return cues
    }

    private static func parseASS(_ text: String) -> [Cue] {
        var cues: [Cue] = []
        var inEvents = false
        var formatFields: [String] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inEvents = line.lowercased() == "[events]"
                continue
            }
            guard inEvents else { continue }
            if line.lowercased().hasPrefix("format:") {
                let rest = String(line.dropFirst(7))
                formatFields = rest.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard line.lowercased().hasPrefix("dialogue:") else { continue }
            let body = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
            let fields: [String]
            if formatFields.isEmpty {
                fields = body.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            } else {
                fields = splitFields(body, count: formatFields.count)
            }
            let names = formatFields.isEmpty
                ? ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
                : formatFields
            func value(_ name: String) -> String {
                guard let idx = names.firstIndex(of: name), idx < fields.count else { return "" }
                return fields[idx].trimmingCharacters(in: .whitespaces)
            }
            let start = parseTimestamp(value("start")) ?? 0
            let end = parseTimestamp(value("end")) ?? start
            let rawText = value("text")
            var cleaned = rawText.replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
            cleaned = cleaned.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
            let textValue = stripTags(cleaned)
            if !textValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cues.append(Cue(start: start, end: max(start, end), text: textValue))
            }
        }
        return cues
    }

    private static func splitFields(_ body: String, count: Int) -> [String] {
        guard count > 1 else { return [body] }
        var fields: [String] = []
        var current = ""
        var splits = 0
        for character in body {
            if character == "," && splits < count - 1 {
                fields.append(current)
                current = ""
                splits += 1
            } else {
                current.append(character)
            }
        }
        fields.append(current)
        while fields.count < count { fields.append("") }
        return fields
    }

    private static func stripTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
    }

    private static func parseTimestamp(_ raw: String) -> Int? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        let mainParts = cleaned.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        let dotParts = mainParts[0].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let clock = dotParts[0].split(separator: ":")
        guard clock.count >= 2, clock.count <= 3 else { return nil }
        let hours = clock.count == 3 ? Int(clock[0]) : 0
        let minutes = Int(clock[clock.count - 2])
        let seconds = Int(clock[clock.count - 1])
        guard let hours, let minutes, let seconds else { return nil }
        var millis = 0
        if mainParts.count > 1, let fractional = Int(mainParts[1].prefix(3)) {
            let digits = mainParts[1].prefix(3).count
            millis = fractional * (digits == 1 ? 100 : (digits == 2 ? 10 : 1))
        } else if dotParts.count > 1, let fractional = Int(dotParts[1].prefix(3)) {
            let digits = dotParts[1].prefix(3).count
            millis = fractional * (digits == 1 ? 100 : (digits == 2 ? 10 : 1))
        }
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis
    }

    // MARK: - Writing

    private static func clock(_ millis: Int, separator: Character) -> String {
        let total = max(0, millis)
        let hours = total / 3_600_000
        let minutes = (total % 3_600_000) / 60_000
        let seconds = (total % 60_000) / 1000
        let ms = total % 1000
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, seconds, String(separator), ms)
    }

    private static func writeSRT(_ cues: [Cue]) -> String {
        var lines: [String] = []
        for (index, cue) in cues.enumerated() {
            lines.append("\(index + 1)")
            lines.append("\(clock(cue.start, separator: ",")) --> \(clock(cue.end, separator: ","))")
            lines.append(cue.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func writeVTT(_ cues: [Cue]) -> String {
        var lines = ["WEBVTT", ""]
        for cue in cues {
            lines.append("\(clock(cue.start, separator: ".")) --> \(clock(cue.end, separator: "."))")
            lines.append(cue.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func writeASS(_ cues: [Cue]) -> String {
        func assClock(_ millis: Int) -> String {
            let total = max(0, millis)
            let hours = total / 3_600_000
            let minutes = (total % 3_600_000) / 60_000
            let seconds = (total % 60_000) / 1000
            let centis = (total % 1000) / 10
            return String(format: "%d:%02d:%02d.%02d", hours, minutes, seconds, centis)
        }
        var lines = [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: 1920",
            "PlayResY: 1080",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,20,20,20,1",
            "",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
        ]
        for cue in cues {
            let text = cue.text.replacingOccurrences(of: "\n", with: "\\N")
            lines.append("Dialogue: 0,\(assClock(cue.start)),\(assClock(cue.end)),Default,,0,0,0,,\(text)")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
