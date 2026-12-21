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
}
