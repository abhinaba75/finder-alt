import Foundation
import CoreGraphics
import ImageIO
import Vision
import AsterCore

/// Built-in OCR fallback for image and PDF page text using the system Vision
/// framework. No engine and no download is needed.
enum VisionOCRConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard targetFormatID == "text" else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Vision OCR can only write text.")
        }
        progress(0.1, "Reading pages…")
        let ext = source.pathExtension.lowercased()
        var pageTexts: [String] = []
        if ext == "pdf" {
            guard let document = CGPDFDocument(source as CFURL) else {
                throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The PDF pages could not be read.")
            }
            let count = document.numberOfPages
            guard count > 0 else {
                throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The PDF has no pages.")
            }
            for pageNumber in 1...count {
                if isCancelled() { throw EngineError.cancelled }
                guard let page = document.page(at: pageNumber) else { continue }
                let box = page.getBoxRect(.mediaBox)
                let scale: CGFloat = 2.0
                let width = max(1, Int(box.width * scale))
                let height = max(1, Int(box.height * scale))
                guard let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.scaleBy(x: scale, y: scale)
                context.drawPDFPage(page)
                guard let image = context.makeImage() else { continue }
                let pageProgress = 0.15 + 0.7 * Double(pageNumber - 1) / Double(count)
                progress(pageProgress, "Reading page \(pageNumber) of \(count)…")
                let text = try recognize(image)
                if !text.isEmpty { pageTexts.append(text) }
            }
        } else {
            guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
                throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The image could not be read for OCR.")
            }
            progress(0.3, "Reading text with Vision…")
            let text = try recognize(image)
            if !text.isEmpty { pageTexts.append(text) }
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.85, "Writing text…")
        let joined = pageTexts.joined(separator: "\n\n")
        let outputText = joined.hasSuffix("\n") ? joined : joined + "\n"
        try Data(outputText.utf8).write(to: output, options: .atomic)
        progress(0.95, "Writing output…")
    }

    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "Vision OCR could not read the page.")
        }
        let observations = request.results ?? []
        var lines: [String] = []
        for observation in observations {
            if let candidate = observation.topCandidates(1).first {
                lines.append(candidate.string)
            }
        }
        return lines.joined(separator: "\n")
    }
}
