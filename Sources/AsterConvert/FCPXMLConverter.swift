import Foundation

/// Reads a Final Cut Pro XML document and writes plain XML. Uses now
/// external tools and never modifies the source.
enum FCPXMLConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard targetFormatID == "xml" else {
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not an FCPXML target.")
        }
        if isCancelled() { throw EngineError.cancelled }
        var url = source
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue {
            let candidate = source.appendingPathComponent("Info.fcpxml")
            if FileManager.default.fileExists(atPath: candidate.path) {
                url = candidate
            } else {
                throw EngineError(code: "read", message: "The FCPXML package has no Info.fcpxml file.")
            }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” cannot be read.")
        }
        progress(0.4, "Reading FCPXML…")
        var text = String(data: data, encoding: .utf8) ?? ""
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<") else {
            throw EngineError(code: "invalid", message: "“\(source.lastPathComponent)” is not an XML document.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.8, "Writing XML…")
        do {
            try (trimmed + "\n").write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The XML could not be written.")
        }
    }
}
