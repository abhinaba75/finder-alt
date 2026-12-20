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
/// folder clean when a job fails or is cancelled.
enum ConversionEngine {
    typealias Progress = (Double, String) -> Void

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: @escaping Progress,
        isCancelled: () -> Bool
    ) -> Result<URL, EngineError> {
        if isCancelled() { return .failure(.cancelled) }
        guard FileManager.default.fileExists(atPath: source.path) else {
            return .failure(EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The source file cannot be found."))
        }
        guard source.standardizedFileURL.path != output.standardizedFileURL.path else {
            return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The output cannot replace the source file."))
        }
        guard let route = ConversionSupport.route(sourceURL: source, targetFormatID: targetFormatID) else {
            let ext = source.pathExtension.lowercased()
            let detail = ext.isEmpty ? source.lastPathComponent : ".\(ext)"
            return .failure(EngineError(
                code: ConversionErrorCode.unsupported.rawValue,
                message: "Converting \(detail) to \(targetFormatID) is not supported yet."
            ))
        }
        let directory = output.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The output folder does not exist."))
        }

        do {
            switch route.kind {
            case .imageIO:
                try ImageIOConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
            case .pdfToImage:
                try PDFConverter.pdfToImage(source: source, targetFormatID: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
            case .imageToPDF:
                try PDFConverter.imageToPDF(source: source, output: output, progress: progress, isCancelled: isCancelled)
            case .textCodec:
                try TextCodec.convert(source: source, targetFormatID: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
            case .hwpxToText:
                try HWPXConverter.convert(source: source, targetFormatID: route.targetFormat.id, output: output, progress: progress, isCancelled: isCancelled)
            }
            if isCancelled() {
                try? FileManager.default.removeItem(at: output)
                return .failure(.cancelled)
            }
            progress(1.0, "Done")
            return .success(output)
        } catch let error as EngineError {
            try? FileManager.default.removeItem(at: output)
            return .failure(error)
        } catch {
            try? FileManager.default.removeItem(at: output)
            return .failure(EngineError(code: ConversionErrorCode.invalid.rawValue, message: error.localizedDescription))
        }
    }
}
