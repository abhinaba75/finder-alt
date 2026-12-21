import Foundation

/// Reads and writes GPL, ASE and ACT colour palettes. Uses only Foundation.
enum PaletteCodec {
    struct Color {
        var red: UInt8
        var green: UInt8
        var blue: UInt8
        var name: String
    }

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw EngineError.cancelled }
        guard let data = try? Data(contentsOf: source) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” cannot be read.")
        }
        progress(0.3, "Reading palette…")
        let ext = source.pathExtension.lowercased()
        let colors: [Color]
        switch ext {
        case "gpl":
            colors = parseGPL(String(decoding: data, as: UTF8.self))
        case "act":
            colors = parseACT(data)
        case "ase":
            colors = parseASE(data)
        default:
            throw EngineError(code: "unsupported", message: "“\(source.lastPathComponent)” is not a palette.")
        }
        guard !colors.isEmpty else {
            throw EngineError(code: "invalid", message: "The palette has no colours.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.7, "Writing \(targetFormatID.uppercased())…")
        let result: Data
        switch targetFormatID {
        case "gpl":
            result = Data(emitGPL(colors).utf8)
        case "act":
            result = emitACT(colors)
        case "ase":
            result = emitASE(colors)
        default:
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a palette format.")
        }
        do {
            try result.write(to: output, options: .atomic)
        } catch {
            throw EngineError(code: "write", message: "The palette could not be written.")
        }
    }

    private static func parseGPL(_ text: String) -> [Color] {
        var colors: [Color] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("GIMP Palette") || trimmed.hasPrefix("Name:") || trimmed.hasPrefix("Columns:") {
                continue
            }
            let parts = trimmed.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count >= 3,
                  let red = UInt8(parts[0]), let green = UInt8(parts[1]), let blue = UInt8(parts[2]) else { continue }
            let name = parts.count > 3 ? String(parts[3]) : "Color \(colors.count + 1)"
            colors.append(Color(red: red, green: green, blue: blue, name: name))
        }
        return colors
    }

    private static func parseACT(_ data: Data) -> [Color] {
        // ACT is 256 RGB triples plus optional 772-byte metadata.
        var colors: [Color] = []
        let bytes = [UInt8](data)
        let count = min(256, bytes.count / 3)
        for index in 0..<count {
            let offset = index * 3
            colors.append(Color(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2], name: "Color \(index + 1)"))
        }
        return colors
    }

    private static func parseASE(_ data: Data) -> [Color] {
        let bytes = [UInt8](data)
        guard bytes.count > 12, String(bytes: bytes[0..<4], encoding: .ascii) == "ASEF" else { return [] }
        var colors: [Color] = []
        var offset = 12
        func readUInt32(_ at: Int) -> UInt32? {
            guard at + 4 <= bytes.count else { return nil }
            return (UInt32(bytes[at]) << 24) | (UInt32(bytes[at + 1]) << 16) | (UInt32(bytes[at + 2]) << 8) | UInt32(bytes[at + 3])
        }
        func readUInt16(_ at: Int) -> UInt16? {
            guard at + 2 <= bytes.count else { return nil }
            return (UInt16(bytes[at]) << 8) | UInt16(bytes[at + 1])
        }
        while offset + 6 <= bytes.count {
            guard let blockType = readUInt16(offset), let blockLength = readUInt32(offset + 2) else { break }
            let blockStart = offset + 6
            let blockEnd = blockStart + Int(blockLength)
            guard blockEnd <= bytes.count else { break }
            if blockType == 0x0001 {
                // Color entry: nameLength, UTF-16BE name, colorModel, 3 floats.
                var cursor = blockStart
                if let nameLength = readUInt16(cursor) {
                    cursor += 2 + Int(nameLength) * 2
                    if cursor + 4 <= blockEnd {
                        cursor += 4 // model, ignored
                        if let r = readUInt32(cursor), let g = readUInt32(cursor + 4), let b = readUInt32(cursor + 8) {
                            let name = "Color \(colors.count + 1)"
                            colors.append(Color(
                                red: UInt8(max(0, min(255, Int((Double(r) / Double(UInt32.max)) * 255)))),
                                green: UInt8(max(0, min(255, Int((Double(g) / Double(UInt32.max)) * 255)))),
                                blue: UInt8(max(0, min(255, Int((Double(b) / Double(UInt32.max)) * 255)))),
                                name: name
                            ))
                        }
                    }
                }
            }
            offset = blockEnd
        }
        return colors
    }

    private static func emitGPL(_ colors: [Color]) -> String {
        var lines = ["GIMP Palette", "Name: Aster", "Columns: 16", "#"]
        for color in colors {
            lines.append(String(format: "%3d %3d %3d\t%@", Int(color.red), Int(color.green), Int(color.blue), color.name))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func emitACT(_ colors: [Color]) -> Data {
        var bytes: [UInt8] = []
        for index in 0..<256 {
            let color = index < colors.count ? colors[index] : Color(red: 0, green: 0, blue: 0, name: "")
            bytes.append(color.red)
            bytes.append(color.green)
            bytes.append(color.blue)
        }
        // Optional metadata block keeps the table at 772 bytes.
        bytes.append(contentsOf: [0x00, 0x00, 0xFF, 0xFF])
        while bytes.count < 772 { bytes.append(0) }
        return Data(bytes)
    }

    private static func emitASE(_ colors: [Color]) -> Data {
        var body: [UInt8] = []
        func appendUInt16(_ value: UInt16) {
            body.append(UInt8((value >> 8) & 0xFF))
            body.append(UInt8(value & 0xFF))
        }
        func appendUInt32(_ value: UInt32) {
            body.append(UInt8((value >> 24) & 0xFF))
            body.append(UInt8((value >> 16) & 0xFF))
            body.append(UInt8((value >> 8) & 0xFF))
            body.append(UInt8(value & 0xFF))
        }
        for color in colors {
            let nameUnits = Array(color.name.utf16)
            var block: [UInt8] = []
            func blockUInt16(_ value: UInt16) {
                block.append(UInt8((value >> 8) & 0xFF))
                block.append(UInt8(value & 0xFF))
            }
            func blockUInt32(_ value: UInt32) {
                block.append(UInt8((value >> 24) & 0xFF))
                block.append(UInt8((value >> 16) & 0xFF))
                block.append(UInt8((value >> 8) & 0xFF))
                block.append(UInt8(value & 0xFF))
            }
            blockUInt16(UInt16(nameUnits.count + 1))
            for unit in nameUnits {
                block.append(UInt8((unit >> 8) & 0xFF))
                block.append(UInt8(unit & 0xFF))
            }
            blockUInt16(0)
            blockUInt16(0)
            blockUInt32(0) // RGB model
            blockUInt32(UInt32(Double(color.red) / 255.0 * Double(UInt32.max)))
            blockUInt32(UInt32(Double(color.green) / 255.0 * Double(UInt32.max)))
            blockUInt32(UInt32(Double(color.blue) / 255.0 * Double(UInt32.max)))
            blockUInt16(2) // Normal colour type
            appendUInt16(0x0001)
            appendUInt32(UInt32(block.count))
            body.append(contentsOf: block)
        }
        var data: [UInt8] = Array("ASEF".utf8)
        data.append(contentsOf: [0, 1, 0, 0])
        let count = UInt32(colors.count)
        data.append(contentsOf: [UInt8((count >> 24) & 0xFF), UInt8((count >> 16) & 0xFF), UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)])
        data.append(contentsOf: body)
        return Data(data)
    }
}
