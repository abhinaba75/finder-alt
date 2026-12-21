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

    func testAllSlice10SwitchesExistInCatalogue() {
        for tool in EditorToolID.allCases {
            XCTAssertTrue(ConversionSettingsKeys.allToggles.contains { $0.key == tool.toggleKey }, tool.toggleKey)
        }
    }
}
