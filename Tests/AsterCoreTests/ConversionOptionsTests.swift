import Foundation
import XCTest
@testable import AsterCore

private final class OptionsFakeTransport: ConversionHelperTransport {
    var onEvent: ((ConversionHelperEvent) -> Void)?
    var onTermination: ((String?) -> Void)?
    var sent: [ConversionHelperRequest] = []
    var cancelled: [String] = []

    func send(_ request: ConversionHelperRequest) throws {
        sent.append(request)
    }

    func cancel(id: String) {
        cancelled.append(id)
    }

    func stop() {}

    func emitResult(_ id: String, status: ConversionHelperEvent.Status, output: String? = nil, error: String? = nil) {
        onEvent?(ConversionHelperEvent(type: .result, id: id, status: status, output: output, error: error, code: nil))
    }
}

final class ConversionOptionsTests: XCTestCase {
    private func suiteDefaults() -> UserDefaults {
        let name = "aster-options-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: Preferences

    func testDefaultGestureModifierAndShortcut() {
        let preferences = ConversionPreferences(defaults: suiteDefaults())
        XCTAssertEqual(preferences.gestureModifier, .option)
        XCTAssertNil(preferences.recordedShortcut)
        XCTAssertEqual(preferences.resolvedShortcut, ConversionShortcut(keyCode: 49, modifiers: [.control, .option], keyEquivalent: " "))
        XCTAssertEqual(preferences.resolvedShortcut.displayString, "⌃⌥Space")
        XCTAssertFalse(preferences.onboardingSeen)
    }

    func testShortcutFollowsGestureModifierUntilRecorded() {
        let defaults = suiteDefaults()
        let preferences = ConversionPreferences(defaults: defaults)
        preferences.gestureModifier = .command
        XCTAssertEqual(preferences.resolvedShortcut.modifiers, [.control, .command])
        XCTAssertEqual(preferences.resolvedShortcut.displayString, "⌃⌘Space")

        preferences.gestureModifier = .shift
        XCTAssertEqual(preferences.resolvedShortcut.modifiers, [.control, .shift])

        preferences.gestureModifier = .control
        XCTAssertEqual(preferences.resolvedShortcut.modifiers, [.control])
        XCTAssertEqual(preferences.resolvedShortcut.displayString, "⌃Space")
    }

    func testModifierPickerOptionsAndPersistence() {
        let defaults = suiteDefaults()
        let preferences = ConversionPreferences(defaults: defaults)
        XCTAssertEqual(ConversionGestureModifier.allCases, [.option, .control, .command, .shift])
        for modifier in ConversionGestureModifier.allCases {
            preferences.gestureModifier = modifier
            let reread = ConversionPreferences(defaults: defaults)
            XCTAssertEqual(reread.gestureModifier, modifier)
        }
        XCTAssertEqual(ConversionGestureModifier.option.title, "Option")
        XCTAssertEqual(ConversionGestureModifier.control.symbol, "⌃")
        XCTAssertEqual(ConversionGestureModifier.command.modifierSet, .command)
    }

    func testRecordedShortcutPersistsAndResets() {
        let defaults = suiteDefaults()
        let preferences = ConversionPreferences(defaults: defaults)
        let shortcut = ConversionShortcut(keyCode: 40, modifiers: [.control, .option], keyEquivalent: "k")
        XCTAssertNil(preferences.setShortcut(shortcut))
        XCTAssertEqual(preferences.recordedShortcut, shortcut)
        XCTAssertEqual(preferences.resolvedShortcut, shortcut)
        XCTAssertEqual(shortcut.displayString, "⌃⌥K")

        let reread = ConversionPreferences(defaults: defaults)
        XCTAssertEqual(reread.resolvedShortcut, shortcut)

        preferences.onboardingSeen = true
        preferences.gestureModifier = .command
        preferences.resetToDefaults()
        XCTAssertNil(preferences.recordedShortcut)
        XCTAssertEqual(preferences.gestureModifier, .option)
        XCTAssertFalse(preferences.onboardingSeen)
        XCTAssertEqual(preferences.resolvedShortcut, ConversionShortcut.controlOptionSpace)
    }

    func testClearShortcutReturnsToDefault() {
        let preferences = ConversionPreferences(defaults: suiteDefaults())
        let custom = ConversionShortcut(keyCode: 40, modifiers: [.control, .option], keyEquivalent: "k")
        XCTAssertNil(preferences.setShortcut(custom))
        preferences.clearShortcut()
        XCTAssertNil(preferences.recordedShortcut)
        XCTAssertEqual(preferences.resolvedShortcut.keyEquivalent, " ")
    }

    // MARK: Shortcut conflicts

    func testShortcutValidatorAcceptsControlOptionSpace() {
        XCTAssertNil(ConversionShortcutValidator.validate(.controlOptionSpace))
        let commandSpace = ConversionShortcut(keyCode: 49, modifiers: [.command], keyEquivalent: " ")
        // Command-Space is not in Aster's menu table; the validator only checks
        // aster's own menu shortcuts and modifier rules.
        XCTAssertNil(ConversionShortcutValidator.validate(commandSpace))
    }

    func testShortcutValidatorRefusesMenuConflicts() {
        let newWindow = ConversionShortcut(keyCode: 45, modifiers: [.command], keyEquivalent: "n")
        let conflict = ConversionShortcutValidator.validate(newWindow)
        XCTAssertNotNil(conflict)
        XCTAssertTrue(conflict?.contains("New Window") ?? false)

        let copy = ConversionShortcut(keyCode: 8, modifiers: [.command], keyEquivalent: "c")
        XCTAssertNotNil(ConversionShortcutValidator.validate(copy))
        let showSidebar = ConversionShortcut(keyCode: 1, modifiers: [.command, .option], keyEquivalent: "s")
        XCTAssertNotNil(ConversionShortcutValidator.validate(showSidebar))

        let preferences = ConversionPreferences(defaults: suiteDefaults())
        let refused = preferences.setShortcut(newWindow)
        XCTAssertNotNil(refused)
        XCTAssertNil(preferences.recordedShortcut)
    }

    func testShortcutValidatorRefusesBareAndShiftOnlyChords() {
        let bare = ConversionShortcut(keyCode: 49, modifiers: [], keyEquivalent: " ")
        XCTAssertNotNil(ConversionShortcutValidator.validate(bare))
        let shiftOnly = ConversionShortcut(keyCode: 49, modifiers: [.shift], keyEquivalent: " ")
        XCTAssertNotNil(ConversionShortcutValidator.validate(shiftOnly))
        let emptyKey = ConversionShortcut(keyCode: 49, modifiers: [.control, .option], keyEquivalent: "")
        XCTAssertNotNil(ConversionShortcutValidator.validate(emptyKey))
        let multiChar = ConversionShortcut(keyCode: 49, modifiers: [.control, .option], keyEquivalent: "ab")
        XCTAssertNotNil(ConversionShortcutValidator.validate(multiChar))
    }

    func testShortcutSymbolsOrder() {
        let all: ConversionModifierSet = [.option, .control, .shift, .command]
        XCTAssertEqual(all.symbols, "⌃⌥⇧⌘")
        XCTAssertEqual(ConversionShortcut(keyCode: 40, modifiers: [.command, .option], keyEquivalent: "j").displayString, "⌥⌘J")
    }

    // MARK: History

    private func finishedJob(
        source: URL = URL(fileURLWithPath: "/tmp/work/photo.png"),
        target: String = "pdf",
        output: URL = URL(fileURLWithPath: "/tmp/work/photo.pdf"),
        state: ConversionJobState = .succeeded
    ) -> ConversionJob {
        var job = ConversionJob(
            id: UUID().uuidString,
            sourceURL: source,
            targetFormatID: target,
            targetName: target.uppercased(),
            outputURL: output
        )
        job.state = state
        if state == .failed { job.error = "boom" }
        return job
    }

    func testHistoryEntryFieldsFromJob() {
        let job = finishedJob()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let entry = ConversionHistoryEntry(job: job, timestamp: date)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.jobName, "photo.png → PDF")
        XCTAssertEqual(entry?.sourcePath, "/tmp/work/photo.png")
        XCTAssertEqual(entry?.targetFormatID, "pdf")
        XCTAssertEqual(entry?.targetLabel, "PDF")
        XCTAssertEqual(entry?.timestamp, date)
        XCTAssertEqual(entry?.result, "succeeded")
        XCTAssertEqual(entry?.outputPath, "/tmp/work/photo.pdf")
        XCTAssertNil(entry?.error)
    }

