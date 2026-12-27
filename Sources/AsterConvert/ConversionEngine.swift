import Foundation
import AsterCore

struct EngineError: Error {
    let code: String
    let message: String

    init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    static var cancelled: EngineError {
        EngineError(code: ConversionErrorCode.cancelled.rawValue, message: "Conversion was cancelled.")
    }
}

/// Routes one job to the engine for its conversion kind and keeps the output
/// folder clean when a job fails or is cancelled. Jobs write a hidden temp
/// file first and replace the final output only after success, so an existing
/// output stays in place when a conversion fails.
enum ConversionEngine {
    typealias Progress = (Double, String) -> Void

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        quality: Double? = nil,
        maxHeight: Int? = nil,
        progress: @escaping Progress,
        isCancelled: () -> Bool
    ) -> Result<URL, EngineError> {
        if isCancelled() { return .failure(.cancelled) }
        guard FileManager.default.fileExists(atPath: source.path) else {
            return .failure(EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The source file cannot be found."))
        }
        guard !ConversionPathIdentity.matches(source, output) else {
            return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The output cannot replace the source file."))
        }
        let engineManager = ConversionEngineManager()
        let engineAvailable: (String) -> Bool = { id in
            engineManager.status(for: id)?.isReady == true
        }
        guard let route = ConversionSupport.route(sourceURL: source, targetFormatID: targetFormatID, engineAvailable: engineAvailable) else {
            if let engineID = ConversionSupport.engineRequirement(sourceURL: source, targetFormatID: targetFormatID) {
                let status = engineManager.status(for: engineID)
                let message: String
                if status?.state == .disabled {
                    message = ConversionEngineGuidance.disabledMessage(engineID: engineID)
                } else {
                    message = ConversionEngineGuidance.missingMessage(engineID: engineID)
                }
                return .failure(EngineError(code: ConversionErrorCode.unavailable.rawValue, message: message))
            }
            let ext = source.pathExtension.lowercased()
            let detail = ext.isEmpty ? source.lastPathComponent : ".\(ext)"
            return .failure(EngineError(
                code: ConversionErrorCode.unsupported.rawValue,
                message: "Converting \(detail) to \(targetFormatID) is not supported yet."
            ))
        }

        return writeAtomically(output: output, progress: progress, isCancelled: isCancelled) { temp in
            switch route.kind {
            case .imageIO:
                try ImageIOConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, quality: quality, progress: progress, isCancelled: isCancelled)
            case .pdfToImage:
                try PDFConverter.pdfToImage(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .imageToPDF:
                try PDFConverter.imageToPDF(source: source, output: temp, progress: progress, isCancelled: isCancelled)
            case .textCodec:
                try TextCodec.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .hwpxToText:
                try HWPXConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .mailToText:
                try MailConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .spreadsheet:
                try SpreadsheetConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .dataCodec:
                try DataCodec.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .paletteCodec:
                try PaletteCodec.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .bioToText:
                try BioConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .fcpxmlToXML:
                try FCPXMLConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .subtitleCodec:
                try SubtitleConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .visionOCR:
                try VisionOCRConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .archiveCodec, .archiveSevenZip:
                try ArchiveConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, engineManager: engineManager, progress: progress, isCancelled: isCancelled)
            case .cadDrawing:
                try CadDrawingConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .fontPreview, .fontCodec:
                try FontConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .modelPreview, .modelConvert:
                try Model3DConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .geoCodec:
                try GeoConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: temp, progress: progress, isCancelled: isCancelled)
            case .libreOffice, .officeToImage, .ghostscript, .pandoc, .tesseract, .rhwp, .unhwp, .ffmpeg, .calibre:
                try ExternalEngineConverter.convert(
                    route: route,
                    engineManager: engineManager,
                    source: source,
                    output: temp,
                    quality: quality,
                    maxHeight: maxHeight,
                    progress: progress,
                    isCancelled: isCancelled
                )
            }
        }
    }

    /// Joins several sources into one output: images to one PDF or multipage
    /// TIFF, and text files to one text, Markdown or HTML document.
    static func merge(
        sources: [URL],
        targetFormatID: String,
        output: URL,
        progress: @escaping Progress,
        isCancelled: () -> Bool
    ) -> Result<URL, EngineError> {
        if isCancelled() { return .failure(.cancelled) }
        guard let first = sources.first else {
            return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: "No files were selected to join."))
        }
        for source in sources {
            guard FileManager.default.fileExists(atPath: source.path) else {
                return .failure(EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "“\(source.lastPathComponent)” cannot be found."))
            }
            guard !ConversionPathIdentity.matches(source, output) else {
                return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The output cannot replace a source file."))
            }
        }
        let categories = sources.map { FormatDetector.detect(fileURL: $0).category }
        let allImages = categories.allSatisfy { $0 == .image }
        let allText = categories.allSatisfy { $0 == .code }
        if allImages, targetFormatID == "pdf" || targetFormatID == "tiff" {
            return writeAtomically(output: output, progress: progress, isCancelled: isCancelled) { temp in
                if targetFormatID == "pdf" {
                    try PDFConverter.mergeImagesToPDF(sources: sources, output: temp, progress: progress, isCancelled: isCancelled)
                } else {
                    try ImageIOConverter.mergeImagesToTIFF(sources: sources, output: temp, progress: progress, isCancelled: isCancelled)
                }
            }
        }
        if allText, ["text", "markdown", "html"].contains(targetFormatID) {
            return writeAtomically(output: output, progress: progress, isCancelled: isCancelled) { temp in
                try TextCodec.merge(sources: sources, targetFormatID: targetFormatID, output: temp, progress: progress, isCancelled: isCancelled)
            }
        }
        return .failure(EngineError(
            code: ConversionErrorCode.unsupported.rawValue,
            message: "Joining \(first.pathExtension.lowercased()) files into \(targetFormatID) is not supported yet."
        ))
    }

    /// Runs the writer against a temp file and moves it into place only on
    /// success. An existing output is replaced atomically at that point.
    private static func writeAtomically(
        output: URL,
        progress: @escaping Progress,
        isCancelled: () -> Bool,
        body: (URL) throws -> Void
    ) -> Result<URL, EngineError> {
        let directory = output.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return .failure(EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The output folder could not be created."))
            }
        } else if !isDirectory.boolValue {
            return .failure(EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The output folder is not a folder."))
        }

        let ext = output.pathExtension
        let temp = directory.appendingPathComponent(".aster-tmp-\(UUID().uuidString)\(ext.isEmpty ? "" : ".\(ext)")")
        do {
            try body(temp)
            if isCancelled() {
                try? FileManager.default.removeItem(at: temp)
                return .failure(.cancelled)
            }
            var outputIsDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: output.path, isDirectory: &outputIsDirectory) {
                if outputIsDirectory.boolValue {
                    try? FileManager.default.removeItem(at: temp)
                    return .failure(EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The output path is a folder and cannot be replaced."))
                }
                _ = try FileManager.default.replaceItemAt(output, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: output)
            }
            progress(1.0, "Done")
            return .success(output)
        } catch let error as EngineError {
            try? FileManager.default.removeItem(at: temp)
            return .failure(error)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: error.localizedDescription))
        }
    }
}
