import Foundation
import Compression
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import AsterCore

/// Built-in font preview and container conversion for TTF, OTF and WOFF.
/// WOFF2 needs a Brotli tool and is reported as disabled by the route planner.
enum FontConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        let ext = source.pathExtension.lowercased()
        if targetFormatID == "png" || targetFormatID == "jpeg" {
            progress(0.1, "Reading font…")
            let sfntURL = try prepareSFNTURL(source: source, ext: ext)
            defer { if sfntURL != source { try? FileManager.default.removeItem(at: sfntURL) } }
            if isCancelled() { throw EngineError.cancelled }
            progress(0.4, "Drawing preview…")
            try renderPreview(sfntURL: sfntURL, target: targetFormatID, output: output)
            progress(0.9, "Writing output…")
            return
        }
        guard ["ttf", "otf", "woff"].contains(targetFormatID) else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Font conversion to \(targetFormatID) is not supported.")
        }
        progress(0.1, "Reading font…")
        let data = try Data(contentsOf: source)
        let sfnt: Data
        if ext == "woff" || data.starts(with: [0x77, 0x4F, 0x46, 0x46]) {
            sfnt = try decodeWOFF(data)
        } else if ext == "ttf" || ext == "otf" {
            sfnt = data
        } else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "This font format cannot be converted.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.5, "Writing font…")
        if targetFormatID == "woff" {
            let woff = try encodeWOFF(sfnt)
            try woff.write(to: output, options: .atomic)
        } else {
            try sfnt.write(to: output, options: .atomic)
        }
        progress(0.9, "Writing output…")
    }

    // MARK: - Preview

    private static func prepareSFNTURL(source: URL, ext: String) throws -> URL {
        if ext == "woff" {
            let data = try Data(contentsOf: source)
            let sfnt = try decodeWOFF(data)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("aster-font-\(UUID().uuidString).ttf")
            try sfnt.write(to: temp, options: .atomic)
            return temp
        }
        return source
    }

    private static func renderPreview(sfntURL: URL, target: String, output: URL) throws {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(sfntURL as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The font could not be read.")
        }
        let displaySize: CGFloat = 72
        let font = CTFontCreateWithFontDescriptor(descriptor, displaySize, nil)
        let familyName = CTFontCopyFamilyName(font) as String
        let width = 900
        let height = 360
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The preview image could not be created.")
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        let labelFont = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
        let labelAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): labelFont]
        let label = NSAttributedString(string: familyName, attributes: labelAttributes)
        let labelLine = CTLineCreateWithAttributedString(label)
        context.textPosition = CGPoint(x: 32, y: CGFloat(height) - 48)
        CTLineDraw(labelLine, context)
        let sampleText = "Aa Bb Cc 123"
        let sampleAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let sample = NSAttributedString(string: sampleText, attributes: sampleAttributes)
        let sampleLine = CTLineCreateWithAttributedString(sample)
        context.textPosition = CGPoint(x: 32, y: 120)
        CTLineDraw(sampleLine, context)
        guard let image = context.makeImage() else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The preview image could not be created.")
        }
        let type = target == "png" ? UTType.png.identifier : UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type as CFString, 1, nil) else {
            throw EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The preview image could not be written.")
        }
        let properties: CFDictionary? = target == "jpeg"
            ? ([kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            : nil
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The preview image could not be written.")
        }
    }

    // MARK: - WOFF

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset + 1 < data.count else { return 0 }
        return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset + 3 < data.count else { return 0 }
        return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private static func align4(_ value: Int) -> Int {
        (value + 3) & ~3
    }

    private static func checksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var index = 0
        while index < data.count {
            var value: UInt32 = 0
            for byteIndex in 0..<4 {
                value <<= 8
                if index + byteIndex < data.count { value |= UInt32(data[index + byteIndex]) }
            }
            sum = sum &+ value
            index += 4
        }
        return sum
    }

    private static func zlibInflate(_ input: Data, expected: Int) throws -> Data {
        guard expected > 0 else { return Data() }
        var destination = [UInt8](repeating: 0, count: expected)
        let written = input.withUnsafeBytes { sourceRaw -> Int in
            guard let source = sourceRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destination.withUnsafeMutableBytes { destRaw -> Int in
                guard let dest = destRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dest, expected, source, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The WOFF table could not be decompressed.")
        }
        return Data(destination)
    }

    private static func zlibDeflate(_ input: Data) throws -> Data {
        let capacity = max(64, input.count + input.count / 100 + 64)
        var destination = [UInt8](repeating: 0, count: capacity)
        let written = input.withUnsafeBytes { sourceRaw -> Int in
            guard let source = sourceRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destination.withUnsafeMutableBytes { destRaw -> Int in
                guard let dest = destRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(dest, capacity, source, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The WOFF table could not be compressed.")
        }
        return Data(destination.prefix(written))
    }

    private static func decodeWOFF(_ data: Data) throws -> Data {
        guard data.count >= 44, readUInt32(data, 0) == 0x774F4646 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The WOFF font is not valid.")
        }
        let flavor = readUInt32(data, 4)
        let numTables = Int(readUInt16(data, 12))
        guard numTables > 0, data.count >= 44 + numTables * 20 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The WOFF font is not valid.")
        }
        struct Table {
            let tag: UInt32
            let checksum: UInt32
            let data: Data
        }
        var tables: [Table] = []
        for index in 0..<numTables {
            let offset = 44 + index * 20
            let tag = readUInt32(data, offset)
            let tableOffset = Int(readUInt32(data, offset + 4))
            let compressedLength = Int(readUInt32(data, offset + 8))
            let originalLength = Int(readUInt32(data, offset + 12))
            let tableChecksum = readUInt32(data, offset + 16)
            guard tableOffset >= 0, compressedLength >= 0, tableOffset + compressedLength <= data.count, originalLength >= 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The WOFF table directory is not valid.")
            }
            let raw = data.subdata(in: tableOffset..<(tableOffset + compressedLength))
            let tableData: Data
            if compressedLength == originalLength {
                tableData = raw
            } else {
                tableData = try zlibInflate(raw, expected: originalLength)
            }
            tables.append(Table(tag: tag, checksum: tableChecksum, data: tableData))
        }
        var output = Data()
        appendUInt32(flavor, to: &output)
        appendUInt16(UInt16(numTables), to: &output)
        var entrySelector = 0
        while (1 << (entrySelector + 1)) <= numTables { entrySelector += 1 }
        let searchRange = (1 << entrySelector) * 16
        appendUInt16(UInt16(searchRange), to: &output)
        appendUInt16(UInt16(entrySelector), to: &output)
        appendUInt16(UInt16(numTables * 16 - searchRange), to: &output)
        var dataOffset = 12 + numTables * 16
        var records = Data()
        var body = Data()
        for table in tables.sorted(by: { $0.tag < $1.tag }) {
            appendUInt32(table.tag, to: &records)
            appendUInt32(table.checksum, to: &records)
            appendUInt32(UInt32(dataOffset), to: &records)
            appendUInt32(UInt32(table.data.count), to: &records)
            body.append(table.data)
            let padding = align4(table.data.count) - table.data.count
            if padding > 0 { body.append(Data(repeating: 0, count: padding)) }
            dataOffset += align4(table.data.count)
        }
        output.append(records)
        output.append(body)
        return output
    }

    private static func encodeWOFF(_ sfnt: Data) throws -> Data {
        guard sfnt.count >= 12 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The font data is not valid.")
        }
        let flavor = readUInt32(sfnt, 0)
        let numTables = Int(readUInt16(sfnt, 4))
        guard numTables > 0, sfnt.count >= 12 + numTables * 16 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The font data is not valid.")
        }
        struct WoffTable {
            let tag: UInt32
            let checksum: UInt32
            let originalLength: Int
            let stored: Data
        }
        var tables: [WoffTable] = []
        for index in 0..<numTables {
            let record = 12 + index * 16
            let tag = readUInt32(sfnt, record)
            let tableChecksum = readUInt32(sfnt, record + 4)
            let offset = Int(readUInt32(sfnt, record + 8))
            let length = Int(readUInt32(sfnt, record + 12))
            guard offset >= 0, length >= 0, offset + length <= sfnt.count else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The font table directory is not valid.")
            }
            let raw = sfnt.subdata(in: offset..<(offset + length))
            let compressed = try zlibDeflate(raw)
            let stored = compressed.count < raw.count ? compressed : raw
            tables.append(WoffTable(tag: tag, checksum: tableChecksum, originalLength: length, stored: stored))
        }
        tables.sort { $0.tag < $1.tag }
        let headerSize = 44
        let directorySize = tables.count * 20
        var dataOffset = align4(headerSize + directorySize)
        var directory = Data()
        var body = Data()
        for table in tables {
            while dataOffset + body.count < align4(headerSize + directorySize) + body.count && body.count == 0 {
                // align first table start
                break
            }
            appendUInt32(table.tag, to: &directory)
            appendUInt32(UInt32(dataOffset), to: &directory)
            appendUInt32(UInt32(table.stored.count), to: &directory)
            appendUInt32(UInt32(table.originalLength), to: &directory)
            appendUInt32(table.checksum, to: &directory)
            let padding = align4(table.stored.count) - table.stored.count
            body.append(table.stored)
            if padding > 0 { body.append(Data(repeating: 0, count: padding)) }
            dataOffset += align4(table.stored.count)
        }
        let totalLength = align4(headerSize + directorySize) + body.count
        var output = Data()
        appendUInt32(0x774F4646, to: &output)
        appendUInt32(flavor, to: &output)
        appendUInt32(UInt32(totalLength), to: &output)
        appendUInt16(UInt16(tables.count), to: &output)
        appendUInt16(0, to: &output)
        appendUInt32(UInt32(sfnt.count), to: &output)
        appendUInt16(1, to: &output)
        appendUInt16(0, to: &output)
        appendUInt32(0, to: &output)
        appendUInt32(0, to: &output)
        appendUInt32(0, to: &output)
        appendUInt32(0, to: &output)
        appendUInt32(0, to: &output)
        output.append(directory)
        let initialPadding = align4(headerSize + directorySize) - (headerSize + directorySize)
        if initialPadding > 0 { output.append(Data(repeating: 0, count: initialPadding)) }
        output.append(body)
        return output
    }
}
