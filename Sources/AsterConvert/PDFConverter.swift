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
        if isCancelled() { throw EngineError.cancelled }
        progress(0.2, "Reading image…")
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
        if isCancelled() { throw EngineError.cancelled }
        progress(0.6, "Building PDF…")
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        guard let page = PDFPage(image: image) else {
            throw EngineError(code: "invalid", message: "The image could not be placed on a PDF page.")
        }
        let document = PDFDocument()
        document.insert(page, at: 0)
        guard document.write(to: output) else {
            throw EngineError(
                code: "write",
                message: "The PDF could not be written to “\(output.lastPathComponent)”."
            )
        }
    }
}
