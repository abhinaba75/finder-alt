import AppKit
import Combine
import Foundation
import AsterCore

/// Snapshot of the donut for the UI audit.
struct DonutAuditSnapshot: Equatable {
    let visible: Bool
    let face: String
    let slots: [String]
    let highlighted: String
    let progressPhase: String?
    let jobCount: Int
    let progressFraction: Double?
}

/// App-facing owner of the conversion queue and the Option-drag donut.
/// Reads the Filee switches from the same defaults as Settings and forwards
/// UI actions to the queue and the donut controller.
@MainActor
final class ConversionCenter: ObservableObject {
    @Published private(set) var jobs: [ConversionJob] = []
    @Published private(set) var historyEntries: [ConversionHistoryEntry] = []
    let settings: ConversionSettingsStore
    let options: ConversionPreferences
    let history: ConversionHistoryStore
    let onboarding: ConversionOnboardingController
    let donut = DonutController()
    private let client: ConversionClient
    private let queue: ConversionQueue

    /// Shows the Conversions window. Set by the coordinator.
    var onShowWindow: (() -> Void)?
    /// Selects a finished output in a visible pane. Returns false when no pane
    /// shows its folder, so the caller can reveal it in Finder instead.
    var onRevealOutput: ((URL) -> Bool)?
    /// Called once when a job ends, for Undo registration in the coordinator.
    var onJobFinished: ((ConversionJob) -> Void)?

    // Donut gesture state.
    private var tracker = ConversionGestureTracker()
    private var gestureSources: [URL] = []
    private var gestureSlots: [DonutSlot] = []
    private var gestureKeyboardMode = false
    private var highlighted: DonutHit = .hub
    private var openGroupIndex: Int?
    private var lastGesturePoint: ConversionPoint = .zero
    private var dwellTimer: Timer?

    // Progress face state.
    private var progressJobIDs: [String] = []
    private var progressOutputURL: URL?
    private var progressHideWorkItem: DispatchWorkItem?

