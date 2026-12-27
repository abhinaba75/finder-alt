import Foundation
import XCTest
@testable import AsterCore
#if os(macOS)
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
#endif

/// Runs the real AsterConvert helper when its binary is present. The test is
/// skipped on machines where the helper is not built (for example Linux).
final class ConversionIntegrationTests: XCTestCase {
    /// 1x1 transparent PNG.
    private static let onePixelPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

    private func helperURL() -> URL? {
        let manager = FileManager.default
        if let override = ProcessInfo.processInfo.environment["ASTER_CONVERT_HELPER"],
           !override.isEmpty,
           manager.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        let current = URL(fileURLWithPath: manager.currentDirectoryPath)
        var candidates: [URL] = [
            current.appendingPathComponent(".build/debug/AsterConvert"),
            current.appendingPathComponent(".build/release/AsterConvert"),
            current.appendingPathComponent(".build/out/Products/Debug/AsterConvert"),
            current.appendingPathComponent(".build/out/Products/Release/AsterConvert")
        ]
        if let buildEntries = try? manager.contentsOfDirectory(at: current.appendingPathComponent(".build"), includingPropertiesForKeys: nil) {
            for entry in buildEntries {
                candidates.append(entry.appendingPathComponent("debug/AsterConvert"))
                candidates.append(entry.appendingPathComponent("release/AsterConvert"))
            }
        }
        if let executable = Bundle.main.executableURL {
            let directory = executable.deletingLastPathComponent()
            candidates.append(directory.appendingPathComponent("AsterConvert"))
            candidates.append(directory.deletingLastPathComponent().appendingPathComponent("debug/AsterConvert"))
            candidates.append(directory.deletingLastPathComponent().appendingPathComponent("release/AsterConvert"))
        }
        return candidates.first { manager.isExecutableFile(atPath: $0.path) }
    }

    private func waitUntil(timeout: TimeInterval = 30, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    func testHelperConvertsGeneratedPNGAndTextFile() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let png = try directory.file("sample.png", data: Data(base64Encoded: Self.onePixelPNG)!)
        let text = try directory.file("notes.txt", data: Data("Hello Aster\n\n# Title\n".utf8))
        let notAnArchive = try directory.file("archive.zip", data: Data("not a zip".utf8))

        let client = ConversionClient(helperURL: helper)
        defer { client.stop() }
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 2)

        let jpeg = try XCTUnwrap(FileFormatCatalogue.format(forID: "jpeg"))
        let markdown = try XCTUnwrap(FileFormatCatalogue.format(forID: "markdown"))
        let html = try XCTUnwrap(FileFormatCatalogue.format(forID: "html"))
        let pdf = try XCTUnwrap(FileFormatCatalogue.format(forID: "pdf"))

        let pngJob = queue.enqueue(source: png, target: jpeg)
        let textJob = queue.enqueue(source: text, target: markdown)
        let unsupportedJob = queue.enqueue(source: notAnArchive, target: pdf)

        XCTAssertTrue(waitUntil { queue.jobs.allSatisfy { !$0.state.isActive } }, "helper did not finish the jobs")

        let jobs = queue.jobs
        let finishedPNG = try XCTUnwrap(jobs.first { $0.id == pngJob.id })
        XCTAssertEqual(finishedPNG.state, .succeeded, finishedPNG.error ?? "")
        XCTAssertEqual(finishedPNG.outputURL.lastPathComponent, "sample.jpg")
        XCTAssertEqual(finishedPNG.fraction, 1)
        let jpegData = try Data(contentsOf: finishedPNG.outputURL)
        XCTAssertGreaterThan(jpegData.count, 50)
        XCTAssertEqual(Array(jpegData.prefix(2)), [0xFF, 0xD8])

        let finishedText = try XCTUnwrap(jobs.first { $0.id == textJob.id })
        XCTAssertEqual(finishedText.state, .succeeded, finishedText.error ?? "")
        XCTAssertEqual(finishedText.outputURL.lastPathComponent, "notes.md")
        let markdownText = try String(contentsOf: finishedText.outputURL, encoding: .utf8)
        XCTAssertEqual(markdownText, "Hello Aster\n\n# Title\n")

