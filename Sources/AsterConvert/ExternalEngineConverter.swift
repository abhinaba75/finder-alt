import Foundation
import AsterCore

/// Runs optional external engines for the routes that are live in this slice.
/// The helper never downloads or installs an engine; it only launches an
/// already-detected copy by absolute path with no shell.
enum ExternalEngineConverter {
    static func convert(
        route: ConversionRoute,
        engineManager: ConversionEngineManager,
        source: URL,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard let engineID = route.engineID else {
            throw EngineError(code: "unsupported", message: "This route does not use an optional engine.")
        }
        guard let status = engineManager.status(for: engineID), let binaryPath = status.path else {
            let message = ConversionEngineGuidance.missingMessage(engineID: engineID)
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: message)
        }
        if status.state == .disabled {
            throw EngineError(
                code: ConversionErrorCode.unavailable.rawValue,
                message: ConversionEngineGuidance.disabledMessage(engineID: engineID)
            )
        }
        let binary = URL(fileURLWithPath: binaryPath)
        switch route.kind {
        case .libreOffice:
            try runLibreOffice(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        case .ghostscript:
            try runGhostscript(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        case .pandoc:
            try runPandoc(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        case .tesseract:
            try runTesseract(binary: binary, source: source, output: output, progress: progress, isCancelled: isCancelled)
        case .rhwp:
            try runHWPEngine(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled, engineName: "rhwp")
        case .unhwp:
            try runHWPEngine(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled, engineName: "Unhwp")
        case .officeToImage:
            try runOfficeToImage(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        case .ffmpeg:
            try runFFmpeg(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        case .calibre:
            try runCalibre(binary: binary, source: source, target: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
        default:
            throw EngineError(code: "unsupported", message: "This route does not use an external engine.")
        }
    }

    private static func runLibreOffice(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let filter: String
        switch target {
        case "docx", "pdf", "odt", "rtf", "xlsx", "xls", "ods", "csv", "pptx", "ppt", "odp":
            filter = target
        case "txt", "text":
            filter = "txt"
        case "html":
            filter = "html"
        default: throw EngineError(code: "unsupported", message: "LibreOffice cannot convert to \(target) in this slice.")
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("aster-lo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        progress(0.15, "Converting with LibreOffice…")
        let result = try runProcess(
            executable: binary,
            arguments: ["--headless", "--nologo", "--nodefault", "--nolockcheck", "--nofirststartwizard", "--convert-to", filter, "--outdir", work.path, source.path],
            isCancelled: isCancelled
        )
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0 else {
            throw EngineError(code: "invalid", message: failureMessage("LibreOffice", result.stderr))
        }
        let base = source.deletingPathExtension().lastPathComponent
        let expected = work.appendingPathComponent("\(base).\(filter)")
        let produced: URL
        if FileManager.default.fileExists(atPath: expected.path) {
            produced = expected
        } else if let first = try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first {
            produced = first
        } else {
            throw EngineError(code: "invalid", message: "LibreOffice did not write an output file.")
        }
        progress(0.85, "Writing output…")
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: produced)
        } else {
            try FileManager.default.moveItem(at: produced, to: output)
        }
    }

    private static func runOfficeToImage(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("aster-slide-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let pdf = work.appendingPathComponent("slide.pdf")
        try runLibreOffice(binary: binary, source: source, target: "pdf", output: pdf, progress: progress, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        try PDFConverter.pdfToImage(source: pdf, targetFormatID: target, output: output, progress: progress, isCancelled: isCancelled)
    }

    private static func runGhostscript(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let device: String
        var extra: [String] = []
        switch target {
        case "pdfa":
            device = "pdfwrite"
            extra = ["-dPDFA=2", "-dPDFACompatibilityPolicy=1", "-sColorConversionStrategy=RGB", "-sProcessColorModel=DeviceRGB"]
        case "eps":
            device = "eps2write"
        case "ps":
            device = "ps2write"
        default:
            throw EngineError(code: "unsupported", message: "Ghostscript cannot convert to \(target) in this slice.")
        }
        progress(0.15, "Converting with Ghostscript…")
        var arguments = ["-q", "-dNOPAUSE", "-dBATCH", "-dSAFER", "-sDEVICE=\(device)"]
        arguments.append(contentsOf: extra)
        arguments.append(contentsOf: ["-sOutputFile=\(output.path)", source.path])
        let result = try runProcess(executable: binary, arguments: arguments, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw EngineError(code: "invalid", message: failureMessage("Ghostscript", result.stderr))
        }
        progress(0.9, "Writing output…")
    }

    private static func runPandoc(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let from: String
        switch source.pathExtension.lowercased() {
        case "md", "markdown", "mdx", "rmd": from = "markdown"
        case "html", "htm", "xhtml": from = "html"
        case "rst": from = "rst"
        case "tex", "latex": from = "latex"
        default: from = "markdown"
        }
        let to: String
        switch target {
        case "docx": to = "docx"
        case "odt": to = "odt"
        case "html": to = "html"
        case "markdown": to = "markdown"
        case "rst": to = "rst"
        case "latex": to = "latex"
        case "text": to = "plain"
        default:
            throw EngineError(code: "unsupported", message: "Pandoc cannot convert to \(target) in this slice.")
        }
        progress(0.15, "Converting with Pandoc…")
        var arguments = ["-f", from, "-t", to, "-o", output.path]
        if to == "html" { arguments.append("-s") }
        arguments.append(source.path)
        let result = try runProcess(executable: binary, arguments: arguments, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw EngineError(code: "invalid", message: failureMessage("Pandoc", result.stderr))
        }
        progress(0.9, "Writing output…")
    }

    private static func runTesseract(
        binary: URL,
        source: URL,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("aster-ocr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let base = work.appendingPathComponent("ocr")
        progress(0.15, "Reading text with Tesseract…")
        let result = try runProcess(executable: binary, arguments: [source.path, base.path], isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        let produced = base.appendingPathExtension("txt")
        guard result.status == 0, FileManager.default.fileExists(atPath: produced.path) else {
            throw EngineError(code: "invalid", message: failureMessage("Tesseract", result.stderr))
        }
        progress(0.85, "Writing text…")
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: produced)
        } else {
            try FileManager.default.moveItem(at: produced, to: output)
        }
    }

    private static func runCalibre(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard ["epub", "pdf", "text"].contains(target) else {
            throw EngineError(code: "unsupported", message: "calibre cannot convert to \(target) in this slice.")
        }
        progress(0.15, "Converting with calibre…")
        let result = try runProcess(
            executable: binary,
            arguments: [source.path, output.path],
            isCancelled: isCancelled
        )
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw EngineError(code: "invalid", message: failureMessage("calibre", result.stderr))
        }
        progress(0.9, "Writing output…")
    }

    private static func runFFmpeg(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        progress(0.15, "Converting with FFmpeg…")
        var arguments = ["-y", "-i", source.path]
        switch target {
        case "wav":
            arguments.append(contentsOf: ["-vn", "-acodec", "pcm_s16le", output.path])
        default:
            throw EngineError(code: "unsupported", message: "FFmpeg cannot convert MIDI to \(target) in this slice.")
        }
        let result = try runProcess(executable: binary, arguments: arguments, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw EngineError(code: "invalid", message: failureMessage("FFmpeg", result.stderr))
        }
        progress(0.9, "Writing output…")
    }

    private static func runHWPEngine(
        binary: URL,
        source: URL,
        target: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool,
        engineName: String
    ) throws {
        progress(0.15, "Converting with \(engineName)…")
        let result = try runProcess(
            executable: binary,
            arguments: [source.path, "--to", target, "--output", output.path],
            isCancelled: isCancelled
        )
        if isCancelled() { throw EngineError.cancelled }
        guard result.status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw EngineError(code: "invalid", message: failureMessage(engineName, result.stderr))
        }
        progress(0.9, "Writing output…")
    }

    private struct ProcessResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runProcess(executable: URL, arguments: [String], isCancelled: () -> Bool) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        do {
            try process.run()
        } catch {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: "The engine could not start. \(error.localizedDescription)")
        }
        while process.isRunning {
            if isCancelled() {
                process.terminate()
                process.waitUntilExit()
                throw EngineError.cancelled
            }
            Thread.sleep(forTimeInterval: 0.03)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private static func failureMessage(_ engine: String, _ stderr: String) -> String {
        let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.isEmpty {
            return "\(engine) could not convert the file."
        }
        return "\(engine) could not convert the file. \(detail)"
    }
}
