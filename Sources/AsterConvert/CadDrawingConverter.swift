import Foundation
import AsterCore

/// Built-in line drawing conversion for Gerber and G-code files to SVG and
/// PDF. It parses only move and draw commands and never runs anything from
/// the source file.
enum CadDrawingConverter {
    struct Segment {
        var x1: Double
        var y1: Double
        var x2: Double
        var y2: Double
        var width: Double
    }

    struct Flash {
        var x: Double
        var y: Double
        var size: Double
    }

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard ["svg", "pdf"].contains(targetFormatID) else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "CAD drawing conversion to \(targetFormatID) is not supported.")
        }
        progress(0.1, "Reading drawing…")
        let data = try Data(contentsOf: source)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The drawing file could not be read.")
        }
        if isCancelled() { throw EngineError.cancelled }
        let ext = source.pathExtension.lowercased()
        let isGerber = ["gbr", "ger", "gtl", "gbl", "gts", "gto", "gko", "drl"].contains(ext) || source.lastPathComponent.lowercased().contains("gerber")
        let drawing = isGerber ? parseGerber(text) : parseGCode(text)
        guard !drawing.segments.isEmpty || !drawing.flashes.isEmpty else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The drawing has no drawable moves.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.5, "Drawing vector output…")
        let bounds = boundsOf(drawing)
        switch targetFormatID {
        case "svg":
            let svg = renderSVG(drawing, bounds: bounds)
            try Data(svg.utf8).write(to: output, options: .atomic)
        default:
            let pdf = renderPDF(drawing, bounds: bounds)
            try Data(pdf).write(to: output, options: .atomic)
        }
        progress(0.9, "Writing output…")
    }

    // MARK: - Parsing

    private static func parseGCode(_ text: String) -> (segments: [Segment], flashes: [Flash]) {
        var segments: [Segment] = []
        var flashes: [Flash] = []
        var currentX = 0.0
        var currentY = 0.0
        var absolute = true
        var scale = 1.0
        var motion = 0
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine
            if let semicolon = line.firstIndex(of: ";") { line = String(line[..<semicolon]) }
            line = line.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
            let tokens = line.uppercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard !tokens.isEmpty else { continue }
            var words: [(Character, Double)] = []
            for token in tokens {
                guard let letter = token.first, let value = Double(token.dropFirst()) else { continue }
                words.append((letter, value))
            }
            for (letter, value) in words {
                switch letter {
                case "G":
                    let code = Int(value)
                    if code == 20 { scale = 25.4 }
                    if code == 21 { scale = 1.0 }
                    if code == 90 { absolute = true }
                    if code == 91 { absolute = false }
                    if code == 0 || code == 1 || code == 2 || code == 3 { motion = code }
                case "X", "Y":
                    continue
                default:
                    break
                }
            }
            var nextX = currentX
            var nextY = currentY
            var hasCoordinate = false
            for (letter, value) in words {
                if letter == "X" {
                    nextX = absolute ? value * scale : currentX + value * scale
                    hasCoordinate = true
                } else if letter == "Y" {
                    nextY = absolute ? value * scale : currentY + value * scale
                    hasCoordinate = true
                }
            }
            guard hasCoordinate else { continue }
            if motion == 1 || motion == 2 || motion == 3 {
                if currentX != nextX || currentY != nextY {
                    segments.append(Segment(x1: currentX, y1: currentY, x2: nextX, y2: nextY, width: 0.4))
                }
            }
            currentX = nextX
            currentY = nextY
        }
        return (segments, flashes)
    }

    private static func parseGerber(_ text: String) -> (segments: [Segment], flashes: [Flash]) {
        var segments: [Segment] = []
        var flashes: [Flash] = []
        var xDecimals = 4
        var yDecimals = 4
        var scale = 1.0
        var apertureSizes: [Int: Double] = [:]
        var currentAperture = 10
        var currentX = 0.0
        var currentY = 0.0
        var currentWidth = 0.4
        let statements = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "*")
        for raw in statements {
            var statement = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if statement.isEmpty { continue }
            if statement.hasPrefix("%") { statement.removeFirst() }
            if statement.hasSuffix("%") { statement.removeLast() }
            statement = statement.trimmingCharacters(in: .whitespacesAndNewlines)
            if statement.isEmpty { continue }
            if statement.hasPrefix("FS") {
                if let range = statement.range(of: "X") {
                    let digits = statement[range.upperBound...].prefix { $0.isNumber }
                    if let value = Int(digits) { xDecimals = max(0, value - 1) }
                }
                if let range = statement.range(of: "Y") {
                    let digits = statement[range.upperBound...].prefix { $0.isNumber }
                    if let value = Int(digits) { yDecimals = max(0, value - 1) }
                }
                continue
            }
            if statement.hasPrefix("MO") {
                if statement.contains("IN") { scale = 25.4 }
                continue
            }
            if statement.hasPrefix("ADD") {
                let rest = statement.dropFirst(3)
                let digits = rest.prefix { $0.isNumber }
                if let number = Int(digits), let comma = rest.firstIndex(of: ","),
                   let size = Double(rest[rest.index(after: comma)...].prefix { $0.isNumber || $0 == "." }) {
                    apertureSizes[number] = size * scale
                }
                continue
            }
            if statement.hasPrefix("G04") { continue }
            if statement.hasPrefix("M02") || statement.hasPrefix("M00") { break }
            var activeD: Int?
            if let dRange = statement.range(of: "D", options: .backwards) {
                let digits = statement[dRange.upperBound...].prefix { $0.isNumber }
                if let number = Int(digits), number >= 10 {
                    currentAperture = number
                    currentWidth = apertureSizes[number] ?? 0.4
                    if number >= 10 { activeD = number }
                }
            }
            var nextX = currentX
            var nextY = currentY
            var hasCoordinate = false
            let upper = statement.uppercased()
            if let xRange = upper.range(of: "X") {
                let digits = upper[xRange.upperBound...].prefix { $0.isNumber || $0 == "-" || $0 == "+" }
                if let value = Double(digits) { nextX = value / pow(10.0, Double(xDecimals)) * scale; hasCoordinate = true }
            }
            if let yRange = upper.range(of: "Y") {
                let digits = upper[yRange.upperBound...].prefix { $0.isNumber || $0 == "-" || $0 == "+" }
                if let value = Double(digits) { nextY = value / pow(10.0, Double(yDecimals)) * scale; hasCoordinate = true }
            }
            if let dRange = statement.range(of: "D", options: .backwards) {
                let digits = statement[dRange.upperBound...].prefix { $0.isNumber }
                if let code = Int(digits), code == 1 || code == 2 || code == 3 {
                    if code == 1 {
                        if currentX != nextX || currentY != nextY {
                            segments.append(Segment(x1: currentX, y1: currentY, x2: nextX, y2: nextY, width: currentWidth))
                        }
                    } else if code == 3 {
                        flashes.append(Flash(x: nextX, y: nextY, size: currentWidth))
                    }
                    currentX = nextX
                    currentY = nextY
                    continue
                }
            }
            if hasCoordinate && activeD == nil {
                currentX = nextX
                currentY = nextY
            }
        }
        return (segments, flashes)
    }

    // MARK: - Rendering

    private static func boundsOf(_ drawing: (segments: [Segment], flashes: [Flash])) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for segment in drawing.segments {
            let pad = max(segment.width / 2, 0.1)
            minX = min(minX, segment.x1 - pad, segment.x2 - pad)
            maxX = max(maxX, segment.x1 + pad, segment.x2 + pad)
            minY = min(minY, segment.y1 - pad, segment.y2 - pad)
            maxY = max(maxY, segment.y1 + pad, segment.y2 + pad)
        }
        for flash in drawing.flashes {
            let pad = max(flash.size / 2, 0.1)
            minX = min(minX, flash.x - pad)
            maxX = max(maxX, flash.x + pad)
            minY = min(minY, flash.y - pad)
            maxY = max(maxY, flash.y + pad)
        }
        if minX > maxX || minY > maxY { return (0, 0, 100, 100) }
        return (minX, minY, maxX, maxY)
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private static func renderSVG(_ drawing: (segments: [Segment], flashes: [Flash]), bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)) -> String {
        let width = max(1, bounds.maxX - bounds.minX)
        let height = max(1, bounds.maxY - bounds.minY)
        func px(_ x: Double) -> Double { x - bounds.minX }
        func py(_ y: Double) -> Double { bounds.maxY - y }
        var body: [String] = []
        for segment in drawing.segments {
            let lineWidth = max(0.2, segment.width)
            body.append("<line x1=\"\(fmt(px(segment.x1)))\" y1=\"\(fmt(py(segment.y1)))\" x2=\"\(fmt(px(segment.x2)))\" y2=\"\(fmt(py(segment.y2)))\" stroke=\"black\" stroke-width=\"\(fmt(lineWidth))\" stroke-linecap=\"round\"/>")
        }
        for flash in drawing.flashes {
            let radius = max(0.1, flash.size / 2)
            body.append("<circle cx=\"\(fmt(px(flash.x)))\" cy=\"\(fmt(py(flash.y)))\" r=\"\(fmt(radius))\" fill=\"black\"/>")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(fmt(width)) \(fmt(height))" width="\(fmt(width))mm" height="\(fmt(height))mm">
        <rect x="0" y="0" width="\(fmt(width))" height="\(fmt(height))" fill="white"/>
        \(body.joined(separator: "\n"))
        </svg>
        """
    }

    private static func renderPDF(_ drawing: (segments: [Segment], flashes: [Flash]), bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)) -> Data {
        let width = max(1, bounds.maxX - bounds.minX)
        let height = max(1, bounds.maxY - bounds.minY)
        // Fit the drawing into a single A4-sized page while keeping aspect.
        let pageWidth: Double = 595
        let pageHeight: Double = 842
        let margin: Double = 24
        let scale = min((pageWidth - 2 * margin) / width, (pageHeight - 2 * margin) / height)
        let offsetX = (pageWidth - width * scale) / 2
        let offsetY = (pageHeight - height * scale) / 2
        func px(_ x: Double) -> Double { offsetX + (x - bounds.minX) * scale }
        func py(_ y: Double) -> Double { offsetY + (y - bounds.minY) * scale }
        var stream = ""
        for segment in drawing.segments {
            let w = max(0.2, segment.width) * scale
            stream += "\(fmt(w)) w\n"
            stream += "\(fmt(px(segment.x1))) \(fmt(py(segment.y1))) m\n"
            stream += "\(fmt(px(segment.x2))) \(fmt(py(segment.y2))) l\nS\n"
        }
        for flash in drawing.flashes {
            let size = max(0.2, flash.size) * scale
            stream += "\(fmt(px(flash.x) - size / 2)) \(fmt(py(flash.y) - size / 2)) \(fmt(size)) \(fmt(size)) re f\n"
        }
        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(fmt(pageWidth)) \(fmt(pageHeight))] /Contents 4 0 R /Resources << >> >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)endstream"
        ]
        var data = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(contentsOf: Array("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xrefOffset = data.count
        data.append(contentsOf: Array("xref\n0 \(objects.count + 1)\n".utf8))
        data.append(contentsOf: Array("0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() {
            data.append(contentsOf: Array(String(format: "%010d 00000 n \n", offset).utf8))
        }
        data.append(contentsOf: Array("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8))
        return data
    }
}
