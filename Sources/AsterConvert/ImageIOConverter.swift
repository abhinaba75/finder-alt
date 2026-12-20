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
        try write(image: image, targetFormatID: targetFormatID, output: output)
    }

    static func write(image: CGImage, targetFormatID: String, output: URL) throws {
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
        if targetFormatID == "jpeg" {
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(
                code: "write",
                message: "The image could not be written to “\(output.lastPathComponent)”."
            )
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
