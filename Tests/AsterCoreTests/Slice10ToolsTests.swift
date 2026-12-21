import XCTest
@testable import AsterCore

final class Slice10ToolsTests: XCTestCase {
    private func settings(_ offKeys: String...) -> ConversionSettingsStore {
        let defaults = UserDefaults(suiteName: "slice10.\(UUID().uuidString)")!
        let store = ConversionSettingsStore(defaults: defaults)
        for key in offKeys { store.set(false, forKey: key) }
        return store
    }

    func testMergeOrderReorderRemovePreviewAndUndo() {
        let urls = ["a.pdf", "b.pdf", "c.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        var model = MergeOrderModel(urls: urls)
        XCTAssertEqual(model.previewLines, ["1. a.pdf", "2. b.pdf", "3. c.pdf"])
        XCTAssertTrue(model.move(from: 0, to: 2))
        XCTAssertEqual(model.fileNames, ["b.pdf", "c.pdf", "a.pdf"])
        XCTAssertEqual(model.previewText, "b.pdf → c.pdf → a.pdf")
        XCTAssertTrue(model.canUndo)
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.fileNames, ["a.pdf", "b.pdf", "c.pdf"])
        XCTAssertTrue(model.redo())
        XCTAssertTrue(model.remove(at: 1))
        XCTAssertEqual(model.orderedURLs.map(\.lastPathComponent), ["b.pdf", "a.pdf"])
        XCTAssertTrue(model.remove(at: 0))
        XCTAssertFalse(model.remove(at: 0))
        XCTAssertEqual(model.removeDisabledReason(at: 0), "Keep at least one file in the join")
        XCTAssertEqual(model.fileNames, ["a.pdf"])
        XCTAssertTrue(model.reset())
        XCTAssertEqual(model.fileNames, ["a.pdf", "b.pdf", "c.pdf"])
    }

    func testMergeOrderRemembersLastOrderPerBatch() {
        let defaults = UserDefaults(suiteName: "slice10.merge.\(UUID().uuidString)")!
        let memory = MergeOrderMemory(defaults: defaults)
        let batch = ["a.pdf", "b.pdf", "c.pdf"].map { URL(fileURLWithPath: "/work/\($0)") }
        var model = memory.model(for: batch)
        XCTAssertEqual(model.fileNames, ["a.pdf", "b.pdf", "c.pdf"])
        XCTAssertTrue(model.move(from: 2, to: 0))
        XCTAssertTrue(model.remove(at: 1))
        memory.remember(model, for: batch)
        XCTAssertEqual(memory.model(for: batch).fileNames, ["c.pdf", "b.pdf", "a.pdf"])
        let otherBatch = ["x.pdf", "y.pdf"].map { URL(fileURLWithPath: "/work/\($0)") }
        XCTAssertEqual(memory.model(for: otherBatch).fileNames, ["x.pdf", "y.pdf"])
        memory.clear()
        XCTAssertEqual(memory.model(for: batch).fileNames, ["a.pdf", "b.pdf", "c.pdf"])
    }

    func testMergeOrderSwitchOffHidesToolAndBlocksReadiness() {
        let on = settings()
        XCTAssertTrue(EditorToolAvailability.visibleTools(settings: on).contains(.mergeOrder))
        XCTAssertNil(EditorToolAvailability.reason(for: .mergeOrder, settings: on))
        XCTAssertEqual(MergeOrderModel.readiness(settings: on, itemCount: 2), .ready())
        let off = settings("tools.mergeOrder")
        XCTAssertFalse(EditorToolAvailability.visibleTools(settings: off).contains(.mergeOrder))
        XCTAssertEqual(EditorToolAvailability.reason(for: .mergeOrder, settings: off), "Tool switch is off")
        XCTAssertEqual(MergeOrderModel.readiness(settings: off, itemCount: 2), .blocked("Tool switch is off"))
        XCTAssertEqual(MergeOrderModel.readiness(settings: on, itemCount: 0), .blocked("Select a file first"))
    }