    init(defaults: UserDefaults = .standard, helperURL: URL? = nil, historyURL: URL? = nil) {
        let settings = ConversionSettingsStore(defaults: defaults)
        self.settings = settings
        let options = ConversionPreferences(defaults: defaults)
        self.options = options
        let history = ConversionHistoryStore(fileURL: historyURL)
        self.history = history
        self.onboarding = ConversionOnboardingController(preferences: options)
        self.historyEntries = history.entries
        let client = ConversionClient(helperURL: helperURL)
        self.client = client
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 2)
        self.queue = queue
        queue.onChange = { [weak self] jobs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.jobs = jobs
                self.jobsDidUpdate(jobs)
            }
        }
        queue.onJobFinished = { [weak self] job in
            Task { @MainActor [weak self] in
                self?.handleFinished(job)
            }
        }
        donut.onCancelProgress = { [weak self] in
            MainActor.assumeIsolated { _ = self?.cancelDonutProgress() }
        }
        donut.onRevealOutput = { [weak self] in
            MainActor.assumeIsolated { _ = self?.revealProgress() }
        }
        donut.onKey = { [weak self] command in
            MainActor.assumeIsolated { self?.handleDonutKey(command) ?? false }
        }
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.historySettingChanged()
            }
        }
    }

    private func historySettingChanged() {
        let visible = showsHistory ? history.entries : []
        if visible != historyEntries {
            historyEntries = visible
        }
    }

    // MARK: Switches, history and window actions

    func isSwitchOn(_ key: String) -> Bool {
        settings.isOn(key: key)
    }

    var showsHistory: Bool { settings.isOn(key: "ui.history") }

    var activeJobCount: Int { jobs.filter { $0.state.isActive }.count }
    var hasActiveJobs: Bool { activeJobCount > 0 }
    var finishedJobs: [ConversionJob] { jobs.filter { !$0.state.isActive } }

    /// Newest finished job that produced an output.
    var lastSucceededJob: ConversionJob? {
        jobs.last(where: { $0.state == .succeeded })
    }

    /// Plan for the File menu, toolbar and shortcut entry. It depends on the
    /// master switch and family switches, not on the context menu switch.
    func actionPlan(for sources: [URL]) -> ConversionMenuPlan? {
        ConversionMenuBuilder.donutPlan(for: sources) { [settings] key in
            settings.isOn(key: key)
        }
    }

    func cancelAllJobs() {
        queue.cancelAll()
    }

    func revealLastOutput() {
        guard let job = lastSucceededJob else { return }
        if !(onRevealOutput?(job.outputURL) ?? false) {
            reveal(job)
        }
    }

    func openLastOutput() {
        guard let job = lastSucceededJob else { return }
        open(job)
    }

    func clearFinishedJobs() {
        queue.clearFinished()
    }

    /// Cancels every active job and waits briefly for the helper to answer,
    /// used by the quit guard before the app terminates.
    func cancelAllAndWait(timeout: TimeInterval = 5) async {
        guard hasActiveJobs else { return }
        queue.cancelAll()
        let deadline = Date().addingTimeInterval(timeout)
        while hasActiveJobs, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Records a finished job in history when `ui.history` is on.
    private func recordHistory(for job: ConversionJob) {
        guard settings.isOn(key: "ui.history") else { return }
        guard history.add(job: job) != nil else { return }
        historyEntries = history.entries
    }

    func clearHistory() {
        history.clear()
        historyEntries = []
    }

    func revealHistoryEntry(_ entry: ConversionHistoryEntry) {
        guard let path = entry.outputPath else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSSound.beep()
            return
        }
        if !(onRevealOutput?(url) ?? false) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func reloadHistory() {
        history.reload()
        historyEntries = showsHistory ? history.entries : []
    }

    /// Shows the first-use donut guide once when `ui.onboarding` is on.
    func showOnboardingIfNeeded() {
        guard settings.isOn(key: "enabled"), settings.isOn(key: "ui.onboarding"),
              !options.onboardingSeen else { return }
        onboarding.show(modifier: options.gestureModifier)
    }

    /// The Convert to submenu plan for a selection, or nil when the entry
    /// point is turned off.
    func menuPlan(for sources: [URL]) -> ConversionMenuPlan? {
        ConversionMenuBuilder.plan(for: sources) { [settings] key in
            settings.isOn(key: key)
        }
    }

    /// The donut plan for a selection. Nil when the master switch or the
    /// drag gesture switch is off, or when no target fits.
    func donutPlan(for sources: [URL]) -> ConversionMenuPlan? {
        guard settings.isOn(key: "entry.dragGesture") else { return nil }
        return ConversionMenuBuilder.donutPlan(for: sources) { [settings] key in
            settings.isOn(key: key)
        }
    }

    // MARK: Queue

    /// Queues one job per selected file. Returns the jobs added to the queue.
    /// Refuses to run when the master switch or a family switch is off. The
    /// Conversions window opens only when `openWindow` is true.
    @discardableResult
    func enqueue(sources: [URL], targetFormatID: String, openWindow: Bool = true) -> [ConversionJob] {
        guard settings.isOn(key: "enabled"),
              let target = FileFormatCatalogue.format(forID: targetFormatID) else { return [] }
        if let targetFamily = ConversionSupport.familyKey(forTarget: target),
           !settings.isOn(key: targetFamily) {
            return []
        }
        var added: [ConversionJob] = []
        for source in sources {
            guard let sourceFamily = ConversionSupport.familyKey(forSourceAt: source),
                  settings.isOn(key: sourceFamily),
                  ConversionSupport.route(sourceURL: source, targetFormatID: targetFormatID) != nil else {
                continue
            }
            added.append(queue.enqueue(source: source, target: target))
        }
        guard !added.isEmpty else { return [] }
        jobs = queue.jobs
        showOnboardingIfNeeded()
        if openWindow {
            onShowWindow?()
        }
        return added
    }

    func cancel(_ job: ConversionJob) {
        queue.cancel(id: job.id)
    }

    func reveal(_ job: ConversionJob) {
        NSWorkspace.shared.activateFileViewerSelecting([job.outputURL])
    }

    func open(_ job: ConversionJob) {
        NSWorkspace.shared.open(job.outputURL)
    }

    func shutdown() {
        cancelDonutGesture(.cancelled)
        donut.hide()
        progressHideWorkItem?.cancel()
        queue.shutdown(reason: "Conversion stopped because Aster quit.")
    }

    private func handleFinished(_ job: ConversionJob) {
        recordHistory(for: job)
        switch job.state {
        case .succeeded:
            onJobFinished?(job)
            if settings.isOn(key: "ui.revealResult"),
               !(onRevealOutput?(job.outputURL) ?? false) {
                reveal(job)
            }
        case .failed:
            if settings.isOn(key: "ui.openConversionsOnFailure") {
                onShowWindow?()
            }
        case .queued, .running, .cancelled:
            break
        }
    }

    // MARK: Donut pointer gesture

    var isDonutGestureActive: Bool { tracker.isActive }

    /// Builds the donut slots for a selection with the current switches.
    private func donutSlots(for plan: ConversionMenuPlan) -> [DonutSlot] {
        DonutBuilder.slots(for: plan, groupsEnabled: settings.isOn(key: "ui.groups"))
    }

    /// Arms the gesture on mouse-down. The swich `entry.dragGesture` must be
    /// on and the selection must produce at least one donut slot.
    @discardableResult
    func beginDonutGesture(sources: [URL], atScreenPoint point: NSPoint, modifierHeld: Bool) -> Bool {
        guard modifierHeld, !tracker.isActive else { return false }
        guard let plan = donutPlan(for: sources), plan.isEnabled else { return false }
        if donut.hasProgress {
            resetProgressTracking()
        }
        let slots = donutSlots(for: plan)
        guard !slots.isEmpty else { return false }
        tracker.reset()
        let start = ConversionPoint(x: Double(point.x), y: Double(point.y))
        guard tracker.begin(at: start, modifierHeld: true) else { return false }
        gestureSources = plan.sources
        gestureSlots = slots
        gestureKeyboardMode = false
        highlighted = .hub
        openGroupIndex = nil
        lastGesturePoint = start
        return true
    }

    /// Feeds a pointer move. Opens the donut when the drag passes the
    /// threshold, then updates the highlighted slot and group dwell.
    func updateDonutGesture(atScreenPoint point: NSPoint, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard tracker.isActive else { return }
        let screenPoint = ConversionPoint(x: Double(point.x), y: Double(point.y))
        lastGesturePoint = screenPoint
        let justOpened = tracker.update(point: screenPoint, timestamp: timestamp)
        if justOpened {
            presentDonut(at: screenPoint)
            startDwellTimer()
        }
        guard tracker.phase == .donut, donut.isVisible else { return }
        refreshHighlight(at: screenPoint, timestamp: timestamp)
    }

    /// Ends the pointer gesture and commits or cancels the donut.
    @discardableResult
    func endDonutGesture(atScreenPoint point: NSPoint, modifierHeld: Bool) -> ConversionGestureOutcome {
        guard tracker.isActive else { return .click }
        let screenPoint = ConversionPoint(x: Double(point.x), y: Double(point.y))
        let now = ProcessInfo.processInfo.systemUptime
        lastGesturePoint = screenPoint
        if tracker.phase == .tracking {
            _ = tracker.update(point: screenPoint, timestamp: now)
            if tracker.phase == .donut {
                presentDonut(at: screenPoint)
            }
        }
        if tracker.phase == .donut, donut.isVisible {
            refreshHighlight(at: screenPoint, timestamp: now)
        }
        let selection = selectionForCurrentHighlight()
        let outcome = tracker.end(at: screenPoint, modifierHeld: modifierHeld, selection: selection)
        finishGesture(outcome)
        return outcome
    }

    /// Opens the donut straight away for the keyboard command.
    @discardableResult
    func openDonutKeyboard(sources: [URL], anchorScreenPoint point: NSPoint) -> Bool {
        guard !tracker.isActive else { return false }
        guard let plan = donutPlan(for: sources), plan.isEnabled else { return false }
        let slots = donutSlots(for: plan)
        guard !slots.isEmpty else { return false }
        if donut.hasProgress {
            resetProgressTracking()
        }
        tracker.reset()
        let anchor = ConversionPoint(x: Double(point.x), y: Double(point.y))
        guard tracker.openKeyboard(at: anchor) else { return false }
        gestureSources = plan.sources
        gestureSlots = slots
        gestureKeyboardMode = true
        highlighted = .hub
        openGroupIndex = nil
        lastGesturePoint = anchor
        presentDonut(at: anchor)
        guard donut.isVisible else {
            tracker.reset()
            return false
        }
        startDwellTimer()
        highlighted = .slice(index: 0)
        if gestureSlots.indices.contains(0), gestureSlots[0].isGroup {
            openGroupIndex = 0
            highlighted = .subSlice(groupIndex: 0, memberIndex: 0)
        }
        applyHighlight(highlighted)
        donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: highlighted, slots: gestureSlots))
        return true
    }

    /// Cancels the active donut gesture, for example on Escape or view loss.
    func cancelDonutGesture(_ reason: ConversionGestureCancelReason) {
        guard tracker.isActive else {
            if donut.isVisible, donut.face == .actions { donut.hide() }
            return
        }
        let outcome = tracker.cancel(reason) ?? .cancelled(reason)
        finishGesture(outcome)
    }

    private func presentDonut(at point: ConversionPoint) {
        guard donut.showActions(slots: gestureSlots, cursor: point) else {
            tracker.cancel(.tooSmall)
            finishGesture(.cancelled(.tooSmall))
            return
        }
        donut.setHighlight(.hub, openGroupIndex: nil)
        donut.announceHighlightIfNeeded("Conversion formats: \(DonutController.ringSummary(slots: gestureSlots))")
        if gestureKeyboardMode {
            highlighted = .slice(index: 0)
            if gestureSlots.indices.contains(0), gestureSlots[0].isGroup {
                openGroupIndex = 0
                highlighted = .subSlice(groupIndex: 0, memberIndex: 0)
            }
            applyHighlight(highlighted)
        }
    }

    private func refreshHighlight(at point: ConversionPoint, timestamp: TimeInterval) {
        guard tracker.phase == .donut, donut.isVisible else { return }
        let hit = donut.hitTest(screenPoint: point)
        var nextOpen = openGroupIndex
        switch hit {
        case .groupHeader(let index):
            if nextOpen != index {
                guard gestureSlots.indices.contains(index) else { break }
                if tracker.dwellOpen(forGroupAt: index, timestamp: timestamp) {
                    nextOpen = index
                }
            }
        case .subSlice(let groupIndex, _):
            nextOpen = groupIndex
            tracker.resetDwell()
        default:
            if nextOpen != nil {
                nextOpen = nil
                tracker.resetDwell()
            }
        }
        openGroupIndex = nextOpen
        if highlighted != hit {
            highlighted = hit
            if gestureKeyboardMode {
                donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: hit, slots: gestureSlots))
            }
        }
        donut.setHighlight(hit, openGroupIndex: nextOpen)
    }

    private func selectionForCurrentHighlight() -> DonutSelection? {
        switch highlighted {
        case .slice(let index):
            return DonutSelection(slotIndex: index)
        case .subSlice(let groupIndex, let memberIndex):
            return DonutSelection(slotIndex: groupIndex, memberIndex: memberIndex)
        case .groupHeader(let groupIndex):
            guard gestureSlots.indices.contains(groupIndex), !gestureSlots[groupIndex].members.isEmpty else { return nil }
            return DonutSelection(slotIndex: groupIndex, memberIndex: 0)
        case .hub, .outside:
            return nil
        }
    }

    private func applyHighlight(_ hit: DonutHit) {
        highlighted = hit
        donut.setHighlight(hit, openGroupIndex: openGroupIndex)
        if gestureKeyboardMode {
            donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: hit, slots: gestureSlots))
        }
    }

    private func finishGesture(_ outcome: ConversionGestureOutcome) {
        tracker.reset()
        stopDwellTimer()
        gestureKeyboardMode = false
        openGroupIndex = nil
        highlighted = .hub
        switch outcome {
        case .committed(let selection):
            guard let formatID = DonutBuilder.formatID(for: selection, in: gestureSlots) else {
                donut.hide()
                clearGestureContext()
                return
            }
            let sources = gestureSources
            clearGestureContext()
            commitDonut(sources: sources, formatID: formatID)
        case .cancelled, .click:
            donut.hide()
            clearGestureContext()
        }
    }

    private func clearGestureContext() {
        gestureSources = []
        gestureSlots = []
        gestureKeyboardMode = false
    }

    private func startDwellTimer() {
        stopDwellTimer()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dwellTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dwellTimer = timer
    }

    private func stopDwellTimer() {
        dwellTimer?.invalidate()
        dwellTimer = nil
    }

    private func dwellTick() {
        guard tracker.phase == .donut, !gestureKeyboardMode, donut.isVisible, donut.face == .actions else { return }
        refreshHighlight(at: lastGesturePoint, timestamp: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: Keyboard commands

    @discardableResult
    func handleDonutKey(_ command: DonutKeyCommand) -> Bool {
        guard donut.isVisible else { return false }
        // Tab flips between the actions face and the progress face whenever a
        // progress job exists, including after the gesture has committed.
        if command == .tab {
            return donut.flipFace()
        }
        if donut.face == .progress {
            switch command {
            case .tab:
                return false
            case .escape:
                if donut.progress.isFinished {
                    hideDonutProgress()
                } else {
                    cancelDonutProgress()
                }
                return true
            case .returnKey:
                if donut.progress.phase == .succeeded {
                    revealProgress()
                    return true
                }
                return false
            case .left, .right, .up, .down:
                return false
            }
        }
        guard tracker.phase == .donut else { return false }
        switch command {
        case .escape:
            cancelDonutGesture(.escape)
            return true
        case .tab:
            return false
        case .returnKey:
            commitKeyboardHighlight()
            return true
        case .left, .up:
            stepHighlight(-1)
            return true
        case .right, .down:
            stepHighlight(1)
            return true
        }
    }

    private func stepHighlight(_ delta: Int) {
        guard tracker.phase == .donut, !gestureSlots.isEmpty else { return }
        if let group = openGroupIndex, gestureSlots.indices.contains(group), gestureSlots[group].isGroup {
            let count = gestureSlots[group].members.count
            guard count > 0 else { return }
            if case .subSlice(let g, let m) = highlighted, g == group {
                let next = (m + delta + count) % count
                applyHighlight(.subSlice(groupIndex: group, memberIndex: next))
            } else {
                applyHighlight(.subSlice(groupIndex: group, memberIndex: delta > 0 ? 0 : count - 1))
            }
            return
        }
        let count = gestureSlots.count
        let current: Int
        switch highlighted {
        case .slice(let index): current = index
        case .groupHeader(let index): current = index
        default: current = delta > 0 ? -1 : 0
        }
        let next = (current + delta + count) % count
        if gestureSlots[next].isGroup {
            openGroupIndex = next
            applyHighlight(.subSlice(groupIndex: next, memberIndex: 0))
        } else {
            openGroupIndex = nil
            applyHighlight(.slice(index: next))
        }
    }

    private func commitKeyboardHighlight() {
        guard let selection = selectionForCurrentHighlight(),
              let outcome = tracker.commit(selection) else { return }
        finishGesture(outcome)
    }

    // MARK: Commit and progress face

    private func commitDonut(sources: [URL], formatID: String) {
        let targetName = ConversionSupport.shortLabel(forFormatID: formatID)
        let progressRingOn = settings.isOn(key: "ui.progressRing")
        let added = enqueue(sources: sources, targetFormatID: formatID, openWindow: !progressRingOn)
        guard progressRingOn, !added.isEmpty else {
            donut.hide()
            return
        }
        progressHideWorkItem?.cancel()
        progressOutputURL = nil
        progressJobIDs = added.map(\.id)
        let first = sources.first?.lastPathComponent ?? ""
        donut.showProgress(title: "Converting to \(targetName)", detail: first)
        refreshProgress(from: jobs)
    }

    private func jobsDidUpdate(_ jobs: [ConversionJob]) {
        guard !progressJobIDs.isEmpty, donut.hasProgress else { return }
        refreshProgress(from: jobs)
    }

    private func refreshProgress(from jobs: [ConversionJob]) {
        let tracked = jobs.filter { progressJobIDs.contains($0.id) }
        guard !tracked.isEmpty else { return }
        let total = tracked.count
        let succeeded = tracked.filter { $0.state == .succeeded }
        if let failed = tracked.first(where: { $0.state == .failed }) {
            donut.updateProgress(fraction: nil, phase: .failed, detail: failed.error ?? "Conversion failed")
            scheduleProgressHide(after: 6)
            return
        }
        if succeeded.count == total {
            progressOutputURL = succeeded.first?.outputURL
            let detail: String
            if total == 1, let name = succeeded.first?.outputURL.lastPathComponent {
                detail = name
            } else {
                detail = "\(total) files ready"
            }
            donut.updateProgress(fraction: 1, phase: .succeeded, detail: detail)
            scheduleProgressHide(after: 6)
            return
        }
        if tracked.allSatisfy({ $0.state == .cancelled }) {
            donut.updateProgress(fraction: nil, phase: .cancelled, detail: "Cancelled")
            scheduleProgressHide(after: 1.5)
            return
        }
        let active = tracked.first(where: { $0.state == .running || $0.state == .queued })
        let fraction: Double? = active.map { $0.state == .running ? $0.fraction : 0 }
        let detail: String
        if total > 1 {
            detail = "\(succeeded.count) of \(total) done"
        } else {
            detail = active?.sourceURL.lastPathComponent ?? ""
        }
        donut.updateProgress(fraction: fraction, phase: .running, detail: detail)
    }

    func cancelDonutProgress() {
        let tracked = jobs.filter { progressJobIDs.contains($0.id) }
        for job in tracked where job.state == .queued || job.state == .running {
            cancel(job)
        }
        donut.updateProgress(fraction: nil, phase: .cancelled, detail: "Cancelled")
        scheduleProgressHide(after: 1.5)
    }

    private func revealProgress() {
        guard let url = progressOutputURL ?? jobs.first(where: {
            progressJobIDs.contains($0.id) && $0.state == .succeeded
        })?.outputURL else { return }
        if !(onRevealOutput?(url) ?? false) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        hideDonutProgress()
    }

    private func resetProgressTracking() {
        progressHideWorkItem?.cancel()
        progressHideWorkItem = nil
        progressJobIDs = []
        progressOutputURL = nil
    }

    private func hideDonutProgress() {
        resetProgressTracking()
        donut.hide()
    }

    private func scheduleProgressHide(after delay: TimeInterval) {
        progressHideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { _ = self?.hideDonutProgress() }
        }
        progressHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: UI audit

    var donutAuditSnapshot: DonutAuditSnapshot {
        let tracked = jobs.filter { progressJobIDs.contains($0.id) }
        return DonutAuditSnapshot(
            visible: donut.isVisible,
            face: donut.face.rawValue,
            slots: donut.slots.map(\.title),
            highlighted: DonutAccessibility.describe(hit: donut.highlighted, slots: donut.slots),
            progressPhase: donut.hasProgress ? donut.progress.phase.rawValue : nil,
            jobCount: tracked.count,
            progressFraction: donut.hasProgress ? donut.progress.fraction : nil
        )
    }

    var donutAuditCenter: ConversionPoint? { donut.ringCenter }

    func auditDonutScreenPoint(angle: Double, radiusFraction: Double) -> NSPoint? {
        guard let point = donut.screenPoint(angle: angle, radiusFraction: radiusFraction) else { return nil }
        return NSPoint(x: point.x, y: point.y)
    }

    func auditMoveDonutCursor(angle: Double, radiusFraction: Double = 0.7, timestamp: TimeInterval) {
        guard let point = donut.screenPoint(angle: angle, radiusFraction: radiusFraction) else { return }
        lastGesturePoint = point
        refreshHighlight(at: point, timestamp: timestamp)
    }

    func auditMoveDonutToSubSlice(groupIndex: Int, memberIndex: Int, timestamp: TimeInterval) {
        guard let point = donut.screenPoint(groupIndex: groupIndex, memberIndex: memberIndex) else { return }
        lastGesturePoint = point
        refreshHighlight(at: point, timestamp: timestamp)
    }
}
