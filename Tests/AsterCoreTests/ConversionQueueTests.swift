import Foundation
import XCTest
@testable import AsterCore

private final class FakeTransport: ConversionHelperTransport {
    struct SendError: Error {}

    var onEvent: ((ConversionHelperEvent) -> Void)?
    var onTermination: ((String?) -> Void)?
    var sent: [ConversionHelperRequest] = []
    var cancelled: [String] = []
    var failNextSend = false
    var stopCount = 0

    func send(_ request: ConversionHelperRequest) throws {
        if failNextSend {
            failNextSend = false
            throw SendError()
        }
        sent.append(request)
    }

    func cancel(id: String) {
        cancelled.append(id)
    }

    func stop() {
        stopCount += 1
    }

    func emitProgress(_ id: String, fraction: Double) {
        onEvent?(ConversionHelperEvent(type: .progress, id: id, fraction: fraction, message: "Working"))
    }

    func emitResult(_ id: String, status: ConversionHelperEvent.Status, output: String? = nil, error: String? = nil, code: String? = nil) {
        onEvent?(ConversionHelperEvent(type: .result, id: id, status: status, output: output, error: error, code: code))
    }

    func terminate(_ reason: String?) {
        onTermination?(reason)
    }
}

final class ConversionQueueTests: XCTestCase {
    private func format(_ id: String) -> FileFormat {
        guard let format = FileFormatCatalogue.format(forID: id) else {
            fatalError("missing catalogue format \(id)")
        }
        return format
    }

    private func source(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-queue-tests-\(UUID().uuidString)/\(name)")
    }

