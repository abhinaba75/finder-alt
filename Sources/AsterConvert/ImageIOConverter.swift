import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Image conversions through ImageIO: PNG, JPEG, HEIC, WebP, TIFF, BMP and GIF.
enum ImageIOConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        quality: Double? = nil,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        guard utType(forFormatID: targetFormatID) != nil else {
            throw EngineError(
                code: "unsupported",
                message: "\(targetFormatID.uppercased()) is not an image format this Mac can write."
            )
        }
        progress(0.1, "Reading image…")
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else {
            throw EngineError(
                code: "read",
                message: "“\(source.lastPathComponent)” is not an image this Mac can read."
            )
        }
        let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) else {
            throw EngineError(
                code: "read",
                message: "The image data in “\(source.lastPathComponent)” cannot be decoded."
            )
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.6, "Writing \(targetFormatID.uppercased())…")
        try write(image: image, targetFormatID: targetFormatID, output: output, quality: quality)
    }

    static func write(image: CGImage, targetFormatID: String, output: URL, quality: Double? = nil) throws {
        guard let type = utType(forFormatID: targetFormatID) else {
            throw EngineError(
                code: "unsupported",
                message: "\(targetFormatID.uppercased()) is not an image format this Mac can write."
            )
        }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw EngineError(
                code: "unsupported",
                message: "This Mac cannot write \(targetFormatID.uppercased()) images."
            )
        }
        var properties: [CFString: Any] = [:]
        if ["jpeg", "heic", "webp"].contains(targetFormatID) {
            properties[kCGImageDestinationLossyCompressionQuality] = min(1.0, max(0.1, quality ?? 0.9))
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(
                code: "write",
                message: "The image could not be written to “\(output.lastPathComponent)”."
            )
        }
    }

    /// Writes all images into one multipage TIFF in the given order.
    static func mergeImagesToTIFF(
        sources: [URL],
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.tiff.identifier as CFString, sources.count, nil) else {
            throw EngineError(code: "unsupported", message: "This Mac cannot write a multipage TIFF.")
        }
        for (index, source) in sources.enumerated() {
            if isCancelled() { throw EngineError.cancelled }
            progress(Double(index) / Double(max(1, sources.count)) * 0.8, "Reading \(source.lastPathComponent)…")
            guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
                throw EngineError(code: "read", message: "“\(source.lastPathComponent)” is not an image this Mac can read.")
            }
            CGImageDestinationAddImage(destination, image, nil)
        }
        progress(0.9, "Writing TIFF…")
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(code: "write", message: "The TIFF could not be written to “\(output.lastPathComponent)”.")
        }
    }

    static func utType(forFormatID id: String) -> UTType? {
        switch id {
        case "png": return .png
        case "jpeg": return .jpeg
        case "heic": return .heic
        case "webp": return .webP
        case "tiff": return .tiff
        case "bmp": return .bmp
        case "gif": return .gif
        default: return nil
        }
    }
}
