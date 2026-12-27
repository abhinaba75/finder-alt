import Foundation
import XCTest
@testable import AsterCore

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
            current.appendingPathComponent(".build/release/AsterConvert")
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
}
