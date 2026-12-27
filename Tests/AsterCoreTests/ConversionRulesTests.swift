import Foundation
import XCTest
@testable import AsterCore

private final class RulesFakeTransport: ConversionHelperTransport {
    var onEvent: ((ConversionHelperEvent) -> Void)?
    var onTermination: ((String?) -> Void)?
    var sent: [ConversionHelperRequest] = []
    var cancelled: [String] = []
    func send(_ request: ConversionHelperRequest) throws { sent.append(request) }
    func cancel(id: String) { cancelled.append(id) }
    func stop() {}
    func emitResult(_ id: String, status: ConversionHelperEvent.Status, output: String? = nil, error: String? = nil) {
        onEvent?(ConversionHelperEvent(type: .result, id: id, status: status, output: output, error: error, code: nil))
    }
}

final class ConversionRulesTests: XCTestCase {
    private func suiteDefaults() -> UserDefaults {
        let name = "aster-rules-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: Naming

    func testPatternTokensExpand() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let context = ConversionNameContext(name: "photo", ext: "pdf", format: "PDF", date: date, counter: 3, presetName: "Report")
        let expanded = ConversionNaming.expand(pattern: "{name}-{counter}-{format}-{date}-{time}-{preset}.{ext}", context: context, calendar: calendar)
        XCTAssertEqual(expanded, "photo-3-PDF-20231114-221320-Report.pdf")
        XCTAssertEqual(
            ConversionNaming.expand(pattern: "{name}.{ext}", context: context, calendar: calendar),
            "photo.pdf"
        )
        XCTAssertEqual(ConversionNaming.expand(pattern: "{index}_{ext}", context: context, calendar: calendar), "3_pdf")
    }

    func testSanitizeAndLengthCap() {
        XCTAssertEqual(ConversionNaming.sanitizeFileName("a/b:c\u{0}d"), "a-b-c-d")
        XCTAssertEqual(ConversionNaming.sanitizeFileName("  "), "Converted")
        let long = String(repeating: "é", count: 200) + ".png"
        let capped = ConversionNaming.sanitizeFileName(long)
        XCTAssertLessThanOrEqual(capped.utf8.count, 255)
        XCTAssertTrue(capped.hasSuffix(".png"))
        let rule = ConversionOutputRule(namePattern: "{name}-out")
        let name = ConversionNaming.fileName(
            rule: rule,
            source: URL(fileURLWithPath: "/tmp/a/photo.png"),
            targetFormatID: "jpeg",
            targetExtension: "jpg"
        )
        XCTAssertEqual(name, "photo-out.jpg")
    }

    // MARK: Planning

    func testLocationsAndNamePattern() throws {
        let root = try TemporaryDirectory()
        let sourceDir = try root.directory("Source")
        let source = try root.file("Source/photo.png")
        let chosen = try root.directory("Chosen")
        let exists: (String) -> Bool = { _ in false }

        let same = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(namePattern: "{date}-{name}.{ext}"),
            date: Date(timeIntervalSince1970: 1_700_000_000),
            fileExists: exists
        )
        XCTAssertEqual(same.count, 1)
        XCTAssertEqual(same[0].outputURL?.deletingLastPathComponent().path, sourceDir.path)

