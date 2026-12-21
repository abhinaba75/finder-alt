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

    func testAllSlice10SwitchesExistInCatalogue() {
        for tool in EditorToolID.allCases {
            XCTAssertTrue(ConversionSettingsKeys.allToggles.contains { $0.key == tool.toggleKey }, tool.toggleKey)
        }
    }
}