    func testHistoryIgnoresActiveAndHandlesFailed() {
        XCTAssertNil(ConversionHistoryEntry(job: finishedJob(state: .running)))
        XCTAssertNil(ConversionHistoryEntry(job: finishedJob(state: .queued)))
        let failed = ConversionHistoryEntry(job: finishedJob(state: .failed))
        XCTAssertEqual(failed?.result, "failed")
        XCTAssertNil(failed?.outputPath)
        XCTAssertEqual(failed?.error, "boom")
        let cancelled = ConversionHistoryEntry(job: finishedJob(state: .cancelled))
        XCTAssertEqual(cancelled?.result, "cancelled")
        XCTAssertNil(cancelled?.outputPath)
    }

    func testHistoryPersistsAcrossReload() throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appendingPathComponent("history.json")
        let store = ConversionHistoryStore(fileURL: file, limit: 20)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let entry = ConversionHistoryEntry(job: finishedJob(), timestamp: date)!
        store.add(entry)
        XCTAssertEqual(store.entries, [entry])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let reread = ConversionHistoryStore(fileURL: file, limit: 20)
        XCTAssertEqual(reread.entries.count, 1)
        XCTAssertEqual(reread.entries.first?.id, entry.id)
        XCTAssertEqual(reread.entries.first?.jobName, "photo.png → PDF")
        XCTAssertEqual(reread.entries.first?.sourcePath, entry.sourcePath)
        XCTAssertEqual(reread.entries.first?.targetFormatID, "pdf")
        XCTAssertEqual(reread.entries.first?.outputPath, entry.outputPath)
        XCTAssertEqual(reread.entries.first?.timestamp, date)
        XCTAssertFalse(reread.recoveredCorruptFile)
    }

    func testHistoryLimitTrimsOldest() throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appendingPathComponent("history.json")
        let store = ConversionHistoryStore(fileURL: file, limit: 3)
        for index in 0..<5 {
            let job = finishedJob(source: URL(fileURLWithPath: "/tmp/work/f\(index).png"))
            store.add(job: job, timestamp: Date(timeIntervalSince1970: Double(1_700_000_000 + index)))
        }
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries.map(\.jobName), ["f2.png → PDF", "f3.png → PDF", "f4.png → PDF"])
        let reread = ConversionHistoryStore(fileURL: file, limit: 3)
        XCTAssertEqual(reread.entries.map(\.jobName), ["f2.png → PDF", "f3.png → PDF", "f4.png → PDF"])
    }

    func testHistoryRecoversFromCorruptFile() throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appendingPathComponent("history.json")
        try Data("{not json".utf8).write(to: file)
        let store = ConversionHistoryStore(fileURL: file)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(store.recoveredCorruptFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("history.json.broken").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        // A new entry saves a fresh file after recovery.
        store.add(job: finishedJob())
        XCTAssertEqual(store.entries.count, 1)
        let reread = ConversionHistoryStore(fileURL: file)
        XCTAssertEqual(reread.entries.count, 1)
        XCTAssertFalse(reread.recoveredCorruptFile)
    }

    func testHistoryClearDeletesEntriesAndFile() throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appendingPathComponent("history.json")
        let store = ConversionHistoryStore(fileURL: file)
        store.add(job: finishedJob())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        store.clear()
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: Undo policy

    func testUndoPolicyOnlyForNewlyCreatedOutputs() {
        let job = finishedJob()
        XCTAssertTrue(ConversionUndoPolicy.shouldRegisterUndo(job: job, outputExists: true))
        XCTAssertFalse(ConversionUndoPolicy.shouldRegisterUndo(job: job, outputExists: false))
        XCTAssertFalse(ConversionUndoPolicy.shouldRegisterUndo(job: finishedJob(state: .failed), outputExists: true))
        XCTAssertFalse(ConversionUndoPolicy.shouldRegisterUndo(job: finishedJob(state: .cancelled), outputExists: true))
        let samePath = finishedJob(
            source: URL(fileURLWithPath: "/tmp/work/photo.png"),
            output: URL(fileURLWithPath: "/tmp/work/photo.png")
        )
        XCTAssertFalse(ConversionUndoPolicy.shouldRegisterUndo(job: samePath, outputExists: true))
        XCTAssertEqual(ConversionUndoPolicy.undoTitle(for: job), "Convert “photo.png”")
    }

    // MARK: Finder Service

    func testFinderServiceUrlsDeduplicateAndSkipEmpty() {
        let urls = ConversionFinderService.urls(fromFilenames: ["/tmp/a.png", "", "/tmp/a.png", "/tmp/b.pdf"])
        XCTAssertEqual(urls.map(\.path), ["/tmp/a.png", "/tmp/b.pdf"])
    }

    func testFinderServiceValidatesSwitchesAndTargets() throws {
        let directory = try TemporaryDirectory()
        let png = try directory.file("service.png")
        let allOn: (String) -> Bool = { _ in true }

        guard case .success(let plan) = ConversionFinderService.validate(urls: [png], isSwitchOn: allOn) else {
            return XCTFail("Expected a plan for a PNG file")
        }
        XCTAssertEqual(plan.sources.map(\.lastPathComponent), ["service.png"])
        XCTAssertTrue(plan.targets.contains(where: { $0.formatID == "pdf" }))
        XCTAssertTrue(plan.targets.contains(where: { $0.formatID == "jpeg" }))

        XCTAssertEqual(ConversionFinderService.validate(urls: [png], isSwitchOn: { $0 == "entry.finderService" ? false : true }), .failure(.disabled))
        XCTAssertEqual(ConversionFinderService.validate(urls: [png], isSwitchOn: { $0 == "enabled" ? false : true }), .failure(.disabled))
        XCTAssertEqual(ConversionFinderService.validate(urls: [], isSwitchOn: allOn), .failure(.noFiles))

        let folder = directory.url.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(ConversionFinderService.validate(urls: [folder], isSwitchOn: allOn), .failure(.noTargets))
        let unsupported = directory.url.appendingPathComponent("unknown.zzz")
        try Data().write(to: unsupported)
        XCTAssertEqual(ConversionFinderService.validate(urls: [unsupported], isSwitchOn: allOn), .failure(.noTargets))
        XCTAssertEqual(FinderServiceError.disabled.errorDescription, "Conversion is turned off in Aster Settings.")

        let mov = try directory.file("clip.mov")
        let ffmpegReady: (String) -> Bool = { $0 == ConversionEngineID.ffmpeg }
        let noEngines: (String) -> Bool = { _ in false }
        guard case .success(let videoPlan) = ConversionFinderService.validate(urls: [mov], engineAvailable: ffmpegReady, isSwitchOn: allOn) else {
            return XCTFail("Expected a plan for a video file when FFmpeg is available")
        }
        XCTAssertTrue(videoPlan.targets.contains(where: { $0.formatID == "mp4" }))
        XCTAssertEqual(ConversionFinderService.validate(urls: [mov], engineAvailable: noEngines, isSwitchOn: allOn), .failure(.noTargets))
    }

    // MARK: Queue window actions

    func testQueueCancelAllStopsActiveAndQueuedJobs() {
        let transport = OptionsFakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 1)
        let format = FileFormatCatalogue.format(forID: "jpeg")!
        let first = queue.enqueue(source: URL(fileURLWithPath: "/tmp/a.png"), target: format)
        let second = queue.enqueue(source: URL(fileURLWithPath: "/tmp/b.png"), target: format)
        XCTAssertEqual(queue.jobs.map(\.state), [.running, .queued])

        queue.cancelAll()
        XCTAssertEqual(transport.cancelled, [first.id])
        XCTAssertEqual(queue.jobs.first?.isCancelling, true)
        XCTAssertEqual(queue.jobs.last?.state, .cancelled)

        transport.emitResult(first.id, status: .cancelled)
        XCTAssertEqual(queue.jobs.map(\.state), [.cancelled, .cancelled])
    }

    func testQueueClearFinishedKeepsActiveJobs() {
        let transport = OptionsFakeTransport()
        let queue = ConversionQueue(transport: transport, maxConcurrentJobs: 2)
        let format = FileFormatCatalogue.format(forID: "jpeg")!
        let first = queue.enqueue(source: URL(fileURLWithPath: "/tmp/a.png"), target: format)
        let second = queue.enqueue(source: URL(fileURLWithPath: "/tmp/b.png"), target: format)
        transport.emitResult(first.id, status: .succeeded, output: first.outputURL.path)
        XCTAssertEqual(queue.jobs.map(\.state), [.succeeded, .running])

        var changes = 0
        queue.onChange = { _ in changes += 1 }
        queue.clearFinished()
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(queue.jobs.map(\.id), [second.id])
        // Nothing to clear leaves the list and does not notify.
        queue.clearFinished()
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(queue.jobs.count, 1)
    }
}