    func testVideoClipAndCropModelWithTrimPresetsAudioAndUndo() {
        let source = URL(fileURLWithPath: "/tmp/movie.mov")
        var model = VideoClipCropModel(sourceURL: source, duration: 60, width: 1920, height: 1080)
        XCTAssertTrue(model.setTrim(start: 5, end: 20))
        XCTAssertEqual(model.trimDuration, 15, accuracy: 0.001)
        XCTAssertEqual(model.setTrim(start: -3, end: 100), true)
        XCTAssertEqual(model.trimStart, 0)
        XCTAssertEqual(model.trimEnd, 60)
        XCTAssertTrue(model.setTrim(start: 5, end: 20))
        XCTAssertTrue(model.applyCropPreset(.square))
        XCTAssertEqual(model.outputWidth, 1080)
        XCTAssertEqual(model.outputHeight, 1080)
        XCTAssertEqual(model.cropPixels.x, 420)
        XCTAssertTrue(model.applyCropPreset(.widescreen))
        XCTAssertEqual(model.outputWidth, 1920)
        XCTAssertEqual(model.outputHeight, 1080)
        XCTAssertTrue(model.setCropRect(EditorRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)))
        XCTAssertEqual(model.cropPreset, .custom)
        XCTAssertEqual(model.outputWidth, 960)
        XCTAssertEqual(model.outputHeight, 540)
        XCTAssertEqual(model.preview.trimText, "00:05.0 – 00:20.0")
        XCTAssertTrue(model.preview.keepsAudio)
        XCTAssertTrue(model.preview.sourceUntouched)
        let clipArgs = model.clipArguments(output: model.clipOutputURL)
        XCTAssertTrue(clipArgs.contains("crop=960:540:192:108"))
        XCTAssertTrue(clipArgs.contains("aac"))
        XCTAssertTrue(clipArgs.contains("15.000"))
        XCTAssertTrue(model.cropArguments(output: model.cropOutputURL).contains("crop=960:540:192:108"))
        XCTAssertEqual(model.clipOutputURL.lastPathComponent, "movie_clip.mov")
        XCTAssertEqual(model.cropOutputURL.lastPathComponent, "movie_cropped.mov")
        XCTAssertNotEqual(model.clipOutputURL, source)
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.cropPreset, .widescreen)
        XCTAssertTrue(model.reset())
        XCTAssertFalse(model.hasCrop)
        XCTAssertEqual(model.cropRect, .unit)
        XCTAssertTrue(model.setClipMode(.fast))
        XCTAssertTrue(model.clipArguments(output: model.clipOutputURL).contains("copy"))
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.clipMode, .exact)
    }

    func testVideoToolsExactInstallFFmpegAndSwitchOffReasons() {
        let source = URL(fileURLWithPath: "/tmp/movie.mp4")
        let model = VideoClipCropModel(sourceURL: source, duration: 10, width: 640, height: 360)
        let on = settings()
        XCTAssertEqual(model.readiness(tool: .videoClip, settings: on, ffmpegAvailable: true), .ready())
        XCTAssertEqual(model.readiness(tool: .videoClip, settings: on, ffmpegAvailable: false), .missingEngine("Install FFmpeg"))
        XCTAssertEqual(model.readiness(tool: .videoCrop, settings: on, ffmpegAvailable: false).reason, "Install FFmpeg")
        let off = settings("tools.videoClip", "tools.videoCrop")
        XCTAssertEqual(model.readiness(tool: .videoClip, settings: off, ffmpegAvailable: true), .blocked("Tool switch is off"))
        XCTAssertEqual(model.readiness(tool: .videoCrop, settings: off, ffmpegAvailable: true).reason, "Tool switch is off")
        let visibleOff = EditorToolAvailability.visibleTools(settings: off)
        XCTAssertFalse(visibleOff.contains(.videoClip))
        XCTAssertFalse(visibleOff.contains(.videoCrop))
    }

    func testPDFSignModelTypesDrawsPlacesResizesFlattensAndUndoes() {
        let source = URL(fileURLWithPath: "/tmp/contract.pdf")
        var model = PDFSignModel(sourceURL: source, pageCount: 3, hasExistingSignature: true)
        XCTAssertEqual(model.pageNumber, 1)
        XCTAssertTrue(model.setPage(2))
        XCTAssertEqual(model.pageNumber, 3)
        XCTAssertFalse(model.setPage(9))
        XCTAssertEqual(model.saveDisabledReason, "Add or type a signature first")
        XCTAssertTrue(model.setTypedText("Ada Lovelace"))
        XCTAssertEqual(model.draft.summary, "Typed signature “Ada Lovelace”")
        XCTAssertNil(model.saveDisabledReason)
        XCTAssertTrue(model.preview.flattensOnSave)
        XCTAssertTrue(model.preview.originalUntouched)
        XCTAssertEqual(model.outputURL.lastPathComponent, "contract_signed.pdf")
        XCTAssertNotEqual(model.outputURL, source)
        XCTAssertEqual(model.warning, "This page already has a signature. Check the signed PDF before sharing.")
        let points = model.placementInPoints(pageSize: EditorPoint(x: 600, y: 800))
        XCTAssertEqual(points.width, model.placement.width * 600, accuracy: 0.001)
        XCTAssertEqual(points.height, model.placement.height * 800, accuracy: 0.001)
        XCTAssertTrue(model.movePlacement(x: 0.95, y: -0.2))
        XCTAssertEqual(model.placement.maxX, 1, accuracy: 0.001)
        XCTAssertEqual(model.placement.y, 0, accuracy: 0.001)
        XCTAssertTrue(model.resizePlacement(width: 0.4, height: 0.2))
        XCTAssertEqual(model.placement.width, 0.4, accuracy: 0.001)
        XCTAssertTrue(model.setDrawnStrokes([[EditorPoint(x: 0.1, y: 0.2), EditorPoint(x: 0.5, y: 0.8)]]))
        XCTAssertEqual(model.draft.summary, "Drawn signature (1 strokes)")
        XCTAssertFalse(model.draft.isEmpty)
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.signatureKind, .typed)
        XCTAssertTrue(model.reset())
        XCTAssertEqual(model.pageNumber, 1)
        XCTAssertTrue(model.draft.isEmpty)
    }

    func testPDFSignSwitchOffBlocksReadiness() {
        let on = settings()
        XCTAssertEqual(PDFSignModel.readiness(settings: on), .ready())
        let off = settings("tools.pdfSign")
        XCTAssertEqual(PDFSignModel.readiness(settings: off), .blocked("Tool switch is off"))
        XCTAssertFalse(EditorToolAvailability.visibleTools(settings: off).contains(.pdfSign))
    }

    func testPDFPageEditModelReordersDeletesRotatesCropsExtractsAndUndoes() {
        let source = URL(fileURLWithPath: "/tmp/report.pdf")
        var model = PDFPageEditModel(sourceURL: source, pageCount: 4)
        XCTAssertEqual(model.pages.count, 4)
        XCTAssertTrue(model.previews[0].label.contains("Page 1"))
        XCTAssertTrue(model.movePage(from: 0, to: 2))
        XCTAssertEqual(model.pages.map(\.originalIndex), [1, 2, 0, 3])
        XCTAssertTrue(model.rotatePage(at: 1))
        XCTAssertEqual(model.pages[1].rotation, 90)
        XCTAssertTrue(model.rotatePage(at: 1))
        XCTAssertTrue(model.rotatePage(at: 1))
        XCTAssertTrue(model.rotatePage(at: 1))
        XCTAssertEqual(model.pages[1].rotation, 0)
        XCTAssertTrue(model.setPageCrop(at: 0, crop: EditorRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)))
        XCTAssertEqual(model.pages[0].crop, EditorRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        XCTAssertTrue(model.cropAll(EditorRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)))
        XCTAssertTrue(model.pages.allSatisfy { $0.crop == EditorRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6) })
        XCTAssertTrue(model.deletePage(at: 1))
        XCTAssertEqual(model.pages.map(\.originalIndex), [1, 0, 3])
        XCTAssertEqual(model.extractDisabledReason, "Select at least one page to extract")
        XCTAssertTrue(model.toggleExtractSelection(3))
        XCTAssertTrue(model.toggleExtractSelection(1))
        XCTAssertEqual(model.extractedItems.map(\.originalIndex), [1, 3])
        XCTAssertNil(model.extractDisabledReason)
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.pages.map(\.originalIndex), [1, 2, 0, 3])
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.pages.map(\.originalIndex), [1, 2, 0, 3])
        XCTAssertTrue(model.deletePage(at: 0))
        XCTAssertTrue(model.deletePage(at: 0))
        XCTAssertTrue(model.deletePage(at: 0))
        XCTAssertEqual(model.pages.count, 1)
        XCTAssertEqual(model.deleteDisabledReason, "Keep at least one page")
        XCTAssertFalse(model.deletePage(at: 0))
        XCTAssertEqual(model.outputURL.lastPathComponent, "report_pages.pdf")
        XCTAssertEqual(model.extractOutputURL.lastPathComponent, "report_extracted.pdf")
        XCTAssertTrue(model.originalUntouched)
        XCTAssertTrue(model.reset())
        XCTAssertEqual(model.pages.count, 4)
        XCTAssertTrue(model.selectedForExtract.isEmpty)
    }

    func testPDFPageEditorSwitchOffBlocksReadiness() {
        let off = settings("tools.pdfPages")
        XCTAssertEqual(PDFPageEditModel.readiness(settings: off), .blocked("Tool switch is off"))
        XCTAssertFalse(EditorToolAvailability.visibleTools(settings: off).contains(.pdfPages))
        XCTAssertEqual(PDFPageEditModel.readiness(settings: settings()), .ready())
    }

    func testAllSlice10SwitchesExistInCatalogue() {
        for tool in EditorToolID.allCases {
            XCTAssertTrue(ConversionSettingsKeys.allToggles.contains { $0.key == tool.toggleKey }, tool.toggleKey)
        }
    }
}