        let finishedUnsupported = try XCTUnwrap(jobs.first { $0.id == unsupportedJob.id })
        XCTAssertEqual(finishedUnsupported.state, .failed)
        XCTAssertEqual(finishedUnsupported.errorCode, "unsupported")
        XCTAssertEqual(finishedUnsupported.error, "Converting .zip to pdf is not supported yet.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: finishedUnsupported.outputURL.path))

        // The helper must still answer after an unsupported job.
        let htmlJob = queue.enqueue(source: text, target: html)
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == htmlJob.id }?.state.isActive == false }, "helper stopped after an unsupported job")
        let finishedHTML = try XCTUnwrap(queue.jobs.first { $0.id == htmlJob.id })
        XCTAssertEqual(finishedHTML.state, .succeeded, finishedHTML.error ?? "")
        XCTAssertEqual(finishedHTML.outputURL.lastPathComponent, "notes.html")
        let htmlText = try String(contentsOf: finishedHTML.outputURL, encoding: .utf8)
        XCTAssertTrue(htmlText.contains("<title>notes</title>"))
        XCTAssertTrue(htmlText.contains("Hello Aster"))
    }

    func testHelperRefusesDirectoryOutputAndCaseInsensitiveSourceOverwrite() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let text = try directory.file("a.txt", data: Data("hello\n".utf8))
        let folder = try directory.directory("a.md")
        let precious = try directory.file("a.md/precious.txt", data: Data("keep".utf8))

        let client = ConversionClient(helperURL: helper)
        defer { client.stop() }
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 1)
        let markdown = try XCTUnwrap(FileFormatCatalogue.format(forID: "markdown"))

        let dirJob = queue.enqueue(
            sources: [text],
            target: markdown,
            options: ConversionEnqueueOptions(outputURL: folder, overwrite: true)
        )!
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == dirJob.id }?.state.isActive == false }, "helper did not finish the directory job")
        let finishedDir = try XCTUnwrap(queue.jobs.first { $0.id == dirJob.id })
        XCTAssertEqual(finishedDir.state, .failed)
        XCTAssertEqual(finishedDir.errorCode, "write")
        XCTAssertTrue(finishedDir.error?.contains("folder") ?? false)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(try String(contentsOf: precious, encoding: .utf8), "keep")

        let planned = ConversionOutputPlanner.plan(
            sources: [text],
            targetFormatID: "markdown",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .overwrite)
        )
        let plannedOutput = try XCTUnwrap(planned.first?.outputURL)
        XCTAssertEqual(plannedOutput.lastPathComponent, "a (2).md")
        let numberedJob = queue.enqueue(
            sources: [text],
            target: markdown,
            options: ConversionEnqueueOptions(outputURL: plannedOutput, overwrite: true)
        )!
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == numberedJob.id }?.state.isActive == false }, "helper did not finish the numbered job")
        let finishedNumbered = try XCTUnwrap(queue.jobs.first { $0.id == numberedJob.id })
        XCTAssertEqual(finishedNumbered.state, .succeeded, finishedNumbered.error ?? "")
        XCTAssertEqual(try String(contentsOf: plannedOutput, encoding: .utf8), "hello\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))

        try XCTSkipUnless(ConversionPathIdentity.isCaseInsensitiveVolume(for: directory.url), "Requires a case-insensitive volume")
        let source = try directory.file("Report.TXT", data: Data("original".utf8))
        let samePath = directory.url.appendingPathComponent("report.txt")
        let guardJob = queue.enqueue(
            sources: [source],
            target: markdown,
            options: ConversionEnqueueOptions(outputURL: samePath, overwrite: true)
        )!
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == guardJob.id }?.state.isActive == false }, "helper did not finish the source guard job")
        let finishedGuard = try XCTUnwrap(queue.jobs.first { $0.id == guardJob.id })
        XCTAssertEqual(finishedGuard.state, .failed)
        XCTAssertEqual(finishedGuard.errorCode, "invalid")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")

        let a = try directory.file("A.TXT", data: Data("a".utf8))
        let b = try directory.file("B.TXT", data: Data("b".utf8))
        let textTarget = try XCTUnwrap(FileFormatCatalogue.format(forID: "text"))
        let mergeJob = queue.enqueue(
            sources: [a, b],
            target: textTarget,
            options: ConversionEnqueueOptions(
                outputURL: directory.url.appendingPathComponent("a.txt"),
                overwrite: true,
                mergeSources: [a, b]
            )
        )!
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == mergeJob.id }?.state.isActive == false }, "helper did not finish the merge guard job")
        let finishedMerge = try XCTUnwrap(queue.jobs.first { $0.id == mergeJob.id })
        XCTAssertEqual(finishedMerge.state, .failed)
        XCTAssertEqual(finishedMerge.errorCode, "invalid")
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "a")
    }

    func testHelperRefusesSymlinkedSourceOverwrite() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let real = try directory.directory("Real")
        let source = try directory.file("Real/Report.TXT", data: Data("original".utf8))
        let link = directory.url.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let client = ConversionClient(helperURL: helper)
        defer { client.stop() }
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 1)
        let html = try XCTUnwrap(FileFormatCatalogue.format(forID: "html"))
        let output = link.appendingPathComponent("Report.TXT")
        let job = queue.enqueue(
            sources: [source],
            target: html,
            options: ConversionEnqueueOptions(outputURL: output, overwrite: true)
        )!
        XCTAssertTrue(waitUntil { queue.jobs.first { $0.id == job.id }?.state.isActive == false }, "helper did not finish the symlink guard job")
        let finished = try XCTUnwrap(queue.jobs.first { $0.id == job.id })
        XCTAssertEqual(finished.state, .failed)
        XCTAssertEqual(finished.errorCode, "invalid")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")
    }

    func testHelperWritesSpecCompliantGMA() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let sourceDir = try directory.directory("source")
        try directory.file("source/hello.txt", data: Data("Hello".utf8))
        try directory.file("source/dir/inner.txt", data: Data("Inner".utf8))
        let zipURL = directory.url.appendingPathComponent("normal.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", zipURL.path, "hello.txt", "dir"]
        zip.currentDirectoryURL = sourceDir
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)

        let gmaURL = directory.url.appendingPathComponent("normal_out.gma")
        let session = try HelperSession(helper: helper)
        defer { session.stop() }
        try session.send(ConversionHelperRequest(type: .convert, id: "gma", source: zipURL.path, target: "gma", output: gmaURL.path))
        let result = try XCTUnwrap(session.waitForResult(id: "gma", timeout: 15))
        XCTAssertEqual(result.status, "succeeded", result.error ?? "")

        let data = try Data(contentsOf: gmaURL)
        var offset = 0
        func readUInt32() throws -> UInt32 {
            guard offset + 4 <= data.count else { throw NSError(domain: "gma", code: 1) }
            let value = data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            offset += 4
            return UInt32(littleEndian: value)
        }
        func readUInt64() throws -> UInt64 {
            guard offset + 8 <= data.count else { throw NSError(domain: "gma", code: 2) }
            let value = data.subdata(in: offset..<(offset + 8)).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
            offset += 8
            return UInt64(littleEndian: value)
        }
        func readString() throws -> String {
            guard let end = data[offset...].firstIndex(of: 0) else { throw NSError(domain: "gma", code: 3) }
            let text = String(decoding: data[offset..<end], as: UTF8.self)
            offset = end + 1
            return text
        }

        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "GMAD")
        offset = 4
        XCTAssertEqual(data[offset], 3)
        offset += 1
        _ = try readUInt64()
        _ = try readUInt64()
        XCTAssertEqual(try readString(), "")
        XCTAssertFalse(try readString().isEmpty)
        XCTAssertEqual(try readString(), "")
        XCTAssertEqual(try readString(), "Aster")
        XCTAssertEqual(try readUInt32(), 1)

        var entries: [(index: UInt32, path: String, size: Int, crc: UInt32)] = []
        while true {
            let index = try readUInt32()
            if index == 0 { break }
            let path = try readString()
            let size = Int(try readUInt64())
            let crc = try readUInt32()
            entries.append((index, path, size, crc))
        }
        XCTAssertEqual(entries.map(\.index), [1, 2])
        XCTAssertEqual(entries.map(\.path), ["dir/inner.txt", "hello.txt"])
        let expected: [String: Data] = [
            "dir/inner.txt": Data("Inner".utf8),
            "hello.txt": Data("Hello".utf8)
        ]
        for entry in entries {
            guard offset + entry.size <= data.count else {
                return XCTFail("GMA data for \(entry.path) is truncated.")
            }
            let blob = data.subdata(in: offset..<(offset + entry.size))
            offset += entry.size
            XCTAssertEqual(blob, expected[entry.path])
            XCTAssertEqual(entry.crc, crc32(blob), "CRC mismatch for \(entry.path)")
        }
        XCTAssertEqual(offset + 4, data.count, "Unexpected trailing bytes in GMA.")
        let storedAddonCRC = try readUInt32()
        XCTAssertEqual(offset, data.count)
        XCTAssertEqual(storedAddonCRC, crc32(data.subdata(in: 0..<(data.count - 4))))
    }

    func testHelperExternalEngineDrainsLargeStderr() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let fakeDir = try directory.directory("fake")
        let fake = fakeDir.appendingPathComponent("ffmpeg")
        let script = """
        #!/bin/sh
        if [ "$1" = "-version" ]; then echo "ffmpeg version fake"; exit 0; fi
        i=0
        while [ $i -lt 1000 ]; do
          printf 'frame=  123 fps= 45 q=28.0 size=     256kB time=00:00:04.10 bitrate= 512.0kbits/s speed=1.5x    \\r' >&2
          i=$((i+1))
        done
        for last; do :; done
        echo fake > "$last"
        exit 0
        """
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let source = try directory.file("song.mp3", data: Data("ID3fake".utf8))
        let output = directory.url.appendingPathComponent("out.wav")
        let session = try HelperSession(helper: helper, arguments: ["-aster.conversion.engines.ffmpeg.ownCopy", fake.path])
        defer { session.stop() }
        try session.send(ConversionHelperRequest(type: .convert, id: "ff1", source: source.path, target: "wav", output: output.path))
        let result = try XCTUnwrap(session.waitForResult(id: "ff1", timeout: 15))
        XCTAssertEqual(result.status, "succeeded", result.error ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    func testHelperArchiveDrainsLargeStderrAndCancels() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        let directory = try TemporaryDirectory()
        let tarURL = directory.url.appendingPathComponent("many_symlink.tar")
        try makeSymlinkTar(at: tarURL)
        let zipOutput = directory.url.appendingPathComponent("out.zip")
        let session = try HelperSession(helper: helper)
        defer { session.stop() }
        try session.send(ConversionHelperRequest(type: .convert, id: "symmany", source: tarURL.path, target: "zip", output: zipOutput.path))
        let result = try XCTUnwrap(session.waitForResult(id: "symmany", timeout: 15))
        XCTAssertEqual(result.status, "failed")
        XCTAssertEqual(result.code, "invalid")
        XCTAssertFalse(FileManager.default.fileExists(atPath: zipOutput.path))

        let fake7zDir = try directory.directory("fake7z")
        let fake7z = fake7zDir.appendingPathComponent("7zz")
        let script = """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "7-Zip 99.00 fake"; exit 0; fi
        if [ "$1" = "l" ]; then
          echo "Path = $3"
          echo "Path = a.txt"
          exit 0
        fi
        i=0
        while [ $i -lt 1000 ]; do
          printf 'noise noise noise noise noise noise noise noise noise noise noise noise noise noise noise noise\\n' >&2
          i=$((i+1))
        done
        exec sleep 30
        """
        try script.write(to: fake7z, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake7z.path)
        let seven = try directory.file("fake.7z", data: Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))
        let cancelOutput = directory.url.appendingPathComponent("cancel.zip")
        let cancelSession = try HelperSession(helper: helper, arguments: ["-aster.conversion.engines.sevenzip.ownCopy", fake7z.path])
        defer { cancelSession.stop() }
        try cancelSession.send(ConversionHelperRequest(type: .convert, id: "arc2", source: seven.path, target: "zip", output: cancelOutput.path))
        Thread.sleep(forTimeInterval: 0.5)
        try cancelSession.send(ConversionHelperRequest(type: .cancel, id: "arc2"))
        let cancelResult = try XCTUnwrap(cancelSession.waitForResult(id: "arc2", timeout: 10))
        XCTAssertEqual(cancelResult.status, "cancelled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelOutput.path))
    }

    private func makeSymlinkTar(at url: URL) throws {
        var tar = Data()
        func appendHeader(name: String, type: UInt8, linkName: String = "", size: Int = 0) {
            var header = [UInt8](repeating: 0, count: 512)
            func put(_ text: String, at offset: Int, length: Int) {
                let bytes = Array(text.utf8.prefix(length))
                for (index, byte) in bytes.enumerated() { header[offset + index] = byte }
            }
            put(name, at: 0, length: 100)
            put("0000644", at: 100, length: 8)
            put("0000000", at: 108, length: 8)
            put("0000000", at: 116, length: 8)
            put(String(format: "%011o", size), at: 124, length: 12)
            put("00000000000", at: 136, length: 12)
            for index in 148..<156 { header[index] = 0x20 }
            header[156] = type
            put(linkName, at: 157, length: 100)
            put("ustar", at: 257, length: 6)
            put("00", at: 263, length: 2)
            let checksum = header.reduce(0) { $0 + Int($1) }
            put(String(format: "%06o", checksum), at: 148, length: 8)
            header[154] = 0
            header[155] = 0x20
            tar.append(contentsOf: header)
        }
        appendHeader(name: "link", type: UInt8(ascii: "2"), linkName: "/tmp")
        let content = Data("x".utf8)
        for index in 0..<3000 {
            appendHeader(name: "link/evil\(index).txt", type: UInt8(ascii: "0"), size: content.count)
            tar.append(content)
            tar.append(Data(count: 512 - content.count))
        }
        tar.append(Data(count: 1024))
        try tar.write(to: url)
    }

    private func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB88320 ^ (value >> 1)) : (value >> 1)
            }
            table[index] = value
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    func testHelperReadsTextFromPDFHEICAndBMP() throws {
        guard let helper = helperURL() else {
            throw XCTSkip("AsterConvert helper binary is not built.")
        }
        #if os(macOS)
        let directory = try TemporaryDirectory()
        let pdf = directory.url.appendingPathComponent("scan.pdf")
        let heic = directory.url.appendingPathComponent("photo.heic")
        let bmp = directory.url.appendingPathComponent("image.bmp")
        guard let image = Self.textImage() else {
            return XCTFail("Could not render the OCR fixture image")
        }
        XCTAssertTrue(Self.writeImage(image, to: heic, type: .heic))
        XCTAssertTrue(Self.writeImage(image, to: bmp, type: .bmp))
        XCTAssertTrue(Self.writeTextPDF(to: pdf))

        let client = ConversionClient(helperURL: helper)
        defer { client.stop() }
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 2)
        let text = try XCTUnwrap(FileFormatCatalogue.format(forID: "text"))
        let jobs = [pdf, heic, bmp].map { queue.enqueue(source: $0, target: text) }
        XCTAssertTrue(waitUntil(timeout: 120) { queue.jobs.allSatisfy { !$0.state.isActive } }, "helper did not finish the OCR jobs")
        for job in jobs {
            let finished = try XCTUnwrap(queue.jobs.first { $0.id == job.id })
            XCTAssertEqual(finished.state, .succeeded, "\(job.sourceURL.lastPathComponent): \(finished.error ?? "")")
            let output = try String(contentsOf: finished.outputURL, encoding: .utf8)
            XCTAssertTrue(output.uppercased().contains("HELLO"), "\(job.sourceURL.lastPathComponent): \(output)")
        }
        #else
        throw XCTSkip("OCR fixtures need macOS ImageIO and CoreText.")
        #endif
    }

    #if os(macOS)
    private static func textLine() -> CTLine {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: "HELLO ASTER", attributes: attributes))
    }

    private static func textImage() -> CGImage? {
        let width = 640
        let height = 200
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.textPosition = CGPoint(x: 40, y: 70)
        CTLineDraw(textLine(), context)
        return context.makeImage()
    }

    private static func writeImage(_ image: CGImage, to url: URL, type: UTType) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    private static func writeTextPDF(to url: URL) -> Bool {
        var mediaBox = CGRect(x: 0, y: 0, width: 640, height: 200)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return false
        }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(mediaBox)
        context.textPosition = CGPoint(x: 40, y: 70)
        CTLineDraw(textLine(), context)
        context.endPDFPage()
        context.closePDF()
        return true
    }
    #endif
}

private final class HelperSession: @unchecked Sendable {
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var events: [ConversionHelperEvent] = []

    init(helper: URL, arguments: [String] = []) throws {
        process.executableURL = helper
        process.arguments = arguments
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.consume(data)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
    }

    private func consume(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer.subdata(in: buffer.startIndex..<newline))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lock.unlock()
        let decoder = JSONDecoder()
        let decoded = lines.compactMap { try? decoder.decode(ConversionHelperEvent.self, from: $0) }
        guard !decoded.isEmpty else { return }
        lock.lock()
        events.append(contentsOf: decoded)
        lock.unlock()
    }

    func send(_ request: ConversionHelperRequest) throws {
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
    }

    func waitForResult(id: String, timeout: TimeInterval) -> ConversionHelperEvent? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let found = events.first { $0.type == ConversionHelperEvent.Kind.result.rawValue && $0.id == id }
            lock.unlock()
            if let found { return found }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        lock.lock()
        defer { lock.unlock() }
        return events.first { $0.type == ConversionHelperEvent.Kind.result.rawValue && $0.id == id }
    }

    func stop() {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}