    func testJobsStartInOrderUpToTheLimit() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 2)
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))
        let c = queue.enqueue(source: source("c.png"), target: format("jpeg"))

        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id])
        XCTAssertEqual(queue.jobs.map(\.state), [.running, .running, .queued])
        XCTAssertEqual(transport.sent.map(\.target), ["jpeg", "jpeg"])
        XCTAssertEqual(transport.sent.map(\.type), ["convert", "convert"])

        transport.emitResult(a.id, status: .succeeded, output: a.outputURL.path)
        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id, c.id])
        XCTAssertEqual(queue.jobs.map(\.state), [.succeeded, .running, .running])
    }

    func testLimitClampsToAtLeastOneAndRunsOneJobAtATime() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 0)
        let a = queue.enqueue(source: source("a.png"), target: format("png"))
        let b = queue.enqueue(source: source("b.png"), target: format("tiff"))

        XCTAssertEqual(transport.sent.map(\.id), [a.id])
        transport.emitResult(a.id, status: .succeeded, output: a.outputURL.path)
        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id])
        XCTAssertEqual(queue.jobs.last?.state, .running)
    }

    func testProgressAndSuccessUpdateTheJob() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport)
        var finished: [ConversionJob] = []
        queue.onJobFinished = { finished.append($0) }
        let job = queue.enqueue(source: source("photo.png"), target: format("jpeg"))

        transport.emitProgress(job.id, fraction: 0.42)
        XCTAssertEqual(queue.jobs.first?.state, .running)
        XCTAssertEqual(queue.jobs.first?.fraction ?? 0, 0.42, accuracy: 0.0001)

        transport.emitProgress(job.id, fraction: 9)
        XCTAssertEqual(queue.jobs.first?.fraction, 1)

        let output = job.outputURL.path
        transport.emitResult(job.id, status: .succeeded, output: output)
        let done = queue.jobs.first
        XCTAssertEqual(done?.state, .succeeded)
        XCTAssertEqual(done?.fraction, 1)
        XCTAssertEqual(done?.outputURL.path, output)
        XCTAssertNil(done?.error)
        XCTAssertEqual(finished.map(\.id), [job.id])
        XCTAssertEqual(finished.first?.state, .succeeded)
    }

    func testOutputNamesAvoidExistingFilesAndOtherJobs() throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file("photo.png")
        let first = ConversionOutputNaming.outputURL(for: source, targetExtension: "jpg")
        XCTAssertEqual(first.lastPathComponent, "photo.jpg")

        try directory.file("photo.jpg")
        let second = ConversionOutputNaming.outputURL(for: source, targetExtension: "jpg")
        XCTAssertEqual(second.lastPathComponent, "photo (2).jpg")

        let reserved: Set<String> = [second.standardizedFileURL.path]
        let third = ConversionOutputNaming.outputURL(for: source, targetExtension: "jpg", reserved: reserved)
        XCTAssertEqual(third.lastPathComponent, "photo (3).jpg")

        let textTarget = ConversionOutputNaming.outputURL(for: try directory.file("notes.txt"), targetExtension: "md")
        XCTAssertEqual(textTarget.lastPathComponent, "notes.md")
    }

    func testTwoJobsForTheSameSourceGetDifferentOutputNames() throws {
        let directory = try TemporaryDirectory()
        let source = try directory.file("photo.png")
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 2)
        let first = queue.enqueue(source: source, target: format("jpeg"))
        let second = queue.enqueue(source: source, target: format("jpeg"))
        XCTAssertNotEqual(first.outputURL, second.outputURL)
        XCTAssertEqual(second.outputURL.lastPathComponent, "photo (2).jpg")
    }

    func testCancellingAQueuedJobNeverSendsIt() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))
        XCTAssertEqual(transport.sent.map(\.id), [a.id])

        queue.cancel(id: b.id)
        XCTAssertEqual(queue.jobs.last?.state, .cancelled)
        XCTAssertTrue(transport.cancelled.isEmpty)
        XCTAssertEqual(transport.sent.map(\.id), [a.id])

        transport.emitResult(a.id, status: .succeeded, output: a.outputURL.path)
        XCTAssertEqual(transport.sent.map(\.id), [a.id])
    }

    func testCancellingARunningJobAsksTheHelperAndStartsTheNextJob() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))

        queue.cancel(id: a.id)
        XCTAssertEqual(transport.cancelled, [a.id])
        XCTAssertEqual(queue.jobs.first?.state, .running)
        XCTAssertEqual(queue.jobs.first?.isCancelling, true)
        XCTAssertEqual(queue.jobs.first?.statusText, "Cancelling…")

        transport.emitResult(a.id, status: .cancelled)
        XCTAssertEqual(queue.jobs.first?.state, .cancelled)
        XCTAssertEqual(queue.jobs.first?.isCancelling, false)
        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id])
        XCTAssertEqual(queue.jobs.last?.state, .running)
    }

    func testUnsupportedResultGivesAClearErrorPerJob() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let a = queue.enqueue(source: source("a.zip"), target: format("pdf"))
        let b = queue.enqueue(source: source("b.txt"), target: format("markdown"))
        var finished: [ConversionJob] = []
        queue.onJobFinished = { finished.append($0) }

        transport.emitResult(a.id, status: .failed, error: "Converting .zip to pdf is not supported yet.", code: "unsupported")
        let failed = queue.jobs.first
        XCTAssertEqual(failed?.state, .failed)
        XCTAssertEqual(failed?.error, "Converting .zip to pdf is not supported yet.")
        XCTAssertEqual(failed?.errorCode, "unsupported")
        XCTAssertEqual(failed?.statusText, "Failed")
        XCTAssertEqual(queue.jobs.last?.state, .running)
        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id])
        XCTAssertNil(queue.jobs.last?.error)

        transport.emitResult(b.id, status: .succeeded, output: b.outputURL.path)
        XCTAssertEqual(finished.map(\.state), [.failed, .succeeded])
        XCTAssertEqual(queue.jobs.map(\.state), [.failed, .succeeded])
    }

    func testFailedResultWithoutMessageGetsADefaultError() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport)
        let job = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        transport.emitResult(job.id, status: .failed)
        XCTAssertEqual(queue.jobs.first?.state, .failed)
        XCTAssertEqual(queue.jobs.first?.error, "Conversion failed.")
    }

    func testSendFailureFailsTheJobAndContinuesWithTheNext() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        transport.failNextSend = true
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))

        XCTAssertEqual(queue.jobs.first?.state, .failed)
        XCTAssertEqual(queue.jobs.first?.errorCode, "helper")
        XCTAssertNotNil(queue.jobs.first?.error)
        XCTAssertEqual(queue.jobs.last?.state, .running)
        XCTAssertEqual(transport.sent.map(\.id), [b.id])
        XCTAssertNotEqual(a.id, b.id)
    }

    func testHelperTerminationFailsRunningJobsAndStartsQueuedOnes() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))

        transport.terminate("The conversion helper stopped unexpectedly.")
        XCTAssertEqual(queue.jobs.first?.state, .failed)
        XCTAssertEqual(queue.jobs.first?.error, "The conversion helper stopped unexpectedly.")
        XCTAssertEqual(queue.jobs.first?.errorCode, "helper")
        XCTAssertEqual(transport.sent.map(\.id), [a.id, b.id])
        XCTAssertEqual(queue.jobs.last?.state, .running)
    }

    func testShutdownStopsTheTransportAndClearsQueuedJobs() {
        let transport = FakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let a = queue.enqueue(source: source("a.png"), target: format("jpeg"))
        let b = queue.enqueue(source: source("b.png"), target: format("jpeg"))
        queue.shutdown()
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertEqual(queue.jobs.first?.state, .running)
        XCTAssertEqual(queue.jobs.last?.state, .failed)
        XCTAssertNotEqual(a.id, b.id)
    }

    func testProtocolRequestsRoundTripThroughJSON() throws {
        let request = ConversionHelperRequest(type: .convert, id: "job-1", source: "/tmp/a.png", target: "jpeg", output: "/tmp/a.jpg")
        let data = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(ConversionHelperRequest.self, from: data)
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.type, "convert")

        let event = ConversionHelperEvent(type: .result, id: "job-1", status: .failed, error: "Nope", code: "unsupported")
        let eventData = try JSONEncoder().encode(event)
        let decodedEvent = try JSONDecoder().decode(ConversionHelperEvent.self, from: eventData)
        XCTAssertEqual(decodedEvent, event)
        XCTAssertEqual(decodedEvent.status, "failed")
    }

    func testJSONLineBufferJoinsPartialLines() {
        var buffer = JSONLineBuffer()
        XCTAssertTrue(buffer.append(Data("{\"a\":1".utf8)).isEmpty)
        let lines = buffer.append(Data("}\r\n{\"b\":2}\n\n".utf8))
        XCTAssertEqual(lines.map { String(decoding: $0, as: UTF8.self) }, ["{\"a\":1}", "{\"b\":2}"])
    }
}

