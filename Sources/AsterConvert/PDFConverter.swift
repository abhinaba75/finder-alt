import AppKit
import Foundation
import ImageIO
import PDFKit

/// PDF conversions through PDFKit: PDF page to image, and image to one-page PDF.
enum PDFConverter {
    static func pdfToImage(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        guard let document = PDFDocument(url: source), document.pageCount > 0, let page = document.page(at: 0) else {
            throw EngineError(
                code: "read",
                message: "“\(source.lastPathComponent)” is not a PDF this Mac can read."
            )
        }
        guard ImageIOConverter.utType(forFormatID: targetFormatID) != nil else {
            throw EngineError(
                code: "unsupported",
                message: "\(targetFormatID.uppercased()) is not an image format this Mac can write."
            )
        }
        progress(0.2, "Rendering page 1 of \(document.pageCount)…")
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let width = max(1, min(4096, bounds.width * scale))
        let height = max(1, min(4096, bounds.height * scale))
        let thumbnail = page.thumbnail(of: NSSize(width: width, height: height), for: .mediaBox)
        var proposed = NSRect(origin: .zero, size: thumbnail.size)
        guard let image = thumbnail.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw EngineError(code: "invalid", message: "The PDF page could not be rendered.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing image…")
        try ImageIOConverter.write(image: image, targetFormatID: targetFormatID, output: output)
    }

    static func imageToPDF(
        source: URL,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        try imagesToPDF(sources: [source], output: output, progress: progress, isCancelled: isCancelled)
    }

    /// Places each image on its own page of one PDF, in the given order.
    static func mergeImagesToPDF(
        sources: [URL],
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        try imagesToPDF(sources: sources, output: output, progress: progress, isCancelled: isCancelled)
    }

    private static func imagesToPDF(
        sources: [URL],
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        let document = PDFDocument()
        let total = Double(max(1, sources.count))
        for (index, source) in sources.enumerated() {
            if isCancelled() { throw EngineError.cancelled }
            progress(0.1 + Double(index) / total * 0.6, "Reading \(source.lastPathComponent)…")
            guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else {
                throw EngineError(
                    code: "read",
                    message: "“\(source.lastPathComponent)” is not an image this Mac can read."
                )
            }
            let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            guard let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) else {
                throw EngineError(
                    code: "read",
                    message: "The image data in “\(source.lastPathComponent)” cannot be decoded."
                )
            }
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            guard let page = PDFPage(image: image) else {
                throw EngineError(code: "invalid", message: "“\(source.lastPathComponent)” could not be placed on a PDF page.")
            }
            document.insert(page, at: index)
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.8, "Building PDF…")
        guard document.write(to: output) else {
            throw EngineError(
                code: "write",
                message: "The PDF could not be written to “\(output.lastPathComponent)”."
            )
        }
    }
}
