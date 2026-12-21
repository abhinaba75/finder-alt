import Foundation
import AsterCore

/// Safe archive listing, extraction and creation. It validates every entry
/// path before extraction, keeps all work in a temporary folder and never runs
/// anything from an archive.
enum ArchiveConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        engineManager: ConversionEngineManager,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard ["zip", "tar", "7z", "iso", "gma", "text"].contains(targetFormatID) else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Archive conversion to \(targetFormatID) is not supported.")
        }
        progress(0.05, "Reading archive…")
        let entries = try listEntries(source: source, engineManager: engineManager, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        guard ArchiveSafety.allEntriesSafe(entries) else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The archive contains an unsafe path and was not extracted.")
        }
        if targetFormatID == "text" {
            let listing = entries.joined(separator: "\n") + (entries.isEmpty ? "" : "\n")
            try Data(listing.utf8).write(to: output, options: .atomic)
            progress(0.95, "Writing output…")
            return
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("aster-archive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        progress(0.2, "Extracting safely…")
        try extract(source: source, entries: entries, into: work, engineManager: engineManager, isCancelled: isCancelled)
        if isCancelled() { throw EngineError.cancelled }
        try verifyExtractedTree(work)
        progress(0.6, "Creating \(targetFormatID.uppercased()) archive…")
        switch targetFormatID {
        case "zip":
            try createZip(from: work, output: output, isCancelled: isCancelled)
        case "tar":
            try createTar(from: work, output: output, isCancelled: isCancelled)
        case "7z":
            let binary = try sevenZipBinary(engineManager)
            try create7z(from: work, output: output, binary: binary, isCancelled: isCancelled)
        case "iso":
            try createISO(from: work, output: output, isCancelled: isCancelled)
        case "gma":
            try createGMA(from: work, output: output, isCancelled: isCancelled)
        default:
            break
        }
        progress(0.9, "Writing output…")
    }

    // MARK: - Listing

    private static func isTarCompressed(_ source: URL) -> Bool {
        let name = source.lastPathComponent.lowercased()
        return name.hasSuffix(".tar.gz") || name.hasSuffix(".tar.bz2") || name.hasSuffix(".tar.xz")
            || ["tgz", "tbz2", "txz"].contains(source.pathExtension.lowercased())
    }

    private static func listEntries(source: URL, engineManager: ConversionEngineManager, isCancelled: () -> Bool) throws -> [String] {
        let ext = source.pathExtension.lowercased()
        let name = source.lastPathComponent.lowercased()
        if ext == "7z" {
            let binary = try sevenZipBinary(engineManager)
            let result = try run(binary.path, ["l", "-slt", source.path], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("7-Zip", result.stderr))
            }
            let text = String(decoding: result.stdout, as: UTF8.self)
            var paths: [String] = []
            for line in text.components(separatedBy: "\n") {
                if line.hasPrefix("Path = ") {
                    let path = String(line.dropFirst(7))
                    if path != source.path { paths.append(path) }
                }
            }
            return paths
        }
        if ext == "zip" || ext == "zipx" || ext == "cbz" {
            let result = try run("/usr/bin/unzip", ["-Z1", source.path], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("unzip", result.stderr))
            }
            return String(decoding: result.stdout, as: UTF8.self).components(separatedBy: "\n").filter { !$0.isEmpty }
        }
        if ext == "tar" || isTarCompressed(source) {
            let result = try run("/usr/bin/tar", ["-tf", source.path], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("tar", result.stderr))
            }
            return String(decoding: result.stdout, as: UTF8.self).components(separatedBy: "\n").filter { !$0.isEmpty }
        }
        if ["gz", "bz2", "bz", "xz"].contains(ext) || name.hasSuffix(".gzip") {
            let base = source.deletingPathExtension().lastPathComponent
            return [base.isEmpty ? "content" : base]
        }
        throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "This archive format cannot be read.")
    }

    // MARK: - Extraction

    private static func extract(source: URL, entries: [String], into work: URL, engineManager: ConversionEngineManager, isCancelled: () -> Bool) throws {
        let ext = source.pathExtension.lowercased()
        if ext == "7z" {
            let binary = try sevenZipBinary(engineManager)
            let result = try run(binary.path, ["x", "-y", "-o\(work.path)", source.path], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("7-Zip", result.stderr))
            }
            return
        }
        if ext == "zip" || ext == "zipx" || ext == "cbz" {
            let result = try run("/usr/bin/unzip", ["-q", "-o", source.path, "-d", work.path], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("unzip", result.stderr))
            }
            return
        }
        if ext == "tar" || isTarCompressed(source) {
            let result = try run("/usr/bin/tar", ["-xf", source.path, "-C", work.path, "--no-same-owner"], isCancelled: isCancelled)
            guard result.status == 0 else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("tar", result.stderr))
            }
            return
        }
        let tool: String
        let args: [String]
        switch ext {
        case "gz", "gzip": tool = "/usr/bin/gzip"; args = ["-dc", source.path]
        case "bz", "bz2": tool = "/usr/bin/bzip2"; args = ["-dc", source.path]
        case "xz": tool = "/usr/bin/xz"; args = ["-dc", source.path]
        default:
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "This archive format cannot be extracted.")
        }
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: "The system \(URL(fileURLWithPath: tool).lastPathComponent) tool is not available.")
        }
        let entryName = ArchiveSafety.safeEntryPath(entries.first ?? "content") ?? "content"
        let destination = work.appendingPathComponent(entryName)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try runToFile(tool, args, destination: destination, isCancelled: isCancelled)
        guard result.status == 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message(URL(fileURLWithPath: tool).lastPathComponent, result.stderr))
        }
    }

    /// Refuses links and anything that resolves outside the work folder.
    private static func verifyExtractedTree(_ root: URL) throws {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else { return }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The archive contains a link and was not extracted.")
            }
            guard ArchiveSafety.isWithin(url, root: root) else {
                throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The archive contains an unsafe path and was not extracted.")
            }
        }
    }

    private static func topLevelItems(in work: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: work.path).sorted()
    }

    // MARK: - Creation

    private static func createZip(from work: URL, output: URL, isCancelled: () -> Bool) throws {
        let names = try topLevelItems(in: work)
        let result = try run("/usr/bin/zip", ["-q", "-r", output.path] + names, currentDirectory: work, isCancelled: isCancelled)
        guard result.status == 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("zip", result.stderr))
        }
    }

    private static func createTar(from work: URL, output: URL, isCancelled: () -> Bool) throws {
        let result = try run("/usr/bin/tar", ["-cf", output.path, "-C", work.path, "."], isCancelled: isCancelled)
        guard result.status == 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("tar", result.stderr))
        }
    }

    private static func create7z(from work: URL, output: URL, binary: URL, isCancelled: () -> Bool) throws {
        let names = try topLevelItems(in: work)
        let result = try run(binary.path, ["a", "-t7z", "-y", output.path] + names, currentDirectory: work, isCancelled: isCancelled)
        guard result.status == 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("7-Zip", result.stderr))
        }
    }

    private static func createISO(from work: URL, output: URL, isCancelled: () -> Bool) throws {
        let hdiutil = "/usr/bin/hdiutil"
        guard FileManager.default.isExecutableFile(atPath: hdiutil) else {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: "hdiutil is not available on this Mac.")
        }
        let result = try run(hdiutil, ["makehybrid", "-iso", "-joliet", "-quiet", "-o", output.path, work.path], isCancelled: isCancelled)
        guard result.status == 0 else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: message("hdiutil", result.stderr))
        }
    }

    /// Writes a GMA v3 addon from the extracted files with its own CRC32.
    private static func createGMA(from work: URL, output: URL, isCancelled: () -> Bool) throws {
        var files: [(path: String, data: Data)] = []
        guard let enumerator = FileManager.default.enumerator(at: work, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The extracted files could not be read.")
        }
        let rootPath = work.standardizedFileURL.path
        var urls: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true { urls.append(url) }
        }
        for url in urls.sorted(by: { $0.path < $1.path }) {
            if isCancelled() { throw EngineError.cancelled }
            var relative = url.standardizedFileURL.path
            if relative.hasPrefix(rootPath + "/") { relative.removeFirst(rootPath.count + 1) }
            let data = try Data(contentsOf: url)
            files.append((relative, data))
        }
        var body = Data()
        func appendUInt32(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { body.append(contentsOf: $0) }
        }
        func appendUInt64(_ value: UInt64) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { body.append(contentsOf: $0) }
        }
        func appendString(_ value: String) {
            body.append(contentsOf: Array(value.utf8))
            body.append(0)
        }
        body.append(contentsOf: Array("GMAD".utf8))
        body.append(3)
        appendUInt64(0)
        appendUInt64(0)
        body.append(0)
        appendString(output.deletingPathExtension().lastPathComponent)
        appendString("")
        appendString("Aster")
        appendUInt32(1)
        for (index, file) in files.enumerated() {
            appendUInt32(UInt32(index + 1))
            appendString(file.path)
            appendUInt64(UInt64(file.data.count))
            body.append(file.data)
        }
        appendUInt32(0)
        appendUInt32(crc32(body))
        try body.write(to: output, options: .atomic)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: - Tools

    private static func sevenZipBinary(_ manager: ConversionEngineManager) throws -> URL {
        guard let status = manager.status(for: ConversionEngineID.sevenZip), status.isReady, let path = status.path else {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: ConversionEngineGuidance.missingMessage(engineID: ConversionEngineID.sevenZip))
        }
        return URL(fileURLWithPath: path)
    }

    private static func message(_ tool: String, _ stderr: Data) -> String {
        let text = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "\(tool) could not process the archive." : text
    }

    private struct ToolResult {
        let status: Int32
        let stdout: Data
        let stderr: Data
    }

    private static func run(_ executable: String, _ arguments: [String], currentDirectory: URL? = nil, isCancelled: () -> Bool) throws -> ToolResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: "\(URL(fileURLWithPath: executable).lastPathComponent) could not be started.")
        }
        if isCancelled() { process.terminate() }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ToolResult(status: process.terminationStatus, stdout: outData, stderr: errData)
    }

    private static func runToFile(_ executable: String, _ arguments: [String], destination: URL, isCancelled: () -> Bool) throws -> ToolResult {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: destination.path) else {
            throw EngineError(code: ConversionErrorCode.unwritable.rawValue, message: "The extracted file could not be written.")
        }
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardOutput = handle
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            throw EngineError(code: ConversionErrorCode.unavailable.rawValue, message: "\(URL(fileURLWithPath: executable).lastPathComponent) could not be started.")
        }
        if isCancelled() { process.terminate() }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ToolResult(status: process.terminationStatus, stdout: Data(), stderr: errData)
    }
}