final class ConversionMenuMappingTests: XCTestCase {
    private func plan(_ sources: [URL], off: Set<String> = []) -> ConversionMenuPlan? {
        ConversionMenuBuilder.plan(for: sources) { key in !off.contains(key) }
    }

    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-menu-\(UUID().uuidString)/\(name)")
    }

    func testEntryPointDisappearsWhenSwitchIsOff() {
        XCTAssertNil(plan([file("photo.png")], off: ["entry.contextMenu"]))
        XCTAssertNil(plan([file("photo.png")], off: ["enabled"]))
        XCTAssertNotNil(plan([file("photo.png")]))
    }

    func testEmptySelectionIsDisabled() {
        let result = plan([])
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.sources, [])
        XCTAssertEqual(result?.targets, [])
        XCTAssertEqual(result?.isEnabled, false)
    }

    func testPNGTargetsFollowTheCatalogue() {
        let result = plan([file("photo.png")])
        XCTAssertEqual(result?.sources.count, 1)
        XCTAssertEqual(result?.targets.map(\.formatID), ["jpeg", "heic", "webp", "tiff", "bmp", "pdf", "text"])
        XCTAssertEqual(result?.isEnabled, true)
        XCTAssertEqual(result?.targets.first?.title, "JPEG image")
        XCTAssertEqual(result?.targets.first(where: { $0.formatID == "pdf" })?.familyKey, "family.pdf")
        XCTAssertEqual(result?.targets.last?.familyKey, "family.text")
    }

    func testJPGSourceSkipsJPEGTarget() throws {
        let directory = try TemporaryDirectory()
        let jpg = try directory.file("photo.JPG")
        let result = plan([jpg])
        XCTAssertEqual(result?.targets.map(\.formatID), ["png", "heic", "webp", "tiff", "bmp", "pdf", "text"])
    }

    func testPDFTargetsImagesAndText() {
        let result = plan([file("report.pdf")])
        XCTAssertEqual(result?.targets.map(\.formatID), ["png", "jpeg", "tiff", "bmp", "text"])
    }

    func testTextAndMarkdownMapping() {
        XCTAssertEqual(plan([file("notes.txt")])?.targets.map(\.formatID), ["markdown", "html"])
        XCTAssertEqual(plan([file("README.md")])?.targets.map(\.formatID), ["text", "html"])
        XCTAssertEqual(plan([file("page.html")])?.targets.map(\.formatID), ["text", "markdown"])
    }

    func testHWPXMappingUsesHWPFamily() {
        let result = plan([file("document.hwpx")])
        XCTAssertEqual(result?.targets.map(\.formatID), ["text", "markdown", "html"])
        XCTAssertEqual(plan([file("document.hwpx")], off: ["family.hwp"])?.targets, [])
        XCTAssertEqual(plan([file("document.hwpx")], off: ["family.text"])?.targets, [])
    }

    func testFamilySwitchesRemoveTargetsAndSources() {
        let png = file("photo.png")
        XCTAssertEqual(plan([png], off: ["family.pdf"])?.targets.map(\.formatID), ["jpeg", "heic", "webp", "tiff", "bmp", "text"])
        XCTAssertEqual(plan([png], off: ["family.images"])?.targets, [])
        XCTAssertEqual(plan([png], off: ["family.images"])?.isEnabled, false)

        let pdf = file("report.pdf")
        XCTAssertEqual(plan([pdf], off: ["family.pdf"])?.targets, [])
        XCTAssertEqual(plan([pdf], off: ["family.images"])?.targets.map(\.formatID), ["text"])

        let txt = file("notes.txt")
        XCTAssertEqual(plan([txt], off: ["family.text"])?.targets, [])
        XCTAssertEqual(plan([txt], off: ["family.pdf"])?.targets.map(\.formatID), ["markdown", "html"])
    }

    func testMixedSelectionOnlyOffersCommonTargets() {
        let mixed = plan([file("photo.png"), file("notes.txt")])
        XCTAssertEqual(mixed?.targets, [])
        XCTAssertEqual(mixed?.isEnabled, false)

        let twoPNGs = plan([file("one.png"), file("two.png")])
        XCTAssertEqual(twoPNGs?.targets.map(\.formatID), ["jpeg", "heic", "webp", "tiff", "bmp", "pdf", "text"])
        XCTAssertEqual(twoPNGs?.sources.count, 2)
    }

    func testFolderSelectionIsDisabled() throws {
        let directory = try TemporaryDirectory()
        let folder = try directory.directory("Folder")
        let result = plan([folder])
        XCTAssertEqual(result?.targets, [])
        XCTAssertEqual(result?.isEnabled, false)
        XCTAssertEqual(result?.sources, [folder])
    }

    func testUnsupportedFilesAreDisabled() {
        let result = plan([file("archive.zip"), file("model.glb")])
        XCTAssertEqual(result?.targets, [])
        XCTAssertEqual(result?.isEnabled, false)
    }

    func testCatalogueRoutesMatchSupportedTargets() {
        let png = file("photo.png")
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "jpeg")?.kind, .imageIO)
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "pdf")?.kind, .imageToPDF)
        XCTAssertNil(ConversionSupport.route(sourceURL: png, targetFormatID: "png"))

        let pdf = file("report.pdf")
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "png")?.kind, .pdfToImage)
        XCTAssertNil(ConversionSupport.route(sourceURL: pdf, targetFormatID: "webp"))

        let markdown = file("README.md")
        XCTAssertEqual(ConversionSupport.route(sourceURL: markdown, targetFormatID: "html")?.kind, .textCodec)
        XCTAssertNil(ConversionSupport.route(sourceURL: markdown, targetFormatID: "png"))

        let hwpx = file("document.hwpx")
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "text")?.kind, .hwpxToText)
        XCTAssertNil(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "pdf"))
        XCTAssertNil(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "hwpx"))

        let zip = file("archive.zip")
        XCTAssertNil(ConversionSupport.route(sourceURL: zip, targetFormatID: "pdf"))
    }

    func testFamilyKeysAndOutputExtensions() {
        XCTAssertEqual(ConversionSupport.familyKey(for: .image), "family.images")
        XCTAssertEqual(ConversionSupport.familyKey(for: .slides), "family.presentations")
        XCTAssertEqual(ConversionSupport.familyKey(for: .threeD), "family.models3D")
        XCTAssertEqual(ConversionSupport.familyKey(for: .code), "family.text")
        XCTAssertNil(ConversionSupport.familyKey(for: .other))
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: file("document.hwpx")), "family.hwp")
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: file("photo.png")), "family.images")

        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "text"), "txt")
        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "markdown"), "md")
        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "jpeg"), "jpg")
        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "png"), "png")
        XCTAssertEqual(ConversionSupport.outputExtension(forFormatID: "pdf"), "pdf")
        XCTAssertNil(ConversionSupport.outputExtension(forFormatID: "missing"))
    }
}