        let custom = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(locationKind: .chosenFolder, chosenFolderPath: chosen.path),
            fileExists: exists
        )
        XCTAssertEqual(custom[0].outputURL?.deletingLastPathComponent().path, chosen.path)

        let run = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(locationKind: .runFolder, runFolderName: "batch out"),
            fileExists: exists
        )
        XCTAssertEqual(run[0].outputURL?.deletingLastPathComponent().lastPathComponent, "batch out")
        XCTAssertEqual(ConversionOutputRule(locationKind: .chosenFolder).validationErrors.count, 1)
    }

    func testCollisionPoliciesAndSourceProtection() throws {
        let root = try TemporaryDirectory()
        let source = try root.file("Source/photo.png")
        let existing = root.url.appendingPathComponent("Source/photo.jpg").path
        let exists: (String) -> Bool = { $0 == existing }

        let addNumber = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(collisionPolicy: .addNumber),
            fileExists: exists
        )
        XCTAssertEqual(addNumber[0].outputURL?.lastPathComponent, "photo (2).jpg")

        let skip = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(collisionPolicy: .skip),
            reserved: [root.url.appendingPathComponent("Source/photo.jpg").path],
            fileExists: exists
        )
        XCTAssertNil(skip[0].outputURL)
        XCTAssertNotNil(skip[0].skippedReason)

        let overwrite = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(collisionPolicy: .overwrite),
            reserved: [root.url.appendingPathComponent("Source/photo.jpg").path],
            fileExists: exists
        )
        XCTAssertEqual(overwrite[0].conflict, .overwrite)
        XCTAssertEqual(overwrite[0].conflictURL?.lastPathComponent, "photo.jpg")
        XCTAssertFalse(overwrite[0].isRunnable)

        let ask = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(collisionPolicy: .ask),
            reserved: [root.url.appendingPathComponent("Source/photo.jpg").path],
            fileExists: exists
        )
        XCTAssertEqual(ask[0].conflict, .ask)
        let overwritten = ConversionOutputPlanner.resolve(ask[0], decision: .overwrite, fileExists: exists)
        XCTAssertTrue(overwritten.isRunnable)
        XCTAssertEqual(overwritten.outputURL?.lastPathComponent, "photo.jpg")
        let numbered = ConversionOutputPlanner.resolve(overwrite[0], decision: .addNumber, fileExists: exists)
        XCTAssertEqual(numbered.outputURL?.lastPathComponent, "photo (2).jpg")
        let skipped = ConversionOutputPlanner.resolve(ask[0], decision: .skip, fileExists: exists)
        XCTAssertNil(skipped.outputURL)
        XCTAssertNotNil(skipped.skippedReason)

        let sameExt = try root.file("Source/document.txt")
        let protect = ConversionOutputPlanner.plan(
            sources: [sameExt], targetFormatID: "text",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .overwrite),
            fileExists: { $0 == sameExt.path }
        )
        XCTAssertNotEqual(protect[0].outputURL?.standardizedFileURL.path, sameExt.standardizedFileURL.path)
        XCTAssertEqual(protect[0].outputURL?.lastPathComponent, "document (2).txt")

        let batch = ConversionOutputPlanner.plan(
            sources: try [root.file("Source/a.png"), root.file("Source/b.png")],
            targetFormatID: "jpeg",
            rule: ConversionOutputRule(collisionPolicy: .addNumber),
            fileExists: { _ in false }
        )
        XCTAssertEqual(batch.map { $0.outputURL?.lastPathComponent }, ["a.jpg", "b.jpg"])
    }

    // MARK: Merge order and joins

    func testMergeOrderingNameDateManual() throws {
        let root = try TemporaryDirectory()
        let b = try root.file("b.txt")
        let a = try root.file("a.txt")
        let c = try root.file("c.txt")
        let dates: [String: Date] = [b.path: Date(timeIntervalSince1970: 300), a.path: Date(timeIntervalSince1970: 100), c.path: Date(timeIntervalSince1970: 200)]

        XCTAssertEqual(ConversionMergeOrdering.ordered([c, a, b], order: .name).map(\.lastPathComponent), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(ConversionMergeOrdering.ordered([c, a, b], order: .date, modificationDate: { dates[$0.path] }).map(\.lastPathComponent), ["a.txt", "c.txt", "b.txt"])
        XCTAssertEqual(ConversionMergeOrdering.ordered([c, a, b], order: .manual).map(\.lastPathComponent), ["c.txt", "a.txt", "b.txt"])
        XCTAssertEqual(ConversionMergeOrdering.moving([c, a, b], from: 2, to: 0).map(\.lastPathComponent), ["b.txt", "c.txt", "a.txt"])
        XCTAssertEqual(ConversionMergeOrdering.moving([c, a, b], from: 0, to: 3).map(\.lastPathComponent), ["a.txt", "b.txt", "c.txt"])
    }

    func testBatchJoinsAndJoinPlan() throws {
        let root = try TemporaryDirectory()
        let png1 = try root.file("one.png")
        let png2 = try root.file("two.png")
        let txt1 = try root.file("a.txt")
        let txt2 = try root.file("b.txt")

        XCTAssertTrue(ConversionBatchJoin.canJoin(sources: [png1, png2], targetFormatID: "pdf"))
        XCTAssertTrue(ConversionBatchJoin.canJoin(sources: [png1, png2], targetFormatID: "tiff"))
        XCTAssertFalse(ConversionBatchJoin.canJoin(sources: [png1, png2], targetFormatID: "jpeg"))
        XCTAssertTrue(ConversionBatchJoin.canJoin(sources: [txt1, txt2], targetFormatID: "markdown"))
        XCTAssertTrue(ConversionBatchJoin.canJoin(sources: [txt1, txt2], targetFormatID: "text"))
        XCTAssertTrue(ConversionBatchJoin.canJoin(sources: [txt1, txt2], targetFormatID: "html"))
        XCTAssertFalse(ConversionBatchJoin.canJoin(sources: [png1, txt1], targetFormatID: "pdf"))
        XCTAssertFalse(ConversionBatchJoin.canJoin(sources: [png1], targetFormatID: "pdf"))
        XCTAssertFalse(ConversionBatchJoin.canJoin(sources: [png1, png2], targetFormatID: "pdf", isSwitchOn: { $0 != "batch.enabled" }))
        XCTAssertFalse(ConversionBatchJoin.canJoin(sources: [png1, png2], targetFormatID: "pdf", isSwitchOn: { $0 != "family.pdf" }))

        let plan = ConversionOutputPlanner.plan(
            sources: [png2, png1], targetFormatID: "pdf",
            rule: ConversionOutputRule(namePattern: "{name}-merged.{ext}", collisionPolicy: .addNumber),
            fileExists: { _ in false }
        )
        XCTAssertEqual(plan.count, 1)
        XCTAssertTrue(plan[0].isJoin)
        XCTAssertEqual(plan[0].sources.map(\.lastPathComponent), ["one.png", "two.png"])
        XCTAssertEqual(plan[0].outputURL?.lastPathComponent, "one-merged.pdf")

        let manual = ConversionOutputPlanner.plan(
            sources: [png1, png2], targetFormatID: "pdf",
            rule: ConversionOutputRule(mergeOrder: .manual),
            manualOrder: [png2, png1],
            fileExists: { _ in false }
        )
        XCTAssertEqual(manual[0].sources.map(\.lastPathComponent), ["two.png", "one.png"])
        let names = ConversionBatchJoin.title(sources: [png1, png2], targetFormatID: "pdf")
        XCTAssertEqual(names, "2 files → PDF")
    }

    func testPlanJoinOverride() throws {
        let root = try TemporaryDirectory()
        let png1 = try root.file("one.png")
        let png2 = try root.file("two.png")
        let rule = ConversionOutputRule(collisionPolicy: .addNumber)

        let split = ConversionOutputPlanner.plan(
            sources: [png1, png2], targetFormatID: "pdf",
            rule: rule, isJoin: false,
            fileExists: { _ in false }
        )
        XCTAssertEqual(split.count, 2)
        XCTAssertTrue(split.allSatisfy { !$0.isJoin })
        XCTAssertEqual(split.map { $0.outputURL?.lastPathComponent }, ["one.pdf", "two.pdf"])

        let joined = ConversionOutputPlanner.plan(
            sources: [png1, png2], targetFormatID: "jpeg",
            rule: rule, isJoin: true,
            fileExists: { _ in false }
        )
        XCTAssertEqual(joined.count, 1)
        XCTAssertTrue(joined[0].isJoin)
    }

    func testMenuAndDonutIncludeJoinTargetsAndPresets() throws {
        let root = try TemporaryDirectory()
        let png1 = try root.file("one.png")
        let png2 = try root.file("two.png")
        let presets = [ConversionPreset(id: "p1", name: "Small JPEG", sourceFamily: "family.images", targetFormatID: "jpeg", outputRule: ConversionOutputRule(quality: 0.5))]

        let single = ConversionMenuBuilder.plan(for: [png1], presets: presets, isSwitchOn: { _ in true })
        XCTAssertEqual(single?.targets.last?.presetID, "p1")
        XCTAssertEqual(single?.targets.last?.title, "Small JPEG")
        let noPresets = ConversionMenuBuilder.plan(for: [png1], presets: presets, isSwitchOn: { $0 != "presets.custom" })
        XCTAssertNil(noPresets?.targets.first(where: { $0.presetID != nil }))

        let slots = DonutBuilder.slots(for: single!)
        let presetSlot = slots.firstIndex(where: { $0.id == "preset:p1" })
        XCTAssertNotNil(presetSlot)
        let selection = DonutSelection(slotIndex: presetSlot!)
        XCTAssertEqual(DonutBuilder.formatID(for: selection, in: slots), "preset:p1")
        XCTAssertEqual(slots.first?.title, "Images")

        let two = ConversionMenuBuilder.plan(for: [png1, png2], presets: presets, isSwitchOn: { _ in true })
        XCTAssertTrue(two?.targets.contains(where: { $0.formatID == "pdf" }) ?? false)
        XCTAssertTrue(two?.targets.contains(where: { $0.presetID == "p1" }) ?? false)
        let twoText = try [root.file("a.txt"), root.file("b.txt")]
        let textPlan = ConversionMenuBuilder.plan(for: twoText, isSwitchOn: { _ in true })
        XCTAssertTrue(textPlan?.targets.contains(where: { $0.formatID == "text" && $0.title.contains("Join") }) ?? false)
    }

    // MARK: Presets

    func testPresetValidationAndStore() {
        let defaults = suiteDefaults()
        let store = ConversionPresetStore(defaults: defaults)
        XCTAssertEqual(store.presets, ConversionPreset.defaultPresets)
        XCTAssertFalse(store.presets.isEmpty)

        let badName = ConversionPreset(name: "  ", targetFormatID: "jpeg")
        XCTAssertFalse(badName.validationErrors.isEmpty)
        let badTarget = ConversionPreset(name: "Bad", targetFormatID: "nope")
        XCTAssertFalse(badTarget.validationErrors.isEmpty)
        let badFamily = ConversionPreset(name: "Bad", sourceFamily: "family.nope", targetFormatID: "jpeg")
        XCTAssertFalse(badFamily.validationErrors.isEmpty)
        let badQuality = ConversionPreset(name: "Bad", targetFormatID: "jpeg", outputRule: ConversionOutputRule(quality: 2))
        XCTAssertFalse(badQuality.validationErrors.isEmpty)

        let custom = ConversionPreset(id: "c1", name: "Tiny PNG", sourceFamily: "family.images", targetFormatID: "png", outputRule: ConversionOutputRule(locationKind: .runFolder, runFolderName: "out", quality: 0.4))
        XCTAssertEqual(store.add(custom), [])
        XCTAssertEqual(store.preset(id: "c1")?.name, "Tiny PNG")
        var edited = custom
        edited.name = "Tiny PNG 2"
        XCTAssertEqual(store.save(edited), [])
        XCTAssertEqual(store.preset(id: "c1")?.name, "Tiny PNG 2")
        XCTAssertEqual(store.add(ConversionPreset(id: "c2", name: "", targetFormatID: "png")).isEmpty, false)

        let reread = ConversionPresetStore(defaults: defaults)
        XCTAssertEqual(reread.preset(id: "c1")?.name, "Tiny PNG 2")
        reread.remove(id: "c1")
        XCTAssertNil(reread.preset(id: "c1"))
        reread.resetToDefaults()
        XCTAssertEqual(reread.presets, ConversionPreset.defaultPresets)
    }

    func testPresetMatchingSources() throws {
        let root = try TemporaryDirectory()
        let png = try root.file("a.png")
        let txt = try root.file("a.txt")
        let imagePreset = ConversionPreset(name: "PDF", sourceFamily: "family.images", targetFormatID: "pdf")
        XCTAssertTrue(imagePreset.matches(sources: [png], isSwitchOn: { _ in true }))
        XCTAssertFalse(imagePreset.matches(sources: [txt], isSwitchOn: { _ in true }))
        XCTAssertFalse(imagePreset.matches(sources: [png], isSwitchOn: { $0 != "family.images" }))
        let anyPreset = ConversionPreset(name: "JPG", targetFormatID: "jpeg")
        XCTAssertTrue(anyPreset.matches(sources: [png], isSwitchOn: { _ in true }))
        XCTAssertFalse(anyPreset.matches(sources: [txt], isSwitchOn: { _ in true }))
        let joinPreset = ConversionPreset(name: "PDF 2", sourceFamily: "family.images", targetFormatID: "pdf")
        let png2 = try root.file("b.png")
        XCTAssertTrue(joinPreset.matches(sources: [png, png2], isSwitchOn: { _ in true }))
    }

    func testPresetMatchingUsesEngineAvailability() throws {
        let root = try TemporaryDirectory()
        let mov = try root.file("clip.mov")
        let mp4 = try root.file("clip.mp4")
        let wav = try root.file("song.wav")
        let docx = try root.file("letter.docx")
        let allEngines: (String) -> Bool = { _ in true }
        let noEngines: (String) -> Bool = { _ in false }
        let allOn: (String) -> Bool = { _ in true }

        let videoPreset = try XCTUnwrap(ConversionPreset.defaultPresets.first { $0.id == "builtin.video.mp4-720p" })
        let framePreset = try XCTUnwrap(ConversionPreset.defaultPresets.first { $0.id == "builtin.video.frame-png" })
        let audioPreset = try XCTUnwrap(ConversionPreset.defaultPresets.first { $0.id == "builtin.audio.mp3" })
        let documentPreset = ConversionPreset(id: "docx-pdf", name: "DOCX to PDF", sourceFamily: "family.documents", targetFormatID: "pdf")

        XCTAssertTrue(videoPreset.matches(sources: [mov], engineAvailable: allEngines, isSwitchOn: allOn))
        XCTAssertTrue(framePreset.matches(sources: [mp4], engineAvailable: allEngines, isSwitchOn: allOn))
        XCTAssertTrue(audioPreset.matches(sources: [wav], engineAvailable: allEngines, isSwitchOn: allOn))
        XCTAssertTrue(documentPreset.matches(sources: [docx], engineAvailable: allEngines, isSwitchOn: allOn))

        XCTAssertFalse(videoPreset.matches(sources: [mov], engineAvailable: noEngines, isSwitchOn: allOn))
        XCTAssertFalse(audioPreset.matches(sources: [wav], engineAvailable: noEngines, isSwitchOn: allOn))
        XCTAssertFalse(documentPreset.matches(sources: [docx], engineAvailable: noEngines, isSwitchOn: allOn))
        XCTAssertFalse(videoPreset.matches(sources: [mov], engineAvailable: { $0 != ConversionEngineID.ffmpeg }, isSwitchOn: allOn))

        let menu = ConversionMenuBuilder.plan(for: [mov], presets: [videoPreset], engineAvailable: allEngines, isSwitchOn: allOn)
        XCTAssertTrue(menu?.targets.contains(where: { $0.presetID == videoPreset.id }) ?? false)
        let menuNoEngines = ConversionMenuBuilder.plan(for: [mov], presets: [videoPreset], engineAvailable: noEngines, isSwitchOn: allOn)
        XCTAssertFalse(menuNoEngines?.targets.contains(where: { $0.presetID == videoPreset.id }) ?? true)
        let donut = ConversionMenuBuilder.donutPlan(for: [wav], presets: [audioPreset], engineAvailable: allEngines, isSwitchOn: allOn)
        XCTAssertTrue(donut?.targets.contains(where: { $0.presetID == audioPreset.id }) ?? false)

        let store = ConversionPresetStore(defaults: suiteDefaults())
        XCTAssertTrue(store.matching(sources: [mov], engineAvailable: allEngines, isSwitchOn: allOn).contains { $0.id == videoPreset.id })
        XCTAssertFalse(store.matching(sources: [mov], engineAvailable: noEngines, isSwitchOn: allOn).contains { $0.id == videoPreset.id })
    }

    // MARK: Rule store and archive

    func testRuleStorePersistsAndResets() {
        let defaults = suiteDefaults()
        let store = ConversionRuleStore(defaults: defaults)
        XCTAssertEqual(store.rule, ConversionOutputRule())
        var rule = store.rule
        rule.locationKind = .chosenFolder
        rule.chosenFolderPath = "/tmp/out"
        rule.namePattern = "{name}-{format}.{ext}"
        rule.collisionPolicy = .skip
        rule.originalHandling = .moveOriginalToTrash
        rule.mergeOrder = .date
        rule.quality = 0.7
        store.rule = rule
        store.confirmOverwrite()
        store.confirmTrashOriginal()
        XCTAssertTrue(store.overwriteConfirmed)
        XCTAssertTrue(store.trashOriginalConfirmed)

        let reread = ConversionRuleStore(defaults: defaults)
        XCTAssertEqual(reread.rule, rule)
        XCTAssertTrue(reread.overwriteConfirmed)
        XCTAssertTrue(reread.trashOriginalConfirmed)
        reread.resetToDefaults()
        XCTAssertEqual(reread.rule, ConversionOutputRule())
        XCTAssertFalse(reread.overwriteConfirmed)
        XCTAssertFalse(reread.trashOriginalConfirmed)
    }

    func testSettingsArchiveRoundTripAndValidation() throws {
        let source = suiteDefaults()
        let settings = ConversionSettingsStore(defaults: source)
        settings.set(false, forKey: "entry.contextMenu")
        settings.set(false, forKey: "batch.enabled")
        let options = ConversionPreferences(defaults: source)
        options.gestureModifier = .command
        XCTAssertNil(options.setShortcut(ConversionShortcut(keyCode: 40, modifiers: [.control, .option], keyEquivalent: "k")))
        options.onboardingSeen = true
        let rules = ConversionRuleStore(defaults: source)
        var rule = ConversionOutputRule()
        rule.namePattern = "{name}-{date}.{ext}"
        rule.collisionPolicy = .ask
        rule.mergeOrder = .manual
        rule.quality = 0.8
        rules.rule = rule
        rules.confirmOverwrite()
        let presets = ConversionPresetStore(defaults: source)
        presets.add(ConversionPreset(id: "x1", name: "Custom", sourceFamily: "family.images", targetFormatID: "webp", outputRule: ConversionOutputRule(quality: 0.5)))

        let data = try ConversionSettingsArchive.exportData(defaults: source)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(json?["version"] as? Int, 1)

        let target = suiteDefaults()
        let imported = try ConversionSettingsArchive.importData(data, defaults: target)
        XCTAssertEqual(imported, ConversionSettingsArchive.capture(defaults: source))
        let importedSettings = ConversionSettingsStore(defaults: target)
        XCTAssertFalse(importedSettings.isOn(key: "entry.contextMenu"))
        XCTAssertFalse(importedSettings.isOn(key: "batch.enabled"))
        XCTAssertTrue(importedSettings.isOn(key: "enabled"))
        let importedOptions = ConversionPreferences(defaults: target)
        XCTAssertEqual(importedOptions.gestureModifier, .command)
        XCTAssertEqual(importedOptions.resolvedShortcut.keyEquivalent, "k")
        XCTAssertTrue(importedOptions.onboardingSeen)
        let importedRules = ConversionRuleStore(defaults: target)
        XCTAssertEqual(importedRules.rule, rule)
        XCTAssertTrue(importedRules.overwriteConfirmed)
        XCTAssertEqual(ConversionPresetStore(defaults: target).preset(id: "x1")?.name, "Custom")

        func expectError(_ mutate: (inout ConversionSettingsArchive) -> Void, _ expected: ConversionSettingsArchiveError) throws {
            var archive = ConversionSettingsArchive.capture(defaults: source)
            mutate(&archive)
            XCTAssertThrowsError(try archive.apply(to: target)) { error in
                XCTAssertEqual(error as? ConversionSettingsArchiveError, expected)
            }
        }
        try expectError({ $0.version = 99 }, .unsupportedVersion(99))
        try expectError({ $0.toggles["made.up"] = true }, .unknownToggle("made.up"))
        try expectError({ $0.gestureModifier = "hyper" }, .invalidModifier("hyper"))
        try expectError({ $0.shortcut = ConversionShortcut(keyCode: 45, modifiers: [.command], keyEquivalent: "n") }, .invalidShortcut("This shortcut is used by “New Window”."))
        try expectError({ $0.outputRule.quality = 5 }, .invalidOutputRule("Quality must be between 0.1 and 1.0."))
        try expectError({ $0.presets = [ConversionPreset(id: "a", name: "Same", targetFormatID: "jpeg"), ConversionPreset(id: "a", name: "Same 2", targetFormatID: "png")] }, .duplicatePresetID("a"))
        try expectError({ $0.presets = [ConversionPreset(id: "b", name: "", targetFormatID: "jpeg")] }, .invalidPreset(name: "", reason: "Give the preset a name."))
        XCTAssertThrowsError(try ConversionSettingsArchive.importData(Data("not json".utf8), defaults: target)) { error in
            XCTAssertEqual(error as? ConversionSettingsArchiveError, .malformedJSON)
        }
        XCTAssertFalse(ConversionSettingsStore(defaults: target).isOn(key: "entry.contextMenu"))
    }

    // MARK: Queue joins, quality and original trash

    func testQueueSendsMergeRequestAndBatchFields() {
        let transport = RulesFakeTransport()
        let queue = ConversionQueue(transport: transport)
        let a = URL(fileURLWithPath: "/tmp/a.png")
        let b = URL(fileURLWithPath: "/tmp/b.png")
        let target = FileFormatCatalogue.format(forID: "pdf")!
        let output = URL(fileURLWithPath: "/tmp/joined.pdf")
        let options = ConversionEnqueueOptions(
            outputURL: output,
            quality: 0.75,
            mergeSources: [b, a],
            mergeOrder: .manual,
            trashOriginal: { _ in XCTFail("A join must not trash originals") }
        )
        let job = queue.enqueue(sources: [a, b], target: target, options: options)
        XCTAssertNotNil(job)
        XCTAssertEqual(job?.batchSources.map(\.lastPathComponent), ["b.png", "a.png"])
        XCTAssertEqual(job?.batchOrder, .manual)
        XCTAssertEqual(job?.displayName, "2 files → PDF")
        XCTAssertEqual(job?.mergeOrderText, "b.png → a.png")
        XCTAssertEqual(transport.sent.first?.type, "merge")
        XCTAssertEqual(transport.sent.first?.sources, [b.path, a.path])
        XCTAssertEqual(transport.sent.first?.source, nil)
        XCTAssertEqual(transport.sent.first?.quality, 0.75)
        XCTAssertEqual(transport.sent.first?.output, output.path)
        XCTAssertEqual(queue.jobs.count, 1)

        transport.emitResult(job!.id, status: .succeeded, output: output.path)
        XCTAssertEqual(queue.jobs.first?.state, .succeeded)
        XCTAssertNil(queue.jobs.first?.notice)
    }

    func testQueueTrashesOriginalOnSuccessAndReportsTrashFailure() {
        let transport = RulesFakeTransport()
        let queue = ConversionQueue(transport: transport)
        let target = FileFormatCatalogue.format(forID: "jpeg")!
        let source = URL(fileURLWithPath: "/tmp/keep/photo.png")
        var trashed: [URL] = []
        let job = queue.enqueue(
            sources: [source], target: target,
            options: ConversionEnqueueOptions(outputURL: URL(fileURLWithPath: "/tmp/out/photo.jpg"), trashOriginal: { trashed.append($0) })
        )!
        let regular = queue.enqueue(
            sources: [URL(fileURLWithPath: "/tmp/keep/two.png")], target: target,
            options: ConversionEnqueueOptions(
                outputURL: URL(fileURLWithPath: "/tmp/out/two.jpg"),
                trashOriginal: { _ in throw NSError(domain: "Trash", code: 1) }
            )
        )!
        XCTAssertEqual(transport.sent.first?.quality, nil)
        transport.emitResult(job.id, status: .succeeded, output: job.outputURL.path)
        XCTAssertEqual(trashed, [source])
        XCTAssertNil(queue.jobs.first(where: { $0.id == job.id })?.notice)

        transport.emitResult(regular.id, status: .succeeded, output: regular.outputURL.path)
        let failedTrash = queue.jobs.first(where: { $0.id == regular.id })
        XCTAssertEqual(failedTrash?.state, .succeeded)
        XCTAssertEqual(failedTrash?.notice, "Conversion finished, but the original could not be moved to Trash. Both files are kept.")
    }

    func testQueueTrashNotCalledOnFailure() {
        let transport = RulesFakeTransport()
        let queue = ConversionQueue(transport: transport)
        var trashed = 0
        let job = queue.enqueue(
            sources: [URL(fileURLWithPath: "/tmp/a.png")],
            target: FileFormatCatalogue.format(forID: "jpeg")!,
            options: ConversionEnqueueOptions(outputURL: URL(fileURLWithPath: "/tmp/a.jpg"), trashOriginal: { _ in trashed += 1 })
        )!
        transport.emitResult(job.id, status: .failed, error: "Nope")
        XCTAssertEqual(queue.jobs.first?.state, .failed)
        XCTAssertEqual(trashed, 0)
    }

    // MARK: Case-insensitive path identity and directory outputs

    func testCaseInsensitiveSourceProtectionNumbersOutput() throws {
        let root = try TemporaryDirectory()
        try XCTSkipUnless(ConversionPathIdentity.isCaseInsensitiveVolume(for: root.url), "Requires a case-insensitive volume")
        let source = try root.file("Report.PDF", data: Data("original".utf8))

        let overwrite = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "pdfa",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .overwrite)
        )
        XCTAssertNil(overwrite[0].conflict, "source protection must number the output instead of conflicting with the source")
        XCTAssertEqual(overwrite[0].outputURL?.lastPathComponent, "Report (2).pdf")
        XCTAssertNotEqual(ConversionPathIdentity.key(for: try XCTUnwrap(overwrite[0].outputURL)), ConversionPathIdentity.key(for: source))

        let ask = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "pdfa",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .ask)
        )
        XCTAssertNil(ask[0].conflict, "source protection must number the output instead of asking about the source")
        XCTAssertEqual(ask[0].outputURL?.lastPathComponent, "Report (2).pdf")

        let sameName = source.deletingLastPathComponent().appendingPathComponent("Report.pdf")
        let forced = ConversionPlannedJob(sources: [source], outputURL: sameName, conflict: .overwrite, conflictURL: sameName)
        let resolved = ConversionOutputPlanner.resolve(forced, decision: .overwrite)
        XCTAssertEqual(resolved.outputURL?.lastPathComponent, "Report (2).pdf")
        XCTAssertNotEqual(ConversionPathIdentity.key(for: try XCTUnwrap(resolved.outputURL)), ConversionPathIdentity.key(for: source))

        let output = try XCTUnwrap(overwrite[0].outputURL)
        try Data("converted".utf8).write(to: output)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "converted")
    }

    func testCaseInsensitiveJoinSourceProtectionAndManualOrder() throws {
        let root = try TemporaryDirectory()
        try XCTSkipUnless(ConversionPathIdentity.isCaseInsensitiveVolume(for: root.url), "Requires a case-insensitive volume")
        let a = try root.file("A.TXT", data: Data("a".utf8))
        let b = try root.file("B.TXT", data: Data("b".utf8))

        let plan = ConversionOutputPlanner.plan(
            sources: [a, b], targetFormatID: "text",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .overwrite)
        )
        XCTAssertEqual(plan.count, 1)
        XCTAssertTrue(plan[0].isJoin)
        XCTAssertNil(plan[0].conflict, "join output must not conflict with its own source")
        XCTAssertEqual(plan[0].outputURL?.lastPathComponent, "A (2).txt")
        XCTAssertNotEqual(ConversionPathIdentity.key(for: try XCTUnwrap(plan[0].outputURL)), ConversionPathIdentity.key(for: a))

        let manual = ConversionOutputPlanner.plan(
            sources: [a, b], targetFormatID: "text",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .overwrite, mergeOrder: .manual),
            manualOrder: [root.url.appendingPathComponent("b.txt"), root.url.appendingPathComponent("a.txt")]
        )
        XCTAssertEqual(manual[0].sources.map(\.lastPathComponent), ["B.TXT", "A.TXT"])
        XCTAssertEqual(manual[0].outputURL?.lastPathComponent, "B (2).txt")
    }

    func testCaseInsensitiveBatchCollisionNumbersOutput() throws {
        let root = try TemporaryDirectory()
        try XCTSkipUnless(ConversionPathIdentity.isCaseInsensitiveVolume(for: root.url), "Requires a case-insensitive volume")
        let first = try root.file("one/Photo.png")
        let second = try root.file("two/photo.png")
        let out = try root.directory("out")

        let plan = ConversionOutputPlanner.plan(
            sources: [first, second], targetFormatID: "jpeg",
            rule: ConversionOutputRule(locationKind: .chosenFolder, chosenFolderPath: out.path, collisionPolicy: .addNumber),
            fileExists: { _ in false }
        )
        XCTAssertEqual(plan.map { $0.outputURL?.lastPathComponent }, ["Photo.jpg", "photo (2).jpg"])
        let keys = plan.compactMap { $0.outputURL.map { ConversionPathIdentity.key(for: $0) } }
        XCTAssertEqual(Set(keys).count, 2)

        let sourceInOut = try root.file("out/photo.png")
        let naming = ConversionOutputNaming.outputURL(
            for: sourceInOut,
            targetExtension: "jpg",
            reserved: [out.appendingPathComponent("Photo.jpg").path],
            fileExists: { _ in false }
        )
        XCTAssertEqual(naming.lastPathComponent, "photo (2).jpg")
    }

    func testDirectoryOutputIsNeverOverwritten() throws {
        let root = try TemporaryDirectory()
        let source = try root.file("notes.txt", data: Data("hello\n".utf8))
        let folder = try root.directory("notes.md")
        let precious = try root.file("notes.md/precious.txt", data: Data("keep".utf8))

        for policy in [ConversionCollisionPolicy.overwrite, .ask, .addNumber] {
            let plan = ConversionOutputPlanner.plan(
                sources: [source], targetFormatID: "markdown",
                rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: policy)
            )
            XCTAssertNil(plan[0].conflict, "\(policy)")
            XCTAssertEqual(plan[0].outputURL?.lastPathComponent, "notes (2).md", "\(policy)")
        }

        let skip = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "markdown",
            rule: ConversionOutputRule(namePattern: "{name}.{ext}", collisionPolicy: .skip)
        )
        XCTAssertNil(skip[0].outputURL)
        XCTAssertNotNil(skip[0].skippedReason)

        let forced = ConversionPlannedJob(sources: [source], outputURL: folder, conflict: .overwrite, conflictURL: folder)
        let resolved = ConversionOutputPlanner.resolve(forced, decision: .overwrite)
        XCTAssertEqual(resolved.outputURL?.lastPathComponent, "notes (2).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))

        let transport = RulesFakeTransport()
        let queue = ConversionQueue(transport: transport)
        let job = queue.enqueue(
            sources: [source],
            target: FileFormatCatalogue.format(forID: "markdown")!,
            options: ConversionEnqueueOptions(overwrite: true)
        )
        XCTAssertEqual(job?.outputURL.lastPathComponent, "notes (2).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))
    }

    func testSymlinkedFolderSourceProtection() throws {
        let root = try TemporaryDirectory()
        let real = try root.directory("Real")
        let source = try root.file("Real/a.jpg", data: Data("original".utf8))
        let png = try root.file("Real/a.png")
        let link = root.url.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertTrue(ConversionPathIdentity.matches(source, link.appendingPathComponent("a.jpg")))
        XCTAssertTrue(ConversionPathIdentity.matches(
            root.url.appendingPathComponent("Real/new/a.jpg"),
            link.appendingPathComponent("new/a.jpg")
        ))

        let plan = ConversionOutputPlanner.plan(
            sources: [source], targetFormatID: "jpeg",
            rule: ConversionOutputRule(locationKind: .chosenFolder, chosenFolderPath: link.path, collisionPolicy: .overwrite)
        )
        XCTAssertNil(plan[0].conflict, "source protection must see through a symlinked folder")
        XCTAssertEqual(plan[0].outputURL?.lastPathComponent, "a (2).jpg")
        XCTAssertNotEqual(ConversionPathIdentity.key(for: try XCTUnwrap(plan[0].outputURL)), ConversionPathIdentity.key(for: source))

        let batch = ConversionOutputPlanner.plan(
            sources: [source, png], targetFormatID: "jpeg",
            rule: ConversionOutputRule(locationKind: .chosenFolder, chosenFolderPath: link.path, collisionPolicy: .overwrite)
        )
        XCTAssertEqual(batch.map { $0.outputURL?.lastPathComponent }, ["a (2).jpg", "a (3).jpg"])
        XCTAssertTrue(batch.allSatisfy { $0.conflict == nil })
    }
}
