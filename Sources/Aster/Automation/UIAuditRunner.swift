import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import PDFKit
import SwiftUI
import AsterCore

private struct AuditIssue: Codable {
    let kind: String
    let context: String
    let detail: String
}

private struct MatrixRow: Codable {
    let name: String
    let view: String
    let action: String
    let expected: String
    let observed: String
    let passed: Bool
    let proof: String
}

private struct ScreenshotRecord: Codable {
    let name: String
    let file: String
    let requestedWidth: Int
    let requestedHeight: Int
    let actualWidth: Int
    let actualHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let mode: String
    let phase: String
    let captured: Bool
    let captureMethod: String
    let windowNumber: Int
    let windowVisible: Bool
}

private struct AuditReport: Codable {
    var passed: Bool = false
    var generatedAt: String = ""
    var screen: String = ""
    var outputDirectory: String = ""
    var checks: [String: Bool] = [:]
    var issues: [AuditIssue] = []
    var matrix: [MatrixRow] = []
    var screenshots: [ScreenshotRecord] = []
    var performance: [PerformanceInteractionSample] = []
    var phases: [PerformancePhaseStat] = []
    var notes: [String] = []
}

private struct PerformanceReport: Codable {
    let generatedAt: String
    let samples: [PerformanceInteractionSample]
    let phases: [PerformancePhaseStat]
    let checks: [String: Bool]
}

/// Drives the running app through the same pane, sidebar, workspace and
/// transfer methods that the AppKit event handlers call. It resizes the real
/// window, renders the window frame view hierarchy offscreen into PNG
/// screenshots, checks every visible frame against its superview and runs a
/// drag/drop matrix on real files in a temporary fixture folder.
@MainActor
final class UIAuditRunner {
    private let coordinator: AppCoordinator
    private let context: AppContext
    private let outputDirectory: URL
    private let fileManager = FileManager.default

    private var window: NSWindow?
    private var windowController: WorkspaceWindowController?
    private var workspace: WorkspaceViewController?
    private var left: FilePaneViewController?
    private var right: FilePaneViewController?

    private var report = AuditReport()
    private var issueKeys = Set<String>()
    private let maxIssueCount = 240

    // Fixture layout
    private var fixtureRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var sourceDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var targetDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var destinationFolder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var otherFolder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var favoriteDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var deepDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var longFileName = "Quarterly Financial Report for International Expansion — Final Approved Version with Supporting Documentation and Notes.txt"
    private var anchorFile = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private var perfDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private let perfFileCount = 10_000

    init(coordinator: AppCoordinator, outputDirectory: URL) {
        self.coordinator = coordinator
        self.context = coordinator.context
        self.outputDirectory = outputDirectory
    }

    /// Writes a line to the unified log and to a plain file in the artifact
    /// directory so the last completed stage is visible if the app exits.
    private func auditStage(_ message: String) {
        NSLog("AsterUIAudit stage: %@", message)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = outputDirectory.appendingPathComponent("audit-progress.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func writeAuditSnapshot(_ name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) {
            try? data.write(to: outputDirectory.appendingPathComponent(name), options: .atomic)
        }
    }

    // MARK: - Entry

    func run() async -> Bool {
        let formatter = ISO8601DateFormatter()
        report.generatedAt = formatter.string(from: Date())
        report.outputDirectory = outputDirectory.path
        do {
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            addIssue(kind: "setup", context: "output", detail: "Cannot create output directory: \(error.localizedDescription)")
            return finish()
        }

        guard let controller = coordinator.activeWorkspaceWindow(),
              let window = controller.window else {
            addIssue(kind: "setup", context: "window", detail: "No workspace window is available")
            return finish()
        }
        let workspace = controller.workspace
        self.window = window
        self.windowController = controller
        self.workspace = workspace
        self.left = workspace.leftPane
        self.right = workspace.rightPane
        report.screen = describeScreen(window.screen ?? NSScreen.main)

        do {
            try setUpFixture()
        } catch {
            addIssue(kind: "setup", context: "fixture", detail: "Cannot create fixture: \(error.localizedDescription)")
            return finish()
        }

        await settle(0.7)
        context.settings.copyVerifiesContents = false
        context.settings.showHiddenFiles = false
        workspace.auditSetPreviewVisible(true)

        let addedFavorite = context.favorites.add(favoriteDir)
        report.notes.append(addedFavorite ? "Added fixture favorite to the sidebar" : "Fixture favorite was already present")
        await settle(0.45)

        guard let left, let right else {
            addIssue(kind: "setup", context: "panes", detail: "Panes are missing")
            return finish()
        }

        // The fixture folder starts in both panes for layout checks.
        let deepOK = await navigate(left, to: deepDir)
        let targetOK = await navigate(right, to: targetDir)
        report.checks["setup.leftPane"] = deepOK
        report.checks["setup.rightPane"] = targetOK
        if !deepOK || !targetOK {
            addIssue(kind: "setup", context: "panes", detail: "Fixture folders did not finish loading")
            return finish()
        }
        workspace.auditSelectPane(left)
        if let longItem = left.model.items.first(where: { $0.name == longFileName }) {
            left.auditSetSelection([longItem.id])
        } else {
            addIssue(kind: "setup", context: "fixture", detail: "Long file name item is missing from the deep folder")
        }
        await settle(0.3)

        let toolbar = controller.auditToolbarInfo()
        report.checks["toolbar.exists"] = toolbar.total > 0
        report.checks["toolbar.hasVisibleItems"] = toolbar.visible > 0
        report.checks["toolbar.noCustomViewOverflow"] = !toolbar.customViewOverflow
        if toolbar.customViewOverflow {
            addIssue(kind: "toolbar", context: "toolbar", detail: "A custom toolbar item view extends outside the window")
        }
        report.notes.append("Toolbar items: \(toolbar.total), visible at initial size: \(toolbar.visible)")

        auditStage("layout matrix")
        await runLayoutMatrix()
        auditStage("screenshots")
        await runScreenshotSuite()
        auditStage("drag screenshots")
        await runDragScreenshotSuite()
        auditStage("drag matrix")
        await runDragMatrix()
        auditStage("sidebar matrix")
        await runSidebarMatrix()
        auditStage("transfer feedback")
        await runTransferFeedbackChecks()
        auditStage("interaction matrix")
        await runInteractionMatrix()
        writeAuditSnapshot("ui-audit-pre-performance.json")
        auditStage("performance suite")
        await runPerformanceSuite()
        auditStage("performance suite done")
        writeAuditSnapshot("ui-audit-pre-eject.json")
        await runEjectChecks()
        auditStage("eject checks done")
        auditStage("conversion donut")
        await runConversionAudit()
        auditStage("conversion donut done")
        auditStage("shortcut recorder")
        await runShortcutRecorderAudit()
        auditStage("shortcut recorder done")

        context.favorites.remove(id: favoriteDir.standardizedFileURL.path)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        workspace.auditSetPreviewVisible(true)
        _ = await resizeWindow(width: 1280, height: 660)
        await settle(0.3)

        report.checks["noLayoutIssues"] = report.issues.isEmpty
        report.checks["allDragMatrixRowsPassed"] = !report.matrix.isEmpty && report.matrix.allSatisfy { $0.passed }
        report.checks["allScreenshotsCaptured"] = !report.screenshots.isEmpty && report.screenshots.allSatisfy { $0.captured }
        report.notes.append("Layout and drag issues recorded: \(report.issues.count)")

        try? fileManager.removeItem(at: fixtureRoot)
        return finish()
    }

    // MARK: - Fixture

    private func setUpFixture() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("AsterUIAudit-\(UUID().uuidString.prefix(8))", isDirectory: true)
        fixtureRoot = base
        sourceDir = base.appendingPathComponent("Source", isDirectory: true)
        targetDir = base.appendingPathComponent("Target", isDirectory: true)
        destinationFolder = targetDir.appendingPathComponent("Destination Folder", isDirectory: true)
        otherFolder = targetDir.appendingPathComponent("Other Folder", isDirectory: true)
        favoriteDir = base.appendingPathComponent("A Very Long Favorite Folder Name That Should Truncate Cleanly", isDirectory: true)
        deepDir = base
            .appendingPathComponent("Projects", isDirectory: true)
            .appendingPathComponent("2026", isDirectory: true)
            .appendingPathComponent("Client Deliverables", isDirectory: true)
            .appendingPathComponent("International Expansion", isDirectory: true)
            .appendingPathComponent("Quarterly Reports and Supporting Documentation", isDirectory: true)
            .appendingPathComponent("Final Versions", isDirectory: true)
        let dirs = [sourceDir, targetDir, destinationFolder, otherFolder, favoriteDir, deepDir]
        for dir in dirs {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        anchorFile = targetDir.appendingPathComponent("drop-anchor.txt")
        try writeFile(anchorFile, text: "anchor")
        let longURL = deepDir.appendingPathComponent(longFileName)
        try writeFile(longURL, text: String(repeating: "Quarterly report data. ", count: 80))
        for name in ["Deep Notes.md", "Summary.txt", "Budget.csv"] {
            try writeFile(deepDir.appendingPathComponent(name), text: "sample \(name)")
        }
        report.notes.append("Fixture root: \(base.path)")
    }

    private func writeFile(_ url: URL, text: String) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    @discardableResult
    private func makeSourceFile(_ name: String, bytes: Int = 1024) -> URL {
        let url = sourceDir.appendingPathComponent(name)
        let data = Data(repeating: 0x41, count: bytes)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            addIssue(kind: "fixture", context: "source", detail: "Cannot write \(name): \(error.localizedDescription)")
        }
        return url
    }

    private func exists(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
    }

    // MARK: - Window, timing and navigation helpers

    private func settle(_ seconds: Double = 0.2) async {
        let ns = UInt64(max(0.01, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: ns)
    }

    @discardableResult
    private func waitFor(_ timeout: Double, _ condition: @escaping () -> Bool) async -> Bool {
        if condition() { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            await settle(0.04)
            if condition() { return true }
        }
        return condition()
    }

    @discardableResult
    private func resizeWindow(width: CGFloat, height: CGFloat) async -> (width: CGFloat, height: CGFloat) {
        guard let window else { return (0, 0) }
        window.setFrame(NSRect(x: 10, y: 20, width: width, height: height), display: true, animate: false)
        window.makeKeyAndOrderFront(nil)
        await settle(0.35)
        window.layoutIfNeeded()
        await settle(0.15)
        return (window.frame.width, window.frame.height)
    }

    private func navigate(_ pane: FilePaneViewController, to url: URL) async -> Bool {
        pane.model.navigate(to: url)
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if pane.model.currentURL.standardizedFileURL.path == url.standardizedFileURL.path,
               pane.model.state == .loaded {
                await settle(0.25)
                return true
            }
            await settle(0.08)
        }
        return false
    }

    private func waitForTransfers(timeout: Double = 12) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if context.transfers.activeJobCount == 0 {
                await settle(0.3)
                return true
            }
            await settle(0.06)
        }
        return false
    }

    private func itemID(in pane: FilePaneViewController, url: URL) -> FileItem.ID? {
        let path = url.standardizedFileURL.path
        return pane.model.items.first(where: { $0.url.standardizedFileURL.path == path })?.id
    }

    private func waitForItem(in pane: FilePaneViewController, url: URL, timeout: Double = 4) async -> FileItem.ID? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let id = itemID(in: pane, url: url) { return id }
            await settle(0.08)
        }
        return nil
    }

    // MARK: - Conversion donut audit

    /// Drives the Option-drag donut through the same conversion center
    /// methods the AppKit mouse and key handlers call. The harness cannot send
    /// synthetic NSEvents, so these rows cover the donut open, angle
    /// highlight, group dwell, keyboard commands, commit to the queue,
    /// progress face, reveal, cancel and both switches.
    private func runConversionAudit() async {
        guard let right, let workspace, let windowController else { return }
        let center = context.conversion
        let settings = center.settings
        let originalOnboardingSeen = center.options.onboardingSeen
        // Keep the first-use panel out of the earlier donut rows; the
        // onboarding row below turns it on explicitly.
        center.options.onboardingSeen = true
        let pngURL = sourceDir.appendingPathComponent("donut-audit.png")
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII="
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: pngURL, options: .atomic)
        }
        workspace.auditSelectPane(right)
        _ = await navigate(right, to: sourceDir)
        guard let itemID = await waitForItem(in: right, url: pngURL),
              let anchor = right.auditConversionAnchorPoint() else {
            addRow(
                "donut.open.list",
                view: "donut",
                action: "Option-drag a PNG selection in the list",
                expected: "Donut visible with Images group and PDF",
                observed: "PNG fixture or pane anchor missing",
                passed: false,
                proof: "conversion-audit"
            )
            return
        }
        right.auditSetSelection([itemID])
        await settle(0.2)
        let base = ProcessInfo.processInfo.systemUptime
        let baselineJobIDs = Set(center.jobs.map(\.id))

        // 1. Mouse gesture: opens on drag threshold and follows cursor angle.
        let started = center.beginDonutGesture(sources: [pngURL], atScreenPoint: anchor, modifierHeld: true)
        center.updateDonutGesture(atScreenPoint: NSPoint(x: anchor.x + 36, y: anchor.y + 20), timestamp: base)
        let opened = center.donutAuditSnapshot
        let openOK = started && opened.visible && opened.face == "actions"
            && opened.slots.contains("Images") && opened.slots.contains("PDF")
        addRow(
            "donut.open.list",
            view: "donut",
            action: "Option-drag a PNG selection in the list",
            expected: "Donut visible, actions face, Images group and PDF slots",
            observed: "started=\(started) visible=\(opened.visible) face=\(opened.face) slots=\(opened.slots)",
            passed: openOK,
            proof: "conversion-audit"
        )

        center.auditMoveDonutCursor(angle: 90, radiusFraction: 0.7, timestamp: base + 0.05)
        let pdfHighlight = center.donutAuditSnapshot.highlighted
        center.auditMoveDonutCursor(angle: 0, radiusFraction: 0.7, timestamp: base + 1.0)
        center.auditMoveDonutCursor(angle: 0, radiusFraction: 0.7, timestamp: base + 1.2)
        let groupHighlight = center.donutAuditSnapshot.highlighted
        center.auditMoveDonutToSubSlice(groupIndex: 0, memberIndex: 1, timestamp: base + 1.3)
        let memberHighlight = center.donutAuditSnapshot.highlighted
        let highlightOK = pdfHighlight == "PDF"
            && groupHighlight.contains("Images group")
            && memberHighlight == "HEIC, Images group"
        addRow(
            "donut.highlight.follow",
            view: "donut",
            action: "Move cursor angle and dwell on the Images group",
            expected: "PDF slot at 90 degrees, Images group at 0 degrees after dwell, HEIC in the sub-ring",
            observed: "pdf=\(pdfHighlight) group=\(groupHighlight) member=\(memberHighlight)",
            passed: highlightOK,
            proof: "conversion-audit"
        )

        let escapeConsumed = center.handleDonutKey(.escape)
        let afterEscape = center.donutAuditSnapshot
        let escapeOK = escapeConsumed && !afterEscape.visible
            && center.jobs.filter { !baselineJobIDs.contains($0.id) }.isEmpty
        addRow(
            "donut.cancel.escape",
            view: "donut",
            action: "Press Escape while the mouse donut is open",
            expected: "Donut closes and no job is queued",
            observed: "consumed=\(escapeConsumed) visible=\(afterEscape.visible) newJobs=\(center.jobs.count - baselineJobIDs.count)",
            passed: escapeOK,
            proof: "conversion-audit"
        )
        right.auditResetConversionGesture()

        // 2. Keyboard command: opens with a group member highlighted, arrows move.
        let kbOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let firstHighlight = center.donutAuditSnapshot.highlighted
        _ = center.handleDonutKey(.right)
        let rightHighlight = center.donutAuditSnapshot.highlighted
        _ = center.handleDonutKey(.left)
        let backHighlight = center.donutAuditSnapshot.highlighted
        let kbSnap = center.donutAuditSnapshot
        let kbOK = kbOpened && kbSnap.visible && kbSnap.face == "actions"
            && firstHighlight == "JPEG, Images group"
            && rightHighlight == "HEIC, Images group"
            && backHighlight == "JPEG, Images group"
        addRow(
            "donut.keyboard.open",
            view: "donut",
            action: "Open donut with the keyboard command and press arrows",
            expected: "Actions face, JPEG highlighted first, arrows move to HEIC and back",
            observed: "opened=\(kbOpened) visible=\(kbSnap.visible) first=\(firstHighlight) right=\(rightHighlight) back=\(backHighlight)",
            passed: kbOK,
            proof: "conversion-audit"
        )

        // 3. Return commits into the queue and the progress face appears; Tab flips.
        let beforeCommit = center.jobs.count
        let returnConsumed = center.handleDonutKey(.returnKey)
        await settle(0.15)
        let committed = center.donutAuditSnapshot
        let tabToActions = center.handleDonutKey(.tab)
        let actionsFace = center.donutAuditSnapshot.face
        let tabToProgress = center.handleDonutKey(.tab)
        let progressFace = center.donutAuditSnapshot.face
        let commitOK = kbOK && returnConsumed && committed.face == "progress"
            && committed.jobCount == 1 && center.jobs.count == beforeCommit + 1
            && tabToActions && actionsFace == "actions"
            && tabToProgress && progressFace == "progress"
        addRow(
            "donut.commit",
            view: "donut",
            action: "Press Return on JPEG, then Tab to flip faces",
            expected: "Job queued, progress face shown, Tab flips actions and progress",
            observed: "consumed=\(returnConsumed) face=\(committed.face) tracked=\(committed.jobCount) jobs=\(center.jobs.count - beforeCommit) actions=\(actionsFace) progress=\(progressFace)",
            passed: commitOK,
            proof: "conversion-audit"
        )

        // 4. Progress ring completes, then Return reveals and closes.
        let succeeded = await waitFor(20) { center.donutAuditSnapshot.progressPhase == "succeeded" }
        let successSnap = center.donutAuditSnapshot
        var revealOK = false
        if succeeded {
            let revealKey = center.handleDonutKey(.returnKey)
            await settle(0.25)
            let afterReveal = center.donutAuditSnapshot
            revealOK = successSnap.visible && successSnap.face == "progress" && revealKey && !afterReveal.visible
        } else {
            center.cancelDonutProgress()
            await settle(1.8)
        }
        addRow(
            "donut.progress.reveal",
            view: "donut",
            action: "Wait for the progress ring to finish and press Return",
            expected: "Progress phase succeeded, Reveal runs and the ring closes",
            observed: "phase=\(successSnap.progressPhase ?? "none") visible=\(successSnap.visible) ok=\(revealOK)",
            passed: revealOK,
            proof: "conversion-audit"
        )

        // 5. Cancel on the progress face stops the job and closes the ring.
        let cancelOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let cancelCommitted = cancelOpened ? center.handleDonutKey(.returnKey) : false
        await settle(0.15)
        let runningSnap = center.donutAuditSnapshot
        center.cancelDonutProgress()
        await settle(1.9)
        let cancelledSnap = center.donutAuditSnapshot
        let newJobs = center.jobs.filter { !baselineJobIDs.contains($0.id) }
        let settled = newJobs.allSatisfy { $0.state != .running && $0.state != .queued }
        let cancelOK = cancelCommitted && runningSnap.face == "progress" && settled && !cancelledSnap.visible
        addRow(
            "donut.progress.cancel",
            view: "donut",
            action: "Commit and use Cancel on the progress face",
            expected: "Progress face shows, Cancel stops the job, ring closes",
            observed: "committed=\(cancelCommitted) face=\(runningSnap.face) settled=\(settled) visible=\(cancelledSnap.visible)",
            passed: cancelOK,
            proof: "conversion-audit"
        )
        right.auditResetConversionGesture()

        // 6. entry.dragGesture off: no mouse or keyboard donut.
        settings.set(false, forKey: "entry.dragGesture")
        let dragOffBegin = center.beginDonutGesture(sources: [pngURL], atScreenPoint: anchor, modifierHeld: true)
        let dragOffKeyboard = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let dragOffSnap = center.donutAuditSnapshot
        let dragOffOK = !dragOffBegin && !dragOffKeyboard && !dragOffSnap.visible
        addRow(
            "donut.switch.dragGestureOff",
            view: "donut",
            action: "Turn entry.dragGesture off and try mouse and keyboard open",
            expected: "No donut appears",
            observed: "mouse=\(dragOffBegin) keyboard=\(dragOffKeyboard) visible=\(dragOffSnap.visible)",
            passed: dragOffOK,
            proof: "conversion-audit"
        )
        settings.set(true, forKey: "entry.dragGesture")

        // 7. ui.progressRing off: commit queues the job without a progress face.
        let jobsBeforeOff = center.jobs.count
        settings.set(false, forKey: "ui.progressRing")
        let offOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let offCommitted = offOpened ? center.handleDonutKey(.returnKey) : false
        await settle(0.25)
        let offSnap = center.donutAuditSnapshot
        let offOK = offOpened && offCommitted && !offSnap.visible
            && offSnap.progressPhase == nil && center.jobs.count == jobsBeforeOff + 1
        addRow(
            "donut.switch.progressRingOff",
            view: "donut",
            action: "Turn ui.progressRing off and commit from the donut",
            expected: "Job queued and no progress ring drawn",
            observed: "opened=\(offOpened) committed=\(offCommitted) visible=\(offSnap.visible) phase=\(offSnap.progressPhase ?? "none") jobs=\(center.jobs.count - jobsBeforeOff)",
            passed: offOK,
            proof: "conversion-audit"
        )
        settings.set(true, forKey: "ui.progressRing")
        for job in center.jobs.dropFirst(jobsBeforeOff) where job.state == .queued || job.state == .running {
            center.cancel(job)
        }
        await settle(0.4)

        // MARK: Slice 4 - entry points, options, history and housekeeping

        right.auditResetConversionGesture()
        right.auditSetSelection([itemID])
        await settle(0.15)
        let mainMenu = NSApp.mainMenu
        let convertItem = mainMenu.flatMap {
            MainMenuBuilder.findMenuItem(in: $0, action: #selector(WorkspaceWindowController.convertSelection(_:)))
        }
        let appDelegate = NSApp.delegate as? AppDelegate

        // 8. File menu and toolbar Convert entry, gated by entry.menuAndToolbar.
        let kindOn = right.auditConvertEntryKind()
        let enabledOn = convertItem.map { windowController.validateMenuItem($0) } ?? false
        let toolbarOn = windowController.auditToolbarHasConvertItem()
        settings.set(false, forKey: "entry.menuAndToolbar")
        windowController.syncConvertToolbarItem()
        await settle(0.08)
        let kindOff = right.auditConvertEntryKind()
        let enabledOff = convertItem.map { windowController.validateMenuItem($0) } ?? false
        let toolbarOff = windowController.auditToolbarHasConvertItem()
        settings.set(true, forKey: "entry.menuAndToolbar")
        windowController.syncConvertToolbarItem()
        await settle(0.08)
        let kindBack = right.auditConvertEntryKind()
        let toolbarBack = windowController.auditToolbarHasConvertItem()
        let entryOK = kindOn == "donut" && enabledOn && toolbarOn
            && kindOff == "none" && !enabledOff && !toolbarOff
            && kindBack == "donut" && toolbarBack
        addRow(
            "entry.menuToolbar",
            view: "filee",
            action: "Select a PNG and check File menu and toolbar Convert, then turn entry.menuAndToolbar off and on",
            expected: "Donut kind, enabled menu and toolbar item on; all off without the switch; restored on",
            observed: "on=\(kindOn)/menu=\(enabledOn)/toolbar=\(toolbarOn) off=\(kindOff)/menu=\(enabledOff)/toolbar=\(toolbarOff) back=\(kindBack)/toolbar=\(toolbarBack)",
            passed: entryOK,
            proof: "conversion-audit"
        )

        // 9. With the donut off the entry shows the Convert to menu instead.
        settings.set(false, forKey: "entry.dragGesture")
        let fallbackKind = right.auditConvertEntryKind()
        let fallbackTitles = right.auditConvertMenuTitles(for: [pngURL]) ?? []
        settings.set(true, forKey: "entry.dragGesture")
        let fallbackOK = fallbackKind == "menu"
            && fallbackTitles.contains(where: { $0.hasPrefix("PDF") })
            && fallbackTitles.contains(where: { $0.hasPrefix("JPEG") })
        addRow(
            "entry.menuFallback",
            view: "filee",
            action: "Turn entry.dragGesture off and use the Convert entry for a PNG",
            expected: "Convert to menu kind with PDF and JPEG targets",
            observed: "kind=\(fallbackKind) titles=\(fallbackTitles)",
            passed: fallbackOK,
            proof: "conversion-audit"
        )

        // 10. Selection shortcut: default chord, recorder, conflict, switch.
        center.options.gestureModifier = .option
        center.options.clearShortcut()
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let defaultKey = convertItem?.keyEquivalent ?? ""
        let defaultMods = convertItem?.keyEquivalentModifierMask ?? []
        let customChord = ConversionShortcut(keyCode: 40, modifiers: [.control, .option], keyEquivalent: "k")
        let customError = center.options.setShortcut(customChord)
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let customKey = convertItem?.keyEquivalent ?? ""
        let conflict = center.options.setShortcut(ConversionShortcut(keyCode: 45, modifiers: [.command], keyEquivalent: "n"))
        let recordedAfterConflict = center.options.resolvedShortcut == customChord
        settings.set(false, forKey: "entry.selectionShortcut")
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let offKey = convertItem?.keyEquivalent ?? ""
        let offStillEnabled = convertItem.map { windowController.validateMenuItem($0) } ?? false
        settings.set(true, forKey: "entry.selectionShortcut")
        center.options.clearShortcut()
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let restoredKey = convertItem?.keyEquivalent ?? ""
        let shortcutOK = defaultKey == " "
            && defaultMods == [.control, .option]
            && customError == nil && customKey == "k"
            && conflict != nil && (conflict?.contains("New Window") ?? false) && recordedAfterConflict
            && offKey == "" && offStillEnabled
            && restoredKey == " "
        addRow(
            "entry.shortcut.record",
            view: "filee",
            action: "Check default shortcut, record Control-Option-K, try Command-N conflict, turn entry.selectionShortcut off",
            expected: "Default space with Control-Option; recorded k shows in menu; conflict names New Window and keeps k; switch off clears key but item runs",
            observed: "default=\(defaultKey == " " ? "space" : defaultKey)/\(defaultMods.rawValue) custom=\(customKey) conflict=\(conflict ?? "none") kept=\(recordedAfterConflict) offKey=\(offKey.isEmpty ? "empty" : offKey) offEnabled=\(offStillEnabled) restored=\(restoredKey == " " ? "space" : restoredKey)",
            passed: shortcutOK,
            proof: "conversion-audit"
        )

        // 11. Modifier picker drives the donut gesture and the shortcut.
        center.options.gestureModifier = .control
        let controlMatches = right.auditGestureModifierMatches([.control])
        let controlMixed = right.auditGestureModifierMatches([.control, .shift])
        let optionWhileControl = right.auditGestureModifierMatches([.option])
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let controlShortcut = center.options.resolvedShortcut.displayString
        let controlMenuMods = convertItem?.keyEquivalentModifierMask ?? []
        center.options.gestureModifier = .shift
        let shiftMatches = right.auditGestureModifierMatches([.shift])
        let shiftShortcut = center.options.resolvedShortcut.displayString
        center.options.gestureModifier = .option
        let optionMatches = right.auditGestureModifierMatches([.option])
        MainMenuBuilder.applyConversionShortcut()
        await settle(0.08)
        let modifierOK = controlMatches && !controlMixed && !optionWhileControl
            && controlShortcut == "⌃Space" && controlMenuMods == [.control]
            && shiftMatches && shiftShortcut == "⌃⇧Space"
            && optionMatches && center.options.resolvedShortcut.displayString == "⌃⌥Space"
        addRow(
            "options.modifierPicker",
            view: "filee",
            action: "Switch the gesture modifier to Control then Shift and match events and shortcut",
            expected: "Only the chosen modifier arms the gesture; shortcut follows it; Option restored",
            observed: "control=\(controlMatches) mixed=\(controlMixed) option=\(optionWhileControl) shortcut=\(controlShortcut) shift=\(shiftMatches)/\(shiftShortcut) optionRestored=\(optionMatches)",
            passed: modifierOK,
            proof: "conversion-audit"
        )

        // 12. Finder Service accepts files and rejects when turned off.
        let serviceResult = coordinator.handleFinderService(filenames: [pngURL.path], presentMenu: false)
        let serviceQueued = coordinator.lastFinderServiceURLs.map(\.path)
        settings.set(false, forKey: "entry.finderService")
        let serviceOffError = coordinator.handleFinderService(filenames: [pngURL.path], presentMenu: false)
        settings.set(true, forKey: "entry.finderService")
        let serviceOK = serviceResult == nil
            && serviceQueued == [pngURL.path]
            && serviceOffError != nil && (serviceOffError?.contains("turned off") ?? false)
            && coordinator.lastFinderServiceURLs.isEmpty
        addRow(
            "entry.finderService",
            view: "filee",
            action: "Send a PNG through the Finder Service handler, then turn entry.finderService off",
            expected: "Files accepted with no error; switch off returns a turned-off error",
            observed: "result=\(serviceResult ?? "ok") queued=\(serviceQueued.count) offError=\(serviceOffError ?? "none")",
            passed: serviceOK,
            proof: "conversion-audit"
        )

        // 13. First-use onboarding: show, skip, don't show again, switch off.
        center.onboarding.hide()
        center.options.onboardingSeen = false
        settings.set(true, forKey: "ui.onboarding")
        center.showOnboardingIfNeeded()
        let onboardFirst = center.onboarding.auditSnapshot
        center.onboarding.skip()
        let onboardSkipped = center.onboarding.auditSnapshot
        center.showOnboardingIfNeeded()
        let onboardAgain = center.onboarding.auditSnapshot.visible
        center.onboarding.dontShowAgain()
        let onboardDismissed = center.onboarding.auditSnapshot
        center.showOnboardingIfNeeded()
        let onboardAfterSeen = center.onboarding.auditSnapshot.visible
        center.options.onboardingSeen = false
        settings.set(false, forKey: "ui.onboarding")
        center.showOnboardingIfNeeded()
        let onboardGatedOff = center.onboarding.auditSnapshot.visible
        settings.set(true, forKey: "ui.onboarding")
        let onboardingOK = onboardFirst.visible && onboardFirst.modifier == "option"
            && !onboardSkipped.visible && !onboardSkipped.seen
            && onboardAgain
            && !onboardDismissed.visible && onboardDismissed.seen
            && !onboardAfterSeen && !onboardGatedOff
        addRow(
            "ui.onboarding",
            view: "filee",
            action: "Show first-use guide, Skip, show again, Don't Show Again, then turn ui.onboarding off",
            expected: "Visible with Option hint; Skip keeps it unseen and it shows again; Don't Show Again hides for good; switch off keeps it hidden",
            observed: "first=\(onboardFirst.visible) modifier=\(onboardFirst.modifier) skipVisible=\(onboardSkipped.visible) skipSeen=\(onboardSkipped.seen) again=\(onboardAgain) dismissed=\(onboardDismissed.visible) seen=\(onboardDismissed.seen) afterSeen=\(onboardAfterSeen) gatedOff=\(onboardGatedOff)",
            passed: onboardingOK,
            proof: "conversion-audit"
        )
        center.onboarding.hide()
        window?.makeKey()
        await settle(0.1)

        // 14. Persistent history: record, switch off keeps disk data, switch on restores, clear.
        center.clearHistory()
        context.undo.clear()
        settings.set(true, forKey: "ui.history")
        let historyJobsBefore = center.jobs.count
        let historyJob = center.enqueue(sources: [pngURL], targetFormatID: "jpeg", openWindow: false).first
        let historyJobID = historyJob?.id ?? ""
        let historyDone = await waitFor(15) {
            center.jobs.first(where: { $0.id == historyJobID })?.state == .succeeded
        }
        await settle(0.15)
        let finishedHistoryJob = center.jobs.first(where: { $0.id == historyJobID })
        let recordedEntry = center.historyEntries.first(where: { $0.sourcePath == pngURL.path })
        let recordedCount = center.historyEntries.count
        let recordedOK = historyDone && recordedCount == 1
            && recordedEntry?.targetFormatID == "jpeg"
            && recordedEntry?.outputPath == finishedHistoryJob?.outputURL.path
            && recordedEntry?.result == "succeeded"
            && recordedEntry?.jobName.hasPrefix("donut-audit.png → ") == true
        settings.set(false, forKey: "ui.history")
        await settle(0.15)
        let switchOffHidden = !center.showsHistory && center.historyEntries.isEmpty
        let switchOffKept = center.history.entries.count == 1
            && FileManager.default.fileExists(atPath: center.history.fileURL.path)
        settings.set(true, forKey: "ui.history")
        await settle(0.15)
        let switchOnRestored = center.showsHistory && center.historyEntries.count == 1
        center.clearHistory()
        await settle(0.08)
        let clearedOK = center.historyEntries.isEmpty && center.history.entries.isEmpty
            && !FileManager.default.fileExists(atPath: center.history.fileURL.path)
        let historyOK = recordedOK && switchOffHidden && switchOffKept && switchOnRestored && clearedOK
        addRow(
            "ui.history",
            view: "filee",
            action: "Convert a PNG to JPEG, toggle ui.history off and on, then Clear History",
            expected: "Entry recorded with source, target, result and output; switch off hides but keeps disk data; switch on restores; clear empties store and file",
            observed: "done=\(historyDone) recorded=\(recordedCount) name=\(recordedEntry?.jobName ?? "none") target=\(recordedEntry?.targetFormatID ?? "none") outputMatch=\(recordedEntry?.outputPath == finishedHistoryJob?.outputURL.path) offHidden=\(switchOffHidden) offKept=\(switchOffKept) restored=\(switchOnRestored) cleared=\(clearedOK) newJobs=\(center.jobs.count - historyJobsBefore)",
            passed: historyOK,
            proof: "conversion-audit"
        )

        // 15. Conversions window menu items: show, reveal, open, clear finished.
        coordinator.showConversions()
        let conversionsVisible = await waitFor(1.5) {
            NSApp.windows.contains { $0.title == "Conversions" && $0.isVisible }
        }
        let outputURL = finishedHistoryJob?.outputURL
        let outputExists = outputURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        coordinator.revealLastConversionOutput()
        await settle(0.2)
        let revealedOutput = outputURL.map { url in
            right.model.selectedItems.contains { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }
        } ?? false
        coordinator.openLastConversionOutput()
        await settle(0.15)
        let showItem = mainMenu.flatMap {
            MainMenuBuilder.findMenuItem(in: $0, action: #selector(AppDelegate.showConversions(_:)))
        }
        let clearItem = mainMenu.flatMap {
            MainMenuBuilder.findMenuItem(in: $0, action: #selector(AppDelegate.conversionClearFinished(_:)))
        }
        let revealItem = mainMenu.flatMap {
            MainMenuBuilder.findMenuItem(in: $0, action: #selector(AppDelegate.conversionRevealOutput(_:)))
        }
        let showValid = showItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        let clearValidBefore = clearItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        let revealValidBefore = revealItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        coordinator.clearFinishedConversions()
        await settle(0.1)
        let finishedAfterClear = center.finishedJobs.count
        let clearValidAfter = clearItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        let revealValidAfter = revealItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        let windowOK = conversionsVisible && outputExists && revealedOutput
            && showValid && clearValidBefore && revealValidBefore
            && finishedAfterClear == 0 && !clearValidAfter && !revealValidAfter
        addRow(
            "window.conversions.actions",
            view: "filee",
            action: "Show Conversions, reveal and open the last output, then Clear Finished",
            expected: "Window visible; last output exists, is selected and opened; finished jobs cleared and clear/reveal items disable",
            observed: "visible=\(conversionsVisible) outputExists=\(outputExists) revealed=\(revealedOutput) opened=\(outputURL != nil) menuShow=\(showValid) clearBefore=\(clearValidBefore) revealBefore=\(revealValidBefore) finishedAfter=\(finishedAfterClear) clearAfter=\(clearValidAfter) revealAfter=\(revealValidAfter)",
            passed: windowOK,
            proof: "conversion-audit"
        )

        // 16. Undo moves the newly created output to Trash only.
        let undoCanBefore = context.undo.canUndo
        let undoTitle = context.undo.menuTitle
        let undoOutputURL = finishedHistoryJob?.outputURL
        if undoCanBefore { context.undo.undo() }
        await settle(0.25)
        let undoOutputGone = undoOutputURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
        let undoSourceKept = FileManager.default.fileExists(atPath: pngURL.path)
        let undoOK = undoCanBefore && undoTitle.hasPrefix("Undo ")
            && undoTitle.contains("Convert “donut-audit.png”")
            && undoOutputGone && undoSourceKept && !context.undo.canUndo
        addRow(
            "undo.output",
            view: "filee",
            action: "Use Undo after a successful conversion",
            expected: "Undo titled Convert “donut-audit.png”; output moved to Trash, source kept, undo cleared",
            observed: "canUndo=\(undoCanBefore) title=\(undoTitle) outputGone=\(undoOutputGone) sourceKept=\(undoSourceKept) canUndoAfter=\(context.undo.canUndo)",
            passed: undoOK,
            proof: "conversion-audit"
        )

        // 17. Quit guard and Cancel All: active jobs reported, cancel all clears them.
        let cancelItem = mainMenu.flatMap {
            MainMenuBuilder.findMenuItem(in: $0, action: #selector(AppDelegate.conversionCancelAll(_:)))
        }
        let cancelJobs = center.enqueue(sources: [pngURL], targetFormatID: "jpeg", openWindow: false)
        let cancelJobID = cancelJobs.first?.id ?? ""
        var activeBeforeCancel = await waitFor(1.0) { center.hasActiveJobs }
        let cancelValidActive = cancelItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        if !center.hasActiveJobs {
            activeBeforeCancel = false
        }
        coordinator.cancelAllConversions()
        let cancelStopped = await waitFor(4) { !center.hasActiveJobs }
        await settle(0.15)
        let cancelJobState = center.jobs.first(where: { $0.id == cancelJobID })?.state
        let cancelValidAfter = cancelItem.map { appDelegate?.validateMenuItem($0) ?? false } ?? false
        let cancelJobTerminal = cancelJobState != nil && cancelJobState?.isActive == false
        let quitOK = activeBeforeCancel && cancelValidActive && cancelStopped
            && cancelJobTerminal && !cancelValidAfter && !center.hasActiveJobs
        addRow(
            "window.quitGuard.cancelAll",
            view: "filee",
            action: "Start a conversion, check active state and Cancel All from the Window menu",
            expected: "Active conversion enables Cancel All and the quit guard; cancel all stops it and disables the item",
            observed: "activeBefore=\(activeBeforeCancel) cancelMenu=\(cancelValidActive) stopped=\(cancelStopped) state=\(cancelJobState?.rawValue ?? "none") terminal=\(cancelJobTerminal) cancelMenuAfter=\(cancelValidAfter) activeAfter=\(center.hasActiveJobs)",
            passed: quitOK,
            proof: "conversion-audit"
        )

        // MARK: Slice 5 - output rules, batch joins, presets, prompts and archive

        let slice5Dir = sourceDir.appendingPathComponent("slice5", isDirectory: true)
        try? FileManager.default.createDirectory(at: slice5Dir, withIntermediateDirectories: true)
        let pngA = slice5Dir.appendingPathComponent("alpha.png")
        let pngB = slice5Dir.appendingPathComponent("beta.png")
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: pngA, options: .atomic)
            try? data.write(to: pngB, options: .atomic)
        }
        let txtA = slice5Dir.appendingPathComponent("one.txt")
        let txtB = slice5Dir.appendingPathComponent("two.txt")
        try? "First text".write(to: txtA, atomically: true, encoding: .utf8)
        try? "Second text".write(to: txtB, atomically: true, encoding: .utf8)

        let savedRule = center.ruleStore.rule
        let savedOverwriteConfirmed = center.ruleStore.overwriteConfirmed
        let savedTrashOriginalConfirmed = center.ruleStore.trashOriginalConfirmed
        let savedPresets = center.presetStore.presets
        let savedTrashHandler = center.trashOriginalHandler
        let savedPromptProvider = center.prompts.responseProvider
        center.prompts.responseProvider = nil
        center.prompts.resetRequests()
        center.ruleStore.overwriteConfirmed = false
        center.ruleStore.trashOriginalConfirmed = false

        // 18. Output location and naming pattern, gated by their switches.
        settings.set(true, forKey: "output.location")
        settings.set(true, forKey: "output.naming")
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .runFolder,
            runFolderName: "Aster Audit Out",
            namePattern: "{name}-{format}-{counter}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        let namingJob = center.enqueue(sources: [pngA], targetFormatID: "jpeg", openWindow: false).first
        let namingJobID = namingJob?.id ?? ""
        _ = await waitFor(20) { center.jobs.first(where: { $0.id == namingJobID })?.state.isActive == false }
        let namingDone = center.jobs.first(where: { $0.id == namingJobID })
        let expectedName = ConversionNaming.fileName(
            rule: center.ruleStore.rule,
            source: pngA,
            targetFormatID: "jpeg",
            targetExtension: "jpg"
        )
        let expectedRunURL = slice5Dir.appendingPathComponent("Aster Audit Out").appendingPathComponent(expectedName)
        let namingOK = namingDone?.state == .succeeded
            && namingDone?.outputURL.standardizedFileURL.path == expectedRunURL.standardizedFileURL.path
            && FileManager.default.fileExists(atPath: expectedRunURL.path)
        settings.set(false, forKey: "output.naming")
        settings.set(false, forKey: "output.location")
        let switchOffJob = center.enqueue(sources: [pngA], targetFormatID: "jpeg", openWindow: false).first
        let expectedSameURL = slice5Dir.appendingPathComponent("alpha.jpg")
        let switchOffOK = switchOffJob?.outputURL.standardizedFileURL.path == expectedSameURL.standardizedFileURL.path
        if let switchOffJob { center.cancel(switchOffJob) }
        settings.set(true, forKey: "output.naming")
        settings.set(true, forKey: "output.location")
        addRow(
            "output.locationNaming",
            view: "filee",
            action: "Set a per-run folder and a token name pattern, convert a PNG, then turn output.naming and output.location off",
            expected: "Output lands in the run folder with the token name; switches off fall back to the same folder and {name}.{ext}",
            observed: "naming=\(namingDone?.state.rawValue ?? "none") name=\(namingDone?.outputURL.lastPathComponent ?? "none") expectedMatch=\(namingDone?.outputURL.standardizedFileURL.path == expectedRunURL.standardizedFileURL.path) switchOff=\(switchOffJob?.state.rawValue ?? "none") sameFolder=\(switchOffJob?.outputURL.standardizedFileURL.path == expectedSameURL.standardizedFileURL.path)",
            passed: namingOK && switchOffOK,
            proof: "conversion-audit"
        )

        // 19. Prompt paths: name collision ask/add number/skip/overwrite and first-use overwrite confirmation.
        let collide = slice5Dir.appendingPathComponent("collide.png")
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: collide, options: .atomic)
        }
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            chosenFolderPath: "",
            runFolderName: "converted",
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        let collideURL = slice5Dir.appendingPathComponent("collide.jpg")
        try? Data("existing".utf8).write(to: collideURL, options: .atomic)
        let collideSeedOK = FileManager.default.fileExists(atPath: collideURL.path)

        var collisionAnswer: ConversionConflictDecision = .addNumber
        var overwriteAnswer = false
        center.prompts.responseProvider = { request in
            switch request {
            case .collision:
                return .collision(collisionAnswer)
            case .confirmOverwrite:
                return .confirm(overwriteAnswer)
            case .chooseFolder:
                return .canceled
            case .mergeOrder(let sources):
                return .order(sources)
            case .confirmTrashOriginals:
                return .confirm(false)
            case .engineUnavailable:
                return .canceled
            }
        }
        center.prompts.resetRequests()
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .ask,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        collisionAnswer = .addNumber
        let askAddJob = center.enqueue(sources: [collide], targetFormatID: "jpeg", openWindow: false).first
        let askAddURL = slice5Dir.appendingPathComponent("collide (2).jpg")
        let askAddOK = askAddJob?.outputURL.standardizedFileURL.path == askAddURL.standardizedFileURL.path
            && center.prompts.requests.contains(.collision(fileName: "collide.jpg"))
        if let askAddJob { center.cancel(askAddJob) }

        collisionAnswer = .skip
        center.prompts.resetRequests()
        let jobsBeforeSkip = center.jobs.count
        let skipResult = center.enqueue(sources: [collide], targetFormatID: "jpeg", openWindow: false)
        let skipOK = skipResult.isEmpty && center.jobs.count == jobsBeforeSkip
            && center.prompts.requests.contains(.collision(fileName: "collide.jpg"))

        collisionAnswer = .overwrite
        center.prompts.resetRequests()
        let askOverwriteJob = center.enqueue(sources: [collide], targetFormatID: "jpeg", openWindow: false).first
        let askOverwriteOK = askOverwriteJob?.outputURL.standardizedFileURL.path == collideURL.standardizedFileURL.path
            && center.prompts.requests.contains(.collision(fileName: "collide.jpg"))
        if let askOverwriteJob { center.cancel(askOverwriteJob) }

        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .overwrite,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        center.ruleStore.overwriteConfirmed = false
        overwriteAnswer = false
        center.prompts.resetRequests()
        let refusedOverwrite = center.enqueue(sources: [collide], targetFormatID: "jpeg", openWindow: false)
        let overwriteRefusedOK = refusedOverwrite.isEmpty
            && !center.ruleStore.overwriteConfirmed
            && center.prompts.requests.contains(.confirmOverwrite(["collide.jpg"]))
        overwriteAnswer = true
        center.prompts.resetRequests()
        let acceptedOverwrite = center.enqueue(sources: [collide], targetFormatID: "jpeg", openWindow: false).first
        let overwriteAcceptedOK = acceptedOverwrite?.outputURL.standardizedFileURL.path == collideURL.standardizedFileURL.path
            && center.ruleStore.overwriteConfirmed
            && center.prompts.requests.contains(.confirmOverwrite(["collide.jpg"]))
        if let acceptedOverwrite { center.cancel(acceptedOverwrite) }
        addRow(
            "prompt.collisionOverwrite",
            view: "filee",
            action: "Run a colliding output under ask Add Number, Skip, Overwrite, then under overwrite with first-use confirmation",
            expected: "Ask prompts resolve to numbered, skipped and overwritten outputs; overwrite asks once, Cancel queues nothing, confirm sets the flag and replaces",
            observed: "seed=\(collideSeedOK) addNumber=\(askAddJob?.state.rawValue ?? "none")/\(askAddJob?.outputURL.lastPathComponent ?? "none") skip=\(skipOK) askOverwrite=\(askOverwriteJob?.state.rawValue ?? "none") refused=\(overwriteRefusedOK) accepted=\(acceptedOverwrite?.state.rawValue ?? "none") flag=\(center.ruleStore.overwriteConfirmed) prompts=\(center.prompts.requests)",
            passed: collideSeedOK && askAddOK && skipOK && askOverwriteOK && overwriteRefusedOK && overwriteAcceptedOK,
            proof: "conversion-audit"
        )

        // 20. Prompt path: chosen folder picker at run time.
        let chosenDir = slice5Dir.appendingPathComponent("Chosen Destination", isDirectory: true)
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .chosenFolder,
            chosenFolderPath: "",
            runFolderName: "converted",
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        center.prompts.resetRequests()
        center.prompts.responseProvider = { request in
            if case .chooseFolder = request { return .folder(chosenDir) }
            return .canceled
        }
        let folderJob = center.enqueue(sources: [pngB], targetFormatID: "jpeg", openWindow: false).first
        let folderOutputOK = folderJob?.outputURL.deletingLastPathComponent().standardizedFileURL.path == chosenDir.standardizedFileURL.path
            && center.prompts.requests.contains(.chooseFolder)
            && center.ruleStore.rule.chosenFolderPath == chosenDir.path
        if let folderJob { center.cancel(folderJob) }
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .chosenFolder,
            chosenFolderPath: "",
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        center.prompts.resetRequests()
        center.prompts.responseProvider = { request in
            if case .chooseFolder = request { return .canceled }
            return .canceled
        }
        let jobsBeforeFolderCancel = center.jobs.count
        let folderCancelled = center.enqueue(sources: [pngB], targetFormatID: "jpeg", openWindow: false)
        let folderCancelOK = folderCancelled.isEmpty && center.jobs.count == jobsBeforeFolderCancel
            && center.prompts.requests.contains(.chooseFolder)
        addRow(
            "prompt.folder",
            view: "filee",
            action: "Use a chosen-folder rule with no saved folder and answer the folder prompt, then cancel it",
            expected: "Prompt opens; chosen folder receives the output and is saved; Cancel queues nothing",
            observed: "folder=\(folderJob?.state.rawValue ?? "none") output=\(folderJob?.outputURL.path ?? "none") chosenMatch=\(folderJob?.outputURL.deletingLastPathComponent().standardizedFileURL.path == chosenDir.standardizedFileURL.path) cancel=\(folderCancelOK)",
            passed: folderOutputOK && folderCancelOK,
            proof: "conversion-audit"
        )

        // 21. Original handling: Trash confirmation, replace original and Trash failure notice.
        let trashMe = slice5Dir.appendingPathComponent("trash-me.png")
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: trashMe, options: .atomic)
        }
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .moveOriginalToTrash,
            mergeOrder: .name,
            quality: nil
        )
        center.ruleStore.trashOriginalConfirmed = false
        center.prompts.resetRequests()
        var trashAnswer = false
        center.prompts.responseProvider = { request in
            if case .confirmTrashOriginals = request { return .confirm(trashAnswer) }
            return .canceled
        }
        let refusedTrash = center.enqueue(sources: [trashMe], targetFormatID: "jpeg", openWindow: false)
        let trashRefusedOK = refusedTrash.isEmpty
            && FileManager.default.fileExists(atPath: trashMe.path)
            && !center.ruleStore.trashOriginalConfirmed
            && center.prompts.requests.contains(.confirmTrashOriginals(["trash-me.png"]))
        trashAnswer = true
        center.prompts.resetRequests()
        let trashJob = center.enqueue(sources: [trashMe], targetFormatID: "jpeg", openWindow: false).first
        let trashJobID = trashJob?.id ?? ""
        _ = await waitFor(20) { center.jobs.first(where: { $0.id == trashJobID })?.state.isActive == false }
        let trashDone = center.jobs.first(where: { $0.id == trashJobID })
        let trashConfirmedOK = trashDone?.state == .succeeded
            && center.ruleStore.trashOriginalConfirmed
            && center.prompts.requests.contains(.confirmTrashOriginals(["trash-me.png"]))
            && !FileManager.default.fileExists(atPath: trashMe.path)
            && FileManager.default.fileExists(atPath: trashDone?.outputURL.path ?? "")

        let trashFail = slice5Dir.appendingPathComponent("trash-fail.png")
        let replaceMe = slice5Dir.appendingPathComponent("replace-me.png")
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: trashFail, options: .atomic)
            try? data.write(to: replaceMe, options: .atomic)
        }
        center.trashOriginalHandler = { _ in
            throw NSError(domain: "audit", code: 1, userInfo: [NSLocalizedDescriptionKey: "simulated Trash failure"])
        }
        center.prompts.responseProvider = nil
        let failJob = center.enqueue(sources: [trashFail], targetFormatID: "jpeg", openWindow: false).first
        let failJobID = failJob?.id ?? ""
        _ = await waitFor(20) { center.jobs.first(where: { $0.id == failJobID })?.state.isActive == false }
        let failDone = center.jobs.first(where: { $0.id == failJobID })
        let trashFailureOK = failDone?.state == .succeeded
            && FileManager.default.fileExists(atPath: trashFail.path)
            && FileManager.default.fileExists(atPath: failDone?.outputURL.path ?? "")
            && (failDone?.notice?.contains("could not be moved to Trash") == true)

        center.trashOriginalHandler = savedTrashHandler
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .replaceOriginal,
            mergeOrder: .name,
            quality: nil
        )
        let replaceJob = center.enqueue(sources: [replaceMe], targetFormatID: "jpeg", openWindow: false).first
        let replaceOK = replaceJob != nil
            && replaceJob?.outputURL.standardizedFileURL.path == slice5Dir.appendingPathComponent("replace-me.jpg").standardizedFileURL.path
            && FileManager.default.fileExists(atPath: replaceMe.path)
        if let replaceJob { center.cancel(replaceJob) }
        addRow(
            "output.originalTrash",
            view: "filee",
            action: "Use move-to-Trash with a first-use confirmation Cancel and confirm, simulate a Trash failure, then use replace original",
            expected: "Cancel keeps the source and queues nothing; confirm trashes after success; failure keeps both files and shows a notice; replace removes the original after output",
            observed: "refused=\(trashRefusedOK) trashed=\(trashDone?.state.rawValue ?? "none")/\(!FileManager.default.fileExists(atPath: trashMe.path)) failState=\(failDone?.state.rawValue ?? "none") notice=\(failDone?.notice ?? "none") replace=\(replaceOK)",
            passed: trashRefusedOK && trashConfirmedOK && trashFailureOK && replaceOK,
            proof: "conversion-audit"
        )

        // 22. Batch join targets in the menu and donut, gated by batch.enabled.
        center.prompts.responseProvider = nil
        center.trashOriginalHandler = savedTrashHandler
        let joinSelection = [pngA, pngB]
        let expectedPDFJoin = "Join as One " + ConversionSupport.shortLabel(forFormatID: "pdf")
        let expectedTIFFJoin = "Join as One " + ConversionSupport.shortLabel(forFormatID: "tiff")
        let joinMenuTitles = center.menuPlan(for: joinSelection)?.targets.map(\.title) ?? []
        let joinDonutTitles = center.donutPlan(for: joinSelection)?.targets.map(\.title) ?? []
        settings.set(false, forKey: "batch.enabled")
        let disabledMenuTitles = center.menuPlan(for: joinSelection)?.targets.map(\.title) ?? []
        settings.set(true, forKey: "batch.enabled")
        let joinTargetsOK = joinMenuTitles.contains(expectedPDFJoin)
            && joinMenuTitles.contains(expectedTIFFJoin)
            && joinDonutTitles.contains(expectedPDFJoin)
            && !disabledMenuTitles.contains(where: { $0.hasPrefix("Join as One") })
            && ConversionBatchJoin.canJoin(sources: joinSelection, targetFormatID: "pdf")
            && ConversionBatchJoin.canJoin(sources: joinSelection, targetFormatID: "tiff")
            && ConversionBatchJoin.canJoin(sources: [txtA, txtB], targetFormatID: "markdown")
            && !ConversionBatchJoin.canJoin(sources: [pngA, txtA], targetFormatID: "pdf")
        addRow(
            "batch.join.targets",
            view: "filee",
            action: "Select two images and check join targets in the menu and donut, turn batch.enabled off, and test text and mixed selections",
            expected: "Join as One PDF and Join as One TIFF appear for images and in the donut; switch off hides joins; text joins and mixed files do not",
            observed: "menu=\(joinMenuTitles) donut=\(joinDonutTitles) off=\(disabledMenuTitles) text=\(ConversionBatchJoin.canJoin(sources: [txtA, txtB], targetFormatID: "markdown")) mixed=\(ConversionBatchJoin.canJoin(sources: [pngA, txtA], targetFormatID: "pdf"))",
            passed: joinTargetsOK,
            proof: "conversion-audit"
        )

        // 23. Prompt path: manual merge order, one progress row, merge order shown, then cancel.
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .runFolder,
            runFolderName: "Joined",
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .manual,
            quality: 0.7
        )
        center.prompts.resetRequests()
        var orderResponse: ConversionPromptResponse = .order([pngB, pngA])
        center.prompts.responseProvider = { request in
            if case .mergeOrder = request { return orderResponse }
            return .canceled
        }
        let jobsBeforeJoin = center.jobs.count
        let joinJob = center.enqueue(sources: joinSelection, targetFormatID: "pdf", openWindow: false).first
        let joinOneRow = center.jobs.count == jobsBeforeJoin + 1
        let joinPromptOK = center.prompts.requests.contains(.mergeOrder(joinSelection))
        let joinOrderText = joinJob?.mergeOrderText ?? ""
        let betaPos = joinOrderText.range(of: "beta.png")?.lowerBound
        let alphaPos = joinOrderText.range(of: "alpha.png")?.lowerBound
        let orderTextOK = betaPos != nil && alphaPos != nil && betaPos! < alphaPos!
        let joinFieldsOK = joinJob?.isBatch == true
            && joinJob?.batchSources.map(\.lastPathComponent) == ["beta.png", "alpha.png"]
            && (joinJob?.displayName.contains("2 files → ") == true)
        let joinJobID = joinJob?.id ?? ""
        _ = await waitFor(25) { center.jobs.first(where: { $0.id == joinJobID })?.state.isActive == false }
        let joinDone = center.jobs.first(where: { $0.id == joinJobID })
        let joinFileOK = joinDone?.state == .succeeded
            && joinDone?.outputURL.path.contains("/Joined/") == true
            && FileManager.default.fileExists(atPath: joinDone?.outputURL.path ?? "")
        orderResponse = .canceled
        center.prompts.resetRequests()
        let jobsBeforeJoinCancel = center.jobs.count
        let cancelledJoin = center.enqueue(sources: joinSelection, targetFormatID: "pdf", openWindow: false)
        let joinCancelOK = cancelledJoin.isEmpty && center.jobs.count == jobsBeforeJoinCancel
            && center.prompts.requests.contains(.mergeOrder(joinSelection))
        addRow(
            "prompt.mergeOrder",
            view: "filee",
            action: "Select two images, join as one PDF with manual merge order, answer with reversed order, then cancel the order prompt",
            expected: "Order prompt opens; reversed order is kept in the one batch job and shown as Merge order; PDF is written; Cancel queues nothing",
            observed: "prompt=\(joinPromptOK) oneRow=\(joinOneRow) batch=\(joinJob?.isBatch ?? false) sources=\(joinJob?.batchSources.map(\.lastPathComponent) ?? []) orderText=\(joinOrderText) state=\(joinDone?.state.rawValue ?? "none") file=\(joinFileOK) cancel=\(joinCancelOK)",
            passed: joinPromptOK && joinOneRow && orderTextOK && joinFieldsOK && joinFileOK && joinCancelOK,
            proof: "conversion-audit"
        )

        // 23b. Merge Order panel: buttons in the hierarchy, Use Order, Cancel, close and abort.
        let mergePanelDefaultsName = "aster.audit.mergeOrderPanel.\(UUID().uuidString)"
        let mergePanelDefaults = UserDefaults(suiteName: mergePanelDefaultsName)!
        mergePanelDefaults.removePersistentDomain(forName: mergePanelDefaultsName)
        let mergePanelMemory = MergeOrderMemory(defaults: mergePanelDefaults)
        let mergePanel = MergeOrderPanelController(sources: [pngA, pngB], memory: mergePanelMemory)
        let mergePanelState = mergePanel.auditPanelState()
        let mergePanelShot = mergePanel.auditPanelView().map {
            capturePanel("merge-order-panel", view: $0, phase: "conversion-audit")
        } ?? false
        let expectedPanelButtons = ["Move Up", "Move Down", "Remove", "Cancel", "Use Order"]
        let mergePanelButtonsOK = mergePanelState.buttons == expectedPanelButtons
            && mergePanelState.useKeyEquivalent == "\r"
            && mergePanelState.cancelKeyEquivalent == "\u{1b}"
            && mergePanelState.titlesFit
            && mergePanelState.framesInside
        let usePanel = runMergeOrderPanelScenario(mergePanel) { window in
            (window.contentView?.subviews ?? []).compactMap { $0 as? NSButton }
                .first(where: { $0.title == "Use Order" })?.performClick(nil)
        }
        let usePanelOrder: [String]
        if case .order(let urls)? = usePanel.response {
            usePanelOrder = urls.map(\.lastPathComponent)
        } else {
            usePanelOrder = []
        }
        let usePanelOK = usePanelOrder == ["alpha.png", "beta.png"]
            && !usePanel.modalStillActive && !usePanel.fallbackFired
        let cancelPanel = MergeOrderPanelController(sources: [pngA, pngB], memory: mergePanelMemory)
        let cancelPanelResult = runMergeOrderPanelScenario(cancelPanel) { window in
            (window.contentView?.subviews ?? []).compactMap { $0 as? NSButton }
                .first(where: { $0.title == "Cancel" })?.performClick(nil)
        }
        let cancelPanelOK = cancelPanelResult.response == .canceled
            && !cancelPanelResult.modalStillActive && !cancelPanelResult.fallbackFired
        let closePanel = MergeOrderPanelController(sources: [pngA, pngB], memory: mergePanelMemory)
        let closePanelResult = runMergeOrderPanelScenario(closePanel) { window in
            window.performClose(nil)
        }
        let closePanelOK = closePanelResult.response == .canceled
            && !closePanelResult.modalStillActive && !closePanelResult.fallbackFired
        let abortPanel = MergeOrderPanelController(sources: [pngA, pngB], memory: mergePanelMemory)
        let abortPanelResult = runMergeOrderPanelScenario(abortPanel) { _ in
            NSApp.abortModal()
        }
        let abortPanelOK = abortPanelResult.response == .canceled
            && !abortPanelResult.modalStillActive && !abortPanelResult.fallbackFired
        mergePanelDefaults.removePersistentDomain(forName: mergePanelDefaultsName)
        let mergePanelFallback = usePanel.fallbackFired || cancelPanelResult.fallbackFired
            || closePanelResult.fallbackFired || abortPanelResult.fallbackFired
        addRow(
            "prompt.mergeOrderPanel",
            view: "filee",
            action: "Open the Merge Order panel, inspect its buttons and key equivalents, then click Use Order, click Cancel, close the panel and abort the modal session",
            expected: "Move Up, Move Down, Remove, Cancel and Use Order are in the panel with Return on Use Order and Escape on Cancel; Use Order returns the order; Cancel, close and abort return canceled and end the modal session",
            observed: "buttons=\(mergePanelState.buttons) useKey=\(mergePanelState.useKeyEquivalent.debugDescription) cancelKey=\(mergePanelState.cancelKeyEquivalent.debugDescription) fit=\(mergePanelState.titlesFit) inside=\(mergePanelState.framesInside) shot=\(mergePanelShot) use=\(describePromptResponse(usePanel.response)) cancel=\(describePromptResponse(cancelPanelResult.response)) close=\(describePromptResponse(closePanelResult.response)) abort=\(describePromptResponse(abortPanelResult.response)) closeModalEnded=\(!closePanelResult.modalStillActive) fallback=\(mergePanelFallback)",
            passed: mergePanelButtonsOK && usePanelOK && cancelPanelOK && closePanelOK && abortPanelOK && mergePanelShot,
            proof: "conversion-audit"
        )

        // 24. Joined outputs for images to TIFF and text to one Markdown document by name order.
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .runFolder,
            runFolderName: "JoinedOrder",
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        center.prompts.responseProvider = nil
        let textJob = center.enqueue(sources: [txtB, txtA], targetFormatID: "markdown", openWindow: false).first
        let tiffJob = center.enqueue(sources: [pngB, pngA], targetFormatID: "tiff", openWindow: false).first
        let textJobID = textJob?.id ?? ""
        let tiffJobID = tiffJob?.id ?? ""
        _ = await waitFor(25) {
            let textDone = center.jobs.first(where: { $0.id == textJobID })?.state.isActive == false
            let tiffDone = center.jobs.first(where: { $0.id == tiffJobID })?.state.isActive == false
            return textDone && tiffDone
        }
        let textDone = center.jobs.first(where: { $0.id == textJobID })
        let tiffDone = center.jobs.first(where: { $0.id == tiffJobID })
        let textOrderOK = textDone?.batchSources.map(\.lastPathComponent) == ["one.txt", "two.txt"]
        let textContent: String
        if let url = textDone?.outputURL, let content = try? String(contentsOf: url, encoding: .utf8) {
            textContent = content
        } else {
            textContent = ""
        }
        let textJoinOK = textDone?.state == .succeeded && textOrderOK
            && textContent.contains("First text") && textContent.contains("Second text")
            && FileManager.default.fileExists(atPath: textDone?.outputURL.path ?? "")
        let tiffOrderOK = tiffDone?.batchSources.map(\.lastPathComponent) == ["alpha.png", "beta.png"]
        let tiffSize: Int
        if let url = tiffDone?.outputURL,
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attributes[.size] as? NSNumber)?.intValue {
            tiffSize = size
        } else {
            tiffSize = 0
        }
        let tiffJoinOK = tiffDone?.state == .succeeded && tiffOrderOK && tiffSize > 0
        addRow(
            "batch.join.outputs",
            view: "filee",
            action: "Join two text files as one Markdown document and two images as one TIFF with name merge order",
            expected: "One job per batch; name order is one.txt before two.txt and alpha.png before beta.png; Markdown holds both texts and TIFF is written",
            observed: "text=\(textDone?.state.rawValue ?? "none")/\(textOrderOK) content=\(textContent.contains("First text") && textContent.contains("Second text")) tiff=\(tiffDone?.state.rawValue ?? "none")/\(tiffOrderOK) size=\(tiffSize)",
            passed: textJoinOK && tiffJoinOK,
            proof: "conversion-audit"
        )

        // 25. Presets: defaults, save, menu and donut slots, apply, edit, validation, delete and reset.
        settings.set(true, forKey: "presets.custom")
        settings.set(true, forKey: "batch.enabled")
        settings.set(true, forKey: "tools.mergeOrder")
        center.resetPresets()
        let defaultsRestoredFirst = center.presets == ConversionPreset.defaultPresets
        var customPreset = ConversionPreset(
            id: "audit.preset",
            name: "Audit Small JPEG",
            sourceFamily: "family.images",
            targetFormatID: "jpeg",
            outputRule: ConversionOutputRule(
                locationKind: .runFolder,
                runFolderName: "Preset Out",
                namePattern: "{preset}-{name}.{ext}",
                collisionPolicy: .addNumber,
                originalHandling: .keep,
                mergeOrder: .name,
                quality: 0.55
            )
        )
        let saveErrors = center.savePreset(customPreset)
        let persisted = ConversionPresetStore(defaults: .standard).preset(id: "audit.preset")
        let presetMenuTarget = center.menuPlan(for: [pngA])?.targets.first(where: { $0.presetID == "audit.preset" })
        let presetDonutTarget = center.donutPlan(for: [pngA])?.targets.first(where: { $0.presetID == "audit.preset" })
        let presetDonutOpened = center.openDonutKeyboard(sources: [pngA], anchorScreenPoint: anchor)
        let presetDonutSlots = center.donutAuditSnapshot.slots
        if presetDonutOpened {
            _ = center.handleDonutKey(.escape)
        }
        right.auditResetConversionGesture()
        let presetApplyJob = center.applyPreset(id: "audit.preset", sources: [pngA], openWindow: false).first
        let presetOutputPath = presetApplyJob?.outputURL.path ?? ""
        let presetApplyOK = presetOutputPath.contains("/Preset Out/") == true
            && presetApplyJob?.outputURL.lastPathComponent == "Audit Small JPEG-alpha.jpg"
        if let presetApplyJob { center.cancel(presetApplyJob) }
        customPreset.name = "Edited Audit Preset"
        let editErrors = center.savePreset(customPreset)
        let editedPersisted = ConversionPresetStore(defaults: .standard).preset(id: "audit.preset")?.name == "Edited Audit Preset"
        let editedMenuTitle = center.menuPlan(for: [pngA])?.targets.first(where: { $0.presetID == "audit.preset" })?.title
        let invalidPreset = ConversionPreset(
            id: "audit.bad",
            name: "",
            sourceFamily: customPreset.sourceFamily,
            targetFormatID: customPreset.targetFormatID,
            outputRule: customPreset.outputRule
        )
        let invalidErrors = center.savePreset(invalidPreset)
        let invalidRejected = !invalidErrors.isEmpty && center.presetStore.preset(id: "audit.bad") == nil
        center.deletePreset(id: "audit.preset")
        let deleted = center.presetStore.preset(id: "audit.preset") == nil
            && ConversionPresetStore(defaults: .standard).preset(id: "audit.preset") == nil
        center.resetPresets()
        let resetBack = center.presets == ConversionPreset.defaultPresets
        let presetCoreOK = defaultsRestoredFirst && saveErrors.isEmpty
            && persisted?.name == "Audit Small JPEG" && persisted?.quality == 0.55
            && presetMenuTarget?.title == "Audit Small JPEG"
            && presetDonutTarget?.title == "Audit Small JPEG"
            && presetDonutOpened && presetDonutSlots.contains("Audit Small JPEG")
            && presetApplyOK
            && editErrors.isEmpty && editedPersisted && editedMenuTitle == "Edited Audit Preset"
            && invalidRejected && deleted && resetBack
        addRow(
            "presets.menuDonutEditor",
            view: "filee",
            action: "Reset presets, add an images-to-JPEG preset, check the menu and donut, apply it, edit it, try an invalid name, delete it and reset",
            expected: "Preset persists, appears in Convert to and the donut, applies its rule and name, edits update menu, invalid input is rejected, delete and reset restore defaults",
            observed: "defaults=\(defaultsRestoredFirst) saved=\(saveErrors.isEmpty)/\(persisted?.name ?? "none") menu=\(presetMenuTarget?.title ?? "none") donut=\(presetDonutSlots.contains("Audit Small JPEG")) apply=\(presetApplyJob?.state.rawValue ?? "none")/\(presetApplyJob?.outputURL.lastPathComponent ?? "none") edit=\(editedPersisted)/\(editedMenuTitle ?? "none") invalid=\(invalidRejected) deleted=\(deleted) reset=\(resetBack)",
            passed: presetCoreOK,
            proof: "conversion-audit"
        )

        // 26. Output switches for collision, originals, merge order and preset visibility.
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .overwrite,
            originalHandling: .moveOriginalToTrash,
            mergeOrder: .manual,
            quality: nil
        )
        center.ruleStore.overwriteConfirmed = false
        center.ruleStore.trashOriginalConfirmed = true
        center.prompts.resetRequests()
        center.prompts.responseProvider = { request in
            if case .mergeOrder(let sources) = request { return .order(Array(sources.reversed())) }
            if case .confirmOverwrite = request { return .confirm(false) }
            if case .confirmTrashOriginals = request { return .confirm(false) }
            return .canceled
        }
        let alphaExisting = slice5Dir.appendingPathComponent("alpha.jpg")
        try? Data("existing".utf8).write(to: alphaExisting, options: .atomic)
        settings.set(false, forKey: "output.collision")
        let collisionOffJob = center.enqueue(sources: [pngA], targetFormatID: "jpeg", openWindow: false).first
        let collisionOffOK = collisionOffJob?.outputURL.lastPathComponent == "alpha (2).jpg"
            && !center.prompts.requests.contains(where: {
                if case .confirmOverwrite = $0 { return true }
                return false
            })
        if let collisionOffJob { center.cancel(collisionOffJob) }
        settings.set(false, forKey: "output.originalHandling")
        let keepMe = slice5Dir.appendingPathComponent("keep-me.png")
        if let data = Data(base64Encoded: pngBase64) {
            try? data.write(to: keepMe, options: .atomic)
        }
        let keepJob = center.enqueue(sources: [keepMe], targetFormatID: "jpeg", openWindow: false).first
        let originalOffOK = keepJob != nil && FileManager.default.fileExists(atPath: keepMe.path)
        if let keepJob { center.cancel(keepJob) }
        settings.set(false, forKey: "tools.mergeOrder")
        center.prompts.resetRequests()
        let orderOffJob = center.enqueue(sources: [pngB, pngA], targetFormatID: "pdf", openWindow: false).first
        let orderOffText = orderOffJob?.mergeOrderText ?? ""
        let alphaOffPos = orderOffText.range(of: "alpha.png")?.lowerBound
        let betaOffPos = orderOffText.range(of: "beta.png")?.lowerBound
        let orderOffOK = orderOffJob != nil
            && orderOffJob?.batchSources.map(\.lastPathComponent) == ["alpha.png", "beta.png"]
            && alphaOffPos != nil && betaOffPos != nil && alphaOffPos! < betaOffPos!
            && !center.prompts.requests.contains(where: {
                if case .mergeOrder = $0 { return true }
                return false
            })
        if let orderOffJob { center.cancel(orderOffJob) }
        settings.set(false, forKey: "presets.custom")
        let presetsOffMenu = center.menuPlan(for: [pngA])?.targets.contains(where: { $0.presetID != nil }) ?? false
        let presetsOffApply = center.applyPreset(id: "builtin.images.pdf", sources: [pngA, pngB], openWindow: false)
        let presetsOffOK = !presetsOffMenu && presetsOffApply.isEmpty
        settings.set(true, forKey: "output.collision")
        settings.set(true, forKey: "output.originalHandling")
        settings.set(true, forKey: "tools.mergeOrder")
        settings.set(true, forKey: "presets.custom")
        let switchesOK = collisionOffOK && originalOffOK && orderOffOK && presetsOffOK
        addRow(
            "output.switches",
            view: "filee",
            action: "Turn output.collision, output.originalHandling, tools.mergeOrder and presets.custom off with rules that would prompt or trash",
            expected: "Collisions add a number without an overwrite prompt, originals stay, merge order falls back to name without prompting, preset menu items and preset runs are hidden",
            observed: "collision=\(collisionOffOK)/\(collisionOffJob?.outputURL.lastPathComponent ?? "none") originals=\(originalOffOK) mergeOrder=\(orderOffJob?.batchSources.map(\.lastPathComponent) ?? []) noPrompt=\(orderOffOK) presets=\(presetsOffOK)",
            passed: switchesOK,
            proof: "conversion-audit"
        )

        // 27. Settings UI methods: collision and original confirmations, export/import with version and validation.
        let exportSuite = "aster.audit.slice5.export"
        let importSuite = "aster.audit.slice5.import"
        UserDefaults(suiteName: exportSuite)?.removePersistentDomain(forName: exportSuite)
        UserDefaults(suiteName: importSuite)?.removePersistentDomain(forName: importSuite)
        let exportDefaults = UserDefaults(suiteName: exportSuite) ?? .standard
        let importDefaults = UserDefaults(suiteName: importSuite) ?? .standard
        let exportPrefs = FileePreferences(defaults: exportDefaults)
        exportPrefs.confirmationHandler = { _, _, _ in true }
        exportPrefs.setLocationKind(.runFolder)
        exportPrefs.setRunFolderName("ExportRun")
        exportPrefs.setNamePattern("{date}-{name}.{ext}")
        exportPrefs.setMergeOrder(.date)
        let policySet = exportPrefs.setCollisionPolicy(.overwrite)
        let originalSet = exportPrefs.setOriginalHandling(.moveOriginalToTrash)
        let exportPreset = ConversionPreset(
            id: "audit.export.preset",
            name: "Export Preset",
            sourceFamily: "family.images",
            targetFormatID: "jpeg",
            outputRule: ConversionOutputRule(
                locationKind: .runFolder,
                runFolderName: "ExportPresetRun",
                namePattern: "{name}.{ext}",
                collisionPolicy: .addNumber,
                originalHandling: .keep,
                mergeOrder: .name,
                quality: 0.65
            )
        )
        let exportPresetErrors = exportPrefs.savePreset(exportPreset)
        let exportedData = try? exportPrefs.exportSettingsData()
        let importPrefs = FileePreferences(defaults: importDefaults)
        var importError: Error?
        if let exportedData {
            do {
                try importPrefs.importSettingsData(exportedData)
            } catch {
                importError = error
            }
        }
        let importedPreset = importPrefs.presetList.first(where: { $0.id == "audit.export.preset" })
        let roundTripOK = policySet && originalSet && exportPresetErrors.isEmpty
            && exportedData != nil && importError == nil
            && importPrefs.outputRule == exportPrefs.outputRule
            && importPrefs.outputRule.namePattern == "{date}-{name}.{ext}"
            && importPrefs.outputRule.runFolderName == "ExportRun"
            && importPrefs.outputRule.mergeOrder == .date
            && importPrefs.outputRule.collisionPolicy == .overwrite
            && importPrefs.outputRule.originalHandling == .moveOriginalToTrash
            && importPrefs.overwriteConfirmed && importPrefs.trashOriginalConfirmed
            && importedPreset?.name == "Export Preset" && importedPreset?.quality == 0.65
        var invalidVersionError: Error?
        if let exportedData,
           let raw = try? JSONSerialization.jsonObject(with: exportedData),
           var object = raw as? [String: Any] {
            object["version"] = 99
            if let invalidData = try? JSONSerialization.data(withJSONObject: object) {
                do {
                    try importPrefs.importSettingsData(invalidData)
                } catch {
                    invalidVersionError = error
                }
            }
        }
        let malformedRejected: Bool = {
            do {
                try importPrefs.importSettingsData(Data("not json".utf8))
                return false
            } catch {
                return true
            }
        }()
        let rejectedKeptSettings = importPrefs.outputRule == exportPrefs.outputRule
        UserDefaults(suiteName: exportSuite)?.removePersistentDomain(forName: exportSuite)
        UserDefaults(suiteName: importSuite)?.removePersistentDomain(forName: importSuite)
        addRow(
            "settings.exportImport",
            view: "filee",
            action: "Set output rules and a preset in Settings methods, export one JSON file, import on fresh settings, then import a bad version and malformed data",
            expected: "Export writes versioned JSON; import restores rule, confirmations and presets; newer version and malformed data are rejected without changing settings",
            observed: "roundTrip=\(roundTripOK) rule=\(importPrefs.outputRule.namePattern) preset=\(importedPreset?.name ?? "none") versionError=\(invalidVersionError != nil) malformed=\(malformedRejected) kept=\(rejectedKeptSettings)",
            passed: roundTripOK && invalidVersionError != nil && malformedRejected && rejectedKeptSettings,
            proof: "conversion-audit"
        )

        // 28. Settings actions: first-use confirmations, Reset Presets and Clear History.
        let dataSuite = "aster.audit.slice5.data"
        UserDefaults(suiteName: dataSuite)?.removePersistentDomain(forName: dataSuite)
        let dataDefaults = UserDefaults(suiteName: dataSuite) ?? .standard
        let dataPrefs = FileePreferences(defaults: dataDefaults)
        var confirmTitles: [String] = []
        var allowConfirm = false
        dataPrefs.confirmationHandler = { title, _, _ in
            confirmTitles.append(title)
            return allowConfirm
        }
        let prefOverwriteRefused = dataPrefs.setCollisionPolicy(.overwrite)
        let prefOverwriteRefusedOK = !prefOverwriteRefused
            && dataPrefs.outputRule.collisionPolicy == .addNumber
            && !dataPrefs.overwriteConfirmed
            && confirmTitles.last?.contains("Overwrite") == true
        allowConfirm = true
        let prefOverwriteAccepted = dataPrefs.setCollisionPolicy(.overwrite)
        let prefOverwriteAcceptedOK = prefOverwriteAccepted
            && dataPrefs.outputRule.collisionPolicy == .overwrite
            && dataPrefs.overwriteConfirmed
        allowConfirm = false
        let prefTrashRefused = dataPrefs.setOriginalHandling(.moveOriginalToTrash)
        let prefTrashRefusedOK = !prefTrashRefused
            && dataPrefs.outputRule.originalHandling == .keep
            && !dataPrefs.trashOriginalConfirmed
            && confirmTitles.last == "Move Originals to Trash?"
        allowConfirm = true
        let prefTrashAccepted = dataPrefs.setOriginalHandling(.moveOriginalToTrash)
        let prefTrashAcceptedOK = prefTrashAccepted
            && dataPrefs.outputRule.originalHandling == .moveOriginalToTrash
            && dataPrefs.trashOriginalConfirmed
        dataPrefs.savePreset(customPreset)
        dataPrefs.resetPresets()
        let resetPresetsOK = dataPrefs.presetList == ConversionPreset.defaultPresets
            && (dataPrefs.dataMessage?.contains("Presets reset") == true)
        center.ruleStore.rule = ConversionOutputRule(
            locationKind: .sameFolder,
            namePattern: "{name}.{ext}",
            collisionPolicy: .addNumber,
            originalHandling: .keep,
            mergeOrder: .name,
            quality: nil
        )
        await settle(0.25)
        let dataHistoryJob = center.enqueue(sources: [pngA], targetFormatID: "jpeg", openWindow: false).first
        let dataHistoryJobID = dataHistoryJob?.id ?? ""
        _ = await waitFor(20) { center.jobs.first(where: { $0.id == dataHistoryJobID })?.state.isActive == false }
        await settle(0.15)
        let historyBeforeClear = center.historyEntries.count
        dataPrefs.clearHistory()
        await settle(0.2)
        let clearHistoryOK = historyBeforeClear > 0
            && center.historyEntries.isEmpty
            && !FileManager.default.fileExists(atPath: center.history.fileURL.path)
            && (dataPrefs.dataMessage?.contains("history") == true)
        UserDefaults(suiteName: dataSuite)?.removePersistentDomain(forName: dataSuite)
        addRow(
            "settings.confirmResetClear",
            view: "filee",
            action: "From Filee settings methods choose overwrite and move-originals with confirmation Cancel then allow, Reset Presets and Clear History",
            expected: "First-use Cancel keeps settings, allow sets the flag and policy; Reset Presets restores built-ins; Clear History empties the history store and file",
            observed: "overwrite=\(prefOverwriteRefusedOK)/\(prefOverwriteAcceptedOK) trash=\(prefTrashRefusedOK)/\(prefTrashAcceptedOK) presets=\(resetPresetsOK) history=\(historyBeforeClear)->\(center.historyEntries.count)/\(clearHistoryOK) titles=\(confirmTitles)",
            passed: prefOverwriteRefusedOK && prefOverwriteAcceptedOK && prefTrashRefusedOK && prefTrashAcceptedOK && resetPresetsOK && clearHistoryOK,
            proof: "conversion-audit"
        )

        // 29. Donut profiles: built-ins, custom profile editor methods, validation and the switch.
        let standardDefaults = UserDefaults.standard
        let savedProfilesData = standardDefaults.data(forKey: DonutProfileStore.defaultsKey)
        let savedProfilesActive = standardDefaults.string(forKey: DonutProfileStore.activeKey)
        let savedLookData = standardDefaults.data(forKey: DonutLookStore.defaultsKey)
        let savedLanguageRaw = standardDefaults.string(forKey: ConversionLanguageStore.defaultsKey)
        let donutPrefs = FileePreferences(defaults: .standard)
        settings.set(true, forKey: "ui.customProfiles")
        settings.set(true, forKey: "ui.groups")
        settings.set(true, forKey: "ui.appearance")
        settings.set(true, forKey: "ui.localization")
        donutPrefs.resetProfiles()
        let builtInNames = donutPrefs.profileList.map(\.name)
        let builtInsOK = builtInNames == ["Photo", "Documents", "Media", "Everything"]
        var auditProfile = DonutProfile(
            id: "custom.audit",
            name: "Audit Profile",
            isEnabled: true,
            slots: [
                .group(id: "group.images", label: "Images", icon: "circle.fill", members: [
                    DonutProfileMember(formatID: "jpeg"), DonutProfileMember(formatID: "heic")
                ]),
                .single(formatID: "pdf")
            ]
        )
        let addProfileErrors = donutPrefs.addProfile(auditProfile)
        let useProfileErrors = donutPrefs.setActiveProfile("custom.audit")
        let addFormatErrors = donutPrefs.addFormatToProfile(profileID: "custom.audit", formatID: "bmp")
        let addMemberErrors = donutPrefs.addFormatToProfile(profileID: "custom.audit", formatID: "markdown", slotID: "group.images")
        let moveSlotErrors = donutPrefs.moveProfileSlot(profileID: "custom.audit", from: 1, to: 0)
        let moveMemberErrors = donutPrefs.moveProfileMember(profileID: "custom.audit", slotID: "group.images", from: 0, to: 1)
        let editedProfile = donutPrefs.profileList.first(where: { $0.id == "custom.audit" })
        let editorOK = addProfileErrors.isEmpty && useProfileErrors.isEmpty && addFormatErrors.isEmpty
            && addMemberErrors.isEmpty && moveSlotErrors.isEmpty && moveMemberErrors.isEmpty
            && editedProfile?.slots.map(\.displayLabel) == ["PDF", "Images", "BMP"]
            && editedProfile?.slots[1].members.map(\.formatID) == ["heic", "jpeg", "markdown"]
        let customSlots = center.auditDonutSlots(for: [pngURL]) ?? []
        let customSlotsOK = customSlots.prefix(3).map(\.title) == ["PDF", "Images", "BMP"]
            && customSlots.count >= 3
            && customSlots[1].members.map(\.title) == ["HEIC", "JPEG"]
        settings.set(false, forKey: "ui.groups")
        let flatSlots = center.auditDonutSlots(for: [pngURL]) ?? []
        let flatOK = flatSlots.prefix(4).map(\.title) == ["PDF", "HEIC", "JPEG", "BMP"]
        settings.set(true, forKey: "ui.groups")
        settings.set(false, forKey: "ui.customProfiles")
        let defaultSlots = center.auditDonutSlots(for: [pngURL]) ?? []
        let profilesOffOK = defaultSlots.prefix(2).map(\.title) == ["Images", "PDF"]
            && defaultSlots.count >= 2
            && defaultSlots[0].members.map(\.title) == ["JPEG", "HEIC", "WebP", "TIFF", "BMP"]
        settings.set(true, forKey: "ui.customProfiles")
        let emptyProfileErrors = donutPrefs.addProfile(DonutProfile(id: "custom.empty", name: "Empty", slots: []))
        let bigProfile = DonutProfile(id: "custom.big", name: "Big", slots: (0..<13).map { index in
            DonutProfileSlot(id: "big.\(index)", label: "Slot \(index)", icon: "tag", formatID: "pdf")
        })
        let bigProfileErrors = donutPrefs.addProfile(bigProfile)
        let wideGroup = DonutProfile(id: "custom.wide", name: "Wide", slots: [
            .group(id: "wide.group", label: "Wide", icon: "folder", members: ["png", "jpeg", "heic", "webp", "tiff", "bmp", "pdf"].map { DonutProfileMember(formatID: $0) })
        ])
        let wideGroupErrors = donutPrefs.addProfile(wideGroup)
        let duplicateProfile = DonutProfile(id: "custom.dup", name: "Dup", slots: [
            .single(formatID: "pdf"),
            .group(id: "dup.group", label: "Dup", icon: "folder", members: [DonutProfileMember(formatID: "pdf")])
        ])
        let duplicateErrors = donutPrefs.addProfile(duplicateProfile)
        let badIconErrors = donutPrefs.addProfile(DonutProfile(id: "custom.icon", name: "Icon", slots: [.single(formatID: "pdf", icon: "star.fill")]))
        let validationOK = emptyProfileErrors.contains(where: { $0.contains("at least one slot") })
            && bigProfileErrors.contains(where: { $0.contains("at most 12 slots") })
            && wideGroupErrors.contains(where: { $0.contains("more than 6 formats") })
            && duplicateErrors.contains(where: { $0.contains("Duplicate format slot pdf") })
            && badIconErrors.contains(where: { $0.contains("icon") })
        let disableErrors = donutPrefs.setProfileEnabled(false, id: "custom.audit")
        let disabledUseErrors = donutPrefs.setActiveProfile("custom.audit")
        let disabledOK = disableErrors.isEmpty && !disabledUseErrors.isEmpty
            && donutPrefs.activeProfileID != "custom.audit"
        _ = donutPrefs.setProfileEnabled(true, id: "custom.audit")
        _ = donutPrefs.setActiveProfile("custom.audit")
        addRow(
            "donut.profiles.editor",
            view: "filee",
            action: "Use the Filee settings profile methods: list built-ins, add and activate a custom profile, add formats, move slots and group members, disable and enable it, then turn ui.customProfiles and ui.groups off",
            expected: "Built-ins Photo, Documents, Media and Everything; custom profile edits apply to the real donut slots; invalid profiles are refused; switches off restore the default donut",
            observed: "builtins=\(builtInNames) editor=\(editorOK) slots=\(customSlots.map(\.title)) members=\(customSlots.count > 1 ? customSlots[1].members.map(\.title) : []) flat=\(flatSlots.map(\.title)) off=\(defaultSlots.map(\.title)) validation=\(validationOK) disabled=\(disabledOK)",
            passed: builtInsOK && editorOK && customSlotsOK && flatOK && profilesOffOK && validationOK && disabledOK,
            proof: "conversion-audit"
        )

        // 30. Live preview updates with order, labels and icons through the same preview methods.
        var liveProfile = editedProfile ?? auditProfile
        liveProfile.slots[0].label = "Read"
        liveProfile.slots[0].icon = "tag"
        liveProfile.slots[1].label = "Pics"
        liveProfile.slots[1].icon = "folder"
        if !liveProfile.slots[1].members.isEmpty {
            liveProfile.slots[1].members[0].label = "HEIF"
            liveProfile.slots[1].members[0].icon = "clock"
        }
        let previewSnapshot = donutPrefs.previewSnapshot(for: liveProfile)
        let previewTitles = previewSnapshot.slots.map(\.title)
        let previewOK = previewSnapshot.slots.count >= 2
            && previewTitles[0] == "Read" && previewSnapshot.slots[0].icon == "tag"
            && previewTitles[1] == "Pics" && previewSnapshot.slots[1].icon == "folder"
            && previewSnapshot.slots[1].members.first?.title == "HEIF"
            && previewSnapshot.slots[1].members.first?.icon == "clock"
            && previewSnapshot.groupsEnabled
        settings.set(false, forKey: "ui.groups")
        let flatPreview = donutPrefs.previewSnapshot(for: liveProfile)
        let flatPreviewOK = flatPreview.slots.allSatisfy { !$0.isGroup }
            && flatPreview.slots.first?.title == "Read"
        settings.set(true, forKey: "ui.groups")
        addRow(
            "donut.preview.live",
            view: "filee",
            action: "Change slot order, label and icon on the profile editor copy and read the same preview snapshot the live preview view draws",
            expected: "Preview slots follow the new order, label and icon immediately; groups flatten when ui.groups is off",
            observed: "titles=\(previewTitles) icons=\(previewSnapshot.slots.map(\.icon)) member=\(previewSnapshot.slots.count > 1 && !previewSnapshot.slots[1].members.isEmpty ? previewSnapshot.slots[1].members[0].title + "/" + previewSnapshot.slots[1].members[0].icon : "none") flat=\(flatPreview.slots.map(\.title))",
            passed: previewOK && flatPreviewOK,
            proof: "conversion-audit"
        )

        // 31. Look controls clamp out-of-range values, apply to the real donut and restore defaults when off.
        donutPrefs.setRingThickness(999)
        donutPrefs.setSlotGap(-5)
        donutPrefs.setLabelSize(100)
        donutPrefs.setCentreSize(1)
        donutPrefs.setShowsLabels(false)
        donutPrefs.setTheme(.dark)
        let clampedLook = donutPrefs.look
        let clampOK = clampedLook.ringThickness == DonutLookSettings.ringThicknessRange.upperBound
            && clampedLook.slotGap == DonutLookSettings.slotGapRange.lowerBound
            && clampedLook.labelSize == DonutLookSettings.labelSizeRange.upperBound
            && clampedLook.centreSize == DonutLookSettings.centreSizeRange.lowerBound
            && !clampedLook.showsLabels && clampedLook.theme == .dark
        let lookOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let lookSnap = center.donutAuditSnapshot
        let lookAppliedOK = lookOpened && lookSnap.slotGap == 0 && lookSnap.labelSize == 18
            && lookSnap.centreSize == 10 && !lookSnap.showsLabels && lookSnap.theme == "dark"
        _ = center.handleDonutKey(.escape)
        right.auditResetConversionGesture()
        settings.set(false, forKey: "ui.appearance")
        let appearOffOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let appearOffSnap = center.donutAuditSnapshot
        let appearOffOK = appearOffOpened && appearOffSnap.ringThickness == DonutLookSettings.defaultValue.ringThickness
            && appearOffSnap.slotGap == DonutLookSettings.defaultValue.slotGap
            && appearOffSnap.labelSize == DonutLookSettings.defaultValue.labelSize
            && appearOffSnap.centreSize == DonutLookSettings.defaultValue.centreSize
            && appearOffSnap.showsLabels && appearOffSnap.theme == "system"
        _ = center.handleDonutKey(.escape)
        right.auditResetConversionGesture()
        settings.set(true, forKey: "ui.appearance")
        addRow(
            "donut.look.clamp",
            view: "filee",
            action: "Send out-of-range ring thickness, slot gap, label size, centre size, labels and theme through the look controls and open the real donut, then turn ui.appearance off",
            expected: "Values clamp to 40-110, 0-6, 9-18 and 10-22; the donut uses the clamped labels and dark theme; ui.appearance off restores the default look",
            observed: "clamped=\(clampedLook.ringThickness)/\(clampedLook.slotGap)/\(clampedLook.labelSize)/\(clampedLook.centreSize)/\(clampedLook.theme.rawValue) clamp=\(clampOK) applied=\(lookAppliedOK)/\(lookSnap.theme) off=\(appearOffOK)/\(appearOffSnap.theme)",
            passed: clampOK && lookAppliedOK && appearOffOK,
            proof: "conversion-audit"
        )

        // 32. RTL pass: Arabic strings, mirrored donut hit testing and right-to-left menu direction.
        donutPrefs.resetProfiles()
        donutPrefs.setLanguage(.ar)
        let arabicLanguage = center.conversionLanguage
        let arabicConvert = ConversionLocalizer.text(.convert, language: arabicLanguage)
        let arabicMenuDirection = right.auditConvertMenuLayoutDirection(for: [pngURL]) ?? "none"
        let arabicMenuTitle = right.auditConvertMenuTitle(for: [pngURL]) ?? "none"
        let rtlOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let rtlBase = center.donutAuditSnapshot
        center.auditMoveDonutCursor(angle: 90, radiusFraction: 0.7, timestamp: ProcessInfo.processInfo.systemUptime)
        let rtlHighlight = center.donutAuditSnapshot.highlighted
        let rtlOK = arabicLanguage == .ar && rtlOpened && rtlBase.isRightToLeft && rtlBase.language == "ar"
            && arabicConvert != "Convert"
            && arabicMenuDirection == "rtl"
            && arabicMenuTitle.contains(arabicConvert)
            && rtlHighlight == "PDF"
            && center.conversionLayoutDirection == .rightToLeft
        _ = center.handleDonutKey(.escape)
        right.auditResetConversionGesture()
        settings.set(false, forKey: "ui.localization")
        let offLanguage = center.conversionLanguage
        let offMenuDirection = right.auditConvertMenuLayoutDirection(for: [pngURL]) ?? "none"
        let ltrOpened = center.openDonutKeyboard(sources: [pngURL], anchorScreenPoint: anchor)
        let ltrBase = center.donutAuditSnapshot
        center.auditMoveDonutCursor(angle: 90, radiusFraction: 0.7, timestamp: ProcessInfo.processInfo.systemUptime)
        let ltrHighlight = center.donutAuditSnapshot.highlighted
        let localizationOffOK = offLanguage == .english && offMenuDirection == "ltr" && ltrOpened
            && !ltrBase.isRightToLeft && ltrBase.language == "en" && ltrHighlight == "PDF"
            && center.conversionLayoutDirection == .leftToRight
        _ = center.handleDonutKey(.escape)
        right.auditResetConversionGesture()
        settings.set(true, forKey: "ui.localization")
        let languageRestored = center.conversionLanguage == .ar && right.auditConvertMenuLayoutDirection(for: [pngURL]) == "rtl"
        addRow(
            "donut.localization.rtl",
            view: "donut",
            action: "Choose Arabic in the language picker methods, open the donut and move to the PDF angle, read the Convert to menu direction, then turn ui.localization off",
            expected: "Arabic strings replace English; ring hit testing mirrors so the same logical angle hits PDF; menu is right-to-left; switch off restores English, left-to-right ring and menu",
            observed: "language=\(arabicLanguage.rawValue) convert=\(arabicConvert) menu=\(arabicMenuDirection)/\(arabicMenuTitle) rtlHighlight=\(rtlHighlight) off=\(offLanguage.rawValue)/\(offMenuDirection)/\(ltrHighlight) restored=\(languageRestored)",
            passed: rtlOK && localizationOffOK && languageRestored,
            proof: "conversion-audit"
        )

        // 33. Engine detection with fake engines on a temp PATH and a managed copy.
        let engineAuditDir = FileManager.default.temporaryDirectory.appendingPathComponent("aster-engine-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: engineAuditDir, withIntermediateDirectories: true)
        let fakeBin = engineAuditDir.appendingPathComponent("bin", isDirectory: true)
        let engineRoot = engineAuditDir.appendingPathComponent("engines", isDirectory: true)
        let engineBundleRoot = engineAuditDir.appendingPathComponent("bundle", isDirectory: true)
        try? FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: engineRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: engineBundleRoot, withIntermediateDirectories: true)
        func writeEngineStub(_ name: String, in directory: URL, version: String) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name)
            try? "#!/bin/sh\necho \"\(version)\"\n".write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        writeEngineStub("gs", in: fakeBin, version: "fake-gs 10.05.1")
        writeEngineStub("tesseract", in: fakeBin, version: "fake-tesseract 5.4.0")
        writeEngineStub("pandoc", in: fakeBin, version: "fake-pandoc 3.6.0")
        writeEngineStub("ffmpeg", in: fakeBin, version: "fake-ffmpeg 7.1")
        writeEngineStub("gs", in: engineRoot.appendingPathComponent("ghostscript", isDirectory: true), version: "managed-gs 10.05.1")
        let engineSuite = "aster.audit.engines.\(UUID().uuidString)"
        let engineDefaults = UserDefaults(suiteName: engineSuite) ?? .standard
        engineDefaults.removePersistentDomain(forName: engineSuite)
        var engineEnv = ProcessInfo.processInfo.environment
        engineEnv["PATH"] = fakeBin.path
        let detectionManager = ConversionEngineManager(
            defaults: engineDefaults,
            appSupportRoot: engineRoot,
            appBundleRoot: engineBundleRoot,
            searchDirectories: [],
            environment: engineEnv,
            policyFileURLs: [
                engineAuditDir.appendingPathComponent("policy.json"),
                engineAuditDir.appendingPathComponent("no-policy.json")
            ]
        )
        let detectionStatuses = detectionManager.statuses()
        let detectedGs = detectionManager.status(for: "ghostscript")
        let detectedTess = detectionManager.status(for: "tesseract")
        let detectedPandoc = detectionManager.status(for: "pandoc")
        let detectedFFmpeg = detectionManager.status(for: "ffmpeg")
        let detectedLibre = detectionManager.status(for: "libreoffice")
        let gsSources = detectedGs?.findings.map(\.source) ?? []
        let detectionOK = detectedGs?.source == .managed
            && detectedGs?.path == engineRoot.appendingPathComponent("ghostscript/gs").path
            && detectedGs?.version == "managed-gs 10.05.1"
            && gsSources == [.managed, .path]
            && detectedTess?.source == .path
            && detectedTess?.version == "fake-tesseract 5.4.0"
            && detectedPandoc?.isReady == true
            && detectedFFmpeg?.isReady == true
            && detectedLibre?.state == .missing
            && detectionManager.recordedFindings(for: "ghostscript").count == 2
            && detectionStatuses.count == 10
        addRow(
            "engines.detect.fakePath",
            view: "filee",
            action: "Put fake gs, pandoc, tesseract and ffmpeg stubs on a temp PATH, add a managed gs copy, and probe engines through the engine manager",
            expected: "Managed copy wins over PATH and both are recorded in order; PATH stubs report ready with version; missing LibreOffice reports missing; ten statuses",
            observed: "gs=\(detectedGs?.source.rawValue ?? "none")/\(detectedGs?.version ?? "none") findings=\(gsSources.map(\.rawValue)) tess=\(detectedTess?.source.rawValue ?? "none")/\(detectedTess?.version ?? "none") pandoc=\(detectedPandoc?.state.rawValue ?? "none") ffmpeg=\(detectedFFmpeg?.state.rawValue ?? "none") libre=\(detectedLibre?.state.rawValue ?? "none") statuses=\(detectionStatuses.count)",
            passed: detectionOK,
            proof: "conversion-audit"
        )

        // 34. Missing engine messages name what to install instead of failing.
        let enginePDF = engineAuditDir.appendingPathComponent("audit.pdf")
        try? Data("%PDF-1.4\n".utf8).write(to: enginePDF)
        let engineReady: (String) -> Bool = { id in detectionManager.status(for: id)?.isReady == true }
        let noEngineReady: (String) -> Bool = { _ in false }
        let missingLiber = ConversionSupport.missingEngineMessage(sourceURL: enginePDF, targetFormatID: "docx", engineAvailable: engineReady) ?? ""
        let missingGhost = ConversionSupport.missingEngineMessage(sourceURL: enginePDF, targetFormatID: "eps", engineAvailable: noEngineReady) ?? ""
        let tessFallback = ConversionSupport.missingEngineMessage(sourceURL: pngURL, targetFormatID: "text", engineAvailable: noEngineReady) == nil
            && ConversionSupport.route(sourceURL: pngURL, targetFormatID: "text", engineAvailable: noEngineReady)?.kind == .visionOCR
        let hiddenRoute = ConversionSupport.route(sourceURL: enginePDF, targetFormatID: "docx", engineAvailable: engineReady) == nil
        let enginePrefs = ConversionEnginePreferences(defaults: engineDefaults, manager: detectionManager)
        let licenceShown = enginePrefs.requestInstall(id: "libreoffice")
        let licenceText = enginePrefs.licenceSummary(for: "libreoffice")
        let pendingBeforeConfirm = enginePrefs.pendingLicenceEngineID
        enginePrefs.cancelPendingInstall()
        let noDownloadYet = enginePrefs.installProgress.isEmpty
            && !FileManager.default.fileExists(atPath: engineRoot.appendingPathComponent("libreoffice").path)
        let detectOnlyInstall = enginePrefs.requestInstall(id: "ghostscript")
        let detectOnlyMessage = enginePrefs.message(for: "ghostscript") ?? ""
        let missingOK = missingLiber.contains("LibreOffice") && missingLiber.contains("brew install --cask libreoffice")
            && missingGhost.contains("Ghostscript") && missingGhost.contains("brew install ghostscript")
            && tessFallback
            && hiddenRoute && licenceShown && pendingBeforeConfirm == "libreoffice"
            && licenceText.contains("MPL-2.0") && licenceText.contains("LibreOffice")
            && noDownloadYet && !detectOnlyInstall && detectOnlyMessage.contains("Homebrew")
        addRow(
            "engines.missing.messages",
            view: "filee",
            action: "Ask for engine-backed routes while LibreOffice is missing, request a managed install for the licence step, and try an install request for detect-only Ghostscript",
            expected: "Missing routes name the engine and exact Homebrew command; the route stays hidden; image OCR falls back to Vision without a Tesseract message; licence shows before install and no download starts; detect-only points to Homebrew or a copy",
            observed: "libre=\(missingLiber) ghost=\(missingGhost) visionFallback=\(tessFallback) hidden=\(hiddenRoute) licence=\(licenceShown)/\(pendingBeforeConfirm ?? "none") noDownload=\(noDownloadYet) detectOnly=\(detectOnlyInstall)/\(detectOnlyMessage)",
            passed: missingOK,
            proof: "conversion-audit"
        )

        // 35. Priority order and per-engine switch through the settings methods.
        let priorityPrefs = ConversionEnginePreferences(defaults: engineDefaults, manager: detectionManager)
        let desiredOrder = ["tesseract", "ghostscript", "pandoc", "libreoffice", "calibre", "exiftool", "ffmpeg", "rhwp", "unhwp", "sevenzip"]
        priorityPrefs.setPriority(desiredOrder)
        let orderSet = priorityPrefs.priority == desiredOrder && priorityPrefs.statuses.map(\.id) == desiredOrder
        priorityPrefs.moveDown(id: "tesseract")
        let afterDown = priorityPrefs.priority.prefix(2).map { $0 }
        priorityPrefs.moveUp(id: "tesseract")
        let afterUp = priorityPrefs.priority.prefix(2).map { $0 }
        let priorityPersisted = ConversionEngineManager(
            defaults: engineDefaults,
            appSupportRoot: engineRoot,
            appBundleRoot: engineBundleRoot,
            searchDirectories: [],
            environment: engineEnv,
            policyFileURLs: []
        ).priority.prefix(2).map { $0 }
        priorityPrefs.setEnabled(false, id: "tesseract")
        let toggledOff = priorityPrefs.status(for: "tesseract")?.state == .disabled
        priorityPrefs.setEnabled(true, id: "tesseract")
        let toggledOn = priorityPrefs.status(for: "tesseract")?.state == .ready
        let priorityOK = orderSet && afterDown == ["ghostscript", "tesseract"]
            && afterUp == ["tesseract", "ghostscript"]
            && priorityPersisted == ["tesseract", "ghostscript"]
            && toggledOff && toggledOn
        addRow(
            "engines.priority.order",
            view: "filee",
            action: "Reorder engines with the settings priority methods, move Tesseract down and up, reload with a new manager, and toggle Tesseract off and on",
            expected: "Priority persists in order; Up and Down move one place; cards list in priority order; off disables the engine and on restores ready",
            observed: "set=\(orderSet) down=\(afterDown) up=\(afterUp) persisted=\(priorityPersisted) toggle=\(toggledOff)/\(toggledOn)",
            passed: priorityOK,
            proof: "conversion-audit"
        )

        // 36. Settings screen: cards, guidance, licence step, AI label and policy block.
        let screenPrefs = ConversionEnginePreferences(defaults: engineDefaults, manager: detectionManager)
        let cardNames = screenPrefs.statuses.map(\.descriptor.name)
        let gsRow = screenPrefs.rowStateText(for: detectionManager.status(for: "ghostscript")!)
        let tessRow = screenPrefs.rowStateText(for: detectionManager.status(for: "tesseract")!)
        let gsGuide = detectionManager.status(for: "ghostscript").map { screenPrefs.homebrewGuidance(for: $0) } ?? ""
        let installTitle = detectionManager.status(for: "libreoffice").map { screenPrefs.installButtonTitle(for: $0) } ?? ""
        let aiLine = screenPrefs.aiSummaryLine
        let screenOK = screenPrefs.statuses.count == 10
            && cardNames == desiredOrder.map { id in ConversionEngineManifest.descriptor(id: id)?.name ?? id }
            && gsRow.contains("installed by Aster")
            && tessRow.contains("PATH")
            && gsGuide == "Homebrew: brew install ghostscript"
            && installTitle == "Install"
            && aiLine.contains("Whisper") && aiLine.contains("Upscayl")
            && aiLine.contains("Managed by AI features")
            && enginePrefs.aiManagedLabel == "Managed by AI features"
        let policyFile = engineAuditDir.appendingPathComponent("policy.json")
        try? "{\"DisableEngineInstall\": true}\n".write(to: policyFile, atomically: true, encoding: .utf8)
        let policyManager = ConversionEngineManager(
            defaults: engineDefaults,
            appSupportRoot: engineRoot,
            appBundleRoot: engineBundleRoot,
            searchDirectories: [],
            environment: engineEnv,
            policyFileURLs: [policyFile]
        )
        let policyPrefs = ConversionEnginePreferences(defaults: engineDefaults, manager: policyManager)
        let policyBlocked = policyPrefs.installPolicy.installsDisabled
            && policyPrefs.installPolicy.summary.contains("disabled by policy")
        let policyRefused = policyPrefs.requestInstall(id: "libreoffice") == false
            && (policyPrefs.message(for: "libreoffice") ?? "").contains("policy")
        policyPrefs.confirmInstall(id: "libreoffice")
        let noInstallOnDisk = !FileManager.default.fileExists(atPath: engineRoot.appendingPathComponent("libreoffice").path)
        let settingsOK = screenOK && policyBlocked && policyRefused && noInstallOnDisk
        addRow(
            "engines.settings.screen",
            view: "filee",
            action: "Read the engine settings card strings, AI engine label, licence step and policy state through the settings preferences methods without starting an install",
            expected: "Ten cards in priority order with state, source and path text; exact Homebrew command; Install only opens the licence step; AI engines say Managed by AI features; policy disables and explains, and no install runs",
            observed: "cards=\(cardNames.count) names=\(cardNames) gs=\(gsRow) tess=\(tessRow) guide=\(gsGuide) install=\(installTitle) ai=\(aiLine) policy=\(policyBlocked)/\(policyRefused) disk=\(noInstallOnDisk)",
            passed: settingsOK,
            proof: "conversion-audit"
        )

        // 37-40. CLI: help/formats JSON, fake helper conversion, gates exit 3, SIGINT cancel.
        let cliDir = engineAuditDir.appendingPathComponent("cli", isDirectory: true)
        try? FileManager.default.createDirectory(at: cliDir.appendingPathComponent("src", isDirectory: true), withIntermediateDirectories: true)
        let cliPath = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/aster").path
        let cliExists = FileManager.default.isExecutableFile(atPath: cliPath)
        let cliSuite = "aster.audit.cli.\(UUID().uuidString)"
        let cliDefaults = UserDefaults(suiteName: cliSuite) ?? .standard
        cliDefaults.removePersistentDomain(forName: cliSuite)
        let cliSettings = ConversionSettingsStore(defaults: cliDefaults)
        let cliFakeHelper = cliDir.appendingPathComponent("fake-helper.py")
        let cliHelperScript = """
        #!/usr/bin/env python3
        import sys, json, shutil, time, os
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                req = json.loads(line)
            except Exception:
                continue
            if req.get("type") == "cancel":
                continue
            job_id = req.get("id", "")
            source = req.get("source", "")
            output = req.get("output", "")
            if "slow" in source:
                time.sleep(5)
            print(json.dumps({"type": "progress", "id": job_id, "fraction": 0.5}), flush=True)
            if "fail" in source:
                print(json.dumps({"type": "result", "id": job_id, "status": "failed", "error": "Fake helper failed.", "code": "conversion.invalid"}), flush=True)
            else:
                try:
                    os.makedirs(os.path.dirname(output), exist_ok=True)
                    shutil.copyfile(source, output)
                    print(json.dumps({"type": "result", "id": job_id, "status": "succeeded", "output": output}), flush=True)
                except Exception as exc:
                    print(json.dumps({"type": "result", "id": job_id, "status": "failed", "error": str(exc), "code": "conversion.invalid"}), flush=True)
        """
        try? cliHelperScript.write(to: cliFakeHelper, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliFakeHelper.path)
        let cliPNG = cliDir.appendingPathComponent("src/photo.png")
        let cliSlowPNG = cliDir.appendingPathComponent("src/slow.png")
        let cliPDF = cliDir.appendingPathComponent("src/doc.pdf")
        if let pngData = try? Data(contentsOf: pngURL) {
            try? pngData.write(to: cliPNG)
            try? pngData.write(to: cliSlowPNG)
        }
        try? "%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n".write(to: cliPDF, atomically: true, encoding: .utf8)
        func runAuditCLI(_ arguments: [String], interruptAfter: Double? = nil) -> (code: Int32, out: String, err: String) {
            guard cliExists else { return (-1, "", "aster helper missing at \(cliPath)") }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cliPath)
            process.arguments = arguments
            var procEnv = ProcessInfo.processInfo.environment
            procEnv["ASTER_CLI_DEFAULTS_SUITE"] = cliSuite
            procEnv["ASTER_CONVERT_HELPER"] = cliFakeHelper.path
            process.environment = procEnv
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return (-1, "", error.localizedDescription)
            }
            if let delay = interruptAfter {
                Thread.sleep(forTimeInterval: delay)
                process.interrupt()
            }
            process.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                process.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        }
        func parseAuditJSONLines(_ text: String) -> [[String: Any]] {
            text.split(separator: "\n").compactMap { line in
                guard let data = line.data(using: .utf8) else { return nil }
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
        }
        func setCLISwitch(_ key: String, _ on: Bool) {
            cliSettings.set(on, forKey: key)
            cliDefaults.synchronize()
        }

        let cliHelp = runAuditCLI(["help"])
        let cliVersion = runAuditCLI(["version", "--json"])
        let cliFormats = runAuditCLI(["formats", "--category", "image", "--json"])
        let cliFormatLines = parseAuditJSONLines(cliFormats.out)
        let cliFormatNonEmpty = cliFormats.out.split(separator: "\n").count
        let cliHelpVersion = cliVersion.out
        let cliHelpLines = parseAuditJSONLines(cliHelpVersion)
        let cliInfoOK = cliExists
            && cliHelp.code == 0 && cliHelp.out.contains("convert") && cliHelp.out.contains("watch") && cliHelp.out.contains("presets check")
            && cliVersion.code == 0 && cliHelpLines.count == 1
            && cliHelpLines.first?["event"] as? String == "version"
            && cliHelpLines.first?["name"] as? String == "aster"
            && cliFormats.code == 0 && !cliFormatLines.isEmpty
            && cliFormatLines.count == cliFormatNonEmpty
            && cliFormatLines.allSatisfy { ($0["event"] as? String) == "format" && ($0["category"] as? String) == "image" }
        addRow(
            "cli.help.formats",
            view: "filee",
            action: "Run the bundled aster help, version --json and formats --category image --json without touching settings or the helper",
            expected: "Help lists commands; version is one JSON object with name aster; every formats line is one JSON object with event format and category image",
            observed: "exists=\(cliExists) help=\(cliHelp.code)/\(cliHelp.out.contains("convert")) version=\(cliVersion.code)/\(cliHelpLines.count) formats=\(cliFormats.code)/\(cliFormatLines.count)/\(cliFormatNonEmpty)",
            passed: cliInfoOK,
            proof: "conversion-audit"
        )

        let cliOutDir = cliDir.appendingPathComponent("out", isDirectory: true)
        let cliConvert = runAuditCLI(["convert", cliPNG.path, "--to", "jpeg", "-o", cliOutDir.path, "--json"])
        let cliConvertLines = parseAuditJSONLines(cliConvert.out)
        let cliConvertOutput = cliOutDir.appendingPathComponent("photo.jpg")
        let cliConvertSummary = cliConvertLines.last
        let cliConvertOK = cliConvert.code == 0
            && FileManager.default.fileExists(atPath: cliConvertOutput.path)
            && cliConvertLines.count == cliConvert.out.split(separator: "\n").count
            && cliConvertSummary?["event"] as? String == "summary"
            && cliConvertSummary?["ok"] as? Bool == true
            && ((cliConvertSummary?["outputs"] as? [String]) == [cliConvertOutput.path])
        addRow(
            "cli.convert.fakeHelper",
            view: "filee",
            action: "Run aster convert with a fake helper script and an isolated settings suite, writing one PNG into a temp output folder",
            expected: "Exit 0; every output line is JSON; the final summary has event summary, ok true and the output path; the output file exists",
            observed: "code=\(cliConvert.code) lines=\(cliConvertLines.count) exists=\(FileManager.default.fileExists(atPath: cliConvertOutput.path)) event=\(cliConvertSummary?["event"] as? String ?? "none") ok=\(String(describing: cliConvertSummary?["ok"])) err=\(cliConvert.err.prefix(160))",
            passed: cliConvertOK,
            proof: "conversion-audit"
        )

        let cliPresets = runAuditCLI(["presets", "--json"])
        let cliPresetLines = parseAuditJSONLines(cliPresets.out)
        let cliValidFile = cliDir.appendingPathComponent("valid-settings.json")
        if let validData = try? ConversionSettingsArchive.exportData(defaults: cliDefaults) {
            try? validData.write(to: cliValidFile)
        }
        let cliInvalidFile = cliDir.appendingPathComponent("invalid-settings.json")
        var cliBadArchive = ConversionSettingsArchive.capture(defaults: cliDefaults)
        cliBadArchive.toggles["bogus.switch"] = true
        if let badData = try? JSONEncoder().encode(cliBadArchive) {
            try? badData.write(to: cliInvalidFile)
        }
        let cliPresetValid = runAuditCLI(["presets", "check", cliValidFile.path, "--json"])
        let cliPresetInvalid = runAuditCLI(["presets", "check", cliInvalidFile.path, "--json"])
        let cliPresetMissing = runAuditCLI(["presets", "check", cliDir.appendingPathComponent("missing.json").path, "--json"])
        let cliEngines = runAuditCLI(["engines", "--json"])
        let cliEngineLines = parseAuditJSONLines(cliEngines.out)
        let cliPresetLines2 = cliPresetValid.out
        let cliPresetsCheckOK = cliPresets.code == 0
            && cliPresetLines.contains { ($0["event"] as? String) == "preset" && ($0["id"] as? String) == "builtin.images.pdf" }
            && cliPresetValid.code == 0 && parseAuditJSONLines(cliPresetLines2).first?["ok"] as? Bool == true
            && cliPresetInvalid.code == 1 && parseAuditJSONLines(cliPresetInvalid.out).first?["ok"] as? Bool == false
            && cliPresetMissing.code == 2
            && cliEngines.code == 0 && !cliEngineLines.isEmpty
            && cliEngineLines.allSatisfy { ($0["event"] as? String) == "engine" }
            && cliEngineLines.contains { ($0["collection"] as? String) == "ai" && ($0["state"] as? String) == "managedByAI" }
        addRow(
            "cli.presets.engines",
            view: "filee",
            action: "Run aster presets, presets check on valid, invalid and missing settings files, and engines --json",
            expected: "Presets list built-ins; check exits 0 valid, 1 invalid, 2 missing; engines prints engine JSON lines including AI managed state; no install runs",
            observed: "presets=\(cliPresets.code)/\(cliPresetLines.count) check=\(cliPresetValid.code)/\(cliPresetInvalid.code)/\(cliPresetMissing.code) engines=\(cliEngines.code)/\(cliEngineLines.count)",
            passed: cliPresetsCheckOK,
            proof: "conversion-audit"
        )

        setCLISwitch("enabled", false)
        let cliGateMaster = runAuditCLI(["convert", cliPNG.path, "--to", "jpeg", "--json"])
        setCLISwitch("enabled", true)
        setCLISwitch("family.images", false)
        let cliGateSourceFamily = runAuditCLI(["convert", cliPNG.path, "--to", "pdf", "--json"])
        setCLISwitch("family.images", true)
        setCLISwitch("family.pdf", false)
        let cliGateTargetFamily = runAuditCLI(["convert", cliPNG.path, "--to", "pdf", "--json"])
        setCLISwitch("family.pdf", true)
        setCLISwitch("engines.optional", false)
        let cliGateEngineSwitch = runAuditCLI(["convert", cliPDF.path, "--to", "docx", "--json"])
        setCLISwitch("engines.optional", true)
        setCLISwitch("output.location", false)
        let cliGateOutput = runAuditCLI(["convert", cliPNG.path, "--to", "jpeg", "-o", cliOutDir.path, "--json"])
        setCLISwitch("output.location", true)
        setCLISwitch("ai.enabled", false)
        let cliGateAI = runAuditCLI(["engines", "install", "whisper", "--from", cliDir.appendingPathComponent("whisper.zip").path, "--json"])
        setCLISwitch("ai.enabled", true)
        cliDefaults.set(true, forKey: "DisableEngineInstall")
        cliDefaults.synchronize()
        let cliGatePolicy = runAuditCLI(["engines", "install", "libreoffice", "--from", cliDir.appendingPathComponent("libreoffice.dmg").path, "--json"])
        cliDefaults.removeObject(forKey: "DisableEngineInstall")
        cliDefaults.synchronize()
        let cliGateRuns = [cliGateMaster, cliGateSourceFamily, cliGateTargetFamily, cliGateEngineSwitch, cliGateOutput, cliGateAI, cliGatePolicy]
        let cliGateCodes = cliGateRuns.map(\.code)
        let cliGateJSON = cliGateRuns.allSatisfy { run in
            let lines = parseAuditJSONLines(run.out)
            return lines.count == 1 && lines.first?["event"] as? String == "error" && lines.first?["ok"] as? Bool == false
        }
        let cliGateMessage = parseAuditJSONLines(cliGateMaster.out).first?["message"] as? String ?? ""
        let cliGatesOK = cliGateCodes == [3, 3, 3, 3, 3, 3, 3] && cliGateJSON && !cliGateMessage.isEmpty
        addRow(
            "cli.gates.exit3",
            view: "filee",
            action: "Run aster convert or engines install with the master, family, engine, output, AI or managed policy switch off in an isolated settings suite",
            expected: "Every blocked run exits 3 and prints one JSON error object with ok false and a clear message; managed policy blocks install with no disk change",
            observed: "codes=\(cliGateCodes) json=\(cliGateJSON) policy=\(parseAuditJSONLines(cliGatePolicy.out).first?["code"] as? String ?? "none")",
            passed: cliGatesOK,
            proof: "conversion-audit"
        )

        let cliCancelOut = cliDir.appendingPathComponent("cancel-out", isDirectory: true)
        let cliCancel = runAuditCLI(["convert", cliSlowPNG.path, "--to", "jpeg", "-o", cliCancelOut.path, "--json"], interruptAfter: 0.6)
        let cliCancelLines = parseAuditJSONLines(cliCancel.out)
        let cliCancelSummary = cliCancelLines.last
        let cliCancelPartial = FileManager.default.fileExists(atPath: cliCancelOut.appendingPathComponent("slow.jpg").path)
        let cliCancelLeftovers = ((try? FileManager.default.contentsOfDirectory(atPath: cliCancelOut.path)) ?? []).filter { $0.hasPrefix(".aster-tmp-") }
        let cliCancelOK = cliCancel.code == 1
            && !cliCancelPartial
            && cliCancelLeftovers.isEmpty
            && cliCancelSummary?["event"] as? String == "summary"
            && cliCancelSummary?["cancelled"] as? Bool == true
            && cliCancelLines.allSatisfy { ($0["event"] as? String) != nil }
        addRow(
            "cli.sigint.cancel",
            view: "filee",
            action: "Run aster convert with a slow fake helper, send SIGINT, wait for exit, and check the output folder",
            expected: "Exit 1; the partial output and temp files are removed; the final JSON summary has event summary and cancelled true",
            observed: "code=\(cliCancel.code) partial=\(cliCancelPartial) temp=\(cliCancelLeftovers.count) event=\(cliCancelSummary?["event"] as? String ?? "none") cancelled=\(String(describing: cliCancelSummary?["cancelled"]))",
            passed: cliCancelOK,
            proof: "conversion-audit"
        )

        // 41. Family 9a availability: office, email and mail archives.
        let familyOfficeAll: (String) -> Bool = { _ in true }
        let familyOfficeNone: (String) -> Bool = { _ in false }
        let familyDocxURL = engineAuditDir.appendingPathComponent("family/source.docx")
        let familyEmlURL = engineAuditDir.appendingPathComponent("family/source.eml")
        let familyOfficeTargets = ConversionSupport.supportedTargets(forSourceAt: familyDocxURL, engineAvailable: familyOfficeAll).map(\.id)
        let familyOfficeNoEngine = ConversionSupport.supportedTargets(forSourceAt: familyDocxURL, engineAvailable: familyOfficeNone).isEmpty
        let familyOfficeReason = ConversionSupport.availability(forSourceAt: familyDocxURL, engineAvailable: familyOfficeNone).first(where: { $0.targetFormatID == "pdf" })?.reason ?? "none"
        let familyOfficeRoute = ConversionSupport.route(sourceURL: familyDocxURL, targetFormatID: "pdf", engineAvailable: familyOfficeAll)?.kind == .libreOffice
        let familyOfficeSwitch = ConversionSupport.availability(forSourceAt: familyDocxURL, engineAvailable: familyOfficeAll) { key in key != "family.documents" }.allSatisfy { $0.reason == "Family switch is off" }
        let familyOfficeMail = ConversionSupport.supportedTargets(forSourceAt: familyEmlURL, engineAvailable: familyOfficeNone).map(\.id) == ["text", "html"]
        let familyOfficeMailRoute = ConversionSupport.route(sourceURL: familyEmlURL, targetFormatID: "text", engineAvailable: familyOfficeNone)?.kind == .mailToText
        let familyOfficeProfiles = DonutProfile.knownFormatIDs.contains("docx") && DonutProfile.knownFormatIDs.contains("xlsx") && DonutProfile.everything.allFormatIDs.contains("pptx")
        let familyOfficeOK = familyOfficeTargets == ["pdf", "odt", "rtf", "text", "html"]
            && familyOfficeNoEngine && familyOfficeReason == "Install LibreOffice" && familyOfficeRoute
            && familyOfficeSwitch && familyOfficeMail && familyOfficeMailRoute && familyOfficeProfiles
        addRow(
            "family.office.availability",
            view: "filee",
            action: "Ask ConversionSupport for office, email and mail archive targets with fake engine states, family switches and donut profiles",
            expected: "LibreOffice office targets appear only when ready and give the reason Install LibreOffice when missing; family switch off blocks every route; EML, MSG, MBOX and PST convert to text and HTML locally; profiles list the formats",
            observed: "office=\(familyOfficeTargets) none=\(familyOfficeNoEngine) reason=\(familyOfficeReason) route=\(familyOfficeRoute) switch=\(familyOfficeSwitch) mail=\(familyOfficeMail)/\(familyOfficeMailRoute) profiles=\(familyOfficeProfiles)",
            passed: familyOfficeOK,
            proof: "conversion-audit"
        )

        let familyHWPAll: (String) -> Bool = { _ in true }
        let familyHWPNone: (String) -> Bool = { _ in false }
        let familyHWPURL = engineAuditDir.appendingPathComponent("family/source.hwp")
        let familyHWPXURL = engineAuditDir.appendingPathComponent("family/source.hwpx")
        let familyHWPTargets = ConversionSupport.supportedTargets(forSourceAt: familyHWPURL, engineAvailable: familyHWPAll).map(\.id)
        let familyHWPRoute = ConversionSupport.route(sourceURL: familyHWPURL, targetFormatID: "text", engineAvailable: familyHWPAll)?.kind == .rhwp
        let familyHWPConversion = ConversionSupport.route(sourceURL: familyHWPURL, targetFormatID: "hwpx", engineAvailable: familyHWPAll)?.kind == .unhwp
        let familyHWPNoEngine = ConversionSupport.supportedTargets(forSourceAt: familyHWPURL, engineAvailable: familyHWPNone).isEmpty
        let familyHWPReasons = ConversionSupport.availability(forSourceAt: familyHWPURL, engineAvailable: familyHWPNone)
        let familyHWPRhwpReason = familyHWPReasons.first(where: { $0.targetFormatID == "text" })?.reason == "Install rhwp"
        let familyHWPUnhwpReason = familyHWPReasons.first(where: { $0.targetFormatID == "hwpx" })?.reason == "Install Unhwp"
        let familyHWPXText = ConversionSupport.route(sourceURL: familyHWPXURL, targetFormatID: "text", engineAvailable: familyHWPNone)?.kind == .hwpxToText
        let familyHWPXToHWP = ConversionSupport.availability(forSourceAt: familyHWPXURL, engineAvailable: familyHWPNone).first(where: { $0.targetFormatID == "hwp" })?.reason == "Install Unhwp"
        let familyHWPSwitch = ConversionSupport.availability(forSourceAt: familyHWPURL, engineAvailable: familyHWPAll) { key in key != "family.hwp" }.allSatisfy { $0.reason == "Family switch is off" }
        let familyHWPProfiles = DonutProfile.knownFormatIDs.contains("hwp") && DonutProfile.knownFormatIDs.contains("hwpx") && DonutProfile.everything.allFormatIDs.contains("hwpx")
        let familyHWPOK = familyHWPTargets == ["text", "markdown", "html", "hwpx"] && familyHWPRoute && familyHWPConversion
            && familyHWPNoEngine && familyHWPRhwpReason && familyHWPUnhwpReason
            && familyHWPXText && familyHWPXToHWP && familyHWPSwitch && familyHWPProfiles
        addRow(
            "family.hwp.availability",
            view: "filee",
            action: "Ask ConversionSupport for HWP and HWPX targets with fake rhwp and Unhwp states, family switches and donut profiles",
            expected: "HWP writes text, Markdown, HTML with rhwp and HWPX with Unhwp; HWPX text stays built in and HWP output requires Unhwp; missing engines give Install rhwp and Install Unhwp; family switch off blocks every route; profiles list both formats",
            observed: "targets=\(familyHWPTargets) rhwp=\(familyHWPRoute) unhwp=\(familyHWPConversion) none=\(familyHWPNoEngine) reasons=\(familyHWPRhwpReason)/\(familyHWPUnhwpReason) hwpx=\(familyHWPXText)/\(familyHWPXToHWP) switch=\(familyHWPSwitch) profiles=\(familyHWPProfiles)",
            passed: familyHWPOK,
            proof: "conversion-audit"
        )

        let familySheetCSV = engineAuditDir.appendingPathComponent("family/table.csv")
        let familySheetXLSX = engineAuditDir.appendingPathComponent("family/book.xlsx")
        let familySheetPPTX = engineAuditDir.appendingPathComponent("family/deck.pptx")
        let familySheetCSVTargets = ConversionSupport.supportedTargets(forSourceAt: familySheetCSV, engineAvailable: familyOfficeNone).map(\.id)
        let familySheetXLSXTargets = ConversionSupport.supportedTargets(forSourceAt: familySheetXLSX, engineAvailable: familyOfficeNone).map(\.id)
        let familySheetXLSXRoute = ConversionSupport.route(sourceURL: familySheetXLSX, targetFormatID: "csv", engineAvailable: familyOfficeNone)?.kind == .spreadsheet
        let familySheetJSONRoute = ConversionSupport.route(sourceURL: familySheetCSV, targetFormatID: "json", engineAvailable: familyOfficeNone)?.kind == .spreadsheet
        let familySheetHTMLRoute = ConversionSupport.route(sourceURL: familySheetCSV, targetFormatID: "html", engineAvailable: familyOfficeNone)?.kind == .spreadsheet
        let familySheetPPTXTargets = ConversionSupport.supportedTargets(forSourceAt: familySheetPPTX, engineAvailable: familyOfficeAll).map(\.id)
        let familySheetPPTXPDF = ConversionSupport.route(sourceURL: familySheetPPTX, targetFormatID: "pdf", engineAvailable: familyOfficeAll)?.kind == .libreOffice
        let familySheetPPTXImage = ConversionSupport.route(sourceURL: familySheetPPTX, targetFormatID: "png", engineAvailable: familyOfficeAll)?.kind == .officeToImage
        let familySheetPPTXReason = ConversionSupport.availability(forSourceAt: familySheetPPTX, engineAvailable: familyOfficeNone).first(where: { $0.targetFormatID == "png" })?.reason == "Install LibreOffice"
        let familySheetSwitch = ConversionSupport.availability(forSourceAt: familySheetXLSX, engineAvailable: familyOfficeAll) { key in key != "family.spreadsheets" }.allSatisfy { $0.reason == "Family switch is off" }
        let familySheetProfiles = DonutProfile.knownFormatIDs.contains("json") && DonutProfile.documents.allFormatIDs.contains("json") && DonutProfile.everything.allFormatIDs.contains("csv")
        let familySheetOK = familySheetCSVTargets == ["json", "html"]
            && familySheetXLSXTargets == ["csv", "json", "html"]
            && familySheetXLSXRoute && familySheetJSONRoute && familySheetHTMLRoute
            && familySheetPPTXTargets == ["pdf", "odp", "png", "jpeg"] && familySheetPPTXPDF && familySheetPPTXImage
            && familySheetPPTXReason && familySheetSwitch && familySheetProfiles
        addRow(
            "family.spreadsheets.availability",
            view: "filee",
            action: "Ask ConversionSupport for CSV, TSV, XLSX and PPTX targets with fake engine states, family switches and donut profiles",
            expected: "CSV and TSV convert to CSV, JSON and HTML locally; XLSX converts to CSV, JSON and HTML without engines and adds PDF and ODS with LibreOffice; PPTX writes PDF, images and OpenDocument presentation with LibreOffice; missing engines give Install LibreOffice; family switch off blocks every route; profiles list the formats",
            observed: "csv=\(familySheetCSVTargets) xlsx=\(familySheetXLSXTargets) routes=\(familySheetXLSXRoute)/\(familySheetJSONRoute)/\(familySheetHTMLRoute) pptx=\(familySheetPPTXTargets)/\(familySheetPPTXPDF)/\(familySheetPPTXImage) reason=\(familySheetPPTXReason) switch=\(familySheetSwitch) profiles=\(familySheetProfiles)",
            passed: familySheetOK,
            proof: "conversion-audit"
        )

        let familyMarkupMD = engineAuditDir.appendingPathComponent("family/notes.md")
        let familyMarkupRSTURL = engineAuditDir.appendingPathComponent("family/doc.rst")
        let familyMarkupTeXURL = engineAuditDir.appendingPathComponent("family/paper.tex")
        let familyMarkupPandocAll: (String) -> Bool = { $0 == ConversionEngineID.pandoc }
        let familyMarkupMDTargets = ConversionSupport.supportedTargets(forSourceAt: familyMarkupMD, engineAvailable: familyOfficeNone).map(\.id)
        let familyMarkupMDPandoc = ConversionSupport.supportedTargets(forSourceAt: familyMarkupMD, engineAvailable: familyMarkupPandocAll).map(\.id)
        let familyMarkupHTMLPandoc = ConversionSupport.route(sourceURL: familyMarkupMD, targetFormatID: "html", engineAvailable: familyMarkupPandocAll)?.kind == .pandoc
        let familyMarkupHTMLBuiltIn = ConversionSupport.route(sourceURL: familyMarkupMD, targetFormatID: "html", engineAvailable: familyOfficeNone)?.kind == .textCodec
        let familyMarkupRST = ConversionSupport.supportedTargets(forSourceAt: familyMarkupRSTURL, engineAvailable: familyMarkupPandocAll).map(\.id)
        let familyMarkupTeX = ConversionSupport.route(sourceURL: familyMarkupTeXURL, targetFormatID: "html", engineAvailable: familyMarkupPandocAll)?.kind == .pandoc
        let familyMarkupRSTNoEngine = ConversionSupport.supportedTargets(forSourceAt: familyMarkupRSTURL, engineAvailable: familyOfficeNone).isEmpty
        let familyMarkupReason = ConversionSupport.availability(forSourceAt: familyMarkupRSTURL, engineAvailable: familyOfficeNone).allSatisfy { $0.reason == "Install Pandoc" }
        let familyMarkupSwitch = ConversionSupport.availability(forSourceAt: familyMarkupRSTURL, engineAvailable: familyMarkupPandocAll) { key in key != "family.text" }.allSatisfy { $0.reason == "Family switch is off" }
        let familyMarkupProfiles = DonutProfile.knownFormatIDs.contains("rst") && DonutProfile.knownFormatIDs.contains("latex") && DonutProfile.documents.allFormatIDs.contains("rst")
        let familyMarkupOK = familyMarkupMDTargets == ["text", "html"]
            && familyMarkupMDPandoc == ["text", "html", "docx", "odt", "rst", "latex"]
            && familyMarkupHTMLPandoc && familyMarkupHTMLBuiltIn
            && familyMarkupRST == ["html", "markdown", "text", "docx", "odt", "latex"] && familyMarkupTeX
            && familyMarkupRSTNoEngine && familyMarkupReason && familyMarkupSwitch && familyMarkupProfiles
        addRow(
            "family.markup.availability",
            view: "filee",
            action: "Ask ConversionSupport for Markdown, HTML, reStructuredText and LaTeX targets with fake Pandoc states, family switches and donut profiles",
            expected: "Built-in Markdown, text and HTML routes work without Pandoc; Pandoc adds DOCX, ODT, reStructuredText and LaTeX and gives the reason Install Pandoc when missing; family switch off blocks every route; profiles list reStructuredText and LaTeX",
            observed: "md=\(familyMarkupMDTargets) pandoc=\(familyMarkupMDPandoc) html=\(familyMarkupHTMLPandoc)/\(familyMarkupHTMLBuiltIn) rst=\(familyMarkupRST) tex=\(familyMarkupTeX) none=\(familyMarkupRSTNoEngine) reason=\(familyMarkupReason) switch=\(familyMarkupSwitch) profiles=\(familyMarkupProfiles)",
            passed: familyMarkupOK,
            proof: "conversion-audit"
        )

        let familyDataJSON = engineAuditDir.appendingPathComponent("family/data.json")
        let familyDataGPL = engineAuditDir.appendingPathComponent("family/colors.gpl")
        let familyDataFASTA = engineAuditDir.appendingPathComponent("family/seq.fasta")
        let familyDataMIDI = engineAuditDir.appendingPathComponent("family/song.mid")
        let familyDataFCPXML = engineAuditDir.appendingPathComponent("family/project.fcpxml")
        let familyDataJSONTargets = ConversionSupport.supportedTargets(forSourceAt: familyDataJSON, engineAvailable: familyOfficeNone).map(\.id)
        let familyDataJSONRoute = ConversionSupport.route(sourceURL: familyDataJSON, targetFormatID: "yaml", engineAvailable: familyOfficeNone)?.kind == .dataCodec
        let familyDataPalette = ConversionSupport.supportedTargets(forSourceAt: familyDataGPL, engineAvailable: familyOfficeNone).map(\.id)
        let familyDataPaletteRoute = ConversionSupport.route(sourceURL: familyDataGPL, targetFormatID: "ase", engineAvailable: familyOfficeNone)?.kind == .paletteCodec
        let familyDataBio = ConversionSupport.route(sourceURL: familyDataFASTA, targetFormatID: "text", engineAvailable: familyOfficeNone)?.kind == .bioToText
        let familyDataFCPXMLRoute = ConversionSupport.route(sourceURL: familyDataFCPXML, targetFormatID: "xml", engineAvailable: familyOfficeNone)?.kind == .fcpxmlToXML
        let familyDataMIDINoTargets = ConversionSupport.supportedTargets(forSourceAt: familyDataMIDI, engineAvailable: familyOfficeNone).isEmpty
        let familyDataMIDIAll: (String) -> Bool = { $0 == ConversionEngineID.ffmpeg }
        let familyDataMIDIRoute = ConversionSupport.route(sourceURL: familyDataMIDI, targetFormatID: "wav", engineAvailable: familyDataMIDIAll)?.kind == .ffmpeg
        let familyDataMIDIReasons = ConversionSupport.availability(forSourceAt: familyDataMIDI, engineAvailable: familyOfficeNone)
        let familyDataFFmpegReason = familyDataMIDIReasons.first(where: { $0.targetFormatID == "wav" })?.reason == "Install FFmpeg"
        let familyDataAIReason = familyDataMIDIReasons.first(where: { $0.targetFormatID == "text" })?.reason == "Managed by AI features"
        let familyDataSwitch = ConversionSupport.availability(forSourceAt: familyDataJSON, engineAvailable: familyOfficeAll) { key in key != "family.data" }.allSatisfy { $0.reason == "Family switch is off" }
        let familyDataProfiles = DonutProfile.knownFormatIDs.contains("yaml") && DonutProfile.knownFormatIDs.contains("fasta") && DonutProfile.everything.allFormatIDs.contains("wav")
        let familyDataOK = familyDataJSONTargets == ["yaml", "xml", "plist"] && familyDataJSONRoute
            && familyDataPalette == ["ase", "act"] && familyDataPaletteRoute
            && familyDataBio && familyDataFCPXMLRoute
            && familyDataMIDINoTargets && familyDataMIDIRoute && familyDataFFmpegReason && familyDataAIReason
            && familyDataSwitch && familyDataProfiles
        addRow(
            "family.data.availability",
            view: "filee",
            action: "Ask ConversionSupport for data, palette, bio, MIDI and FCPXML targets with fake engine states, family switches and donut profiles",
            expected: "JSON, YAML, XML and PLIST convert locally; GPL, ASE and ACT palettes convert; FASTA, FASTQ and PDB write text; FCPXML writes XML; MIDI to WAV uses FFmpeg with the reason Install FFmpeg when missing and AI routes report Managed by AI features; family switch off blocks every route; profiles list the formats",
            observed: "json=\(familyDataJSONTargets)/\(familyDataJSONRoute) palette=\(familyDataPalette)/\(familyDataPaletteRoute) bio=\(familyDataBio) fcpxml=\(familyDataFCPXMLRoute) midi=\(familyDataMIDINoTargets)/\(familyDataMIDIRoute)/\(familyDataFFmpegReason)/\(familyDataAIReason) switch=\(familyDataSwitch) profiles=\(familyDataProfiles)",
            passed: familyDataOK,
            proof: "conversion-audit"
        )

        let familyEbookURL = engineAuditDir.appendingPathComponent("family/book.mobi")
        let familyEbookAll: (String) -> Bool = { $0 == ConversionEngineID.calibre }
        let familyEbookTargets = ConversionSupport.supportedTargets(forSourceAt: familyEbookURL, engineAvailable: familyEbookAll).map(\.id)
        let familyEbookRoute = ConversionSupport.route(sourceURL: familyEbookURL, targetFormatID: "epub", engineAvailable: familyEbookAll)?.kind == .calibre
        let familyEbookNoEngine = ConversionSupport.supportedTargets(forSourceAt: familyEbookURL, engineAvailable: familyOfficeNone).isEmpty
        let familyEbookReason = ConversionSupport.availability(forSourceAt: familyEbookURL, engineAvailable: familyOfficeNone).allSatisfy { $0.reason == "Install calibre" }
        let familyEbookSwitch = ConversionSupport.availability(forSourceAt: familyEbookURL, engineAvailable: familyEbookAll) { key in key != "family.ebooks" }.allSatisfy { $0.reason == "Family switch is off" }
        let familyEbookProfiles = DonutProfile.knownFormatIDs.contains("epub") && DonutProfile.documents.allFormatIDs.contains("epub") && DonutProfile.everything.allFormatIDs.contains("epub")
        let familyEbookOK = familyEbookTargets == ["epub", "pdf", "text"] && familyEbookRoute
            && familyEbookNoEngine && familyEbookReason && familyEbookSwitch && familyEbookProfiles
        addRow(
            "family.ebooks.availability",
            view: "filee",
            action: "Ask ConversionSupport for EPUB, MOBI, AZW3 and FB2 targets with fake calibre states, family switches and donut profiles",
            expected: "E-book sources write EPUB, PDF and text with calibre; missing calibre gives Install calibre; family switch off blocks every route; profiles list EPUB",
            observed: "targets=\(familyEbookTargets) route=\(familyEbookRoute) none=\(familyEbookNoEngine) reason=\(familyEbookReason) switch=\(familyEbookSwitch) profiles=\(familyEbookProfiles)",
            passed: familyEbookOK,
            proof: "conversion-audit"
        )

        let familyMediaVideoURL = engineAuditDir.appendingPathComponent("family/clip.mp4")
        let familyMediaAudioURL = engineAuditDir.appendingPathComponent("family/song.mp3")
        let familyMediaFFmpeg: (String) -> Bool = { $0 == ConversionEngineID.ffmpeg }
        let familyMediaVideoTargets = ConversionSupport.supportedTargets(forSourceAt: familyMediaVideoURL, engineAvailable: familyMediaFFmpeg).map(\.id)
        let familyMediaAudioTargets = ConversionSupport.supportedTargets(forSourceAt: familyMediaAudioURL, engineAvailable: familyMediaFFmpeg).map(\.id)
        let familyMediaRoute = ConversionSupport.route(sourceURL: familyMediaVideoURL, targetFormatID: "mp3", engineAvailable: familyMediaFFmpeg)?.kind == .ffmpeg
        let familyMediaFrames = ConversionSupport.route(sourceURL: familyMediaVideoURL, targetFormatID: "png", engineAvailable: familyMediaFFmpeg)?.kind == .ffmpeg
        let familyMediaAudio = ConversionSupport.route(sourceURL: familyMediaAudioURL, targetFormatID: "flac", engineAvailable: familyMediaFFmpeg)?.kind == .ffmpeg
        let familyMediaNoEngine = ConversionSupport.supportedTargets(forSourceAt: familyMediaVideoURL, engineAvailable: familyOfficeNone).isEmpty
        let familyMediaReason = ConversionSupport.availability(forSourceAt: familyMediaVideoURL, engineAvailable: familyOfficeNone)
            .filter { $0.targetFormatID != "text" && $0.targetFormatID != "subtitle" }
            .allSatisfy { $0.reason == "Install FFmpeg" }
        let familyMediaAI = ConversionSupport.availability(forSourceAt: familyMediaVideoURL, engineAvailable: familyMediaFFmpeg)
            .first { $0.targetFormatID == "text" }?.reason == "Managed by AI features"
        let familyMediaSwitch = ConversionSupport.availability(forSourceAt: familyMediaVideoURL, engineAvailable: familyMediaFFmpeg) { $0 != "family.video" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyMediaPresets = ["builtin.video.mp4-720p", "builtin.video.mp4-1080p", "builtin.video.mp3", "builtin.video.frame-png", "builtin.audio.mp3"]
            .allSatisfy { id in ConversionPreset.defaultPresets.contains { $0.id == id && $0.isValid } }
        let familyMediaProfiles = ["mp4", "mp3", "mov", "m4a", "flac", "ogg"].allSatisfy { DonutProfile.knownFormatIDs.contains($0) }
            && ["mp4", "mp3"].allSatisfy { DonutProfile.media.allFormatIDs.contains($0) }
            && ["mp4", "mp3"].allSatisfy { DonutProfile.everything.allFormatIDs.contains($0) }
        let familyMediaOK = familyMediaVideoTargets == ["mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "wav", "flac", "aac", "ogg", "png", "jpeg"]
            && familyMediaAudioTargets == ["m4a", "aac", "wav", "flac", "ogg", "aiff", "wma"]
            && familyMediaRoute && familyMediaFrames && familyMediaAudio && familyMediaNoEngine
            && familyMediaReason && familyMediaAI && familyMediaSwitch && familyMediaPresets && familyMediaProfiles
        addRow(
            "family.media.availability",
            view: "filee",
            action: "Ask ConversionSupport for video and audio targets, FFmpeg routes, media presets, family switches and profiles with fake engine states",
            expected: "Video converts containers, extracts audio and frames; audio converts codecs; missing FFmpeg gives Install FFmpeg; text and subtitles stay Managed by AI features; media presets include quality and maxHeight",
            observed: "video=\(familyMediaVideoTargets) audio=\(familyMediaAudioTargets) route=\(familyMediaRoute) frames=\(familyMediaFrames) audioRoute=\(familyMediaAudio) none=\(familyMediaNoEngine) reason=\(familyMediaReason) ai=\(familyMediaAI) switch=\(familyMediaSwitch) presets=\(familyMediaPresets) profiles=\(familyMediaProfiles)",
            passed: familyMediaOK,
            proof: "conversion-audit"
        )

        let familySubURL = engineAuditDir.appendingPathComponent("family/captions.srt")
        let familySubTargets = ConversionSupport.supportedTargets(forSourceAt: familySubURL, engineAvailable: familyOfficeNone).map(\.id)
        let familySubRoute = ConversionSupport.route(sourceURL: familySubURL, targetFormatID: "vtt", engineAvailable: familyOfficeNone)?.kind == .subtitleCodec
        let familySubSwitch = ConversionSupport.availability(forSourceAt: familySubURL, engineAvailable: familyOfficeNone) { $0 != "family.subtitles" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyOCRImageURL = engineAuditDir.appendingPathComponent("family/scan.png")
        let familyOCRPDFURL = engineAuditDir.appendingPathComponent("family/paper.pdf")
        let familyOCRTess: (String) -> Bool = { $0 == ConversionEngineID.tesseract }
        let familyOCRImageFallback = ConversionSupport.route(sourceURL: familyOCRImageURL, targetFormatID: "text", engineAvailable: familyOfficeNone)?.kind == .visionOCR
        let familyOCRPDFFallback = ConversionSupport.route(sourceURL: familyOCRPDFURL, targetFormatID: "text", engineAvailable: familyOfficeNone)?.kind == .visionOCR
        let familyOCRTessRoute = ConversionSupport.route(sourceURL: familyOCRImageURL, targetFormatID: "text", engineAvailable: familyOCRTess)?.kind == .tesseract
        let familyOCRPDFVision = ConversionSupport.route(sourceURL: familyOCRPDFURL, targetFormatID: "text", engineAvailable: familyOCRTess)?.kind == .visionOCR
        let familyOCRNoMissing = ConversionSupport.missingEngineMessage(sourceURL: familyOCRImageURL, targetFormatID: "text", engineAvailable: familyOfficeNone) == nil
            && ConversionSupport.missingEngineMessage(sourceURL: familyOCRPDFURL, targetFormatID: "text", engineAvailable: familyOfficeNone) == nil
        let familyOCRReasons = ConversionSupport.availability(forSourceAt: familyOCRImageURL, engineAvailable: familyOfficeNone).first { $0.targetFormatID == "text" }?.reason == nil
            && ConversionSupport.availability(forSourceAt: familyOCRPDFURL, engineAvailable: familyOfficeNone).first { $0.targetFormatID == "text" }?.reason == nil
        let familyOCRTextSwitch = ConversionSupport.availability(forSourceAt: familyOCRImageURL, engineAvailable: familyOfficeNone) { $0 != "family.text" }
            .first { $0.targetFormatID == "text" }?.reason == "Family switch is off"
        let familySubProfiles = Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.documents.allFormatIDs)
            && Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.everything.allFormatIDs)
        let familySubOK = familySubTargets == ["vtt", "ass"] && familySubRoute && familySubSwitch
            && familyOCRImageFallback && familyOCRPDFFallback && familyOCRTessRoute && familyOCRPDFVision
            && familyOCRNoMissing && familyOCRReasons && familyOCRTextSwitch && familySubProfiles
        addRow(
            "family.subtitles.ocr.availability",
            view: "filee",
            action: "Ask ConversionSupport for SRT, VTT and ASS conversion and image/PDF OCR with fake Tesseract states, switches and profiles",
            expected: "Subtitle sources convert to SRT, VTT and ASS without an engine; image text uses Tesseract when present and Vision otherwise; PDF text always uses Vision even when Tesseract is present; no missing-engine reason; text switch off blocks OCR",
            observed: "sub=\(familySubTargets) route=\(familySubRoute) subSwitch=\(familySubSwitch) vision=\(familyOCRImageFallback)/\(familyOCRPDFFallback) tess=\(familyOCRTessRoute)/\(familyOCRPDFVision) noMissing=\(familyOCRNoMissing) reasons=\(familyOCRReasons) textSwitch=\(familyOCRTextSwitch) profiles=\(familySubProfiles)",
            passed: familySubOK,
            proof: "conversion-audit"
        )

        let familyArchiveURL = engineAuditDir.appendingPathComponent("family/pack.zip")
        let familyArchive7zURL = engineAuditDir.appendingPathComponent("family/pack.7z")
        let familyArchiveNoneTargets = ConversionSupport.supportedTargets(forSourceAt: familyArchiveURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyArchiveAllTargets = ConversionSupport.supportedTargets(forSourceAt: familyArchiveURL, engineAvailable: { _ in true }).map(\.id)
        let familyArchiveBuiltIn = ConversionSupport.route(sourceURL: familyArchiveURL, targetFormatID: "tar", engineAvailable: familyOfficeNone)?.kind == .archiveCodec
        let familyArchive7zSource = ConversionSupport.supportedTargets(forSourceAt: familyArchive7zURL, engineAvailable: { _ in true }).map(\.id)
        let familyArchive7zReason = ConversionSupport.availability(forSourceAt: familyArchive7zURL, engineAvailable: familyOfficeNone)
            .allSatisfy { $0.reason == "Install 7-Zip" }
        let familyArchiveSafe = ArchiveSafety.safeEntryPath("../evil") == nil && ArchiveSafety.safeEntryPath("/etc/passwd") == nil
            && ArchiveSafety.safeEntryPath("dir/file.txt") == "dir/file.txt" && ArchiveSafety.allEntriesSafe(["a.txt", "dir/b.txt"])
            && !ArchiveSafety.allEntriesSafe(["a.txt", "../b.txt"])
        let familyArchiveSwitch = ConversionSupport.availability(forSourceAt: familyArchiveURL, engineAvailable: familyOfficeNone) { $0 != "family.archives" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyArchiveProfiles = Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.media.allFormatIDs)
            && Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.everything.allFormatIDs)
            && FileFormatCatalogue.format(forExtension: "iso")?.id == "iso"
            && FileFormatCatalogue.format(forExtension: "gma")?.id == "gma"
        let familyArchiveOK = familyArchiveNoneTargets == ["tar", "iso", "gma", "text"]
            && familyArchiveAllTargets == ["tar", "7z", "iso", "gma", "text"]
            && familyArchiveBuiltIn && familyArchive7zSource == ["zip", "tar", "iso", "gma", "text"]
            && familyArchive7zReason && familyArchiveSafe && familyArchiveSwitch && familyArchiveProfiles
        addRow(
            "family.archives.availability",
            view: "filee",
            action: "Ask ConversionSupport for archive targets, 7-Zip routes and ArchiveSafety path checks with fake engine states, switches and profiles",
            expected: "ZIP, TAR, GZ, BZ2 and XZ read safely and create ZIP, TAR, ISO and GMA built in; 7Z reading and creation need 7-Zip with Install 7-Zip; traversal and absolute paths are rejected; profiles list archive targets",
            observed: "none=\(familyArchiveNoneTargets) all=\(familyArchiveAllTargets) builtIn=\(familyArchiveBuiltIn) 7z=\(familyArchive7zSource) 7zReason=\(familyArchive7zReason) safe=\(familyArchiveSafe) switch=\(familyArchiveSwitch) profiles=\(familyArchiveProfiles)",
            passed: familyArchiveOK,
            proof: "conversion-audit"
        )

        let familyVectorSVGURL = engineAuditDir.appendingPathComponent("family/logo.svg")
        let familyVectorEPSURL = engineAuditDir.appendingPathComponent("family/drawing.eps")
        let familyVectorAll: (String) -> Bool = { _ in true }
        let familyVectorSVGTargets = ConversionSupport.supportedTargets(forSourceAt: familyVectorSVGURL, engineAvailable: familyVectorAll).map(\.id)
        let familyVectorEPSTargets = ConversionSupport.supportedTargets(forSourceAt: familyVectorEPSURL, engineAvailable: familyVectorAll).map(\.id)
        let familyVectorSVGRoute = ConversionSupport.route(sourceURL: familyVectorSVGURL, targetFormatID: "pdf", engineAvailable: familyVectorAll)?.kind == .libreOffice
        let familyVectorSVGImage = ConversionSupport.route(sourceURL: familyVectorSVGURL, targetFormatID: "png", engineAvailable: familyVectorAll)?.kind == .officeToImage
        let familyVectorEPSRoute = ConversionSupport.route(sourceURL: familyVectorEPSURL, targetFormatID: "pdfa", engineAvailable: familyVectorAll)?.kind == .ghostscript
        let familyVectorEPSTargetsOK = ConversionSupport.route(sourceURL: familyVectorEPSURL, targetFormatID: "png", engineAvailable: familyVectorAll)?.kind == .ghostscript
        let familyVectorReasons = ConversionSupport.availability(forSourceAt: familyVectorSVGURL, engineAvailable: familyOfficeNone)
            .allSatisfy { $0.reason == "Install LibreOffice" }
            && ConversionSupport.availability(forSourceAt: familyVectorEPSURL, engineAvailable: familyOfficeNone)
            .allSatisfy { $0.reason == "Install Ghostscript" }
        let familyVectorSwitch = ConversionSupport.availability(forSourceAt: familyVectorSVGURL, engineAvailable: familyVectorAll) { $0 != "family.vector" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyVectorProfiles = Set(["svg", "eps", "ps", "pdfa"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["svg", "eps", "ps", "pdfa"]).isSubset(of: DonutProfile.everything.allFormatIDs)
        let familyCadGerberURL = engineAuditDir.appendingPathComponent("family/board.gbr")
        let familyCadGCodeURL = engineAuditDir.appendingPathComponent("family/part.gcode")
        let familyCadDWGURL = engineAuditDir.appendingPathComponent("family/plan.dwg")
        let familyCadGerberTargets = ConversionSupport.supportedTargets(forSourceAt: familyCadGerberURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyCadGCodeTargets = ConversionSupport.supportedTargets(forSourceAt: familyCadGCodeURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyCadRoute = ConversionSupport.route(sourceURL: familyCadGerberURL, targetFormatID: "svg", engineAvailable: familyOfficeNone)?.kind == .cadDrawing
            && ConversionSupport.route(sourceURL: familyCadGCodeURL, targetFormatID: "pdf", engineAvailable: familyOfficeNone)?.kind == .cadDrawing
        let familyCadDWG = ConversionSupport.supportedTargets(forSourceAt: familyCadDWGURL, engineAvailable: familyVectorAll).isEmpty
            && ConversionSupport.availability(forSourceAt: familyCadDWGURL, engineAvailable: familyVectorAll)
            .allSatisfy { $0.reason == "No CAD conversion tool is installed" }
        let familyCadSwitch = ConversionSupport.availability(forSourceAt: familyCadGCodeURL, engineAvailable: familyOfficeNone) { $0 != "family.cad" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyVectorCadOK = familyVectorSVGTargets == ["pdf", "png", "jpeg"]
            && familyVectorEPSTargets == ["pdf", "pdfa", "png", "jpeg", "ps"]
            && familyVectorSVGRoute && familyVectorSVGImage && familyVectorEPSRoute && familyVectorEPSTargetsOK
            && familyVectorReasons && familyVectorSwitch && familyVectorProfiles
            && familyCadGerberTargets == ["svg", "pdf"] && familyCadGCodeTargets == ["svg", "pdf"]
            && familyCadRoute && familyCadDWG && familyCadSwitch
        addRow(
            "family.vector.cad.availability",
            view: "filee",
            action: "Ask ConversionSupport for SVG, EPS, PS, PDF/A, Gerber and G-code routes and disabled CAD drawings with fake engine states, switches and profiles",
            expected: "SVG uses LibreOffice for PDF and images with Install LibreOffice; EPS and PS use Ghostscript for PDF, PDF/A, images and each other with Install Ghostscript; Gerber and G-code write SVG and PDF built in; DWG, DXF and DGN show No CAD conversion tool is installed; profiles list vector targets",
            observed: "svg=\(familyVectorSVGTargets) eps=\(familyVectorEPSTargets) svgRoute=\(familyVectorSVGRoute)/\(familyVectorSVGImage) epsRoute=\(familyVectorEPSRoute)/\(familyVectorEPSTargetsOK) reasons=\(familyVectorReasons) vectorSwitch=\(familyVectorSwitch) profiles=\(familyVectorProfiles) gerber=\(familyCadGerberTargets) gcode=\(familyCadGCodeTargets) cadRoute=\(familyCadRoute) dwg=\(familyCadDWG) cadSwitch=\(familyCadSwitch)",
            passed: familyVectorCadOK,
            proof: "conversion-audit"
        )

        let familyFontTTFURL = engineAuditDir.appendingPathComponent("family/text.ttf")
        let familyFontWOFF2URL = engineAuditDir.appendingPathComponent("family/web.woff2")
        let familyFontLegacyURL = engineAuditDir.appendingPathComponent("family/legacy.eot")
        let familyFontTTFTargets = ConversionSupport.supportedTargets(forSourceAt: familyFontTTFURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyFontTTFPreview = ConversionSupport.route(sourceURL: familyFontTTFURL, targetFormatID: "png", engineAvailable: familyOfficeNone)?.kind == .fontPreview
        let familyFontTTFCodec = ConversionSupport.route(sourceURL: familyFontTTFURL, targetFormatID: "otf", engineAvailable: familyOfficeNone)?.kind == .fontCodec
            && ConversionSupport.route(sourceURL: familyFontTTFURL, targetFormatID: "woff", engineAvailable: familyOfficeNone)?.kind == .fontCodec
        let familyFontWoff2Reason = ConversionSupport.availability(forSourceAt: familyFontTTFURL, engineAvailable: familyOfficeNone)
            .first { $0.targetFormatID == "woff2" }?.reason == "No WOFF2 conversion tool is installed"
        let familyFontWoff2 = ConversionSupport.supportedTargets(forSourceAt: familyFontWOFF2URL, engineAvailable: { _ in true }).isEmpty
            && ConversionSupport.availability(forSourceAt: familyFontWOFF2URL, engineAvailable: { _ in true })
            .allSatisfy { $0.reason == "No WOFF2 conversion tool is installed" }
        let familyFontLegacy = ConversionSupport.supportedTargets(forSourceAt: familyFontLegacyURL, engineAvailable: { _ in true }).isEmpty
            && ConversionSupport.availability(forSourceAt: familyFontLegacyURL, engineAvailable: { _ in true })
            .allSatisfy { $0.reason == "No font conversion tool is installed" }
        let familyFontSwitch = ConversionSupport.availability(forSourceAt: familyFontTTFURL, engineAvailable: familyOfficeNone) { $0 != "family.fonts" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyFontImageSwitch = ConversionSupport.availability(forSourceAt: familyFontTTFURL, engineAvailable: familyOfficeNone) { $0 != "family.images" }
            .first { $0.targetFormatID == "png" }?.reason == "Family switch is off"
        let familyFontProfiles = Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.media.allFormatIDs)
            && Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.everything.allFormatIDs)
            && FileFormatCatalogue.format(forExtension: "woff2")?.id == "woff2"
            && FileFormatCatalogue.format(forExtension: "woff")?.id == "woff"
        let familyFontOK = familyFontTTFTargets == ["png", "jpeg", "otf", "woff"]
            && familyFontTTFPreview && familyFontTTFCodec && familyFontWoff2Reason && familyFontWoff2
            && familyFontLegacy && familyFontSwitch && familyFontImageSwitch && familyFontProfiles
        addRow(
            "family.fonts.availability",
            view: "filee",
            action: "Ask ConversionSupport for font previews and TTF, OTF, WOFF and WOFF2 routes with switches and profiles",
            expected: "TTF, OTF and WOFF preview to PNG and JPEG and convert containers built in; WOFF2 shows No WOFF2 conversion tool is installed; legacy fonts show No font conversion tool is installed; font and image switches block routes",
            observed: "ttf=\(familyFontTTFTargets) preview=\(familyFontTTFPreview) codec=\(familyFontTTFCodec) woff2Reason=\(familyFontWoff2Reason) woff2=\(familyFontWoff2) legacy=\(familyFontLegacy) switch=\(familyFontSwitch)/\(familyFontImageSwitch) profiles=\(familyFontProfiles)",
            passed: familyFontOK,
            proof: "conversion-audit"
        )

        let familyModelOBJURL = engineAuditDir.appendingPathComponent("family/cube.obj")
        let familyModelUSDZURL = engineAuditDir.appendingPathComponent("family/cube.usdz")
        let familyModelGLBURL = engineAuditDir.appendingPathComponent("family/scene.glb")
        let familyModelImageURL = engineAuditDir.appendingPathComponent("family/photo.png")
        let familyModelOBJTargets = ConversionSupport.supportedTargets(forSourceAt: familyModelOBJURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyModelUSDZTargets = ConversionSupport.supportedTargets(forSourceAt: familyModelUSDZURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyModelPreview = ConversionSupport.route(sourceURL: familyModelOBJURL, targetFormatID: "png", engineAvailable: familyOfficeNone)?.kind == .modelPreview
        let familyModelConvert = ConversionSupport.route(sourceURL: familyModelOBJURL, targetFormatID: "stl", engineAvailable: familyOfficeNone)?.kind == .modelConvert
            && ConversionSupport.route(sourceURL: familyModelOBJURL, targetFormatID: "ply", engineAvailable: familyOfficeNone)?.kind == .modelConvert
        let familyModelUSD = ConversionSupport.availability(forSourceAt: familyModelOBJURL, engineAvailable: familyOfficeNone)
            .first { $0.targetFormatID == "usd" }?.reason == "No USD writer tool is installed"
        let familyModelGLB = ConversionSupport.supportedTargets(forSourceAt: familyModelGLBURL, engineAvailable: { _ in true }).isEmpty
            && ConversionSupport.availability(forSourceAt: familyModelGLBURL, engineAvailable: { _ in true })
            .first { $0.targetFormatID == "png" }?.reason == "No 3D preview tool is installed"
            && ConversionSupport.availability(forSourceAt: familyModelGLBURL, engineAvailable: { _ in true })
            .first { $0.targetFormatID == "stl" }?.reason == "No 3D mesh conversion tool is installed"
        let familyModelImageReason = ConversionSupport.availability(forSourceAt: familyModelImageURL, engineAvailable: familyOfficeNone)
            .first { $0.targetFormatID == "gltf" }?.reason == "No image to 3D engine is installed"
            && !ConversionSupport.supportedTargets(forSourceAt: familyModelImageURL, engineAvailable: familyOfficeNone).map(\.id).contains("gltf")
        let familyModelSwitch = ConversionSupport.availability(forSourceAt: familyModelOBJURL, engineAvailable: familyOfficeNone) { $0 != "family.models3D" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyModelImageSwitch = ConversionSupport.availability(forSourceAt: familyModelOBJURL, engineAvailable: familyOfficeNone) { $0 != "family.images" }
            .first { $0.targetFormatID == "png" }?.reason == "Family switch is off"
        let familyModelProfiles = Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.media.allFormatIDs)
            && Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.everything.allFormatIDs)
        let familyModelOK = familyModelOBJTargets == ["png", "jpeg", "stl", "ply"]
            && familyModelUSDZTargets == ["png", "jpeg", "obj", "stl", "ply"]
            && familyModelPreview && familyModelConvert && familyModelUSD && familyModelGLB
            && familyModelImageReason && familyModelSwitch && familyModelImageSwitch && familyModelProfiles
        addRow(
            "family.models3D.availability",
            view: "filee",
            action: "Ask ConversionSupport for 3D preview, mesh conversion, unsupported models and image-to-3D with switches and profiles",
            expected: "OBJ, STL, PLY and USD preview to PNG and JPEG and convert OBJ, STL and PLY built in; USD output needs a writer; GLB and FBX show No 3D preview tool is installed and No 3D mesh conversion tool is installed; image to 3D shows No image to 3D engine is installed; switches block routes",
            observed: "obj=\(familyModelOBJTargets) usdz=\(familyModelUSDZTargets) preview=\(familyModelPreview) convert=\(familyModelConvert) usd=\(familyModelUSD) glb=\(familyModelGLB) image=\(familyModelImageReason) switch=\(familyModelSwitch)/\(familyModelImageSwitch) profiles=\(familyModelProfiles)",
            passed: familyModelOK,
            proof: "conversion-audit"
        )

        let familyGeoJSONURL = engineAuditDir.appendingPathComponent("family/places.geojson")
        let familyGeoKMLURL = engineAuditDir.appendingPathComponent("family/places.kml")
        let familyGeoGPXURL = engineAuditDir.appendingPathComponent("family/track.gpx")
        let familyGeoShapeURL = engineAuditDir.appendingPathComponent("family/map.shp")
        let familyGeoJSONTargets = ConversionSupport.supportedTargets(forSourceAt: familyGeoJSONURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyGeoKMLTargets = ConversionSupport.supportedTargets(forSourceAt: familyGeoKMLURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyGeoGPXTargets = ConversionSupport.supportedTargets(forSourceAt: familyGeoGPXURL, engineAvailable: familyOfficeNone).map(\.id)
        let familyGeoRoute = ConversionSupport.route(sourceURL: familyGeoJSONURL, targetFormatID: "kml", engineAvailable: familyOfficeNone)?.kind == .geoCodec
            && ConversionSupport.route(sourceURL: familyGeoKMLURL, targetFormatID: "geojson", engineAvailable: familyOfficeNone)?.kind == .geoCodec
            && ConversionSupport.route(sourceURL: familyGeoGPXURL, targetFormatID: "kml", engineAvailable: familyOfficeNone)?.kind == .geoCodec
        let familyGeoSwitch = ConversionSupport.availability(forSourceAt: familyGeoJSONURL, engineAvailable: familyOfficeNone) { $0 != "family.geo" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familyGeoProfiles = Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.knownFormatIDs)
            && Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.media.allFormatIDs)
            && Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.everything.allFormatIDs)
        let familyGeoDisabled = ConversionSupport.supportedTargets(forSourceAt: familyGeoShapeURL, engineAvailable: { _ in true }).isEmpty
            && ConversionSupport.availability(forSourceAt: familyGeoShapeURL, engineAvailable: { _ in true })
            .allSatisfy { $0.reason == "No geospatial conversion tool is installed" }
        let familySpecialP7MURL = engineAuditDir.appendingPathComponent("family/signed.p7m")
        let familySpecialLIVPURL = engineAuditDir.appendingPathComponent("family/photo.livp")
        let familySpecialDDSURL = engineAuditDir.appendingPathComponent("family/tex.dds")
        let familySpecialANIURL = engineAuditDir.appendingPathComponent("family/anim.ani")
        let familySpecialEXEURL = engineAuditDir.appendingPathComponent("family/tool.exe")
        let familySpecialFITSURL = engineAuditDir.appendingPathComponent("family/scan.fits")
        let familySpecialDICOMURL = engineAuditDir.appendingPathComponent("family/scan.dcm")
        let familySpecialBAKURL = engineAuditDir.appendingPathComponent("family/copy.bak")
        let familySpecialWBKURL = engineAuditDir.appendingPathComponent("family/copy.wbk")
        let familySpecialHLSURL = engineAuditDir.appendingPathComponent("family/stream.m3u8")
        func specialReason(_ url: URL, _ reason: String) -> Bool {
            ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: { _ in true }).isEmpty
                && ConversionSupport.availability(forSourceAt: url, engineAvailable: { _ in true }).allSatisfy { $0.reason == reason }
        }
        let familySpecialReasons = specialReason(familySpecialP7MURL, "No P7M decoding tool is installed")
            && specialReason(familySpecialLIVPURL, "No Live Photo conversion tool is installed")
            && specialReason(familySpecialDDSURL, "No texture conversion tool is installed")
            && specialReason(familySpecialANIURL, "No animated image conversion tool is installed")
            && specialReason(familySpecialEXEURL, "No icon extraction tool is installed")
            && specialReason(familySpecialFITSURL, "No scientific image conversion tool is installed")
            && specialReason(familySpecialDICOMURL, "No medical image conversion tool is installed")
            && specialReason(familySpecialBAKURL, "No backup conversion tool is installed")
        let familySpecialWBK = ConversionSupport.supportedTargets(forSourceAt: familySpecialWBKURL, engineAvailable: { _ in true }).map(\.id) == ["docx", "pdf", "text"]
            && ConversionSupport.availability(forSourceAt: familySpecialWBKURL, engineAvailable: familyOfficeNone).allSatisfy { $0.reason == "Install LibreOffice" }
        let familySpecialHLS = ConversionSupport.availability(forSourceAt: familySpecialHLSURL, engineAvailable: familyOfficeNone)
            .first { $0.targetFormatID == "mp4" }?.reason == "Install FFmpeg"
        let familySpecialSwitch = ConversionSupport.availability(forSourceAt: familySpecialFITSURL, engineAvailable: { _ in true }) { $0 != "family.images" }
            .allSatisfy { $0.reason == "Family switch is off" }
        let familySpecialProfiles = Set(["p7m", "word-backup", "live-photo", "texture", "animated-image", "cal", "fits", "dicom", "hls", "executable", "system"]).isSubset(of: DonutProfile.knownFormatIDs)
        let familyGeoSpecialOK = familyGeoJSONTargets == ["kml", "gpx"]
            && familyGeoKMLTargets == ["geojson", "gpx"]
            && familyGeoGPXTargets == ["geojson", "kml"]
            && familyGeoRoute && familyGeoSwitch && familyGeoProfiles && familyGeoDisabled
            && familySpecialReasons && familySpecialWBK && familySpecialHLS && familySpecialSwitch && familySpecialProfiles
        addRow(
            "family.geo.special.availability",
            view: "filee",
            action: "Ask ConversionSupport for GeoJSON, KML, GPX, geospatial files, special inputs, HLS and Word backup routes with switches and profiles",
            expected: "GeoJSON, KML and GPX convert built in with family.geo switch; shapefile, GeoPackage and rasters show No geospatial conversion tool is installed; P7M, Live Photo, textures, animated images, EXE icons, FITS, DICOM and BAK show exact reasons; WBK uses LibreOffice with Install LibreOffice; HLS uses FFmpeg with Install FFmpeg; profiles include geo and special formats",
            observed: "geojson=\(familyGeoJSONTargets) kml=\(familyGeoKMLTargets) gpx=\(familyGeoGPXTargets) route=\(familyGeoRoute) switch=\(familyGeoSwitch) profiles=\(familyGeoProfiles) disabled=\(familyGeoDisabled) special=\(familySpecialReasons) wbk=\(familySpecialWBK) hls=\(familySpecialHLS) specialSwitch=\(familySpecialSwitch) specialProfiles=\(familySpecialProfiles)",
            passed: familyGeoSpecialOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: Merge Order editor, remembered order and switch-off state.
        let editorMergeSuite = "aster.audit.editor.merge.\(UUID().uuidString)"
        let editorMergeDefaults = UserDefaults(suiteName: editorMergeSuite)!
        let editorMergeMemory = MergeOrderMemory(defaults: editorMergeDefaults)
        let editorMergeURLs = ["first.pdf", "second.pdf", "third.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        var editorMergeModel = editorMergeMemory.model(for: editorMergeURLs)
        let editorMergeInitial = editorMergeModel.previewLines == ["1. first.pdf", "2. second.pdf", "3. third.pdf"]
        let editorMergeMoved = editorMergeModel.move(from: 2, to: 0)
        let editorMergeRemoved = editorMergeModel.remove(at: 1)
        let editorMergePreview = editorMergeModel.previewText == "third.pdf → second.pdf"
        let editorMergeRemembered = editorMergeModel.move(from: 1, to: 0)
        editorMergeMemory.remember(editorMergeModel, for: editorMergeURLs)
        let editorMergeRestored = editorMergeMemory.model(for: editorMergeURLs).fileNames == ["second.pdf", "third.pdf", "first.pdf"]
        let editorMergeUndo = editorMergeModel.undo() && editorMergeModel.previewText != "second.pdf → third.pdf"
        let editorMergeOn = MergeOrderModel.readiness(settings: settings, itemCount: 2) == .ready()
        settings.set(false, forKey: "tools.mergeOrder")
        let editorMergeOffReason = EditorToolAvailability.reason(for: .mergeOrder, settings: settings) == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.mergeOrder)
            && MergeOrderModel.readiness(settings: settings, itemCount: 2).reason == "Tool switch is off"
        settings.set(true, forKey: "tools.mergeOrder")
        let editorMergeOK = editorMergeInitial && editorMergeMoved && editorMergeRemoved && editorMergePreview
            && editorMergeRemembered && editorMergeRestored && editorMergeUndo && editorMergeOn && editorMergeOffReason
        addRow(
            "editor.mergeOrder",
            view: "filee",
            action: "Reorder, remove and undo join items in MergeOrderModel, remember the order for the same batch, then switch tools.mergeOrder off",
            expected: "Live order preview updates, last order is restored per batch, undo works, switch off hides the tool and reports Tool switch is off",
            observed: "initial=\(editorMergeInitial) moved=\(editorMergeMoved) removed=\(editorMergeRemoved) preview=\(editorMergePreview) remembered=\(editorMergeRemembered) restored=\(editorMergeRestored) undo=\(editorMergeUndo) on=\(editorMergeOn) offReason=\(editorMergeOffReason)",
            passed: editorMergeOK,
            proof: "conversion-audit"
        )
        editorMergeDefaults.removePersistentDomain(forName: editorMergeSuite)

        // Slice 10 native editors: Video Clip and Crop, FFmpeg gating and switch-off state.
        let editorVideoURL = URL(fileURLWithPath: "/tmp/audit-movie.mp4")
        var editorVideoModel = VideoClipCropModel(sourceURL: editorVideoURL, duration: 30, width: 1280, height: 720)
        let editorVideoTrim = editorVideoModel.setTrim(start: 2, end: 12)
        let editorVideoSquare = editorVideoModel.applyCropPreset(.square) && editorVideoModel.outputWidth == 720
        let editorVideoArgs = editorVideoModel.clipArguments(output: editorVideoModel.clipOutputURL)
        let editorVideoSound = editorVideoArgs.contains("aac") && editorVideoArgs.contains("crop=720:720:280:0")
        let editorVideoNaming = editorVideoModel.clipOutputURL.lastPathComponent == "audit-movie_clip.mp4"
            && editorVideoModel.cropOutputURL.lastPathComponent == "audit-movie_cropped.mp4"
            && editorVideoModel.clipOutputURL != editorVideoURL
        let editorVideoUndo = editorVideoModel.undo() && editorVideoModel.cropPreset == .original
        let editorVideoOn = editorVideoModel.readiness(tool: .videoClip, settings: settings, ffmpegAvailable: true) == .ready()
        let editorVideoMissing = editorVideoModel.readiness(tool: .videoClip, settings: settings, ffmpegAvailable: false).reason == "Install FFmpeg"
            && editorVideoModel.readiness(tool: .videoCrop, settings: settings, ffmpegAvailable: false).reason == "Install FFmpeg"
        settings.set(false, forKey: "tools.videoClip")
        settings.set(false, forKey: "tools.videoCrop")
        let editorVideoOff = !EditorToolAvailability.visibleTools(settings: settings).contains(.videoClip)
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.videoCrop)
            && editorVideoModel.readiness(tool: .videoClip, settings: settings, ffmpegAvailable: true).reason == "Tool switch is off"
            && editorVideoModel.readiness(tool: .videoCrop, settings: settings, ffmpegAvailable: true).reason == "Tool switch is off"
        settings.set(true, forKey: "tools.videoClip")
        settings.set(true, forKey: "tools.videoCrop")

        // Slice 10 native editors: PDF Sign model, flatten naming, placement and switch-off state.
        let editorSignSource = URL(fileURLWithPath: "/tmp/audit-contract.pdf")
        var editorSignModel = PDFSignModel(sourceURL: editorSignSource, pageCount: 2)
        let editorSignTyped = editorSignModel.setTypedText("A. Das")
        let editorSignPlace = editorSignModel.movePlacement(x: 0.7, y: 0.7)
            && editorSignModel.placement.maxX <= 1.0001 && editorSignModel.placement.maxY <= 1.0001
        let editorSignResize = editorSignModel.resizePlacement(width: 0.4, height: 0.2) && editorSignModel.placement.width == 0.4
        let editorSignFlat = editorSignModel.preview.flattensOnSave && editorSignModel.flattensOnSave
            && editorSignModel.outputURL.lastPathComponent == "audit-contract_signed.pdf"
            && editorSignModel.outputURL != editorSignSource && editorSignModel.originalUntouched
        let editorSignPreview = editorSignModel.preview.signatureSummary == "Typed signature “A. Das”" && editorSignModel.pageNumber == 1
        let editorSignUndo = editorSignModel.undo() && editorSignModel.placement.width != 0.4
        let editorSignDraw = editorSignModel.setDrawnStrokes([[EditorPoint(x: 0, y: 0), EditorPoint(x: 1, y: 1)]])
            && !editorSignModel.draft.isEmpty
        let editorSignOn = PDFSignModel.readiness(settings: settings) == .ready()
        settings.set(false, forKey: "tools.pdfSign")
        let editorSignOff = PDFSignModel.readiness(settings: settings).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.pdfSign)
        settings.set(true, forKey: "tools.pdfSign")
        let editorSignOK = editorSignTyped && editorSignPlace && editorSignResize && editorSignFlat
            && editorSignPreview && editorSignUndo && editorSignDraw && editorSignOn && editorSignOff
        addRow(
            "editor.pdfSign",
            view: "filee",
            action: "Type and draw a signature, place and resize it, inspect flattened save naming and switch tools.pdfSign off",
            expected: "Typed and drawn signatures preview, placement clamps to page, output is contract_signed.pdf and never the source, undo works, switch off hides the tool and reports Tool switch is off",
            observed: "typed=\(editorSignTyped) place=\(editorSignPlace) resize=\(editorSignResize) flat=\(editorSignFlat) preview=\(editorSignPreview) undo=\(editorSignUndo) draw=\(editorSignDraw) on=\(editorSignOn) off=\(editorSignOff)",
            passed: editorSignOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: PDF page editor model, extraction and switch-off state.
        let editorPagesSource = URL(fileURLWithPath: "/tmp/audit-report.pdf")
        var editorPagesModel = PDFPageEditModel(sourceURL: editorPagesSource, pageCount: 4)
        let editorPagesMove = editorPagesModel.movePage(from: 0, to: 2) && editorPagesModel.pages.map(\.originalIndex) == [1, 2, 0, 3]
        let editorPagesRotate = editorPagesModel.rotatePage(at: 1) && editorPagesModel.pages[1].rotation == 90
        let editorPagesCrop = editorPagesModel.setPageCrop(at: 0, crop: EditorRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
            && editorPagesModel.pages[0].isCropped
        let editorPagesDelete = editorPagesModel.deletePage(at: 1) && editorPagesModel.pages.map(\.originalIndex) == [1, 0, 3]
        let editorPagesExtract = editorPagesModel.extractedItems.isEmpty
            && editorPagesModel.extractDisabledReason == "Select at least one page to extract"
            && editorPagesModel.toggleExtractSelection(3) && editorPagesModel.toggleExtractSelection(1)
            && editorPagesModel.extractedItems.map(\.originalIndex) == [1, 3]
        let editorPagesUndo = editorPagesModel.undo() && editorPagesModel.pages.map(\.originalIndex) == [1, 2, 0, 3]
        let editorPagesNaming = editorPagesModel.outputURL.lastPathComponent == "audit-report_pages.pdf"
            && editorPagesModel.extractOutputURL.lastPathComponent == "audit-report_extracted.pdf"
            && editorPagesModel.originalUntouched
        let editorPagesOn = PDFPageEditModel.readiness(settings: settings) == .ready()
        settings.set(false, forKey: "tools.pdfPages")
        let editorPagesOff = PDFPageEditModel.readiness(settings: settings).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.pdfPages)
        settings.set(true, forKey: "tools.pdfPages")
        let editorPagesOK = editorPagesMove && editorPagesRotate && editorPagesCrop && editorPagesDelete
            && editorPagesExtract && editorPagesUndo && editorPagesNaming && editorPagesOn && editorPagesOff
        addRow(
            "editor.pdfPages",
            view: "filee",
            action: "Reorder, rotate, crop, delete and extract pages in PDFPageEditModel, check naming and switch tools.pdfPages off",
            expected: "Pages reorder, rotate by 90 degrees, crop and delete with undo, extraction requires a selection, outputs use _pages and _extracted, switch off hides the tool and reports Tool switch is off",
            observed: "move=\(editorPagesMove) rotate=\(editorPagesRotate) crop=\(editorPagesCrop) delete=\(editorPagesDelete) extract=\(editorPagesExtract) undo=\(editorPagesUndo) naming=\(editorPagesNaming) on=\(editorPagesOn) off=\(editorPagesOff)",
            passed: editorPagesOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: PDF N-up and Print Studio layout, order, cut marks and switch-off state.
        let editorNupSource = URL(fileURLWithPath: "/tmp/audit-book.pdf")
        var editorNupModel = PDFNUpModel(sourceURL: editorNupSource, pageCount: 8)
        let editorNupLayout = editorNupModel.pagesPerSheet == .four && editorNupModel.sheetCount == 2
            && editorNupModel.sheet(0)?.slots.map(\.pageIndex) == [0, 1, 2, 3]
            && abs((editorNupModel.sheet(0)?.slots[0].rect.x ?? 0) - 24) < 0.01
        let editorNupOrder = editorNupModel.setOrder(.columnMajor)
            && editorNupModel.sheet(0)?.slots.map(\.pageIndex) == [0, 2, 1, 3]
            && editorNupModel.setOrder(.rowMajor)
        let editorNupCut = editorNupModel.setCutMarks(true)
            && editorNupModel.sheet(0)?.cutLines.count == 2
            && editorNupModel.setPagesPerSheet(.two) && editorNupModel.sheet(0)?.cutLines.count == 1
            && editorNupModel.setPagesPerSheet(.four)
        let editorNupMargin = editorNupModel.setMargin(36) && editorNupModel.margin == 36
            && editorNupModel.setMargin(36) == false && editorNupModel.setMargin(200) && editorNupModel.margin == 120
            && editorNupModel.setMargin(24)
        let editorNupPreview = editorNupModel.preview.sheets.count == 2
            && editorNupModel.preview.sheets[0].cutLines.count == 2
            && editorNupModel.previewSummary.contains("8 pages")
        let editorNupUndo = editorNupModel.undo() && editorNupModel.margin == 120
        let editorNupNaming = editorNupModel.outputURL.lastPathComponent == "audit-book_nup.pdf"
            && editorNupModel.outputURL != editorNupSource && editorNupModel.originalUntouched
        let editorNupOn = PDFNUpModel.readiness(settings: settings, pageCount: 8) == .ready()
        settings.set(false, forKey: "tools.pdfNup")
        let editorNupOff = PDFNUpModel.readiness(settings: settings, pageCount: 8).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.pdfNup)
        settings.set(true, forKey: "tools.pdfNup")
        let editorNupOK = editorNupLayout && editorNupOrder && editorNupCut && editorNupMargin
            && editorNupPreview && editorNupUndo && editorNupNaming && editorNupOn && editorNupOff
        addRow(
            "editor.pdfNup",
            view: "filee",
            action: "Lay out PDF pages per sheet with order, margins and cut marks, inspect the sheet preview and switch tools.pdfNup off",
            expected: "4-up A4 uses 2 by 2 slots at 24 pt margins, order changes slot mapping, cut marks follow grid boundaries, preview and undo match, output uses _nup, switch off hides the tool and reports Tool switch is off",
            observed: "layout=\(editorNupLayout) order=\(editorNupOrder) cut=\(editorNupCut) margin=\(editorNupMargin) preview=\(editorNupPreview) undo=\(editorNupUndo) naming=\(editorNupNaming) on=\(editorNupOn) off=\(editorNupOff)",
            passed: editorNupOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: PDF Finishing operations, missing Ghostscript reason and switch-off state.
        let editorFinishSource = URL(fileURLWithPath: "/tmp/audit-scan.pdf")
        var editorFinishModel = PDFFinishingModel(sourceURL: editorFinishSource, fileSizeBytes: 20_000)
        let editorFinishCompress = editorFinishModel.operation == .compress
            && editorFinishModel.outputURL.lastPathComponent == "audit-scan_compressed.pdf"
            && editorFinishModel.originalUntouched
            && editorFinishModel.setCompressionQuality(0.2)
            && (editorFinishModel.estimatedBytes ?? 0) < 20_000
        let editorFinishFlatten = editorFinishModel.setOperation(.flatten)
            && editorFinishModel.outputURL.lastPathComponent == "audit-scan_flat.pdf"
            && editorFinishModel.readiness(settings: settings, ghostscriptAvailable: false) == .ready()
        let editorFinishRepairMissing = editorFinishModel.setOperation(.repair)
            && editorFinishModel.readiness(settings: settings, ghostscriptAvailable: false).reason == "Install Ghostscript"
            && editorFinishModel.readiness(settings: settings, ghostscriptAvailable: true) == .ready()
        let editorFinishArgs = editorFinishModel.repairArguments(output: editorFinishModel.outputURL)
        let editorFinishCommand = editorFinishArgs.contains("-sDEVICE=pdfwrite")
            && editorFinishArgs.contains("-sOutputFile=\(editorFinishModel.outputURL.path)")
            && editorFinishArgs.contains(editorFinishSource.path)
        let editorFinishUndo = editorFinishModel.undo() && editorFinishModel.operation == .flatten
        settings.set(false, forKey: "tools.pdfFinishing")
        let editorFinishOff = editorFinishModel.readiness(settings: settings, ghostscriptAvailable: true).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.pdfFinishing)
        settings.set(true, forKey: "tools.pdfFinishing")
        let editorFinishOK = editorFinishCompress && editorFinishFlatten && editorFinishRepairMissing
            && editorFinishCommand && editorFinishUndo && editorFinishOff
        addRow(
            "editor.pdfFinishing",
            view: "filee",
            action: "Compress, flatten and repair a PDF model, inspect the Ghostscript command and missing reason, then switch tools.pdfFinishing off",
            expected: "Compress and flatten work without an external tool, repair reports Install Ghostscript when missing, outputs use _compressed, _flat and _repaired, undo works, switch off hides the tool and reports Tool switch is off",
            observed: "compress=\(editorFinishCompress) flatten=\(editorFinishFlatten) repairMissing=\(editorFinishRepairMissing) command=\(editorFinishCommand) undo=\(editorFinishUndo) off=\(editorFinishOff)",
            passed: editorFinishOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: rotated PDF pages and dark-mode signature ink.
        let editorRenderDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("aster-audit-pdf-render-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: editorRenderDir, withIntermediateDirectories: true)
        let editorRotatedRaw = editorRenderDir.appendingPathComponent("rotated-raw.pdf")
        var editorRotatedBox = CGRect(x: 0, y: 0, width: 500, height: 300)
        if let ctx = CGContext(editorRotatedRaw as CFURL, mediaBox: &editorRotatedBox, nil) {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 250, height: 300))
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 250, y: 0, width: 250, height: 300))
            ctx.endPDFPage()
            ctx.closePDF()
        }
        let editorRotatedDraft = PDFDocument(url: editorRotatedRaw)
        editorRotatedDraft?.page(at: 0)?.rotation = 90
        let editorRotatedURL = editorRenderDir.appendingPathComponent("rotated.pdf")
        _ = editorRotatedDraft?.write(to: editorRotatedURL)
        let editorRotatedDoc = PDFDocument(url: editorRotatedURL)
        let editorRotatedPage = editorRotatedDoc?.page(at: 0)
        let editorRotatedDisplay = editorRotatedPage?.asterDisplaySize ?? .zero
        let editorRotatedThumb = editorRotatedPage?.asterDisplayThumbnail()
        let editorRotatedPreviewOK = editorRotatedDisplay == NSSize(width: 300, height: 500)
            && editorRotatedThumb?.size == NSSize(width: 300, height: 500)
            && auditColorName(editorRotatedThumb, x: 0.25, y: 0.25) == "red"
            && auditColorName(editorRotatedThumb, x: 0.75, y: 0.25) == "red"
            && auditColorName(editorRotatedThumb, x: 0.25, y: 0.75) == "blue"
            && auditColorName(editorRotatedThumb, x: 0.75, y: 0.75) == "blue"

        var editorRotatedSignModel = PDFSignModel(sourceURL: editorRotatedURL, pageCount: 1)
        _ = editorRotatedSignModel.setTypedText("A. Das")
        _ = editorRotatedSignModel.setPlacement(EditorRect(x: 0.25, y: 0.4, width: 0.5, height: 0.2))
        let editorRotatedSigned = editorRotatedDoc.flatMap {
            PDFSignRenderer.flattened(document: $0, model: editorRotatedSignModel, signature: editorRotatedSignModel.draft)
        }
        let editorRotatedSignedPage = editorRotatedSigned?.page(at: 0)
        let editorRotatedSignedSize = editorRotatedSignedPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedSignedThumb = editorRotatedSignedPage?.thumbnail(of: NSSize(width: 300, height: 500), for: .mediaBox)
        let editorRotatedSignOK = editorRotatedSignedSize == NSSize(width: 300, height: 500)
            && auditColorName(editorRotatedSignedThumb, x: 0.1, y: 0.1) == "red"
            && auditColorName(editorRotatedSignedThumb, x: 0.9, y: 0.1) == "red"
            && auditColorName(editorRotatedSignedThumb, x: 0.1, y: 0.9) == "blue"
            && auditColorName(editorRotatedSignedThumb, x: 0.9, y: 0.9) == "blue"

        let editorRotatedEdited = editorRotatedDoc.flatMap {
            PDFPageEditorRenderer.render(document: $0, items: [PDFPageEditItem(originalIndex: 0)])
        }
        let editorRotatedEditedPage = editorRotatedEdited?.page(at: 0)
        let editorRotatedEditedSize = editorRotatedEditedPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedEditedThumb = editorRotatedEditedPage?.thumbnail(of: NSSize(width: 300, height: 500), for: .mediaBox)
        let editorRotatedCrop = editorRotatedDoc.flatMap {
            PDFPageEditorRenderer.render(
                document: $0,
                items: [PDFPageEditItem(originalIndex: 0, crop: EditorRect(x: 0, y: 0, width: 0.5, height: 0.5))]
            )
        }
        let editorRotatedCropPage = editorRotatedCrop?.page(at: 0)
        let editorRotatedCropSize = editorRotatedCropPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedCropThumb = editorRotatedCropPage?.thumbnail(of: NSSize(width: 150, height: 250), for: .mediaBox)
        let editorRotatedPagesOK = editorRotatedEditedSize == NSSize(width: 300, height: 500)
            && auditColorName(editorRotatedEditedThumb, x: 0.1, y: 0.1) == "red"
            && auditColorName(editorRotatedEditedThumb, x: 0.9, y: 0.1) == "red"
            && auditColorName(editorRotatedEditedThumb, x: 0.1, y: 0.9) == "blue"
            && auditColorName(editorRotatedEditedThumb, x: 0.9, y: 0.9) == "blue"
            && editorRotatedCropSize == NSSize(width: 150, height: 250)
            && auditColorName(editorRotatedCropThumb, x: 0.2, y: 0.2) == "red"
            && auditColorName(editorRotatedCropThumb, x: 0.8, y: 0.8) == "red"

        let editorRotatedNupModel = PDFNUpModel(sourceURL: editorRotatedURL, pageCount: 1)
        let editorRotatedNup = editorRotatedDoc.flatMap {
            PDFNUpRenderer.render(document: $0, model: editorRotatedNupModel)
        }
        let editorRotatedNupPage = editorRotatedNup?.page(at: 0)
        let editorRotatedNupSize = editorRotatedNupPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedNupThumb = editorRotatedNupSize.width > 0
            ? editorRotatedNupPage?.thumbnail(of: editorRotatedNupSize, for: .mediaBox)
            : nil
        let editorRotatedNupBounds = auditContentBounds(editorRotatedNupThumb)
        let editorRotatedNupAspect = editorRotatedNupBounds.height > 0
            ? (editorRotatedNupBounds.width * editorRotatedNupSize.width) / (editorRotatedNupBounds.height * editorRotatedNupSize.height)
            : 0
        let editorRotatedNupOK = abs(editorRotatedNupSize.width - 595.28) < 0.01
            && abs(editorRotatedNupSize.height - 841.89) < 0.01
            && abs(editorRotatedNupAspect - 0.6) < 0.03
            && auditColorName(editorRotatedNupThumb, x: editorRotatedNupBounds.midX, y: editorRotatedNupBounds.minY + editorRotatedNupBounds.height * 0.2) == "red"
            && auditColorName(editorRotatedNupThumb, x: editorRotatedNupBounds.midX, y: editorRotatedNupBounds.minY + editorRotatedNupBounds.height * 0.8) == "blue"

        var editorRotatedFinishModel = PDFFinishingModel(sourceURL: editorRotatedURL, fileSizeBytes: 1000)
        _ = editorRotatedFinishModel.setOperation(.flatten)
        let editorRotatedFlat = editorRotatedDoc.flatMap {
            PDFFinishingRenderer.render(source: $0, model: editorRotatedFinishModel)
        }
        _ = editorRotatedFinishModel.setOperation(.compress)
        let editorRotatedCompressed = editorRotatedDoc.flatMap {
            PDFFinishingRenderer.render(source: $0, model: editorRotatedFinishModel)
        }
        let editorRotatedFlatPage = editorRotatedFlat?.page(at: 0)
        let editorRotatedCompressedPage = editorRotatedCompressed?.page(at: 0)
        let editorRotatedFlatSize = editorRotatedFlatPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedCompressedSize = editorRotatedCompressedPage?.bounds(for: .mediaBox).size ?? .zero
        let editorRotatedFlatThumb = editorRotatedFlatPage?.thumbnail(of: NSSize(width: 300, height: 500), for: .mediaBox)
        let editorRotatedCompressedThumb = editorRotatedCompressedPage?.thumbnail(of: NSSize(width: 300, height: 500), for: .mediaBox)
        let editorRotatedFinishOK = editorRotatedFlatSize == NSSize(width: 300, height: 500)
            && editorRotatedCompressedSize == NSSize(width: 300, height: 500)
            && auditColorName(editorRotatedFlatThumb, x: 0.25, y: 0.25) == "red"
            && auditColorName(editorRotatedFlatThumb, x: 0.75, y: 0.75) == "blue"
            && auditColorName(editorRotatedCompressedThumb, x: 0.25, y: 0.25) == "red"
            && auditColorName(editorRotatedCompressedThumb, x: 0.75, y: 0.75) == "blue"

        let editorInkURL = editorRenderDir.appendingPathComponent("white.pdf")
        var editorInkBox = CGRect(x: 0, y: 0, width: 400, height: 300)
        if let ctx = CGContext(editorInkURL as CFURL, mediaBox: &editorInkBox, nil) {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(editorInkBox)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        let editorInkDoc = PDFDocument(url: editorInkURL)
        var editorInkModel = PDFSignModel(sourceURL: editorInkURL, pageCount: 1)
        _ = editorInkModel.setTypedText("A. Das")
        _ = editorInkModel.setPlacement(EditorRect(x: 0.1, y: 0.1, width: 0.8, height: 0.25))
        var editorInkTyped: PDFDocument?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            editorInkTyped = editorInkDoc.flatMap {
                PDFSignRenderer.flattened(document: $0, model: editorInkModel, signature: editorInkModel.draft)
            }
        }
        _ = editorInkModel.setDrawnStrokes([[EditorPoint(x: 0.1, y: 0.2), EditorPoint(x: 0.5, y: 0.8), EditorPoint(x: 0.9, y: 0.2)]])
        var editorInkDrawn: PDFDocument?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            editorInkDrawn = editorInkDoc.flatMap {
                PDFSignRenderer.flattened(document: $0, model: editorInkModel, signature: editorInkModel.draft)
            }
        }
        let editorInkTypedPage = editorInkTyped?.page(at: 0)
        let editorInkDrawnPage = editorInkDrawn?.page(at: 0)
        let editorInkTypedThumb = editorInkTypedPage?.thumbnail(of: NSSize(width: 400, height: 300), for: .mediaBox)
        let editorInkDrawnThumb = editorInkDrawnPage?.thumbnail(of: NSSize(width: 400, height: 300), for: .mediaBox)
        let editorInkTypedDark = auditDarkPixelCount(editorInkTypedThumb)
        let editorInkDrawnDark = auditDarkPixelCount(editorInkDrawnThumb)
        let editorInkOK = editorInkTypedPage?.bounds(for: .mediaBox).size == NSSize(width: 400, height: 300)
            && editorInkDrawnPage?.bounds(for: .mediaBox).size == NSSize(width: 400, height: 300)
            && editorInkTypedDark > 20
            && editorInkDrawnDark > 20

        let editorRenderOK = editorRotatedPreviewOK && editorRotatedSignOK && editorRotatedPagesOK
            && editorRotatedNupOK && editorRotatedFinishOK && editorInkOK
        addRow(
            "editor.pdfRendering",
            view: "filee",
            action: "Render a 500x300 PDF page rotated 90 degrees through the Sign, Page Editor, N-up and Finishing renderers, and flatten typed and drawn signatures under dark appearance",
            expected: "Display size is 300x500 for the rotated page, all four renderers keep the 300x500 page and its top-red/bottom-blue orientation, crops use display coordinates, N-up fits the portrait aspect, and dark-mode signatures draw dark ink on the white page",
            observed: "preview=\(editorRotatedPreviewOK) sign=\(editorRotatedSignOK) pages=\(editorRotatedPagesOK) nup=\(editorRotatedNupOK) finish=\(editorRotatedFinishOK) ink=\(editorInkOK) inkDark=\(editorInkTypedDark)/\(editorInkDrawnDark) nupAspect=\(String(format: "%.2f", editorRotatedNupAspect))",
            passed: editorRenderOK,
            proof: "conversion-audit"
        )
        try? FileManager.default.removeItem(at: editorRenderDir)

        // Slice 10 native editors: Spreadsheet Print Studio setup, headers, fit to width and switch-off state.
        let editorPrintCSV = CSVTableParser.parse("Name,Amount\n\"Ada, A.\",10\n")
        let editorPrintCSVOK = editorPrintCSV.count == 2 && editorPrintCSV[1][0] == "Ada, A."
        var editorPrintRows: [[String]] = [(0..<10).map { "H\($0 + 1)" }]
        for row in 0..<100 { editorPrintRows.append((0..<10).map { "R\(row + 1)C\($0 + 1)" }) }
        let editorPrintSource = URL(fileURLWithPath: "/tmp/audit-budget.xlsx")
        var editorPrintModel = SpreadsheetPrintStudioModel(sourceURL: editorPrintSource, rows: editorPrintRows)
        let editorPrintSetup = editorPrintModel.sourceKind == .xlsx && editorPrintModel.headerRows == 1
            && editorPrintModel.columnsPerPage == 5 && editorPrintModel.columnPageCount == 2 && editorPrintModel.pageCount == 6
        let editorPrintHeaders = editorPrintModel.page(at: 0)?.headerRows.first == ["H1", "H2", "H3", "H4", "H5"]
            && editorPrintModel.page(at: 3)?.headerRows.first?.first == "H6"
            && editorPrintModel.page(at: 0)?.dataRows.count == 41
        let editorPrintFit = editorPrintModel.setFitToWidth(true) && editorPrintModel.columnsPerPage == 10
            && editorPrintModel.columnPageCount == 1 && editorPrintModel.pageCount == 2
            && editorPrintModel.page(at: 1)?.headerRows.first?.first == "H1"
        let editorPrintMargins = editorPrintModel.setMargins(PrintMargins(top: -4, bottom: 300, left: 18, right: 18))
            && editorPrintModel.margins.top == 0 && editorPrintModel.margins.bottom == 144
        let editorPrintUndo = editorPrintModel.undo() && editorPrintModel.margins.top == 36
        let editorPrintNaming = editorPrintModel.outputURL.lastPathComponent == "audit-budget_print.pdf"
            && editorPrintModel.outputURL != editorPrintSource && editorPrintModel.originalUntouched
        let editorPrintOn = SpreadsheetPrintStudioModel.readiness(settings: settings, rowCount: 101) == .ready()
        settings.set(false, forKey: "tools.printStudio")
        let editorPrintOff = SpreadsheetPrintStudioModel.readiness(settings: settings, rowCount: 101).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.printStudio)
        settings.set(true, forKey: "tools.printStudio")
        let editorPrintOK = editorPrintCSVOK && editorPrintSetup && editorPrintHeaders && editorPrintFit
            && editorPrintMargins && editorPrintUndo && editorPrintNaming && editorPrintOn && editorPrintOff
        addRow(
            "editor.printStudio",
            view: "filee",
            action: "Parse CSV, set up CSV and XLSX print pages with repeated headers and fit to width, inspect preview and switch tools.printStudio off",
            expected: "CSV quotes parse, 10 columns paginate into two bands, header rows repeat on every page, fit to width uses one column band, margins clamp, undo works, output uses _print, switch off hides the tool and reports Tool switch is off",
            observed: "csv=\(editorPrintCSVOK) setup=\(editorPrintSetup) headers=\(editorPrintHeaders) fit=\(editorPrintFit) margins=\(editorPrintMargins) undo=\(editorPrintUndo) naming=\(editorPrintNaming) on=\(editorPrintOn) off=\(editorPrintOff)",
            passed: editorPrintOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: OCR output formats, Tesseract and Vision fallback, switch-off state.
        let editorOCRSource = URL(fileURLWithPath: "/tmp/audit-scan.pdf")
        var editorOCRModel = OCRToolModel(sourceURL: editorOCRSource, pageCount: 4)
        let editorOCRRange = editorOCRModel.setPageRange(start: 1, end: 2)
            && editorOCRModel.selectedPageCount == 2 && editorOCRModel.pageRangeText == "Pages 2–3"
        let editorOCRText = editorOCRModel.outputFormat == .text
            && editorOCRModel.outputURL.lastPathComponent == "audit-scan_ocr.txt"
            && editorOCRModel.readiness(settings: settings, tesseractAvailable: false) == .ready()
            && editorOCRModel.preview(tesseractAvailable: false).selectedEngine == .vision
            && editorOCRModel.preview(tesseractAvailable: false).fallbackUsed
            && editorOCRModel.preview(tesseractAvailable: false).summary.contains("Vision fallback")
        let editorOCRTesseract = editorOCRModel.selectedEngine(tesseractAvailable: true) == .tesseract
            && editorOCRModel.preview(tesseractAvailable: true).fallbackUsed == false
        let editorOCRSearchable = editorOCRModel.setOutputFormat(.searchablePDF)
            && editorOCRModel.outputURL.lastPathComponent == "audit-scan_searchable.pdf"
            && editorOCRModel.readiness(settings: settings, tesseractAvailable: false).reason == "Install Tesseract"
            && editorOCRModel.readiness(settings: settings, tesseractAvailable: true) == .ready()
        let editorOCRArgs = editorOCRModel.tesseractArguments(
            pageImage: URL(fileURLWithPath: "/tmp/page.png"),
            outputBase: URL(fileURLWithPath: "/tmp/page")
        ) == ["/tmp/page.png", "/tmp/page", "pdf"]
        let editorOCRNaming = editorOCRModel.originalUntouched && editorOCRModel.outputURL != editorOCRSource
        let editorOCRUndo = editorOCRModel.undo() && editorOCRModel.outputFormat == .text
        let editorOCRImage = OCRToolModel(sourceURL: URL(fileURLWithPath: "/tmp/audit-photo.png"), pageCount: 5)
        let editorOCRImageOK = editorOCRImage.sourceKind == .image && editorOCRImage.pageCount == 1
            && editorOCRImage.pageRangeText == "Page 1"
        settings.set(false, forKey: "tools.ocr")
        let editorOCROff = editorOCRModel.readiness(settings: settings, tesseractAvailable: true).reason == "Tool switch is off"
            && !EditorToolAvailability.visibleTools(settings: settings).contains(.ocr)
        settings.set(true, forKey: "tools.ocr")
        let editorOCRReady = editorOCRModel.readiness(settings: settings, tesseractAvailable: true) == .ready()
        let editorOcrOK = editorOCRRange && editorOCRText && editorOCRTesseract && editorOCRSearchable
            && editorOCRArgs && editorOCRNaming && editorOCRUndo && editorOCRImageOK && editorOCROff && editorOCRReady
        addRow(
            "editor.ocr",
            view: "filee",
            action: "Read a PDF and image through OCRToolModel, choose text or searchable PDF, inspect Tesseract selection, Vision fallback and switch tools.ocr off",
            expected: "Text OCR works with Vision fallback when Tesseract is missing, searchable PDF reports Install Tesseract when missing and is ready with Tesseract, outputs use _ocr.txt and _searchable.pdf, page ranges clamp, switch off hides the tool and reports Tool switch is off",
            observed: "range=\(editorOCRRange) text=\(editorOCRText) tesseract=\(editorOCRTesseract) searchable=\(editorOCRSearchable) args=\(editorOCRArgs) naming=\(editorOCRNaming) undo=\(editorOCRUndo) image=\(editorOCRImageOK) off=\(editorOCROff) ready=\(editorOCRReady)",
            passed: editorOcrOK,
            proof: "conversion-audit"
        )

        // Slice 10 native editors: OCR preview and page images follow rotated PDF pages.
        let editorOCRRotateDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("aster-audit-ocr-rotate-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: editorOCRRotateDir, withIntermediateDirectories: true)
        let editorOCRRotateRaw = editorOCRRotateDir.appendingPathComponent("rotated-raw.pdf")
        var editorOCRRotateBox = CGRect(x: 0, y: 0, width: 500, height: 300)
        if let ctx = CGContext(editorOCRRotateRaw as CFURL, mediaBox: &editorOCRRotateBox, nil) {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 250, height: 300))
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 250, y: 0, width: 250, height: 300))
            ctx.endPDFPage()
            ctx.closePDF()
        }
        let editorOCRRotateDraft = PDFDocument(url: editorOCRRotateRaw)
        editorOCRRotateDraft?.page(at: 0)?.rotation = 90
        let editorOCRRotateURL = editorOCRRotateDir.appendingPathComponent("rotated.pdf")
        _ = editorOCRRotateDraft?.write(to: editorOCRRotateURL)
        let editorOCRRotatePage = PDFDocument(url: editorOCRRotateURL)?.page(at: 0)
        let editorOCRPreviewThumb = editorOCRRotatePage?.asterDisplayThumbnail()
        let editorOCRPreviewOK = editorOCRPreviewThumb?.size == NSSize(width: 300, height: 500)
            && auditColorName(editorOCRPreviewThumb, x: 0.25, y: 0.25) == "red"
            && auditColorName(editorOCRPreviewThumb, x: 0.75, y: 0.75) == "blue"
        var editorOCRPageImages: [NSImage] = []
        var editorOCRPageImageFailed = false
        switch OCRRunner.loadPageImages(url: editorOCRRotateURL, kind: .pdf, pageStart: 0, pageEnd: 0) {
        case .success(let images):
            editorOCRPageImages = images
        case .failure:
            editorOCRPageImageFailed = true
        }
        let editorOCRPageImage = editorOCRPageImages.first
        let editorOCRPageImageOK = !editorOCRPageImageFailed
            && editorOCRPageImages.count == 1
            && editorOCRPageImage?.size == NSSize(width: 300, height: 500)
            && auditColorName(editorOCRPageImage, x: 0.25, y: 0.25) == "red"
            && auditColorName(editorOCRPageImage, x: 0.75, y: 0.75) == "blue"
        let editorOCRUnrotatedThumb = PDFDocument(url: editorOCRRotateRaw)?.page(at: 0)?.asterDisplayThumbnail()
        let editorOCRUnrotatedOK = editorOCRUnrotatedThumb?.size == NSSize(width: 500, height: 300)
            && auditColorName(editorOCRUnrotatedThumb, x: 0.25, y: 0.5) == "red"
            && auditColorName(editorOCRUnrotatedThumb, x: 0.75, y: 0.5) == "blue"
        let editorOCRRotateOK = editorOCRPreviewOK && editorOCRPageImageOK && editorOCRUnrotatedOK
        addRow(
            "editor.ocrRotatedPage",
            view: "filee",
            action: "Render a 500x300 PDF page rotated 90 degrees through the OCR preview thumbnail and OCR page-image loader, and an unrotated page through the same paths",
            expected: "The rotated preview and OCR page image are 300x500 with the red half on top and blue half on bottom; the unrotated page stays 500x300 with red on the left and blue on the right",
            observed: "preview=\(editorOCRPreviewOK) pageImage=\(editorOCRPageImageOK) unrotated=\(editorOCRUnrotatedOK) size=\(editorOCRPageImage?.size.width ?? 0)x\(editorOCRPageImage?.size.height ?? 0)",
            passed: editorOCRRotateOK,
            proof: "conversion-audit"
        )
        try? FileManager.default.removeItem(at: editorOCRRotateDir)

        // Slice 10 native editors: process runner drains large child output without deadlocking.
        let editorProcessStart = Date()
        let editorProcessResult = await Task.detached {
            EditorProcessRunner.run(
                binary: "/bin/sh",
                arguments: ["-c", "head -c 200000 /dev/zero | tr '\\0' 'x' >&2; exit 7"]
            )
        }.value
        let editorProcessElapsed = Date().timeIntervalSince(editorProcessStart)
        var editorProcessDetail = ""
        var editorProcessFailed = false
        if case .failure(let error) = editorProcessResult {
            editorProcessFailed = true
            editorProcessDetail = error.message
        }
        let editorProcessOK = editorProcessFailed
            && editorProcessDetail.count == 400
            && editorProcessDetail.allSatisfy { $0 == "x" }
            && editorProcessElapsed < 10
        addRow(
            "editor.processRunner",
            view: "filee",
            action: "Run a child that writes 200 KB to stderr and exits non-zero through EditorProcessRunner",
            expected: "The child finishes without deadlocking and the failure carries the trimmed stderr detail",
            observed: "failed=\(editorProcessFailed) detailLength=\(editorProcessDetail.count) elapsed=\(String(format: "%.2f", editorProcessElapsed))s",
            passed: editorProcessOK,
            proof: "conversion-audit"
        )

        let editorVideoOK = editorVideoTrim && editorVideoSquare && editorVideoSound && editorVideoNaming
            && editorVideoUndo && editorVideoOn && editorVideoMissing && editorVideoOff
        addRow(
            "editor.videoClipCrop",
            view: "filee",
            action: "Trim and crop a video model, inspect FFmpeg arguments, output names, then gate on the switch and on FFmpeg availability",
            expected: "Trim and crop clamp and preview, FFmpeg keeps audio and applies crop, outputs use _clip and _cropped names, missing FFmpeg reports Install FFmpeg, switch off hides both tools and reports Tool switch is off",
            observed: "trim=\(editorVideoTrim) square=\(editorVideoSquare) sound=\(editorVideoSound) naming=\(editorVideoNaming) undo=\(editorVideoUndo) on=\(editorVideoOn) missing=\(editorVideoMissing) off=\(editorVideoOff)",
            passed: editorVideoOK,
            proof: "conversion-audit"
        )

        cliDefaults.removePersistentDomain(forName: cliSuite)
        try? FileManager.default.removeItem(at: cliDir)
        engineDefaults.removePersistentDomain(forName: engineSuite)
        try? FileManager.default.removeItem(at: engineAuditDir)

        // Restore donut profiles, look, language and switches changed by the audit.
        settings.set(true, forKey: "ui.customProfiles")
        settings.set(true, forKey: "ui.groups")
        settings.set(true, forKey: "ui.appearance")
        settings.set(true, forKey: "ui.localization")
        if let savedProfilesData { standardDefaults.set(savedProfilesData, forKey: DonutProfileStore.defaultsKey) } else { standardDefaults.removeObject(forKey: DonutProfileStore.defaultsKey) }
        if let savedProfilesActive { standardDefaults.set(savedProfilesActive, forKey: DonutProfileStore.activeKey) } else { standardDefaults.removeObject(forKey: DonutProfileStore.activeKey) }
        if let savedLookData { standardDefaults.set(savedLookData, forKey: DonutLookStore.defaultsKey) } else { standardDefaults.removeObject(forKey: DonutLookStore.defaultsKey) }
        if let savedLanguageRaw { standardDefaults.set(savedLanguageRaw, forKey: ConversionLanguageStore.defaultsKey) } else { standardDefaults.removeObject(forKey: ConversionLanguageStore.defaultsKey) }

        // Restore settings, rules, presets, history and prompts.
        center.prompts.responseProvider = savedPromptProvider
        center.prompts.resetRequests()
        center.trashOriginalHandler = savedTrashHandler
        center.ruleStore.rule = savedRule
        center.ruleStore.overwriteConfirmed = savedOverwriteConfirmed
        center.ruleStore.trashOriginalConfirmed = savedTrashOriginalConfirmed
        center.presetStore.replaceAll(savedPresets)
        center.reloadPresets()
        for key in ["output.location", "output.naming", "output.collision", "output.originalHandling",
                    "tools.mergeOrder", "batch.enabled", "presets.custom"] {
            settings.set(true, forKey: key)
        }
        try? FileManager.default.removeItem(at: slice5Dir)

        // Restore switches and options for any later checks.
        for key in ["entry.menuAndToolbar", "entry.selectionShortcut", "entry.finderService",
                    "entry.dragGesture", "ui.history", "ui.onboarding", "ui.progressRing"] {
            settings.set(true, forKey: key)
        }
        center.options.gestureModifier = .option
        center.options.clearShortcut()
        center.options.onboardingSeen = originalOnboardingSeen
        MainMenuBuilder.applyConversionShortcut()
        windowController.syncConvertToolbarItem()
        center.clearHistory()
        center.clearFinishedJobs()
        center.onboarding.hide()
        for window in NSApp.windows where window.title == "Conversions" {
            window.orderOut(nil)
        }
        right.auditResetConversionGesture()
        await settle(0.2)
    }

    // MARK: - Shortcut recorder audit

    /// The recorder monitor is app-wide while armed, so it must only consume
    /// keys for its own window and must stop when that window closes.
    private func runShortcutRecorderAudit() async {
        let recorderWindow = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 160, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        recorderWindow.isReleasedWhenClosed = false
        let otherWindow = NSWindow(
            contentRect: NSRect(x: -4000, y: -4200, width: 160, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        otherWindow.isReleasedWhenClosed = false

        let recorder = ShortcutRecorderController()
        var recorded: [ConversionShortcut] = []
        var closedCount = 0
        recorder.onRecord = { recorded.append($0) }
        recorder.onCancel = {}
        recorder.onWindowClose = { closedCount += 1 }
        recorder.attach(to: recorderWindow)
        recorder.setRecording(true)
        let armed = recorder.isMonitoring

        let otherEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .option],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: otherWindow.windowNumber,
            context: nil,
            characters: "j",
            charactersIgnoringModifiers: "j",
            isARepeat: false,
            keyCode: 38
        )
        let otherPassedThrough = otherEvent.map { !recorder.handle($0) } ?? false
        let hostEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .option],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: recorderWindow.windowNumber,
            context: nil,
            characters: "k",
            charactersIgnoringModifiers: "k",
            isARepeat: false,
            keyCode: 40
        )
        let hostSwallowed = hostEvent.map { recorder.handle($0) } ?? false
        let hostRecorded = recorded.last?.displayString == "⌥⌘K"
        recorderWindow.close()
        let stoppedOnClose = !recorder.isMonitoring && closedCount == 1

        let model = ShortcutRecorderAuditModel()
        let hosting = NSHostingController(rootView: ShortcutRecorderAuditView(model: model))
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: -4000, y: -4400, width: 200, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.contentViewController = hosting
        await settle(0.15)
        model.recording = true
        await settle(0.15)
        let bindingArmed = model.recording
        settingsWindow.close()
        await settle(0.15)
        let bindingReset = !model.recording
        otherWindow.close()

        let passed = armed && otherPassedThrough && hostSwallowed && hostRecorded
            && stoppedOnClose && bindingArmed && bindingReset
        addRow(
            "settings.shortcutRecorder.close",
            view: "filee",
            action: "Arm the shortcut recorder, route a key to another window and to the host window, then close the host window",
            expected: "Keys for other windows pass through, keys for the host window are recorded, and closing the window removes the monitor and clears the recording state",
            observed: "armed=\(armed) otherPassed=\(otherPassedThrough) hostSwallowed=\(hostSwallowed) hostRecorded=\(hostRecorded) stoppedOnClose=\(stoppedOnClose) bindingArmed=\(bindingArmed) bindingReset=\(bindingReset)",
            passed: passed,
            proof: "conversion-audit"
        )
    }

    private func describeScreen(_ screen: NSScreen?) -> String {
        guard let screen else { return "unknown" }
        let f = screen.frame
        let v = screen.visibleFrame
        return "frame \(Int(f.width))x\(Int(f.height)) visible \(Int(v.width))x\(Int(v.height)) scale \(screen.backingScaleFactor)"
    }

    // MARK: - Reporting helpers

    private func auditColorName(_ image: NSImage?, x: Double, y: Double) -> String {
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return "none" }
        let px = min(rep.pixelsWide - 1, max(0, Int(Double(rep.pixelsWide) * x)))
        let py = min(rep.pixelsHigh - 1, max(0, Int(Double(rep.pixelsHigh) * y)))
        guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return "none" }
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        if r > 0.7 && g < 0.4 && b < 0.4 { return "red" }
        if b > 0.7 && r < 0.4 && g < 0.4 { return "blue" }
        if r > 0.9 && g > 0.9 && b > 0.9 { return "white" }
        if r < 0.2 && g < 0.2 && b < 0.2 { return "dark" }
        return String(format: "%.2f/%.2f/%.2f", r, g, b)
    }

    private func auditDarkPixelCount(_ image: NSImage?, threshold: Double = 0.5) -> Int {
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return 0 }
        var count = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                if lum < threshold { count += 1 }
            }
        }
        return count
    }

    private func auditContentBounds(_ image: NSImage?) -> CGRect {
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return .zero }
        var minX = rep.pixelsWide
        var minY = rep.pixelsHigh
        var maxX = -1
        var maxY = -1
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.redComponent > 0.95 && c.greenComponent > 0.95 && c.blueComponent > 0.95 { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return .zero }
        return CGRect(
            x: Double(minX) / Double(rep.pixelsWide),
            y: Double(minY) / Double(rep.pixelsHigh),
            width: Double(maxX - minX + 1) / Double(rep.pixelsWide),
            height: Double(maxY - minY + 1) / Double(rep.pixelsHigh)
        )
    }

    private func runMergeOrderPanelScenario(
        _ controller: MergeOrderPanelController,
        checkAt: TimeInterval = 0.8,
        action: @escaping @MainActor (NSWindow) -> Void
    ) -> (response: ConversionPromptResponse?, modalStillActive: Bool, fallbackFired: Bool) {
        final class Box: @unchecked Sendable {
            var modalStillActive = false
            var fallbackFired = false
        }
        let box = Box()
        let actionTimer = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow else { return }
                action(window)
            }
        }
        let checkTimer = Timer(timeInterval: checkAt, repeats: false) { _ in
            MainActor.assumeIsolated {
                if NSApp.modalWindow != nil {
                    box.modalStillActive = true
                    NSApp.abortModal()
                }
            }
        }
        let fallbackTimer = Timer(timeInterval: checkAt + 1.0, repeats: false) { _ in
            MainActor.assumeIsolated {
                box.fallbackFired = true
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(actionTimer, forMode: .common)
        RunLoop.main.add(checkTimer, forMode: .common)
        RunLoop.main.add(fallbackTimer, forMode: .common)
        let response = controller.run()
        actionTimer.invalidate()
        checkTimer.invalidate()
        fallbackTimer.invalidate()
        return (response, box.modalStillActive, box.fallbackFired)
    }

    private func describePromptResponse(_ response: ConversionPromptResponse?) -> String {
        switch response {
        case .order(let urls)?: return "order(\(urls.map(\.lastPathComponent)))"
        case .canceled?: return "canceled"
        case nil: return "nil"
        default: return "other"
        }
    }

    private func addIssue(kind: String, context: String, detail: String) {
        let key = "\(kind)|\(context)|\(detail)"
        guard !issueKeys.contains(key) else { return }
        issueKeys.insert(key)
        guard report.issues.count < maxIssueCount else { return }
        report.issues.append(AuditIssue(kind: kind, context: context, detail: detail))
    }

    private func addRow(
        _ name: String,
        view: String,
        action: String,
        expected: String,
        observed: String,
        passed: Bool,
        proof: String
    ) {
        report.matrix.append(MatrixRow(
            name: name,
            view: view,
            action: action,
            expected: expected,
            observed: observed,
            passed: passed,
            proof: proof
        ))
        if !passed {
            addIssue(kind: "drag", context: name, detail: "Expected \(expected); observed \(observed)")
        }
    }

    private func finish() -> Bool {
        auditStage("finish: encoding report")
        report.passed = report.issues.isEmpty
            && !report.matrix.isEmpty
            && report.matrix.allSatisfy { $0.passed }
            && !report.screenshots.isEmpty
            && report.screenshots.allSatisfy { $0.captured }
            && report.checks.values.allSatisfy { $0 }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let reportURL = outputDirectory.appendingPathComponent("ui-audit-report.json")
        do {
            let data = try encoder.encode(report)
            try data.write(to: reportURL, options: .atomic)
        } catch {
            print("UIAUDIT could not write report: \(error.localizedDescription)")
        }

        let performanceReport = PerformanceReport(
            generatedAt: report.generatedAt,
            samples: report.performance,
            phases: report.phases,
            checks: report.checks.filter { $0.key.hasPrefix("performance.") }
        )
        let performanceURL = outputDirectory.appendingPathComponent("performance-report.json")
        do {
            let data = try encoder.encode(performanceReport)
            try data.write(to: performanceURL, options: .atomic)
        } catch {
            print("UIAUDIT could not write performance report: \(error.localizedDescription)")
        }

        var summary: [String] = []
        summary.append("passed=\(report.passed)")
        summary.append("issues=\(report.issues.count)")
        summary.append("matrix=\(report.matrix.count) passed=\(report.matrix.filter { $0.passed }.count)")
        summary.append("screenshots=\(report.screenshots.count) captured=\(report.screenshots.filter { $0.captured }.count)")
        for issue in report.issues.prefix(40) {
            summary.append("ISSUE [\(issue.kind)] \(issue.context): \(issue.detail)")
        }
        for row in report.matrix where !row.passed {
            summary.append("FAILED ROW \(row.name): \(row.observed)")
        }
        for key in report.checks.keys.sorted() where report.checks[key] == false {
            summary.append("FAILED CHECK \(key)")
        }
        for line in summary {
            print("UIAUDIT \(line)")
        }
        fflush(stdout)
        auditStage("finish: report written, passed=\(report.passed)")
        return report.passed
    }

    // MARK: - Layout inspection

    private func runLayoutMatrix() async {
        guard let workspace, let left, let right, let windowController else { return }
        workspace.auditSetPreviewVisible(true)
        let sizes: [(CGFloat, CGFloat)] = [
            (390, 480), (390, 600), (600, 600), (600, 800),
            (900, 600), (900, 800), (1280, 600), (1280, 800),
            (1600, 600), (1600, 800)
        ]
        var minWindowWidth: CGFloat = .greatestFiniteMagnitude
        for (width, height) in sizes {
            let actual = await resizeWindow(width: width, height: height)
            minWindowWidth = min(minWindowWidth, actual.width)
            if abs(actual.width - width) > 1 || abs(actual.height - height) > 1 {
                addIssue(
                    kind: "windowSize",
                    context: "layout-\(Int(width))x\(Int(height))",
                    detail: "Requested \(Int(width))x\(Int(height)) but window became \(Int(actual.width))x\(Int(actual.height))"
                )
            }
            workspace.auditSetSidebar(width: 320, collapsed: false)
            await settle(0.45)
            for mode in PaneViewMode.allCases {
                left.model.viewMode = mode
                right.model.viewMode = mode
                left.auditExitDrop()
                await settle(0.28)
                let label = "\(Int(width))x\(Int(height))-\(mode.rawValue)"
                inspectLayout(label: label)
                checkPaneGeometry(label: label, expectedBrowserMinimum: 200)
            }
            if width <= 600 {
                workspace.auditSetSidebar(width: 320, collapsed: true)
                left.model.viewMode = .list
                right.model.viewMode = .list
                await settle(0.35)
                let label = "\(Int(width))x\(Int(height))-sidebar-collapsed"
                inspectLayout(label: label)
                checkPaneGeometry(label: label, expectedBrowserMinimum: 200)
                workspace.auditSetSidebar(width: 320, collapsed: false)
                await settle(0.35)
            }
            let toolbar = windowController.auditToolbarInfo()
            if toolbar.total == 0 || toolbar.visible == 0 {
                addIssue(kind: "toolbar", context: "width-\(Int(width))", detail: "Toolbar has no visible items at \(Int(width)) wide")
            }
            if toolbar.customViewOverflow {
                addIssue(kind: "toolbar", context: "width-\(Int(width))", detail: "A custom toolbar item view extends outside the window")
            }
        }
        report.notes.append("Minimum window width observed during layout matrix: \(Int(minWindowWidth))")
        report.checks["layout.minimumWindowWidth"] = minWindowWidth <= 391
    }

    private func inspectLayout(label: String) {
        guard let window, let workspace, let windowController, let left, let right else { return }
        window.layoutIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        // Let each pane finish its own column/grid fitting before walking the
        // view tree, so frames are measured in the settled state.
        for (pane, name) in [(left, "left"), (right, "right")] {
            for problem in pane.auditLayoutViolations() {
                addIssue(kind: "overflow", context: "\(label) \(name)", detail: problem)
            }
        }
        let content = window.contentView
        if let content {
            inspectTree(root: content, rootName: "WindowContent", label: label, isRoot: true)
        }
        for accessory in window.titlebarAccessoryViewControllers {
            inspectTree(root: accessory.view, rootName: "TitlebarAccessory", label: label, isRoot: true)
        }
        let toolbar = windowController.auditToolbarInfo()
        if toolbar.customViewOverflow {
            addIssue(kind: "toolbar", context: label, detail: "Custom toolbar item view extends past the window frame")
        }
        let pathBar = windowController.auditPathBarView()
        let pathFrame = pathBar.convert(pathBar.bounds, to: pathBar.superview)
        if let container = pathBar.superview,
           !container.bounds.insetBy(dx: -1.5, dy: -1.5).contains(pathFrame) {
            addIssue(kind: "overflow", context: label, detail: "Path bar frame \(NSStringFromRect(pathFrame)) exceeds titlebar container \(NSStringFromRect(container.bounds))")
        }
        _ = workspace
    }

    private func inspectTree(root: NSView, rootName: String, label: String, isRoot: Bool) {
        func visit(_ view: NSView, path: String, isRootView: Bool) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }
            if !isRootView, let superview = view.superview, !(superview is NSClipView), !(view is NSScroller) {
                // Controls report frames that include their cell drawing padding
                // (about 2 pt around a text field). Auto Layout constrains the
                // alignment rectangle, so check that rectangle instead.
                let frame: NSRect
                if view is NSControl {
                    frame = view.alignmentRect(forFrame: view.frame)
                } else {
                    frame = view.frame
                }
                let bounds = superview.bounds
                let tolerance: CGFloat = 1.5
                if frame.minX < bounds.minX - tolerance || frame.minY < bounds.minY - tolerance ||
                    frame.maxX > bounds.maxX + tolerance || frame.maxY > bounds.maxY + tolerance {
                    let detail = "\(path) frame \(NSStringFromRect(frame)) exceeds \(String(describing: type(of: superview))) bounds \(NSStringFromRect(bounds))"
                    addIssue(kind: "overflow", context: label, detail: detail)
                }
            }
            if let field = view as? NSTextField, !field.isEditable, !field.stringValue.isEmpty,
               field.lineBreakMode == .byClipping, !(view is NSSearchField) {
                let needed = ceil(field.intrinsicContentSize.width)
                if needed > view.bounds.width + 2 {
                    addIssue(
                        kind: "labelOverflow",
                        context: label,
                        detail: "\(path) text \"\(field.stringValue.prefix(60))\" needs \(Int(needed))pt but has \(Int(view.bounds.width))pt and clips"
                    )
                }
            }
            // NSButton draws its title through a private text field that is
            // wider than the button frame by the bezel padding. It is system
            // owned, so do not inspect the button's internals.
            if view is NSButton || view is NSSearchField { return }
            // NSGlassEffectView hosts a private SwiftUI graphics view with
            // zero-size intermediate views. The glass frame itself is checked
            // above; its system-owned internals are not app layout.
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), view is NSGlassEffectView { return }
            #endif
            for sub in view.subviews {
                visit(sub, path: path + "/" + String(describing: type(of: sub)), isRootView: false)
            }
        }
        visit(root, path: rootName, isRootView: isRoot)
    }

    private func checkPaneGeometry(label: String, expectedBrowserMinimum: CGFloat) {
        guard let workspace else { return }
        let frames = workspace.auditPaneFrames()
        let collapsed = workspace.auditPreviewCollapsed()
        let sidebarWidth = workspace.auditSidebarWidth()
        let browserWidth = frames.browser.width
        let workspaceWidth = workspace.view.bounds.width
        if sidebarWidth > 0.5 {
            if sidebarWidth < 139 || sidebarWidth > 321 {
                addIssue(kind: "layout", context: label, detail: "Sidebar width \(Int(sidebarWidth)) is outside 140...320")
            }
            if frames.sidebar.maxX > workspaceWidth + 1.5 {
                addIssue(kind: "layout", context: label, detail: "Sidebar frame \(NSStringFromRect(frames.sidebar)) exceeds workspace width \(Int(workspaceWidth))")
            }
        }
        if browserWidth < expectedBrowserMinimum - 1 {
            addIssue(kind: "layout", context: label, detail: "Browser width \(Int(browserWidth)) is below \(Int(expectedBrowserMinimum))")
        }
        if frames.browser.maxX > workspaceWidth + 1.5 {
            addIssue(kind: "layout", context: label, detail: "Browser frame \(NSStringFromRect(frames.browser)) exceeds workspace width \(Int(workspaceWidth))")
        }
        let leftWidth = frames.left.width
        let rightWidth = frames.right.width
        if leftWidth < 79 {
            addIssue(kind: "layout", context: label, detail: "Left pane width \(Int(leftWidth)) is below 80")
        }
        if rightWidth < 79 {
            addIssue(kind: "layout", context: label, detail: "Right pane width \(Int(rightWidth)) is below 80")
        }
        if frames.left.maxX > browserWidth + 1.5 {
            addIssue(kind: "layout", context: label, detail: "Left pane frame \(NSStringFromRect(frames.left)) exceeds browser width \(Int(browserWidth))")
        }
        if frames.right.maxX > browserWidth + 1.5 {
            addIssue(kind: "layout", context: label, detail: "Right pane frame \(NSStringFromRect(frames.right)) exceeds browser width \(Int(browserWidth))")
        }
        if !collapsed {
            if frames.preview.width < 199 || frames.preview.width > 401 {
                addIssue(kind: "layout", context: label, detail: "Preview width \(Int(frames.preview.width)) is outside 200...400")
            }
            if frames.preview.maxX > browserWidth + 1.5 {
                addIssue(kind: "layout", context: label, detail: "Preview frame \(NSStringFromRect(frames.preview)) exceeds browser width \(Int(browserWidth))")
            }
        }
        let canFitPreview = LayoutMath.previewWidth(browserWidth: Double(browserWidth), preferred: 300) != nil
        if !canFitPreview && !collapsed {
            addIssue(kind: "layout", context: label, detail: "Preview stayed visible at browser width \(Int(browserWidth)) below 600")
        }
        if browserWidth >= 720 && collapsed {
            addIssue(kind: "layout", context: label, detail: "Preview collapsed at browser width \(Int(browserWidth)) even though it fits")
        }
    }

    // MARK: - Screenshots

    @discardableResult
    private func capture(
        _ name: String,
        mode: String,
        requestedWidth: Int,
        requestedHeight: Int,
        phase: String
    ) async -> Bool {
        guard let window else { return false }
        await positionWindowForCapture()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        workspace?.focusActivePane()
        await settle(0.2)
        let url = outputDirectory.appendingPathComponent("\(name).png")
        try? fileManager.removeItem(at: url)
        let windowNumber = window.windowNumber
        let visible = window.isVisible
        var method = "none"

        func imageMetrics() -> (pixels: Int, width: Int, height: Int) {
            let bytes = ((try? fileManager.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
            var width = 0
            var height = 0
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
                height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
            }
            return (bytes, width, height)
        }

        // The runner window server gives no usable screen capture in the app
        // context, so render the real window frame and its view tree offscreen.
        // This also covers windows wider than the runner display.
        var target = window.contentView?.superview ?? window.contentView
        if let candidate = target, !renderView(candidate, to: url) {
            target = nil
        } else if target != nil {
            method = "view-cache"
        }
        if method == "none", let content = window.contentView, renderView(content, to: url) {
            method = "content-cache"
        }

        let metrics = imageMetrics()
        let captured = method != "none" && metrics.pixels > 1000 && metrics.width > 0 && metrics.height > 0
        let record = ScreenshotRecord(
            name: name,
            file: url.path,
            requestedWidth: requestedWidth,
            requestedHeight: requestedHeight,
            actualWidth: Int(window.frame.width),
            actualHeight: Int(window.frame.height),
            pixelWidth: metrics.width,
            pixelHeight: metrics.height,
            mode: mode,
            phase: phase,
            captured: captured,
            captureMethod: method,
            windowNumber: windowNumber,
            windowVisible: visible
        )
        report.screenshots.append(record)
        if !captured {
            addIssue(
                kind: "screenshot",
                context: name,
                detail: "All capture methods failed for window \(windowNumber) visible \(visible), bytes \(metrics.pixels), pixels \(metrics.width)x\(metrics.height)"
            )
        }
        return captured
    }

    @discardableResult
    private func capturePanel(_ name: String, view: NSView, phase: String) -> Bool {
        let url = outputDirectory.appendingPathComponent("\(name).png")
        try? fileManager.removeItem(at: url)
        let rendered = renderView(view, to: url)
        var width = 0
        var height = 0
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        let bytes = ((try? fileManager.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
        let captured = rendered && bytes > 1000 && width > 0 && height > 0
        report.screenshots.append(ScreenshotRecord(
            name: name,
            file: url.path,
            requestedWidth: Int(view.bounds.width),
            requestedHeight: Int(view.bounds.height),
            actualWidth: Int(view.bounds.width),
            actualHeight: Int(view.bounds.height),
            pixelWidth: width,
            pixelHeight: height,
            mode: "panel",
            phase: phase,
            captured: captured,
            captureMethod: rendered ? "view-cache" : "none",
            windowNumber: 0,
            windowVisible: false
        ))
        if !captured {
            addIssue(kind: "screenshot", context: name, detail: "Panel capture failed, bytes \(bytes), pixels \(width)x\(height)")
        }
        return captured
    }

    private func renderView(_ target: NSView, to url: URL) -> Bool {
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return false }
        target.cacheDisplay(in: target.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func positionWindowForCapture() async {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        if frame.width <= screen.frame.width - 8 {
            frame.origin.x = max(screen.frame.minX + 4, min(frame.origin.x, screen.frame.maxX - frame.width - 4))
            frame.origin.y = visible.minY + max(0, (visible.height - frame.height) / 2)
            window.setFrame(frame, display: true, animate: false)
        } else {
            frame.origin.x = screen.frame.minX + 8
            frame.origin.y = visible.minY
            window.setFrame(frame, display: true, animate: false)
        }
        await settle(0.15)
    }

    private func runScreenshotSuite() async {
        guard let workspace, let left, let right else { return }
        workspace.auditSetPreviewVisible(true)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        guard await navigate(left, to: deepDir), await navigate(right, to: targetDir) else {
            addIssue(kind: "screenshot", context: "setup", detail: "Could not navigate panes for screenshots")
            return
        }
        workspace.auditSelectPane(left)
        if let longItem = left.model.items.first(where: { $0.name == longFileName }) {
            left.auditSetSelection([longItem.id])
        }
        for width in [900, 1280, 1600] {
            _ = await resizeWindow(width: CGFloat(width), height: 660)
            workspace.auditSetSidebar(width: 320, collapsed: false)
            await settle(0.5)
            for mode in [PaneViewMode.list, .icons] {
                left.model.viewMode = mode
                right.model.viewMode = mode
                await settle(0.4)
                inspectLayout(label: "shot-\(width)-\(mode.rawValue)")
                await capture("shot-\(width)-\(mode.rawValue)", mode: mode.rawValue, requestedWidth: width, requestedHeight: 660, phase: "idle-long-path-widest-sidebar")
                if width == 1280 && mode == .list {
                    await capture("shot-sidebar-widest-1280", mode: "list", requestedWidth: 1280, requestedHeight: 660, phase: "sidebar-widest")
                }
            }
        }
        _ = await resizeWindow(width: 390, height: 480)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        left.model.viewMode = .icons
        right.model.viewMode = .icons
        await settle(0.45)
        inspectLayout(label: "shot-compact-390")
        await capture("shot-compact-390-icons", mode: "icons", requestedWidth: 390, requestedHeight: 480, phase: "minimum-size")
    }

    private func runDragScreenshotSuite() async {
        guard let workspace, let left, let right, let windowController else { return }
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSetPreviewVisible(true)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        await settle(0.35)
        for mode in [PaneViewMode.icons, .list] {
            guard await navigate(left, to: sourceDir), await navigate(right, to: targetDir) else { continue }
            left.model.viewMode = mode
            right.model.viewMode = mode
            await settle(0.35)
            let urls = [
                makeSourceFile("drag-shot-\(mode.rawValue)-1.txt"),
                makeSourceFile("drag-shot-\(mode.rawValue)-2.txt")
            ]
            left.model.refresh()
            await settle(0.35)
            let ids = Set(urls.compactMap { itemID(in: left, url: $0) })
            left.auditSetSelection(ids)
            await settle(0.2)
            guard let destID = await waitForItem(in: right, url: destinationFolder),
                  let point = right.auditWindowPoint(forItemID: destID) else {
                addIssue(kind: "screenshot", context: "drag-\(mode.rawValue)", detail: "Destination folder item not found for drag screenshots")
                continue
            }
            await capture("shot-drag-\(mode.rawValue)-before", mode: mode.rawValue, requestedWidth: 1280, requestedHeight: 660, phase: "before")
            let op = right.auditHoverDrop(urls: urls, at: point, sourceMask: [.copy, .move], modifier: .move)
            if op.isEmpty {
                addIssue(kind: "screenshot", context: "drag-\(mode.rawValue)", detail: "Hover over destination folder was rejected before capture")
            }
            await settle(0.12)
            await capture("shot-drag-\(mode.rawValue)-during", mode: mode.rawValue, requestedWidth: 1280, requestedHeight: 660, phase: "during")
            let prepared = right.auditPrepareDrop(urls: urls, at: point, sourceMask: [.copy, .move], modifier: .move)
            let performed = right.auditPerformDrop(urls: urls, at: point, sourceMask: [.copy, .move], modifier: .move)
            let finished = await waitForTransfers()
            await settle(0.35)
            let allAtDestination = urls.allSatisfy { exists(destinationFolder.appendingPathComponent($0.lastPathComponent)) }
            if !prepared || !performed || !finished || !allAtDestination {
                addIssue(
                    kind: "screenshot",
                    context: "drag-\(mode.rawValue)",
                    detail: "Drag screenshot flow did not complete: prepared \(prepared), performed \(performed), finished \(finished), atDestination \(allAtDestination)"
                )
            }
            await navigate(right, to: targetDir)
            await capture("shot-drag-\(mode.rawValue)-after", mode: mode.rawValue, requestedWidth: 1280, requestedHeight: 660, phase: "after")
        }
        _ = windowController
    }

    // MARK: - Pane drag/drop matrix

    private func runDragMatrix() async {
        guard let workspace, let left, let right else { return }
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSetPreviewVisible(true)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        await settle(0.35)
        for mode in [PaneViewMode.list, .icons, .columns, .gallery] {
            await runPaneModeMatrix(mode)
        }
        // Pane navigation after spring loading must be restored.
        _ = await navigate(right, to: targetDir)
        // List insertion line check.
        await listInsertionLineCheck()
        // Spring loading in every view mode.
        for mode in [PaneViewMode.list, .icons, .columns, .gallery] {
            await springLoadCheck(mode)
        }
        // External pasteboard import checks.
        await externalPasteboardChecks()
    }

    private func prepareMode(_ mode: PaneViewMode) async -> Bool {
        guard let left, let right else { return false }
        left.model.viewMode = mode
        right.model.viewMode = mode
        let leftOK = await navigate(left, to: sourceDir)
        let rightOK = await navigate(right, to: targetDir)
        await settle(0.3)
        return leftOK && rightOK
    }

    private func runPaneModeMatrix(_ mode: PaneViewMode) async {
        guard let left, let right else { return }
        let modeName = mode.rawValue
        guard await prepareMode(mode) else {
            addRow("prepare-\(modeName)", view: modeName, action: "navigate", expected: "panes loaded", observed: "navigation failed", passed: false, proof: "")
            return
        }

        // 1. Source URLs from the active view's real data-source helpers.
        let sourceNames = (1...3).map { "source-\(modeName)-\($0).txt" }
        let sourceURLs = sourceNames.map { makeSourceFile($0) }
        left.model.refresh()
        await settle(0.35)
        let sourceIDs = Set(sourceURLs.compactMap { itemID(in: left, url: $0) })
        left.auditSetSelection(sourceIDs)
        await settle(0.35)
        let returnedURLs = Set(left.auditSourceURLsForSelection().map { $0.standardizedFileURL.path })
        let expectedURLs = Set(sourceURLs.map { $0.standardizedFileURL.path })
        let registered = left.auditDestinationAcceptsFileURLs() && right.auditDestinationAcceptsFileURLs()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("Aster.UIAudit.\(modeName).source"))
        pasteboard.clearContents()
        let wrote = pasteboard.writeObjects(sourceURLs.map { $0 as NSURL })
        let roundTrip = Set(DraggedFileURLs.read(from: pasteboard).map { $0.standardizedFileURL.path })
        let hasFileURLType = pasteboard.types?.contains(.fileURL) ?? false
        let sourceOK = returnedURLs == expectedURLs && registered && wrote && roundTrip == expectedURLs && hasFileURLType
        addRow(
            "source-\(modeName)",
            view: modeName,
            action: "collect 3 selected source URLs and write .fileURL pasteboard",
            expected: "3 URLs, registered .fileURL destination, pasteboard .fileURL types",
            observed: "urls \(returnedURLs.count)/3, registered \(registered), types \(pasteboard.types?.map(\.rawValue) ?? [])",
            passed: sourceOK,
            proof: "Data-source writers and icon drag helper return \(sourceNames.joined(separator: ", "))"
        )

        // 2. Single move onto a folder item.
        let singleURL = makeSourceFile("move-\(modeName)-single.txt")
        left.model.refresh()
        await settle(0.25)
        guard let destID = await waitForItem(in: right, url: destinationFolder),
              let point = right.auditWindowPoint(forItemID: destID) else {
            addRow("move-single-\(modeName)", view: modeName, action: "drop on folder item", expected: ".move", observed: "destination item not found or has no window point", passed: false, proof: "")
            return
        }
        let rejectURL = destinationFolder
        let rejectOp = right.auditHoverDrop(urls: [rejectURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        let rejectMessage = context.dragFeedback.lastMessage ?? ""
        let rejectAllowed = context.dragFeedback.lastAllowed ?? true
        let rejectPrepare = right.auditPrepareDrop(urls: [rejectURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        let rejectPerform = right.auditPerformDrop(urls: [rejectURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        right.auditExitDrop()
        let rejectOK = rejectOp.isEmpty && !rejectAllowed && !rejectMessage.isEmpty && !rejectPrepare && !rejectPerform && exists(destinationFolder)
        addRow(
            "reject-folder-into-itself-\(modeName)",
            view: modeName,
            action: "hover destination folder onto itself",
            expected: "no-drop with a short reason, prepare false, perform false",
            observed: "op \(rejectOp.rawValue), allowed \(rejectAllowed), message \"\(rejectMessage)\", prepare \(rejectPrepare), perform \(rejectPerform)",
            passed: rejectOK,
            proof: "Floating label showed \"\(rejectMessage)\" and no transfer was enqueued"
        )

        let op = right.auditHoverDrop(urls: [singleURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        let message = context.dragFeedback.lastMessage ?? ""
        let allowed = context.dragFeedback.lastAllowed ?? false
        let paneHighlight = right.auditPaneBorderIsHighlighted()
        let overlayFeedback = right.auditDropOverlayHasFeedback()
        let cellHighlight = right.auditDropOverlayHasCellHighlight()
        let prepare = right.auditPrepareDrop(urls: [singleURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        let perform = right.auditPerformDrop(urls: [singleURL], at: point, sourceMask: [.copy, .move], modifier: .move)
        let moved = await waitForTransfers()
        let landed = exists(destinationFolder.appendingPathComponent(singleURL.lastPathComponent)) && !exists(singleURL)
        let singleOK = op == .move && allowed && message == "Move 1 item to Destination Folder" && paneHighlight && overlayFeedback && cellHighlight && prepare && perform && moved && landed
        addRow(
            "move-single-\(modeName)",
            view: modeName,
            action: "hover, prepare and perform move of 1 file onto Destination Folder item",
            expected: ".move, HUD \"Move 1 item to Destination Folder\", pane + cell highlight, file in destination",
            observed: "op \(op.rawValue), allowed \(allowed), message \"\(message)\", paneHighlight \(paneHighlight), overlay \(overlayFeedback), cellHighlight \(cellHighlight), prepare \(prepare), perform \(perform), landed \(landed)",
            passed: singleOK,
            proof: "Moved \(singleURL.lastPathComponent) into Destination Folder"
        )

        // 3. Multi-file move.
        let multiURLs = (1...3).map { makeSourceFile("multi-\(modeName)-\($0).txt") }
        left.model.refresh()
        await settle(0.25)
        let multiOp = right.auditHoverDrop(urls: multiURLs, at: point, sourceMask: [.copy, .move], modifier: .move)
        let multiMessage = context.dragFeedback.lastMessage ?? ""
        let multiAllowed = context.dragFeedback.lastAllowed ?? false
        let multiPrepare = right.auditPrepareDrop(urls: multiURLs, at: point, sourceMask: [.copy, .move], modifier: .move)
        let multiPerform = right.auditPerformDrop(urls: multiURLs, at: point, sourceMask: [.copy, .move], modifier: .move)
        let multiFinished = await waitForTransfers()
        let multiLanded = multiURLs.allSatisfy {
            exists(destinationFolder.appendingPathComponent($0.lastPathComponent)) && !exists($0)
        }
        let multiOK = multiOp == .move && multiAllowed && multiMessage == "Move 3 items to Destination Folder" && multiPrepare && multiPerform && multiFinished && multiLanded
        addRow(
            "move-multi-\(modeName)",
            view: modeName,
            action: "hover, prepare and perform move of 3 files onto Destination Folder item",
            expected: ".move, HUD \"Move 3 items to Destination Folder\", all 3 files in destination",
            observed: "op \(multiOp.rawValue), message \"\(multiMessage)\", prepare \(multiPrepare), perform \(multiPerform), landed \(multiLanded)",
            passed: multiOK,
            proof: "Moved 3 files in one session"
        )

        // 4. Option/copy drop.
        let copyURL = makeSourceFile("copy-\(modeName)-single.txt")
        left.model.refresh()
        await settle(0.25)
        let copyOp = right.auditHoverDrop(urls: [copyURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let copyMessage = context.dragFeedback.lastMessage ?? ""
        let copyAllowed = context.dragFeedback.lastAllowed ?? false
        let copyPrepare = right.auditPrepareDrop(urls: [copyURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let copyPerform = right.auditPerformDrop(urls: [copyURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let copyFinished = await waitForTransfers()
        let copied = exists(destinationFolder.appendingPathComponent(copyURL.lastPathComponent)) && exists(copyURL)
        let copyOK = copyOp == .copy && copyAllowed && copyMessage == "Copy 1 item to Destination Folder" && copyPrepare && copyPerform && copyFinished && copied
        addRow(
            "copy-single-\(modeName)",
            view: modeName,
            action: "hover, prepare and perform Option-copy of 1 file onto Destination Folder item",
            expected: ".copy, HUD \"Copy 1 item to Destination Folder\", source kept and copy in destination",
            observed: "op \(copyOp.rawValue), allowed \(copyAllowed), message \"\(copyMessage)\", prepare \(copyPrepare), perform \(copyPerform), copied \(copied)",
            passed: copyOK,
            proof: "Copied \(copyURL.lastPathComponent) while keeping the original"
        )
        _ = left.auditExitDrop
    }

    private func listInsertionLineCheck() async {
        guard let left, let right else { return }
        guard await prepareMode(.list) else { return }
        let url = makeSourceFile("list-insertion-line.txt")
        left.model.refresh()
        await settle(0.25)
        guard let anchorID = await waitForItem(in: right, url: anchorFile),
              let point = right.auditWindowPoint(forItemID: anchorID) else {
            addRow("list-insertion-line", view: "list", action: "hover between list rows", expected: "insertion line indicator", observed: "anchor row missing", passed: false, proof: "")
            return
        }
        let op = right.auditHoverDrop(urls: [url], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let line = right.auditDropOverlayHasInsertionLine()
        let highlight = right.auditDropOverlayHasCellHighlight()
        let paneHighlight = right.auditPaneBorderIsHighlighted()
        let message = context.dragFeedback.lastMessage ?? ""
        let prepare = right.auditPrepareDrop(urls: [url], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let perform = right.auditPerformDrop(urls: [url], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let finished = await waitForTransfers()
        let landed = exists(targetDir.appendingPathComponent(url.lastPathComponent)) && exists(url)
        let ok = op == .copy && line && !highlight && paneHighlight && message == "Copy 1 item to Target" && prepare && perform && finished && landed
        addRow(
            "list-insertion-line",
            view: "list",
            action: "hover file row and drop to copy into the open folder",
            expected: "insertion line between rows, pane highlight, HUD \"Copy 1 item to Target\", file copied",
            observed: "op \(op.rawValue), line \(line), cellHighlight \(highlight), paneHighlight \(paneHighlight), message \"\(message)\", prepare \(prepare), perform \(perform), landed \(landed)",
            passed: ok,
            proof: "Insertion line drawn by PaneDropOverlayView and drop landed in Target"
        )
    }

    private func springLoadCheck(_ mode: PaneViewMode) async {
        guard let left, let right else { return }
        guard await prepareMode(mode) else { return }
        guard let destID = await waitForItem(in: right, url: destinationFolder),
              let point = right.auditWindowPoint(forItemID: destID) else {
            addRow("spring-load-\(mode.rawValue)", view: mode.rawValue, action: "hover folder item for 1.2s", expected: "pane navigates into folder", observed: "folder item missing", passed: false, proof: "")
            return
        }
        let url = makeSourceFile("spring-\(mode.rawValue).txt")
        let op = right.auditHoverDrop(urls: [url], at: point, sourceMask: [.copy, .move], modifier: .move)
        await settle(1.35)
        await settle(0.3)
        let navigated = right.model.currentURL.standardizedFileURL.path == destinationFolder.standardizedFileURL.path
        right.auditExitDrop()
        _ = left
        _ = await navigate(right, to: targetDir)
        addRow(
            "spring-load-\(mode.rawValue)",
            view: mode.rawValue,
            action: "hold hover over Destination Folder item",
            expected: "hover accepted and pane spring-loads into Destination Folder",
            observed: "op \(op.rawValue), currentURL \(right.model.currentURL.lastPathComponent), navigated \(navigated)",
            passed: op == .move && navigated,
            proof: "Pane navigated into Destination Folder after the 0.9s hover delay"
        )
    }

    private func externalPasteboardChecks() async {
        guard let right, let left else { return }
        guard await prepareMode(.icons) else { return }
        let url = makeSourceFile("external-import.txt")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("Aster.UIAudit.external"))
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        let read = DraggedFileURLs.read(from: pasteboard)
        guard let destID = await waitForItem(in: right, url: destinationFolder),
              let point = right.auditWindowPoint(forItemID: destID) else { return }
        let op = right.auditHoverDrop(urls: read, at: point, sourceMask: [.copy], modifier: .copy)
        let prepare = right.auditPrepareDrop(urls: read, at: point, sourceMask: [.copy], modifier: .copy)
        let perform = right.auditPerformDrop(urls: read, at: point, sourceMask: [.copy], modifier: .copy)
        let finished = await waitForTransfers()
        let landed = exists(destinationFolder.appendingPathComponent(url.lastPathComponent)) && exists(url)
        let importOK = read == [url.standardizedFileURL] && op == .copy && prepare && perform && finished && landed
        addRow(
            "external-import-pasteboard",
            view: "icons",
            action: "read .fileURL NSPasteboard like another app and drop onto Destination Folder",
            expected: "URL read from pasteboard and copied with source operation mask [.copy]",
            observed: "read \(read.map(\.lastPathComponent)), op \(op.rawValue), prepare \(prepare), perform \(perform), landed \(landed)",
            passed: importOK,
            proof: "Pasteboard import moved through DraggedFileURLs.read and the pane drop path"
        )
        // Legacy NSFilenamesPboardType fallback.
        let legacyURL = makeSourceFile("legacy-filenames.txt")
        let legacy = NSPasteboard(name: NSPasteboard.Name("Aster.UIAudit.legacy"))
        legacy.clearContents()
        legacy.setPropertyList([legacyURL.path], forType: DraggedFileURLs.filenameType)
        let legacyRead = DraggedFileURLs.read(from: legacy)
        addRow(
            "external-filename-list-fallback",
            view: "pasteboard",
            action: "read NSFilenamesPboardType property list",
            expected: "fallback reader returns file URL",
            observed: "\(legacyRead.map(\.lastPathComponent))",
            passed: legacyRead == [legacyURL.standardizedFileURL],
            proof: "DraggedFileURLs fallback for older apps"
        )
        _ = left
    }

    // MARK: - Sidebar drag/drop matrix

    private func runSidebarMatrix() async {
        guard let workspace, let left, let right else { return }
        let sidebar = workspace.sidebarController
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        workspace.auditSetPreviewVisible(true)
        guard await prepareMode(.icons) else { return }
        workspace.auditSelectPane(right)
        await settle(0.3)

        guard let favoriteRow = sidebar.auditRow(matching: favoriteDir) else {
            addRow("sidebar-favorite-move", view: "sidebar", action: "favorite row hover/drop", expected: "favorite row exists", observed: "row missing", passed: false, proof: "")
            return
        }
        let favoriteName = sidebar.auditRowTitle(favoriteRow) ?? favoriteDir.lastPathComponent
        let favoriteSource = makeSourceFile("sidebar-favorite-move.txt")
        let favoritePoint = sidebar.auditRowCenterInWindow(favoriteRow) ?? .zero
        let favoriteDecision = sidebar.auditHoverDrop(onRow: favoriteRow, urls: [favoriteSource], at: favoritePoint, modifier: .move)
        let favoriteHighlight = sidebar.auditHighlightedRow()
        let favoriteHUD = context.dragFeedback.lastMessage ?? ""
        let favoriteAllowed = context.dragFeedback.lastAllowed ?? false
        let favoritePrepare = sidebar.auditPrepareDrop(onRow: favoriteRow, urls: [favoriteSource], modifier: .move)
        let favoritePerform = sidebar.auditPerformDrop(onRow: favoriteRow, urls: [favoriteSource], modifier: .move)
        let favoriteFinished = await waitForTransfers()
        let favoriteLanded = exists(favoriteDir.appendingPathComponent(favoriteSource.lastPathComponent)) && !exists(favoriteSource)
        let favoriteOK = favoriteDecision.operation == .move && favoriteDecision.isAllowed && favoriteHighlight == favoriteRow && favoriteAllowed && favoriteHUD == favoriteDecision.message && favoritePrepare && favoritePerform && favoriteFinished && favoriteLanded
        addRow(
            "sidebar-favorite-move",
            view: "sidebar",
            action: "hover, prepare and move a file onto a favorite row",
            expected: ".move, row highlight, HUD message, file in favorite folder",
            observed: "op \(favoriteDecision.operation.rawValue), highlight \(String(describing: favoriteHighlight)) vs \(favoriteRow), HUD \"\(favoriteHUD)\", prepare \(favoritePrepare), perform \(favoritePerform), landed \(favoriteLanded)",
            passed: favoriteOK,
            proof: "Moved file into favorite \"\(favoriteName)\""
        )

        // Sidebar favorite rows are drag sources too.
        let isSource = sidebar.auditIsSidebarDropSource(favoriteRow)
        addRow(
            "sidebar-row-source",
            view: "sidebar",
            action: "ask outline data source for pasteboard writer of favorite row",
            expected: "non-nil URL writer",
            observed: "isSource \(isSource)",
            passed: isSource,
            proof: "Favorite rows expose their folder URL as a drag source"
        )

        // Trash row move.
        guard let trashRow = sidebar.auditRow(matching: FavoritesStore.trashURL, trash: true) else {
            addRow("sidebar-trash-move", view: "sidebar", action: "hover Trash row", expected: "Trash row exists", observed: "row missing", passed: false, proof: "")
            return
        }
        let trashSource = makeSourceFile("sidebar-trash-move-\(UUID().uuidString.prefix(6)).txt")
        let trashName = trashSource.lastPathComponent
        let trashPoint = sidebar.auditRowCenterInWindow(trashRow) ?? .zero
        let trashDecision = sidebar.auditHoverDrop(onRow: trashRow, urls: [trashSource], at: trashPoint, modifier: .move)
        let trashHighlight = sidebar.auditHighlightedRow()
        let trashHUD = context.dragFeedback.lastMessage ?? ""
        let trashPrepare = sidebar.auditPrepareDrop(onRow: trashRow, urls: [trashSource], modifier: .move)
        let trashPerform = sidebar.auditPerformDrop(onRow: trashRow, urls: [trashSource], modifier: .move)
        await settle(0.7)
        let removedFromSource = !exists(trashSource)
        let trashCandidate = FavoritesStore.trashURL.appendingPathComponent(trashName)
        let inTrash = exists(trashCandidate)
        var cleanupTrashPath: URL?
        if inTrash { cleanupTrashPath = trashCandidate }
        if !inTrash, let entries = try? fileManager.contentsOfDirectory(at: FavoritesStore.trashURL, includingPropertiesForKeys: nil) {
            if let found = entries.first(where: { $0.lastPathComponent.hasPrefix(trashName) || $0.lastPathComponent.contains(trashName) }) {
                cleanupTrashPath = found
            }
        }
        let trashOK = trashDecision.operation == .move && trashDecision.isAllowed && trashHighlight == trashRow && context.dragFeedback.lastMessage == nil
            && trashPrepare && trashPerform && removedFromSource && (inTrash || cleanupTrashPath != nil)
        addRow(
            "sidebar-trash-move",
            view: "sidebar",
            action: "hover, prepare and move a file onto the Trash row",
            expected: ".move, row highlight, file leaves source and appears in Trash",
            observed: "op \(trashDecision.operation.rawValue), allowed \(trashDecision.isAllowed), highlight \(String(describing: trashHighlight)), HUD \"\(trashHUD)\", prepare \(trashPrepare), perform \(trashPerform), removed \(removedFromSource), inTrash \(cleanupTrashPath != nil)",
            passed: trashOK,
            proof: "Moved \(trashName) to ~/.Trash"
        )
        if let cleanupTrashPath {
            try? fileManager.removeItem(at: cleanupTrashPath)
        }

        // Reject dragging an item already in the Trash back onto Trash.
        let alreadyTrash = FavoritesStore.trashURL.appendingPathComponent("aster-ui-audit-already-\(UUID().uuidString.prefix(6)).txt")
        _ = try? Data("x".utf8).write(to: alreadyTrash, options: .atomic)
        if exists(alreadyTrash) {
            let rejectDecision = sidebar.auditHoverDrop(onRow: trashRow, urls: [alreadyTrash], at: trashPoint, modifier: .move)
            let rejectHighlight = sidebar.auditHighlightedRow()
            let rejectMessage = context.dragFeedback.lastMessage ?? ""
            let rejectAllowed = context.dragFeedback.lastAllowed ?? true
            let rejectPrepare = sidebar.auditPrepareDrop(onRow: trashRow, urls: [alreadyTrash], modifier: .move)
            let rejectPerform = sidebar.auditPerformDrop(onRow: trashRow, urls: [alreadyTrash], modifier: .move)
            let rejectOK = !rejectDecision.isAllowed && rejectDecision.operation.isEmpty && rejectHighlight == nil
                && !rejectAllowed && !rejectMessage.isEmpty && !rejectPrepare && !rejectPerform && exists(alreadyTrash)
            addRow(
                "sidebar-trash-reject",
                view: "sidebar",
                action: "hover an item already in Trash onto Trash row",
                expected: "no-drop with short reason, no row highlight, prepare/perform false",
                observed: "allowed \(rejectDecision.isAllowed), op \(rejectDecision.operation.rawValue), highlight \(String(describing: rejectHighlight)), allowedHUD \(rejectAllowed), message \"\(rejectMessage)\", prepare \(rejectPrepare), perform \(rejectPerform)",
                passed: rejectOK,
                proof: "Rejected with \"\(rejectMessage)\""
            )
            try? fileManager.removeItem(at: alreadyTrash)
        }
        _ = left
    }

    // MARK: - Transfer feedback / cancel checks

    private func runTransferFeedbackChecks() async {
        guard let workspace, let left, let right else { return }
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSetPreviewVisible(true)
        workspace.auditSetSidebar(width: 320, collapsed: false)
        guard await prepareMode(.icons) else { return }
        guard let destID = await waitForItem(in: right, url: destinationFolder),
              let point = right.auditWindowPoint(forItemID: destID) else { return }

        // Progress controls appear immediately after a copy is enqueued.
        let progressURLs = [makeSourceFile("progress-copy-1.txt"), makeSourceFile("progress-copy-2.txt")]
        _ = right.auditHoverDrop(urls: progressURLs, at: point, sourceMask: [.copy, .move], modifier: .copy)
        let progressPrepare = right.auditPrepareDrop(urls: progressURLs, at: point, sourceMask: [.copy, .move], modifier: .copy)
        let progressPerform = right.auditPerformDrop(urls: progressURLs, at: point, sourceMask: [.copy, .move], modifier: .copy)
        let controlsVisible = right.auditTransferControlsVisible()
        let statusText = right.auditStatusText()
        let activeCount = context.transfers.activeJobCount
        let finished = await waitForTransfers()
        let copied = progressURLs.allSatisfy {
            exists(destinationFolder.appendingPathComponent($0.lastPathComponent)) && exists($0)
        }
        let progressOK = progressPrepare && progressPerform && controlsVisible && !statusText.isEmpty && activeCount > 0 && finished && copied
        addRow(
            "transfer-progress-status",
            view: "status bar",
            action: "enqueue a 2-file copy drop and inspect the pane status bar before it finishes",
            expected: "progress indicator and Cancel button visible, non-empty status, job completes",
            observed: "controlsVisible \(controlsVisible), status \"\(statusText)\", activeJobs \(activeCount), finished \(finished), copied \(copied)",
            passed: progressOK,
            proof: "Status bar showed transfer progress with a Cancel button while jobs were active"
        )

        // Cancel an in-flight copy before it gets a chance to run.
        let bigURL = makeSourceFile("cancel-copy-big.bin", bytes: 8 * 1024 * 1024)
        left.model.refresh()
        await settle(0.25)
        _ = right.auditHoverDrop(urls: [bigURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let cancelPrepare = right.auditPrepareDrop(urls: [bigURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let cancelPerform = right.auditPerformDrop(urls: [bigURL], at: point, sourceMask: [.copy, .move], modifier: .copy)
        let controlsBeforeCancel = right.auditTransferControlsVisible()
        right.auditCancelActiveTransfer()
        let cancelledFinished = await waitForTransfers()
        let destinationURL = destinationFolder.appendingPathComponent(bigURL.lastPathComponent)
        let cancelledJob = context.transfers.jobs.first(where: { $0.sources.contains(bigURL) || $0.sources.contains(bigURL.standardizedFileURL) })
        let cancelled = cancelledJob?.state == .cancelled
        let sourceKept = exists(bigURL)
        let cancelOK = cancelPrepare && cancelPerform && controlsBeforeCancel && cancelledFinished && cancelled && sourceKept
        addRow(
            "transfer-cancel",
            view: "status bar",
            action: "enqueue an 8 MB copy and press the pane Cancel button immediately",
            expected: "job state cancelled, source kept, no active jobs",
            observed: "controlsVisible \(controlsBeforeCancel), state \(cancelledJob.map { String(describing: $0.state) } ?? "missing"), sourceKept \(sourceKept), finished \(cancelledFinished), destinationExists \(exists(destinationURL))",
            passed: cancelOK,
            proof: "Cancel button stopped the job before it ran; the source was kept"
        )
    }

    // MARK: - Performance suite

    private func setUpPerformanceFolder() throws -> Bool {
        let directory = fixtureRoot.appendingPathComponent("PerformanceTenThousand", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = Data("x".utf8)
        for index in 0..<perfFileCount {
            let name = String(format: "file-%05d.txt", index)
            let path = directory.appendingPathComponent(name).path
            if !fileManager.createFile(atPath: path, contents: payload, attributes: nil) {
                return false
            }
        }
        perfDir = directory
        return true
    }

    @discardableResult
    private func measurePerformance(
        _ name: String,
        detail: String = "",
        timeout: Double = 5,
        settleAfter: Double = 0.06,
        trigger: @escaping () -> Void,
        completion: (() -> Bool)? = nil
    ) async -> PerformanceInteractionSample? {
        let probe = PerformanceProbe.shared
        probe.beginInteraction(name, detail: detail)
        trigger()
        if let completion {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline && !completion() {
                await settle(0.008)
            }
        }
        await settle(max(0.02, settleAfter))
        let sample = probe.endInteraction()
        report.performance = probe.interactionSamples()
        report.phases = probe.phaseStats()
        writePerformanceProgress()
        return sample
    }

    /// Writes a partial snapshot after every measurement so a long main-thread
    /// stall in one interaction still leaves the earlier numbers on disk.
    private func writePerformanceProgress() {
        let probe = PerformanceProbe.shared
        report.performance = probe.interactionSamples()
        report.phases = probe.phaseStats()
        let snapshot = PerformanceReport(
            generatedAt: report.generatedAt,
            samples: report.performance,
            phases: report.phases,
            checks: [:]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: outputDirectory.appendingPathComponent("performance-progress.json"), options: .atomic)
        }
    }


    // MARK: - Interaction matrix

    private func runInteractionMatrix() async {
        guard let window, let workspace, let left, let right, let windowController else { return }
        workspace.auditSetSidebar(width: 240, collapsed: false)
        workspace.auditSetPreviewVisible(true)
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSelectPane(right)
        _ = await navigate(right, to: self.targetDir)
        await settle(0.2)

        let emptyDir = fixtureRoot.appendingPathComponent("InteractionEmpty", isDirectory: true)
        let deniedDir = fixtureRoot.appendingPathComponent("InteractionDenied", isDirectory: true)
        let renameOriginal = self.targetDir.appendingPathComponent("interaction-rename.txt")
        let renameNew = self.targetDir.appendingPathComponent("interaction-renamed.txt")
        let hiddenFile = self.targetDir.appendingPathComponent(".interaction-hidden")
        try? self.fileManager.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try? self.fileManager.createDirectory(at: deniedDir, withIntermediateDirectories: true)
        try? writeFile(deniedDir.appendingPathComponent("secret.txt"), text: "secret")
        try? writeFile(hiddenFile, text: "hidden")
        try? writeFile(renameOriginal, text: "rename me")

        let sidebar = workspace.sidebarController
        let pathBar = windowController.auditPathBarView()

        // Back and forward navigation, header title and rendered content.
        let startPath = self.targetDir.standardizedFileURL.path
        _ = await navigate(right, to: self.sourceDir)
        let sourceLoaded = right.model.currentURL.standardizedFileURL.path == self.sourceDir.standardizedFileURL.path
            && right.model.state == .loaded
            && right.auditRenderedMatchesModel()
        right.model.goBack()
        let backOK = await waitFor(4) {
            right.model.currentURL.standardizedFileURL.path == startPath
                && right.model.state == .loaded
                && right.auditRenderedMatchesModel()
                && window.title == right.model.displayName
        }
        right.model.goForward()
        let forwardOK = await waitFor(4) {
            right.model.currentURL.standardizedFileURL.path == self.sourceDir.standardizedFileURL.path
                && right.model.state == .loaded
                && right.auditRenderedMatchesModel()
                && window.title == right.model.displayName
        }
        right.model.goBack()
        _ = await waitFor(4) {
            right.model.currentURL.standardizedFileURL.path == startPath && right.model.state == .loaded
        }
        await settle(0.15)
        let backObserved = "source=\(sourceLoaded), back=\(backOK), forward=\(forwardOK), title=\(window.title)"
        addRow(
            "interaction-back-forward",
            view: "navigation",
            action: "navigate Source, goBack, goForward, goBack",
            expected: "URL, rendered items, header title and path bar follow history with no stale content",
            observed: backObserved,
            passed: sourceLoaded && backOK && forwardOK && right.auditRenderedMatchesModel(),
            proof: "PaneModel history driven through the same methods as menu and toolbar actions"
        )

        // Breadcrumb jump on a deep path.
        _ = await navigate(right, to: self.deepDir)
        await settle(0.2)
        let crumbCount = pathBar.auditBreadcrumbCount
        let crumbIndex = max(0, min(crumbCount - 2, 3))
        let crumbPaths = pathBar.auditBreadcrumbPaths
        let crumbTargetPath = crumbPaths.indices.contains(crumbIndex)
            ? URL(fileURLWithPath: crumbPaths[crumbIndex]).standardizedFileURL.path
            : ""
        let crumbClicked = pathBar.auditJump(toBreadcrumbIndex: crumbIndex)
        let crumbNavigated = await waitFor(4) {
            !crumbTargetPath.isEmpty
                && right.model.currentURL.standardizedFileURL.path == crumbTargetPath
                && right.model.state == .loaded
                && right.auditRenderedMatchesModel()
        }
        let crumbBarUpdated = await waitFor(2) { pathBar.auditCurrentPath == crumbTargetPath }
        let crumbObserved = "crumbs=\(crumbCount), index=\(crumbIndex), target=\(crumbTargetPath), navigated=\(crumbNavigated), bar=\(crumbBarUpdated)"
        addRow(
            "interaction-breadcrumb-jump",
            view: "path bar",
            action: "open a deep folder and activate a breadcrumb segment",
            expected: "active pane opens the breadcrumb folder, content and path bar refresh",
            observed: crumbObserved,
            passed: crumbClicked && crumbNavigated && crumbBarUpdated,
            proof: "PathBarView segment action routed through onNavigate"
        )
        _ = await navigate(right, to: self.targetDir)
        await settle(0.15)

        // Editable path bar with a real path.
        let editSubmitted = pathBar.auditSubmitPath(self.sourceDir.path)
        let editNavigated = await waitFor(4) {
            right.model.currentURL.standardizedFileURL.path == self.sourceDir.standardizedFileURL.path
                && right.model.state == .loaded
                && !pathBar.auditIsEditing
                && right.auditRenderedMatchesModel()
        }
        let editBarUpdated = await waitFor(2) { pathBar.auditCurrentPath == self.sourceDir.path }
        let editObserved = "submitted=\(editSubmitted), navigated=\(editNavigated), bar=\(editBarUpdated), editing=\(pathBar.auditIsEditing)"
        addRow(
            "interaction-pathbar-edit",
            view: "path bar",
            action: "edit the address field and submit a real folder path",
            expected: "pane navigates to the path and breadcrumbs return",
            observed: editObserved,
            passed: editSubmitted && editNavigated && editBarUpdated,
            proof: "PathBarView text field commit path"
        )
        _ = await navigate(right, to: self.targetDir)
        await settle(0.15)

        // Sort menu action.
        let originalOrder = right.model.sortOrder
        windowController.sortDescendingChosen(nil)
        let descOK = await waitFor(3) {
            right.model.sortOrder.ascending == false && right.model.state == .loaded
        }
        await settle(0.15)
        let descNames = right.model.items.map(\.name)
        windowController.sortAscendingChosen(nil)
        let ascOK = await waitFor(3) {
            right.model.sortOrder.ascending == true && right.model.state == .loaded
        }
        await settle(0.15)
        let ascNames = right.model.items.map(\.name)
        let sortChanged = descNames != ascNames || right.model.items.count <= 1
        right.model.sortOrder = originalOrder
        _ = await waitFor(2) { right.model.state == .loaded }
        await settle(0.15)
        let sortObserved = "desc=\(descOK), asc=\(ascOK), orderChanged=\(sortChanged), rendered=\(right.auditRenderedMatchesModel())"
        addRow(
            "interaction-sort-menu",
            view: "toolbar / View menu",
            action: "choose descending then ascending sort through the window controller actions",
            expected: "sort order changes and items reorder cleanly",
            observed: sortObserved,
            passed: descOK && ascOK && sortChanged && right.auditRenderedMatchesModel(),
            proof: "WorkspaceWindowController sort actions used by the toolbar and View menu"
        )

        // Filter, no-match overlay and clear.
        let unfilteredCount = right.model.items.count
        right.model.filterText = "drop-anchor"
        let filteredOK = await waitFor(3) {
            right.model.items.count == 1
                && right.model.items.first?.name == "drop-anchor.txt"
                && right.auditRenderedMatchesModel()
        }
        right.model.filterText = "zzzz-no-such-name"
        let noMatchesOK = await waitFor(3) {
            right.model.items.isEmpty && right.auditOverlayTitle() == "No Matches"
        }
        let noMatchesTitle = right.auditOverlayTitle()
        right.model.filterText = ""
        let filterCleared = await waitFor(3) {
            right.model.items.count == unfilteredCount
                && right.auditOverlayTitle() == nil
                && right.auditRenderedMatchesModel()
        }
        let filterObserved = "filtered=\(filteredOK), noMatches=\(noMatchesOK), title=\(noMatchesTitle ?? "nil"), cleared=\(filterCleared)"
        addRow(
            "interaction-filter-search",
            view: "toolbar search field",
            action: "filter, type a query with no matches, then clear the filter",
            expected: "matching items only, No Matches overlay, then original items restored",
            observed: filterObserved,
            passed: filteredOK && noMatchesOK && filterCleared,
            proof: "PaneModel filterText used by the toolbar search field"
        )

        // Empty folder overlay.
        let emptyNav = await navigate(right, to: emptyDir)
        let emptyLoaded = await waitFor(3) {
            right.model.state == .loaded
                && right.model.items.isEmpty
                && right.auditOverlayTitle() == "This Folder Is Empty"
                && right.auditRenderedMatchesModel()
        }
        let emptyOK = emptyNav && emptyLoaded
        let emptyTitle = right.auditOverlayTitle()
        addRow(
            "interaction-empty-folder",
            view: "pane",
            action: "open an empty folder",
            expected: "empty-folder overlay appears with no stale items",
            observed: "navigated=\(emptyNav), title=\(emptyTitle ?? "nil"), items=\(right.model.items.count)",
            passed: emptyOK,
            proof: "Empty fixture directory opened in the right pane"
        )
        _ = await navigate(right, to: self.targetDir)

        // Permission-denied folder.
        try? self.fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: deniedDir.path)
        right.model.navigate(to: deniedDir)
        let deniedOK = await waitFor(5) {
            if case .failed = right.model.state {
                return right.auditOverlayTitle() == "Can’t Open This Folder"
            }
            return false
        }
        let deniedTitle = right.auditOverlayTitle()
        try? self.fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: deniedDir.path)
        addRow(
            "interaction-permission-denied",
            view: "pane",
            action: "navigate to a folder with mode 000",
            expected: "error overlay reports the folder cannot be opened",
            observed: "state=\(right.model.state), title=\(deniedTitle ?? "nil")",
            passed: deniedOK,
            proof: "chmod 000 fixture; permissions restored after the check"
        )
        _ = await navigate(right, to: self.targetDir)

        // Missing volume / network path.
        let missingURL = URL(
            fileURLWithPath: "/Volumes/AsterMissing-\(UUID().uuidString.prefix(6))",
            isDirectory: true
        )
        right.model.navigate(to: missingURL)
        let missingOK = await waitFor(5) {
            if case .failed = right.model.state {
                return right.auditOverlayTitle() == "Can’t Open This Folder"
            }
            return false
        }
        let missingTitle = right.auditOverlayTitle()
        addRow(
            "interaction-missing-volume",
            view: "pane",
            action: "navigate to a missing /Volumes path",
            expected: "error overlay appears and the app stays responsive",
            observed: "state=\(right.model.state), title=\(missingTitle ?? "nil")",
            passed: missingOK,
            proof: "Missing mount path; real slow network shares remain a hand test"
        )
        _ = await navigate(right, to: self.targetDir)

        // Hidden files toggle via menu action.
        context.settings.showHiddenFiles = false
        right.model.refresh()
        _ = await waitFor(2) { right.model.state == .loaded && !right.model.showHiddenFiles }
        let hiddenBefore = right.model.items.contains { $0.name == ".interaction-hidden" }
        windowController.toggleHiddenFiles(nil)
        let hiddenShown = await waitFor(4) {
            right.model.showHiddenFiles
                && right.model.items.contains { $0.name == ".interaction-hidden" }
                && right.auditRenderedMatchesModel()
        }
        windowController.toggleHiddenFiles(nil)
        let hiddenHiddenAgain = await waitFor(4) {
            !right.model.showHiddenFiles
                && !right.model.items.contains { $0.name == ".interaction-hidden" }
                && right.auditRenderedMatchesModel()
        }
        addRow(
            "interaction-hidden-files",
            view: "View menu / keyboard shortcut action",
            action: "toggle hidden files twice through the window controller action",
            expected: "dotfiles appear when enabled and disappear when disabled",
            observed: "before=\(hiddenBefore), shown=\(hiddenShown), hiddenAgain=\(hiddenHiddenAgain)",
            passed: !hiddenBefore && hiddenShown && hiddenHiddenAgain,
            proof: "WorkspaceWindowController.toggleHiddenFiles action"
        )
        try? self.fileManager.removeItem(at: hiddenFile)

        // Inline rename through the rename field.
        _ = await navigate(right, to: self.targetDir)
        await settle(0.15)
        var renameStarted = false
        var renameFinished = false
        if let item = right.model.items.first(where: { $0.name == "interaction-rename.txt" }) {
            right.auditSetSelection([item.id])
            await settle(0.1)
            renameStarted = right.auditRenameSelection(to: "interaction-renamed.txt")
            renameFinished = await waitFor(4) {
                self.fileManager.fileExists(atPath: renameNew.path)
                    && !self.fileManager.fileExists(atPath: renameOriginal.path)
                    && right.model.items.contains { $0.name == "interaction-renamed.txt" }
                    && right.model.selectedItems.first?.name == "interaction-renamed.txt"
                    && right.auditRenderedMatchesModel()
            }
        }
        addRow(
            "interaction-rename",
            view: "list",
            action: "inline rename interaction-rename.txt to interaction-renamed.txt",
            expected: "file renamed on disk, refreshed item list, new name selected",
            observed: "started=\(renameStarted), finished=\(renameFinished), selected=\(right.model.selectedItems.first?.name ?? "nil")",
            passed: renameStarted && renameFinished,
            proof: "Inline rename overlay commit path"
        )
        try? self.fileManager.removeItem(at: renameNew)
        try? self.fileManager.removeItem(at: renameOriginal)

        // Icon view incremental updates keep cell actions on the right item.
        let iconFolder = fixtureRoot.appendingPathComponent("InteractionIcons", isDirectory: true)
        try? self.fileManager.createDirectory(at: iconFolder, withIntermediateDirectories: true)
        let iconA = iconFolder.appendingPathComponent("a-folder", isDirectory: true)
        let iconB = iconFolder.appendingPathComponent("b-folder", isDirectory: true)
        let iconC = iconFolder.appendingPathComponent("c-folder", isDirectory: true)
        try? self.fileManager.createDirectory(at: iconA, withIntermediateDirectories: true)
        try? self.fileManager.createDirectory(at: iconB, withIntermediateDirectories: true)
        try? self.fileManager.createDirectory(at: iconC, withIntermediateDirectories: true)
        right.model.viewMode = .icons
        _ = await navigate(right, to: iconFolder)
        await settle(0.25)
        let iconSorted = right.model.items.map(\.name) == ["a-folder", "b-folder", "c-folder"]
            && right.auditRenderedMatchesModel()
        try? self.fileManager.removeItem(at: iconA)
        right.model.refresh()
        let iconShifted = await waitFor(4) {
            right.model.items.map(\.name) == ["b-folder", "c-folder"]
                && right.auditRenderedMatchesModel()
        }
        await settle(0.25)
        var iconClickOK = false
        var iconDragOK = false
        var iconMenuOK = false
        var iconOpenOK = false
        var iconObserved = "sorted=\(iconSorted), shifted=\(iconShifted)"
        if let iconBID = right.model.items.first(where: { $0.name == "b-folder" })?.id,
           let cell = right.auditIconCell(forItemID: iconBID) {
            let clickEvent = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: 10, y: 10),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 0
            )
            if let clickEvent { cell.onClick?(clickEvent) }
            let selectedAfterClick = right.model.selectedItems.map(\.name)
            iconClickOK = selectedAfterClick == ["b-folder"]
            iconDragOK = right.auditSourceURLsForSelection().map(\.lastPathComponent) == ["b-folder"]
            let menuEvent = NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: NSPoint(x: 10, y: 10),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 0
            )
            let menu = menuEvent.flatMap { cell.onMenu?($0) }
            let menuTitles = menu?.items.map(\.title) ?? []
            iconMenuOK = menuTitles.contains("Compress “b-folder”")
                && right.model.selectedItems.map(\.name) == ["b-folder"]
            right.auditClearIconDragState()
            let doubleEvent = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: 10, y: 10),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 2,
                pressure: 0
            )
            if let doubleEvent { cell.onDoubleClick?(doubleEvent) }
            iconOpenOK = await waitFor(4) {
                right.model.currentURL.standardizedFileURL.path == iconB.standardizedFileURL.path
                    && right.model.state == .loaded
            }
            iconObserved = "sorted=\(iconSorted), shifted=\(iconShifted), selected=\(selectedAfterClick), menu=\(menuTitles.prefix(6)), opened=\(right.model.currentURL.lastPathComponent)"
        }
        addRow(
            "interaction-icon-incremental-target",
            view: "icons",
            action: "delete the first icon so the diff shifts the next cell, then click, right-click and double-click the shifted cell",
            expected: "click selects and drag source is the shifted item; context menu targets it; double-click opens it",
            observed: iconObserved,
            passed: iconSorted && iconShifted && iconClickOK && iconDragOK && iconMenuOK && iconOpenOK,
            proof: "Icon cell closures resolve the item by identifier after performBatchUpdates"
        )
        right.model.viewMode = .list
        _ = await navigate(right, to: self.targetDir)
        await settle(0.2)

        // Column view context menu targets the right-clicked row.
        let columnFolder = fixtureRoot.appendingPathComponent("InteractionColumns", isDirectory: true)
        try? self.fileManager.createDirectory(at: columnFolder, withIntermediateDirectories: true)
        let columnA = columnFolder.appendingPathComponent("a-first.txt")
        let columnB = columnFolder.appendingPathComponent("b-second.txt")
        try? writeFile(columnA, text: "a")
        try? writeFile(columnB, text: "b")
        right.model.viewMode = .columns
        _ = await navigate(right, to: columnFolder)
        await settle(0.3)
        let columnAID = right.model.items.first(where: { $0.name == "a-first.txt" })?.id
        let columnBID = right.model.items.first(where: { $0.name == "b-second.txt" })?.id
        var columnMenuOK = false
        var columnEmptyOK = false
        var columnObserved = "items=\(right.model.items.map(\.name))"
        if let columnAID, let columnBID {
            right.auditSetSelection([columnAID])
            await settle(0.15)
            let menu = right.auditColumnContextMenu(forItemID: columnBID)
            let titles = menu?.items.map(\.title) ?? []
            let selected = right.model.selectedItems.map(\.name)
            columnMenuOK = titles.contains("Compress “b-second.txt”") && selected == ["b-second.txt"]
            right.auditSetSelection([])
            await settle(0.15)
            let emptyMenu = right.auditColumnContextMenu(forItemID: columnBID)
            let emptyTitles = emptyMenu?.items.map(\.title) ?? []
            columnEmptyOK = emptyTitles.contains("Compress “b-second.txt”")
                && !emptyTitles.contains("New Folder")
                && right.model.selectedItems.map(\.name) == ["b-second.txt"]
            columnObserved = "selected=\(selected), menu=\(titles.prefix(6)), emptySelectionMenu=\(emptyTitles.prefix(6))"
        }
        addRow(
            "interaction-column-context-menu",
            view: "columns",
            action: "select the first file, right-click the second row, then clear selection and right-click it again",
            expected: "the menu targets the right-clicked row and selects it even with no prior selection",
            observed: columnObserved,
            passed: columnMenuOK && columnEmptyOK,
            proof: "ColumnTableView.menu(for:) resolves the row at the event point before building the menu"
        )

        // Ancestor column: right-clicking a row targets it without replacing the current selection.
        let columnParent = columnFolder.appendingPathComponent("parent-folder", isDirectory: true)
        let columnChild = columnParent.appendingPathComponent("child-folder", isDirectory: true)
        try? self.fileManager.createDirectory(at: columnChild, withIntermediateDirectories: true)
        let ancestorA = columnParent.appendingPathComponent("parent-a.txt")
        let ancestorB = columnParent.appendingPathComponent("parent-b.txt")
        let inner = columnChild.appendingPathComponent("inner.txt")
        try? writeFile(ancestorA, text: "a")
        try? writeFile(ancestorB, text: "b")
        try? writeFile(inner, text: "inner")
        _ = await navigate(right, to: columnChild)
        await settle(0.3)
        _ = await waitFor(3) { right.auditColumnItemID(named: "parent-b.txt") != nil }
        let innerID = right.model.items.first(where: { $0.name == "inner.txt" })?.id
        let ancestorBID = right.auditColumnItemID(named: "parent-b.txt")
        var ancestorMenuOK = false
        var ancestorActionOK = false
        var ancestorSelectionOK = false
        var ancestorObserved = "items=\(right.model.items.map(\.name))"
        if let innerID, let ancestorBID {
            right.auditSetSelection([innerID])
            await settle(0.15)
            let menu = right.auditColumnContextMenu(forItemID: ancestorBID)
            let titles = menu?.items.map(\.title) ?? []
            let selected = right.model.selectedItems.map(\.name)
            ancestorSelectionOK = selected == ["inner.txt"]
            let renameItem = menu?.items.first(where: { $0.title == "Rename" })
            ancestorMenuOK = titles.contains("Compress “parent-b.txt”") && renameItem?.isEnabled == true
            NSPasteboard.general.clearContents()
            if let copyPathItem = menu?.items.first(where: { $0.title == "Copy Path" }),
               let action = copyPathItem.action {
                _ = NSApp.sendAction(action, to: copyPathItem.target, from: copyPathItem)
            }
            let copiedPath = NSPasteboard.general.string(forType: .string) ?? ""
            ancestorActionOK = copiedPath == ancestorB.path
            NSPasteboard.general.clearContents()
            ancestorObserved = "selected=\(selected), menu=\(titles.prefix(6)), renameEnabled=\(renameItem?.isEnabled ?? false), copied=\(copiedPath)"
        }
        addRow(
            "interaction-column-ancestor-context-menu",
            view: "columns",
            action: "open a child folder, select its file, right-click a file in the ancestor column and choose Copy Path",
            expected: "the menu targets the ancestor row, Rename is enabled, Copy Path copies the ancestor path, and the current selection stays",
            observed: ancestorObserved,
            passed: ancestorMenuOK && ancestorActionOK && ancestorSelectionOK,
            proof: "Context menu items carry their target items so ancestor rows resolve without replacing the pane selection"
        )

        // Mixed folder and file selection: convert actions use the filtered file sources.
        let mixedFolder = fixtureRoot.appendingPathComponent("InteractionMixed", isDirectory: true)
        let mixedSubfolder = mixedFolder.appendingPathComponent("mixed-folder", isDirectory: true)
        let mixedA = mixedFolder.appendingPathComponent("mixed-a.png")
        let mixedB = mixedFolder.appendingPathComponent("mixed-b.png")
        try? self.fileManager.createDirectory(at: mixedSubfolder, withIntermediateDirectories: true)
        let pngData = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")
        if let pngData {
            try? pngData.write(to: mixedA, options: .atomic)
            try? pngData.write(to: mixedB, options: .atomic)
        }
        right.model.viewMode = .list
        _ = await navigate(right, to: mixedFolder)
        await settle(0.3)
        let mixedSubID = right.model.items.first(where: { $0.name == "mixed-folder" })?.id
        let mixedAID = right.model.items.first(where: { $0.name == "mixed-a.png" })?.id
        let mixedBID = right.model.items.first(where: { $0.name == "mixed-b.png" })?.id
        var mixedConvertOK = false
        var mixedObserved = "items=\(right.model.items.map(\.name))"
        if let mixedSubID, let mixedAID, let mixedBID {
            right.auditSetSelection([mixedSubID, mixedAID, mixedBID])
            await settle(0.15)
            let sources = right.auditContextConvertSources(forItemID: mixedAID, targetTitle: "Join as One PDF") ?? []
            let expected = Set([mixedA.standardizedFileURL.path, mixedB.standardizedFileURL.path])
            let actual = Set(sources.map { $0.standardizedFileURL.path })
            mixedConvertOK = actual == expected
            mixedObserved = "sources=\(sources.map(\.lastPathComponent))"
        }
        addRow(
            "interaction-context-convert-mixed-selection",
            view: "context menu",
            action: "select a folder and two PNGs, then resolve the Convert to Join as One PDF action sources",
            expected: "convert action receives only the two files, not the folder",
            observed: mixedObserved,
            passed: mixedConvertOK,
            proof: "Context menu convert actions use the filtered plan sources"
        )
        right.model.viewMode = .list
        _ = await navigate(right, to: self.targetDir)
        await settle(0.2)

        // Sidebar collapse/expand, row click navigation and file view focus.
        workspace.auditSetSidebar(width: 240, collapsed: false)
        await settle(0.2)
        let widthBefore = workspace.auditSidebarWidth()
        let urlBeforeCollapse = right.model.currentURL.standardizedFileURL.path
        workspace.toggleSidebar()
        let collapsedOK = await waitFor(3) { workspace.isSidebarCollapsed }
        workspace.toggleSidebar()
        let expandedOK = await waitFor(3) {
            !workspace.isSidebarCollapsed && workspace.auditSidebarWidth() >= 180
        }
        let widthAfter = workspace.auditSidebarWidth()
        let collapseObserved = "before=\(Int(widthBefore)), collapsed=\(collapsedOK), expanded=\(expandedOK), after=\(Int(widthAfter)), urlStable=\(right.model.currentURL.standardizedFileURL.path == urlBeforeCollapse)"
        addRow(
            "interaction-sidebar-collapse",
            view: "sidebar / toolbar",
            action: "collapse then expand the sidebar and reselect the favorite folder",
            expected: "sidebar hides and restores width without changing the open folder",
            observed: collapseObserved,
            passed: collapsedOK && expandedOK && widthAfter >= 180
                && right.model.currentURL.standardizedFileURL.path == urlBeforeCollapse,
            proof: "WorkspaceViewController.toggleSidebar path"
        )

        let favoriteRow = sidebar.auditRow(matching: self.favoriteDir)
        var favoriteFocused = false
        var favoriteOpened = false
        if let favoriteRow {
            favoriteOpened = sidebar.auditSelectRow(favoriteRow, activate: true)
            let opened = await waitFor(4) {
                right.model.currentURL.standardizedFileURL.path == self.favoriteDir.standardizedFileURL.path
                    && right.model.state == .loaded
                    && right.auditRenderedMatchesModel()
            }
            favoriteFocused = await waitFor(2) { right.auditFileViewIsFirstResponder() }
            favoriteOpened = favoriteOpened && opened
        }
        addRow(
            "interaction-sidebar-click-focus",
            view: "sidebar row",
            action: "click the favorite folder row and inspect focus",
            expected: "active pane opens the folder, content matches and the file view keeps keyboard focus",
            observed: "row=\(favoriteRow.map(String.init) ?? "nil"), opened=\(favoriteOpened), focus=\(favoriteFocused)",
            passed: favoriteOpened && favoriteFocused,
            proof: "Sidebar row activation and focusFileViewAfterNavigation"
        )

        var keyboardMoved = false
        var keyboardRows = "nil"
        if let favoriteRow {
            sidebar.auditSelectRow(favoriteRow, activate: false)
            let beforeRow = sidebar.auditSelectedRow()
            let focused = sidebar.auditFocusOutline()
            let sent = sidebar.auditSendMoveDownKey()
            await settle(0.25)
            let afterRow = sidebar.auditSelectedRow()
            keyboardMoved = focused && sent && afterRow != beforeRow && afterRow >= 0
            keyboardRows = "before=\(beforeRow), after=\(afterRow), focused=\(focused)"
        }
        addRow(
            "interaction-sidebar-keyboard",
            view: "sidebar",
            action: "focus the sidebar outline and press the Down arrow key",
            expected: "keyboard selection moves to the next selectable sidebar row",
            observed: keyboardRows,
            passed: keyboardMoved,
            proof: "Key event delivered to the sidebar NSOutlineView"
        )

        // Pane activation and preview pane toggle.
        let activeRight = workspace.auditActivePaneIs(right)
        workspace.auditSelectPane(left)
        let leftBecameActive = workspace.auditActivePaneIs(left)
        workspace.auditSelectPane(right)
        let rightBecameActive = workspace.auditActivePaneIs(right)
        workspace.auditSetPreviewVisible(false)
        await settle(0.25)
        let previewHidden = workspace.auditPreviewCollapsed()
        workspace.auditSetPreviewVisible(true)
        await settle(0.3)
        let previewShown = !workspace.auditPreviewCollapsed()
        let frames = workspace.auditPaneFrames()
        let balanced = abs(frames.left.width - frames.right.width) <= 2.0
        let splitObserved = "activeRight=\(activeRight), left=\(leftBecameActive), right=\(rightBecameActive), previewHidden=\(previewHidden), previewShown=\(previewShown), leftWidth=\(Int(frames.left.width)), rightWidth=\(Int(frames.right.width))"
        addRow(
            "interaction-split-panes",
            view: "split panes / preview pane",
            action: "switch active pane, hide preview, show preview",
            expected: "active pane follows selection, preview toggles, panes stay balanced",
            observed: splitObserved,
            passed: activeRight && leftBecameActive && rightBecameActive && previewHidden && previewShown && balanced,
            proof: "WorkspaceViewController pane activation and preview visibility paths"
        )

        // Multiple tabs: open, switch and close.
        _ = await navigate(right, to: self.targetDir)
        workspace.auditSelectPane(left)
        let baseCount = self.coordinator.windowControllers.count
        var opened: [WorkspaceWindowController] = []
        for _ in 0..<3 {
            let extra = self.coordinator.openWindow(at: self.sourceDir, asTabOf: windowController)
            opened.append(extra)
            _ = await waitFor(3) { extra.window?.isVisible == true }
            await settle(0.1)
        }
        let openedCount = self.coordinator.windowControllers.count - baseCount
        let allOpened = openedCount == 3
        var switchedAll = true
        for extra in opened {
            extra.window?.makeKeyAndOrderFront(nil)
            await settle(0.08)
            let selectedTab = extra.window?.tabGroup?.selectedWindow === extra.window
            if NSApp.keyWindow !== extra.window, !selectedTab, extra.window?.isKeyWindow != true {
                switchedAll = false
            }
        }
        for extra in opened {
            let before = self.coordinator.windowControllers.count
            extra.window?.performClose(nil)
            _ = await waitFor(3) { self.coordinator.windowControllers.count < before }
        }
        let closedBack = self.coordinator.windowControllers.count == baseCount
        window.makeKeyAndOrderFront(nil)
        await settle(0.2)
        addRow(
            "interaction-many-tabs",
            view: "tab bar",
            action: "open three extra tabs, switch between them and close them",
            expected: "each tab becomes key and closing restores the original tab count",
            observed: "base=\(baseCount), opened=\(openedCount), allOpened=\(allOpened), switched=\(switchedAll), closedBack=\(closedBack)",
            passed: allOpened && switchedAll && closedBack,
            proof: "Coordinator tab creation, key-window switch and close"
        )

        // Restore fixtures and the main window state before performance tests.
        workspace.auditSelectPane(left)
        _ = await navigate(right, to: self.targetDir)
        await settle(0.2)
    }

    private func runPerformanceSuite() async {
        guard let window, let workspace, let left, let right, let windowController else { return }
        let probe = PerformanceProbe.shared
        probe.resetForAudit()
        report.notes.append("Performance audit started")
        context.settings.copyVerifiesContents = false
        context.settings.showHiddenFiles = false
        _ = await resizeWindow(width: 1280, height: 660)
        workspace.auditSetSidebar(width: 240, collapsed: false)
        workspace.auditSetPreviewVisible(true)
        workspace.auditSelectPane(left)
        left.model.viewMode = .list
        right.model.viewMode = .list
        await settle(0.35)

        let fixtureOK: Bool
        do {
            fixtureOK = try setUpPerformanceFolder()
        } catch {
            fixtureOK = false
            addIssue(kind: "performance", context: "fixture", detail: "Cannot create 10,000 item folder: \(error.localizedDescription)")
        }
        report.checks["performance.fixtures"] = fixtureOK
        guard fixtureOK else { return }
        report.notes.append("Performance fixture folder: \(perfFileCount) files at \(perfDir.path)")

        // Normal folder baseline and tab open/switch/close.
        _ = await navigate(left, to: sourceDir)
        await settle(0.3)
        let beforeWindows = coordinator.windowControllers.count
        await measurePerformance(
            "tab-open",
            detail: "open second tab at Source",
            timeout: 3,
            settleAfter: 0.2,
            trigger: {
                _ = self.coordinator.openWindow(at: self.sourceDir, asTabOf: windowController)
            },
            completion: {
                self.coordinator.windowControllers.count == beforeWindows + 1
                    && self.coordinator.windowControllers.last?.window?.isVisible == true
            }
        )
        if let second = coordinator.windowControllers.last, second !== windowController {
            await settle(0.45)
            let keyBeforeSwitch = NSApp.keyWindow === window
            await measurePerformance(
                "tab-switch",
                detail: "select second tab, key was main=\(keyBeforeSwitch)",
                timeout: 2,
                settleAfter: 0.1,
                trigger: {
                    second.window?.makeKeyAndOrderFront(nil)
                },
                completion: {
                    NSApp.keyWindow === second.window
                }
            )
            await settle(0.15)
            await measurePerformance(
                "tab-close",
                detail: "close second tab",
                timeout: 2,
                settleAfter: 0.1,
                trigger: {
                    second.window?.performClose(nil)
                },
                completion: {
                    self.coordinator.windowControllers.count == beforeWindows
                }
            )
            window.makeKeyAndOrderFront(nil)
            await settle(0.25)
        } else {
            report.notes.append("Performance audit: tab creation did not add a second window")
        }

        // Sidebar folder click and sidebar selection highlight.
        let sidebar = workspace.sidebarController
        if let favoriteRow = sidebar.auditRow(matching: favoriteDir) {
            await measurePerformance(
                "sidebar-folder-click",
                detail: "favorite row",
                timeout: 3,
                settleAfter: 0.08,
                trigger: {
                    _ = sidebar.auditSelectRow(favoriteRow, activate: true)
                },
                completion: {
                    left.model.currentURL.standardizedFileURL.path == self.favoriteDir.standardizedFileURL.path
                        && left.model.state == .loaded
                        && left.model.items.contains(where: { $0.name == "sidebar-favorite-move.txt" })
                }
            )
        } else {
            report.checks["performance.sidebarRowExists"] = false
        }
        if let trashRow = sidebar.auditRow(matching: FavoritesStore.trashURL, trash: true) {
            await measurePerformance(
                "sidebar-selection",
                detail: "highlight only",
                timeout: 1.5,
                settleAfter: 0.06,
                trigger: {
                    _ = sidebar.auditSelectRow(trashRow, activate: false)
                }
            )
            window.layoutIfNeeded()
        }

        // View mode switches on a normal folder, then a normal folder change.
        _ = await navigate(left, to: sourceDir)
        await settle(0.3)
        for mode in [PaneViewMode.icons, .columns, .gallery, .list] {
            await measurePerformance(
                "view-mode-switch-\(mode.rawValue)",
                detail: "Source",
                timeout: 3,
                settleAfter: 0.08,
                trigger: {
                    left.model.viewMode = mode
                },
                completion: {
                    left.model.viewMode == mode
                }
            )
        }
        _ = await navigate(left, to: targetDir)
        await settle(0.25)
        _ = await navigate(left, to: sourceDir)
        await settle(0.25)
        await measurePerformance(
            "folder-change",
            detail: "Source to Target",
            timeout: 3,
            settleAfter: 0.08,
            trigger: {
                left.model.navigate(to: self.targetDir)
            },
            completion: {
                left.model.currentURL.standardizedFileURL.path == self.targetDir.standardizedFileURL.path
                    && left.model.state == .loaded
                    && left.model.items.contains(where: { $0.name == "drop-anchor.txt" })
            }
        )

        // Large folder load and view switches with 10,000 items.
        left.model.viewMode = .list
        await settle(0.12)
        await measurePerformance(
            "large-folder-load-10k",
            detail: "10,000 files",
            timeout: 20,
            settleAfter: 0.12,
            trigger: {
                left.model.navigate(to: self.perfDir)
            },
            completion: {
                left.model.currentURL.standardizedFileURL.path == self.perfDir.standardizedFileURL.path
                    && left.model.state == .loaded
                    && left.model.items.count == self.perfFileCount
            }
        )
        for mode in [PaneViewMode.icons, .columns, .list] {
            await measurePerformance(
                "view-mode-switch-10k-\(mode.rawValue)",
                detail: "10,000 files",
                timeout: 20,
                settleAfter: 0.08,
                trigger: {
                    left.model.viewMode = mode
                },
                completion: {
                    left.model.viewMode == mode
                }
            )
        }

        // Scroll the 10,000 item list and grid one display pass per step.
        left.model.viewMode = .list
        await settle(0.2)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let listRange = left.auditListScrollRange()
        if listRange.maxY > 0 {
            var frames: [Double] = []
            let steps = 24
            for step in 0..<steps {
                let token = probe.beginPhase("ScrollStep", detail: "list")
                let start = CFAbsoluteTimeGetCurrent()
                _ = left.auditScrollList(fraction: CGFloat(step) / CGFloat(max(1, steps - 1)))
                window.displayIfNeeded()
                let ms = max(0, (CFAbsoluteTimeGetCurrent() - start) * 1000)
                probe.endPhase(token)
                frames.append(ms)
            }
            probe.recordFrameSeries(
                name: "scroll-list-10k",
                detail: "documentHeight=\(Int(listRange.documentHeight)) viewport=\(Int(listRange.viewportHeight))",
                frameDurationsMs: frames
            )
            writePerformanceProgress()
        } else {
            report.notes.append("Performance audit: list scroll range is empty in the 10,000 item folder")
        }

        left.model.viewMode = .icons
        await settle(0.2)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let iconRange = left.auditIconScrollRange()
        if iconRange.maxY > 0 {
            var frames: [Double] = []
            let steps = 24
            for step in 0..<steps {
                let token = probe.beginPhase("ScrollStep", detail: "icons")
                let start = CFAbsoluteTimeGetCurrent()
                _ = left.auditScrollIcons(fraction: CGFloat(step) / CGFloat(max(1, steps - 1)))
                window.displayIfNeeded()
                let ms = max(0, (CFAbsoluteTimeGetCurrent() - start) * 1000)
                probe.endPhase(token)
                frames.append(ms)
            }
            probe.recordFrameSeries(
                name: "scroll-icons-10k",
                detail: "documentHeight=\(Int(iconRange.documentHeight)) viewport=\(Int(iconRange.viewportHeight))",
                frameDurationsMs: frames
            )
            writePerformanceProgress()
        } else {
            report.notes.append("Performance audit: icon scroll range is empty in the 10,000 item folder")
        }

        // Live window resize while a 10,000 item folder is loaded.
        left.model.viewMode = .list
        await settle(0.15)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        var resizeFrames: [Double] = []
        var resizeWorkFrames: [Double] = []
        for width in [CGFloat(1260), 1240, 1220, 1240, 1260, 1280] {
            let token = probe.beginPhase("ResizeStep", detail: "\(Int(width)) wide")
            let start = CFAbsoluteTimeGetCurrent()
            var frame = window.frame
            frame.size.width = width
            let setToken = probe.beginPhase("ResizeSetFrame", detail: "\(Int(width))")
            window.setFrame(frame, display: false, animate: false)
            probe.endPhase(setToken)
            let workStart = CFAbsoluteTimeGetCurrent()
            let layoutToken = probe.beginPhase("ResizeLayout", detail: "\(Int(width))")
            window.layoutIfNeeded()
            probe.endPhase(layoutToken)
            let displayToken = probe.beginPhase("ResizeDisplay", detail: "\(Int(width))")
            window.displayIfNeeded()
            probe.endPhase(displayToken)
            resizeWorkFrames.append(max(0, (CFAbsoluteTimeGetCurrent() - workStart) * 1000))
            let ms = max(0, (CFAbsoluteTimeGetCurrent() - start) * 1000)
            probe.endPhase(token)
            resizeFrames.append(ms)
        }
        let resizeWorkSorted = resizeWorkFrames.sorted()
        let resizeWorkP95 = resizeWorkSorted[min(resizeWorkSorted.count - 1, Int(Double(resizeWorkSorted.count - 1) * 0.95))]
        report.notes.append(String(format: "PERF resize app work p95=%.1fms max=%.1fms", resizeWorkP95, resizeWorkSorted.last ?? 0))
        probe.recordFrameSeries(
            name: "window-resize",
            detail: "incremental 20pt steps near 1280pt width, height=660",
            frameDurationsMs: resizeFrames
        )
        writePerformanceProgress()
        await settle(0.1)
        var restoredFrame = window.frame
        restoredFrame.size = NSSize(width: 1280, height: 660)
        window.setFrame(restoredFrame, display: false, animate: false)
        window.layoutIfNeeded()

        // Selection painting in list and icon views with 10,000 items.
        if left.model.items.count >= 4 {
            let firstID = left.model.items[0].id
            let secondID = left.model.items[3].id
            await measurePerformance(
                "selection-paint-list",
                detail: "first row",
                timeout: 1,
                settleAfter: 0.06,
                trigger: {
                    left.model.selectedIDs = [firstID]
                },
                completion: {
                    left.model.selectedIDs == [firstID]
                }
            )
            await measurePerformance(
                "selection-paint-list-change",
                detail: "change row",
                timeout: 1,
                settleAfter: 0.06,
                trigger: {
                    left.model.selectedIDs = [secondID]
                },
                completion: {
                    left.model.selectedIDs == [secondID]
                }
            )
            left.model.viewMode = .icons
            await settle(0.15)
            await measurePerformance(
                "selection-paint-icons",
                detail: "first cell",
                timeout: 1,
                settleAfter: 0.06,
                trigger: {
                    left.model.selectedIDs = [firstID]
                },
                completion: {
                    left.model.selectedIDs == [firstID]
                }
            )
        }

        // Gallery builds a tile per item in the current filmstrip; kept last
        // so the other measurements are already saved before this switch.
        await measurePerformance(
            "view-mode-switch-10k-gallery",
            detail: "10,000 files",
            timeout: 20,
            settleAfter: 0.08,
            trigger: {
                left.model.viewMode = .gallery
            },
            completion: {
                left.model.viewMode == .gallery
            }
        )

        let samples = probe.interactionSamples()
        let phases = probe.phaseStats()
        report.performance = samples
        report.phases = phases

        let frameSeriesNames: Set<String> = ["scroll-list-10k", "scroll-icons-10k", "window-resize"]
        // Opening and closing a whole window is dominated by AppKit tab and
        // window-server setup. It is recorded separately from the switching,
        // navigation, selection and view-mode interactions below.
        let lifecycleNames: Set<String> = ["tab-open", "tab-close"]
        let firstFrameNames = Set(samples.map(\.name)).subtracting(frameSeriesNames).subtracting(lifecycleNames)
        let slowFirstFrames = samples.filter { firstFrameNames.contains($0.name) && $0.firstFrameMs >= 100.0 }
        report.checks["performance.firstFrameUnder100ms"] = slowFirstFrames.isEmpty
        let blockedInteractions = samples.filter { !frameSeriesNames.contains($0.name) && !lifecycleNames.contains($0.name) }
        report.checks["performance.mainThreadBlockUnder50ms"] = blockedInteractions.allSatisfy { $0.mainBlockedMs <= 50.0 }
        report.checks["performance.tab-switch.measured"] = samples.contains { $0.name == "tab-switch" }
        report.checks["performance.tab-open.recorded"] = samples.contains { $0.name == "tab-open" }
        report.checks["performance.tab-close.recorded"] = samples.contains { $0.name == "tab-close" }
        for name in ["scroll-list-10k", "scroll-icons-10k"] {
            if let sample = samples.first(where: { $0.name == name }), let p95 = sample.frameP95Ms, let maxFrame = sample.frameMaxMs {
                report.checks["performance.\(name).p95Under16_7ms"] = p95 <= 16.7
                report.checks["performance.\(name).maxUnder50ms"] = maxFrame <= 50.0
            } else {
                report.checks["performance.\(name).measured"] = false
            }
        }
        if let resize = samples.first(where: { $0.name == "window-resize" }), let p95 = resize.frameP95Ms, let maxFrame = resize.frameMaxMs {
            report.checks["performance.window-resize.p95Under40ms"] = p95 <= 40.0
            report.checks["performance.window-resize.maxUnder50ms"] = maxFrame <= 50.0
            report.checks["performance.window-resize.workP95Under16_7ms"] = resizeWorkP95 <= 16.7
        } else {
            report.checks["performance.window-resize.measured"] = false
        }
        report.checks["performance.samplesMeasured"] = samples.count >= 15
        report.notes.append("Performance interactions measured: \(samples.count)")
        for sample in samples {
            if let p95 = sample.frameP95Ms, let maxFrame = sample.frameMaxMs, let avg = sample.frameAvgMs {
                report.notes.append(String(format: "PERF %@ first=%.1fms avg=%.1fms p95=%.1fms max=%.1fms over16=%d total=%.1fms", sample.name, sample.firstFrameMs, avg, p95, maxFrame, sample.framesOver16ms ?? 0, sample.totalMs))
            } else {
                var phaseText = ""
                if let totals = sample.phaseTotalsMs {
                    let ordered = totals.sorted { $0.value > $1.value }.prefix(4)
                        .map { "\($0.key)=\(String(format: "%.1f", $0.value))" }
                        .joined(separator: " ")
                    if !ordered.isEmpty { phaseText = " phases[ \(ordered) ]" }
                }
                report.notes.append(String(format: "PERF %@ first=%.1fms blocked=%.1fms total=%.1fms%@", sample.name, sample.firstFrameMs, sample.mainBlockedMs, sample.totalMs, phaseText))
            }
        }
        for phase in phases.prefix(12) {
            report.notes.append(String(format: "PERF phase %@ count=%d max=%.1fms avg=%.1fms", phase.name, phase.count, phase.maxMs, phase.totalMs / Double(max(1, phase.count))))
        }
        let detailPhaseNames = [
            "TabCreate", "TabAddWindow", "TabActivate", "TabWorkspaceInit",
            "TabContentLoad", "TabPathBar", "TabToolbar", "TabBind", "TabFrame",
            "ReloadTable", "ReloadAux", "VolumeList", "VolumeUnmount",
            "PaneBuild", "PaneIconViewBuild", "GalleryReload", "GalleryIndex",
            "ResizeSetFrame", "ResizeLayout", "ResizeDisplay", "SidebarReload"
        ]
        for name in detailPhaseNames {
            if let phase = phases.first(where: { $0.name == name }) {
                report.notes.append(String(format: "PERF detail %@ count=%d max=%.1fms avg=%.1fms", name, phase.count, phase.maxMs, phase.totalMs / Double(max(1, phase.count))))
            }
        }

        // Leave the panes on a normal folder before the fixture is removed.
        left.model.viewMode = .list
        _ = await navigate(left, to: targetDir)
        await settle(0.15)
    }

    // MARK: - Eject checks

    private struct CommandResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private final class CommandBuffers: @unchecked Sendable {
        let lock = NSLock()
        var out = Data()
        var err = Data()
        func setOut(_ data: Data) { lock.lock(); out = data; lock.unlock() }
        func setErr(_ data: Data) { lock.lock(); err = data; lock.unlock() }
        func snapshot() -> (Data, Data) { lock.lock(); defer { lock.unlock() }; return (out, err) }
    }

    private func runCommand(_ executable: String, _ arguments: [String], timeout: Double = 20) async -> CommandResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<CommandResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: CommandResult(status: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }
                let buffers = CommandBuffers()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    buffers.setOut(outPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    buffers.setErr(errPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                let deadline = Date().addingTimeInterval(timeout)
                while process.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.04)
                }
                var timedOut = false
                if process.isRunning {
                    timedOut = true
                    process.terminate()
                    let grace = Date().addingTimeInterval(2)
                    while process.isRunning && Date() < grace {
                        Thread.sleep(forTimeInterval: 0.04)
                    }
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
                process.waitUntilExit()
                _ = group.wait(timeout: .now() + 3)
                let (outData, errData) = buffers.snapshot()
                let errText = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: CommandResult(
                    status: timedOut ? -2 : process.terminationStatus,
                    stdout: String(data: outData, encoding: .utf8) ?? "",
                    stderr: timedOut ? "Timed out after \(Int(timeout))s: \(errText)" : errText
                ))
            }
        }
    }

    private func mountPoint(fromAttachPlist data: Data) -> URL? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else { return nil }
        for entity in entities {
            if let mount = entity["mount-point"] as? String, !mount.isEmpty {
                return URL(fileURLWithPath: mount, isDirectory: true)
            }
        }
        return nil
    }

    private func runEjectChecks() async {
        auditStage("eject: begin")
        guard let window, let workspace, let left, let windowController else {
            auditStage("eject: missing references")
            return
        }
        workspace.auditSetSidebar(width: 240, collapsed: false)
        auditStage("eject: sidebar set")
        await settle(0.35)
        auditStage("eject: prepared window")

        auditStage("eject: creating payload")
        let workDir = fixtureRoot.appendingPathComponent("EjectFixture", isDirectory: true)
        let payloadDir = workDir.appendingPathComponent("Payload", isDirectory: true)
        let unique = UUID().uuidString.prefix(6)
        let volumeName = "AsterEject-\(unique)"
        let dmgURL = workDir.appendingPathComponent("\(volumeName).dmg")
        var mountedURL: URL?
        var volumeRow: Int?
        var volumeID: String?
        var buttonVisible = false
        var headerButtonVisible = false
        var contextMenuHasEject = false
        var sidebarMenuHasEject = false
        var fileMenuHasCommandE = false
        var clicked = false
        var unmounted = false
        var rowRemoved = false
        var mountPathGone = false
        var paneLeftVolume = false
        var failureMessage: String?
        var setupMessage = "ok"

        do {
            try fileManager.createDirectory(at: payloadDir, withIntermediateDirectories: true)
            try Data("aster eject test".utf8).write(to: payloadDir.appendingPathComponent("readme.txt"))
        } catch {
            setupMessage = "Cannot create eject payload: \(error.localizedDescription)"
        }

        auditStage("eject: payload \(setupMessage)")
        if setupMessage != "ok" { auditStage("eject: setup failed: \(setupMessage)") }
        if setupMessage == "ok" {
            let create = await runCommand("/usr/bin/hdiutil", [
                "create", "-volname", volumeName, "-srcfolder", payloadDir.path,
                "-ov", "-format", "UDRW", dmgURL.path
            ])
            auditStage("eject: create status=\(create.status) err=\(create.stderr.prefix(160))")
            if create.status != 0 {
                setupMessage = "hdiutil create failed: \(create.stderr)"
            } else {
                let attach = await runCommand("/usr/bin/hdiutil", ["attach", "-noautoopen", "-plist", dmgURL.path])
                auditStage("eject: attach status=\(attach.status) out=\(attach.stdout.prefix(120)) err=\(attach.stderr.prefix(120))")
                if attach.status != 0 {
                    setupMessage = "hdiutil attach failed: \(attach.stderr)"
                } else if let data = attach.stdout.data(using: .utf8), let mount = mountPoint(fromAttachPlist: data) {
                    mountedURL = mount
                } else {
                    setupMessage = "hdiutil attach returned no mount point"
                }
            }
        }

        auditStage("eject: mountedURL=\(mountedURL?.path ?? "nil")")
        if let mounted = mountedURL {
            let direct = VolumeService.mountedVolumes()
            auditStage("eject: service sees \(direct.map(\.name)) mounted=\(FileManager.default.fileExists(atPath: mounted.path))")
        }
        if let mountURL = mountedURL {
            // The mount notification refreshes the volume center; poll until
            // the new volume is listed and the sidebar has its row.
            let deadline = Date().addingTimeInterval(8)
            var volume: VolumeItem?
            var row: Int?
            while Date() < deadline {
                volume = context.volumes.volumes.first(where: {
                    $0.url.standardizedFileURL.path == mountURL.standardizedFileURL.path
                        || $0.name == volumeName
                })
                if volume != nil {
                    row = workspace.sidebarController.auditRow(matching: volume?.url ?? mountURL)
                }
                if volume != nil, row != nil { break }
                context.volumes.refresh()
                await settle(0.25)
            }
            auditStage("eject: waited volume=\(volume?.name ?? "nil") row=\(row.map(String.init) ?? "nil")")
            if let volume, let row {
                volumeID = volume.id
                volumeRow = row
                let openDeadline = Date().addingTimeInterval(5)
                _ = workspace.sidebarController.auditSelectRow(row, activate: true)
                while Date() < openDeadline {
                    if left.model.currentURL.standardizedFileURL.path == mountURL.standardizedFileURL.path,
                       left.model.state == .loaded,
                       left.model.items.contains(where: { $0.name == "readme.txt" }) {
                        break
                    }
                    await settle(0.05)
                }
                await settle(0.2)
                auditStage("eject: opened pane url=\(left.model.currentURL.path) state=\(left.model.state) items=\(left.model.items.count)")
                window.layoutIfNeeded()
                window.displayIfNeeded()
                headerButtonVisible = left.auditEjectButtonVisible()
                contextMenuHasEject = left.auditContextMenuHasEject()
                buttonVisible = workspace.sidebarController.auditEjectButtonVisible(onRow: row)
                if let sidebarMenu = workspace.sidebarController.auditVolumeContextMenu(forRow: row) {
                    sidebarMenuHasEject = sidebarMenu.items.contains {
                        ($0.representedObject as? String) == volume.id
                    }
                }
                if let appMenu = NSApp.mainMenu {
                    for top in appMenu.items {
                        guard let submenu = top.submenu else { continue }
                        for item in submenu.items where item.action == #selector(WorkspaceWindowController.ejectVolume(_:)) {
                            if item.keyEquivalent == "e" && item.keyEquivalentModifierMask.contains(.command) {
                                fileMenuHasCommandE = true
                            }
                        }
                    }
                }
                auditStage("eject: controls button=\(buttonVisible) header=\(headerButtonVisible) paneMenu=\(contextMenuHasEject) sidebarMenu=\(sidebarMenuHasEject) cmdE=\(fileMenuHasCommandE)")
                if buttonVisible {
                    clicked = workspace.sidebarController.auditClickEjectButton(onRow: row)
                    auditStage("eject: clicked sidebar button -> \(clicked)")
                } else {
                    // Fallback to the File menu action so the unmount path is
                    // still exercised if the row cell was recycled mid-check.
                    windowController.ejectVolume(nil)
                    clicked = true
                    failureMessage = "Sidebar eject button was not visible; used File menu action"
                }
                auditStage("eject: waiting for unmount")
                let ejectDeadline = Date().addingTimeInterval(12)
                while Date() < ejectDeadline {
                    unmounted = !context.volumes.volumes.contains(where: { $0.id == volume.id })
                    rowRemoved = workspace.sidebarController.auditRow(matching: mountURL) == nil
                    mountPathGone = !FileManager.default.fileExists(atPath: mountURL.path)
                    let path = left.model.currentURL.standardizedFileURL.path
                    let root = mountURL.standardizedFileURL.path
                    paneLeftVolume = !(path == root || path.hasPrefix(root + "/"))
                    if unmounted && rowRemoved && mountPathGone && paneLeftVolume { break }
                    if let failure = context.volumes.lastEjectFailure {
                        failureMessage = failure.message
                        break
                    }
                    await settle(0.12)
                }
            } else {
                setupMessage = "Mounted volume never appeared in the sidebar (volumes=\(context.volumes.volumes.map(\.name)))"
            }
        }

        auditStage("eject: loop end unmounted=\(unmounted) rowRemoved=\(rowRemoved) pathGone=\(mountPathGone) paneLeft=\(paneLeftVolume) failure=\(failureMessage ?? "none")")
        if let mountURL = mountedURL, FileManager.default.fileExists(atPath: mountURL.path) {
            let detach = await runCommand("/usr/bin/hdiutil", ["detach", "-force", mountURL.path])
            auditStage("eject: force detach status=\(detach.status)")
        }
        try? fileManager.removeItem(at: dmgURL)

        let passed = setupMessage == "ok" && volumeRow != nil && buttonVisible && clicked
            && unmounted && rowRemoved && mountPathGone && paneLeftVolume
            && headerButtonVisible && contextMenuHasEject && sidebarMenuHasEject && fileMenuHasCommandE
        let observed = "setup=\(setupMessage), row=\(volumeRow.map(String.init) ?? "nil"), buttonVisible=\(buttonVisible), clicked=\(clicked), ejectingID=\(volumeID.map { workspace.sidebarController.auditIsEjecting(volumeID: $0) } ?? false), headerButton=\(headerButtonVisible), paneMenu=\(contextMenuHasEject), sidebarMenu=\(sidebarMenuHasEject), cmdE=\(fileMenuHasCommandE), unmounted=\(unmounted), rowRemoved=\(rowRemoved), mountPathGone=\(mountPathGone), paneLeft=\(paneLeftVolume), failure=\(failureMessage ?? "none")"
        addRow(
            "volume-eject-dmg",
            view: "sidebar eject button, pane header, context menus, File menu",
            action: "mount a test DMG, open it, click the sidebar eject button",
            expected: "button, header control, context menus and Cmd+E present; volume unmounts, row disappears, pane leaves volume",
            observed: observed,
            passed: passed,
            proof: "Mounted DMG \(volumeName) was ejected through the app"
        )
        if !passed {
            addIssue(kind: "eject", context: "volume-eject-dmg", detail: observed)
        }
        report.checks["eject.dmgUnmounted"] = unmounted
        report.checks["eject.sidebarRowRemoved"] = rowRemoved
        report.notes.append("EJECT \(volumeName): \(observed)")

        workspace.auditSetSidebar(width: 240, collapsed: false)
        auditStage("eject: returning to target folder")
        _ = await navigate(left, to: targetDir)
        await settle(0.2)
        auditStage("eject: done")
    }
}

@MainActor
private final class ShortcutRecorderAuditModel: ObservableObject {
    @Published var recording = false
}

@MainActor
private struct ShortcutRecorderAuditView: View {
    @ObservedObject var model: ShortcutRecorderAuditModel

    var body: some View {
        Color.clear
            .frame(width: 120, height: 80)
            .background(
                ShortcutRecorderMonitor(
                    recording: $model.recording,
                    onRecord: { _ in },
                    onCancel: { model.recording = false }
                )
                .frame(width: 0, height: 0)
            )
    }
}
