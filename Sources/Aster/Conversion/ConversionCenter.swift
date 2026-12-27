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
    let isRightToLeft: Bool
    let language: String
    let ringThickness: Double
    let slotGap: Double
    let labelSize: Double
    let centreSize: Double
    let showsLabels: Bool
    let theme: String
}

/// App-facing owner of the conversion queue and the Option-drag donut.
/// Reads the Filee switches from the same defaults as Settings and forwards
/// UI actions to the queue and the donut controller.
@MainActor
final class ConversionCenter: ObservableObject {
    @Published private(set) var jobs: [ConversionJob] = []
    @Published private(set) var historyEntries: [ConversionHistoryEntry] = []
    @Published private(set) var presets: [ConversionPreset] = []
    let settings: ConversionSettingsStore
    let options: ConversionPreferences
    let history: ConversionHistoryStore
    let onboarding: ConversionOnboardingController
    let ruleStore: ConversionRuleStore
    let presetStore: ConversionPresetStore
    let profileStore: DonutProfileStore
    let lookStore: DonutLookStore
    let languageStore: ConversionLanguageStore
    let engineManager: ConversionEngineManager
    let prompts = ConversionPromptController()
    /// Tests and audit can replace this to simulate a Trash failure.
    var trashOriginalHandler: ((URL) throws -> Void) = { url in
        _ = try LocalFileSystem.moveToTrash(at: url)
    }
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

    init(defaults: UserDefaults = .standard, helperURL: URL? = nil, historyURL: URL? = nil, engineManager: ConversionEngineManager? = nil) {
        let settings = ConversionSettingsStore(defaults: defaults)
        self.settings = settings
        let options = ConversionPreferences(defaults: defaults)
        self.options = options
        let history = ConversionHistoryStore(fileURL: historyURL)
        self.history = history
        self.onboarding = ConversionOnboardingController(preferences: options)
        self.historyEntries = history.entries
        self.ruleStore = ConversionRuleStore(defaults: defaults)
        let presetStore = ConversionPresetStore(defaults: defaults)
        self.presetStore = presetStore
        self.presets = presetStore.presets
        self.profileStore = DonutProfileStore(defaults: defaults)
        self.lookStore = DonutLookStore(defaults: defaults)
        self.languageStore = ConversionLanguageStore(defaults: defaults)
        self.engineManager = engineManager ?? ConversionEngineManager(defaults: defaults)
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
        NotificationCenter.default.addObserver(
            forName: .conversionPresetsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadPresets()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .conversionHistoryCleared,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadHistory()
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

    /// Language used by the donut and Conversions windows. Off means English.
    var conversionLanguage: ConversionLanguage {
        guard settings.isOn(key: "ui.localization") else { return .english }
        return languageStore.resolved()
    }

    /// Right-to-left conversion layout for the ring and menus.
    var conversionIsRightToLeft: Bool {
        conversionLanguage.isRightToLeft
    }

    var conversionLayoutDirection: ConversionTextDirection {
        conversionIsRightToLeft ? .rightToLeft : .leftToRight
    }

    /// Look controls for the donut. Off restores the default look.
    var donutLook: DonutLookSettings {
        lookStore.effectiveLook(appearanceEnabled: settings.isOn(key: "ui.appearance"))
    }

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
        ConversionMenuBuilder.donutPlan(
            for: sources,
            presets: presetStore.presets,
            engineAvailable: { [settings, engineManager] id in
                settings.isOn(key: "engines.optional") && engineManager.status(for: id)?.isReady == true
            }
        ) { [settings] key in
            settings.isOn(key: key)
        }
    }

    // MARK: Output rules and presets

    /// Rule after applying the output switches. A switch that is off keeps
    /// the safe default for its field.
    func effectiveRule(preset: ConversionPreset? = nil) -> ConversionOutputRule {
        var rule = preset?.outputRule ?? ruleStore.rule
        if !settings.isOn(key: "output.location") {
            rule.locationKind = .sameFolder
            rule.chosenFolderPath = ""
        }
        if !settings.isOn(key: "output.naming") {
            rule.namePattern = ConversionOutputRule.defaultNamePattern
        }
        if !settings.isOn(key: "output.collision") {
            rule.collisionPolicy = .addNumber
        }
        if !settings.isOn(key: "output.originalHandling") {
            rule.originalHandling = .keep
        }
        if !settings.isOn(key: "tools.mergeOrder") {
            rule.mergeOrder = .name
        }
        return rule
    }

    func reloadPresets() {
        presetStore.reload()
        presets = presetStore.presets
    }

    @discardableResult
    func savePreset(_ preset: ConversionPreset) -> [String] {
        let errors = presetStore.save(preset)
        reloadPresets()
        return errors
    }

    func deletePreset(id: String) {
        presetStore.remove(id: id)
        reloadPresets()
    }

    func resetPresets() {
        presetStore.resetToDefaults()
        reloadPresets()
    }

    /// Runs a named preset for the given files.
    func applyPreset(id: String, sources: [URL], openWindow: Bool = true) -> [ConversionJob] {
        guard let preset = presetStore.preset(id: id) else { return [] }
        return enqueue(sources: sources, targetFormatID: preset.targetFormatID, presetID: id, openWindow: openWindow)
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
        ConversionMenuBuilder.plan(
            for: sources,
            presets: presetStore.presets,
            engineAvailable: { [settings, engineManager] id in
                settings.isOn(key: "engines.optional") && engineManager.status(for: id)?.isReady == true
            }
        ) { [settings] key in
            settings.isOn(key: key)
        }
    }

    /// The donut plan for a selection. Nil when the master switch or the
    /// drag gesture switch is off, or when no target fits.
    func donutPlan(for sources: [URL]) -> ConversionMenuPlan? {
        guard settings.isOn(key: "entry.dragGesture") else { return nil }
        return ConversionMenuBuilder.donutPlan(
            for: sources,
            presets: presetStore.presets,
            engineAvailable: { [settings, engineManager] id in
                settings.isOn(key: "engines.optional") && engineManager.status(for: id)?.isReady == true
            }
        ) { [settings] key in
            settings.isOn(key: key)
        }
    }

    // MARK: Queue

    /// True when the optional engine is available and its engine switch is on.
    func isEngineAvailable(_ engineID: String) -> Bool {
        guard settings.isOn(key: "engines.optional") else { return false }
        return engineManager.status(for: engineID)?.isReady == true
    }

    /// Message telling the user what to install when an engine-backed route is
    /// requested without its engine. Nil when the route is built in or ready.
    func engineGuidance(for sources: [URL], targetFormatID: String) -> String? {
        for source in sources {
            if let engineID = ConversionSupport.engineRequirement(sourceURL: source, targetFormatID: targetFormatID) {
                if !settings.isOn(key: "engines.optional") {
                    return ConversionEngineGuidance.missingMessage(engineID: engineID)
                }
                if let message = ConversionSupport.missingEngineMessage(
                    sourceURL: source,
                    targetFormatID: targetFormatID,
                    engineAvailable: { [weak self] id in self?.isEngineAvailable(id) ?? false }
                ) {
                    return message
                }
            }
        }
        return nil
    }

    /// Queues one job per selected file. Returns the jobs added to the queue.
    /// Refuses to run when the master switch or a family switch is off. The
    /// Conversions window opens only when `openWindow` is true.
    @discardableResult
    func enqueue(
        sources: [URL],
        targetFormatID: String,
        presetID: String? = nil,
        openWindow: Bool = true,
        manualOrder: [URL]? = nil
    ) -> [ConversionJob] {
        guard settings.isOn(key: "enabled"),
              let target = FileFormatCatalogue.format(forID: targetFormatID) else { return [] }
        var preset: ConversionPreset?
        if let presetID {
            guard settings.isOn(key: "presets.custom"),
                  let found = presetStore.preset(id: presetID),
                  found.isValid,
                  found.targetFormatID == targetFormatID else { return [] }
            preset = found
        }
        var rule = effectiveRule(preset: preset)
        if let preset, !preset.matches(
            sources: sources,
            engineAvailable: { [weak self] id in self?.isEngineAvailable(id) ?? false },
            isSwitchOn: { [settings] key in settings.isOn(key: key) }
        ) {
            return []
        }
        if rule.locationKind == .chosenFolder, rule.chosenFolderURL == nil {
            guard case .folder(let folder)? = prompts.request(.chooseFolder) else { return [] }
            rule.chosenFolderPath = folder.path
            var saved = ruleStore.rule
            saved.chosenFolderPath = folder.path
            ruleStore.rule = saved
        }
        if rule.originalHandling.removesOriginal, !ruleStore.trashOriginalConfirmed {
            guard case .confirm(true)? = prompts.request(.confirmTrashOriginals(sources.map(\.lastPathComponent))) else {
                return []
            }
            ruleStore.confirmTrashOriginal()
        }

        if let guidance = engineGuidance(for: sources, targetFormatID: targetFormatID) {
            _ = prompts.request(.engineUnavailable(guidance))
            return []
        }
        let join = ConversionBatchJoin.canJoin(sources: sources, targetFormatID: targetFormatID) { [settings] key in
            settings.isOn(key: key)
        }
        let eligible: [URL]
        if join {
            eligible = sources
        } else {
            eligible = sources.filter { source in
                guard let sourceFamily = ConversionSupport.familyKey(forSourceAt: source),
                      settings.isOn(key: sourceFamily),
                      let targetFamily = ConversionSupport.familyKey(forTarget: target),
                      settings.isOn(key: targetFamily) else { return false }
                return ConversionSupport.route(
                    sourceURL: source,
                    targetFormatID: targetFormatID,
                    engineAvailable: { [weak self] id in self?.isEngineAvailable(id) ?? false }
                ) != nil
            }
        }
        guard !eligible.isEmpty else { return [] }

        var manual = manualOrder
        if join, rule.mergeOrder == .manual, manual == nil {
            guard case .order(let ordered)? = prompts.request(.mergeOrder(eligible)) else { return [] }
            manual = ordered
        }

        var planned = ConversionOutputPlanner.plan(
            sources: eligible,
            targetFormatID: targetFormatID,
            rule: rule,
            manualOrder: manual,
            presetName: preset?.name
        )
        guard !planned.isEmpty else { return [] }

        if !ruleStore.overwriteConfirmed, planned.contains(where: { $0.conflict == .overwrite }) {
            let names = planned.compactMap { $0.conflict == .overwrite ? $0.conflictURL?.lastPathComponent : nil }
            guard case .confirm(true)? = prompts.request(.confirmOverwrite(names)) else { return [] }
            ruleStore.confirmOverwrite()
        }

        var reserved = Set(planned.compactMap { $0.outputURL?.standardizedFileURL.path })
        var finalPlans: [ConversionPlannedJob] = []
        for var item in planned {
            if item.conflict == .ask {
                guard case .collision(let decision)? = prompts.request(.collision(fileName: item.conflictURL?.lastPathComponent ?? "")),
                      decision != .ask else { return [] }
                item = ConversionOutputPlanner.resolve(item, decision: decision, reserved: reserved)
                if let output = item.outputURL {
                    reserved.insert(output.standardizedFileURL.path)
                }
            } else if item.conflict == .overwrite {
                item = ConversionOutputPlanner.resolve(item, decision: .overwrite, reserved: reserved)
            }
            if item.skippedReason == nil, item.outputURL != nil {
                finalPlans.append(item)
            }
        }
        guard !finalPlans.isEmpty else { return [] }

        let added: [ConversionJob] = finalPlans.compactMap { plan in
            let options = ConversionEnqueueOptions(
                outputURL: plan.outputURL,
                overwrite: rule.collisionPolicy == .overwrite,
                quality: rule.quality,
                maxHeight: rule.maxHeight,
                mergeSources: plan.isJoin ? plan.sources : [],
                mergeOrder: plan.isJoin ? rule.mergeOrder : nil,
                trashOriginal: rule.originalHandling.removesOriginal && !plan.isJoin ? trashOriginalHandler : nil
            )
            return queue.enqueue(sources: plan.sources, target: target, options: options)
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
    /// With profiles off, the default donut builder is used.
    private func donutSlots(for plan: ConversionMenuPlan) -> [DonutSlot] {
        let groupsEnabled = settings.isOn(key: "ui.groups")
        guard settings.isOn(key: "ui.customProfiles") else {
            return DonutBuilder.slots(for: plan, groupsEnabled: groupsEnabled)
        }
        profileStore.reload()
        guard let profile = profileStore.activeProfile(customProfilesEnabled: true) else {
            return DonutBuilder.slots(for: plan, groupsEnabled: groupsEnabled)
        }
        return DonutBuilder.profileSlots(for: plan, profile: profile, groupsEnabled: groupsEnabled)
    }

    /// Audit helper: the slots the donut would use for a selection.
    func auditDonutSlots(for sources: [URL]) -> [DonutSlot]? {
        guard let plan = donutPlan(for: sources) else { return nil }
        return donutSlots(for: plan)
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
        donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: highlighted, slots: gestureSlots, language: conversionLanguage))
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
        guard donut.showActions(
            slots: gestureSlots,
            cursor: point,
            look: donutLook,
            isRightToLeft: conversionIsRightToLeft,
            language: conversionLanguage
        ) else {
            tracker.cancel(.tooSmall)
            finishGesture(.cancelled(.tooSmall))
            return
        }
        donut.setHighlight(.hub, openGroupIndex: nil)
        let language = conversionLanguage
        let summary = DonutController.ringSummary(slots: gestureSlots, language: language)
        donut.announceHighlightIfNeeded("\(ConversionLocalizer.text(.conversionFormats, language: language)): \(summary)")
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
                donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: hit, slots: gestureSlots, language: conversionLanguage))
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
            donut.announceHighlightIfNeeded(DonutAccessibility.describe(hit: hit, slots: gestureSlots, language: conversionLanguage))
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
        let progressRingOn = settings.isOn(key: "ui.progressRing")
        let presetID: String?
        let targetName: String
        if formatID.hasPrefix("preset:") {
            let id = String(formatID.dropFirst("preset:".count))
            presetID = id
            targetName = presetStore.preset(id: id)?.name ?? "Preset"
        } else {
            presetID = nil
            targetName = ConversionSupport.shortLabel(forFormatID: formatID)
        }
        let added: [ConversionJob]
        if let presetID {
            added = applyPreset(id: presetID, sources: sources, openWindow: !progressRingOn)
        } else {
            added = enqueue(sources: sources, targetFormatID: formatID, openWindow: !progressRingOn)
        }
        guard progressRingOn, !added.isEmpty else {
            donut.hide()
            return
        }
        progressHideWorkItem?.cancel()
        progressOutputURL = nil
        progressJobIDs = added.map(\.id)
        let first = sources.first?.lastPathComponent ?? ""
        let convertingTitle = ConversionLocalizer.text(.convertingTo, language: conversionLanguage)
        donut.showProgress(title: "\(convertingTitle) \(targetName)", detail: first)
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
            let failedNotice = failed.error ?? ConversionLocalizer.text(.conversionFailed, language: conversionLanguage)
            donut.updateProgress(fraction: nil, phase: .failed, detail: failedNotice)
            scheduleProgressHide(after: 6)
            return
        }
        if succeeded.count == total {
            progressOutputURL = succeeded.first?.outputURL
            let detail: String
            if total == 1, let name = succeeded.first?.outputURL.lastPathComponent {
                detail = name
            } else {
                detail = "\(total) \(ConversionLocalizer.text(.filesReady, language: conversionLanguage))"
            }
            donut.updateProgress(fraction: 1, phase: .succeeded, detail: detail)
            scheduleProgressHide(after: 6)
            return
        }
        if tracked.allSatisfy({ $0.state == .cancelled }) {
            donut.updateProgress(fraction: nil, phase: .cancelled, detail: ConversionLocalizer.text(.cancelled, language: conversionLanguage))
            scheduleProgressHide(after: 1.5)
            return
        }
        let active = tracked.first(where: { $0.state == .running || $0.state == .queued })
        let fraction: Double? = active.map { $0.state == .running ? $0.fraction : 0 }
        let detail: String
        if total > 1 {
            let ofWord = ConversionLocalizer.text(.doneOf, language: conversionLanguage)
            let doneWord = ConversionLocalizer.text(.done, language: conversionLanguage)
            detail = "\(succeeded.count) \(ofWord) \(total) \(doneWord)"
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
        donut.updateProgress(fraction: nil, phase: .cancelled, detail: ConversionLocalizer.text(.cancelled, language: conversionLanguage))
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
            highlighted: DonutAccessibility.describe(hit: donut.highlighted, slots: donut.slots, language: donut.language),
            progressPhase: donut.hasProgress ? donut.progress.phase.rawValue : nil,
            jobCount: tracked.count,
            progressFraction: donut.hasProgress ? donut.progress.fraction : nil,
            isRightToLeft: donut.isRightToLeft,
            language: donut.language.rawValue,
            ringThickness: donut.look.ringThickness,
            slotGap: donut.look.slotGap,
            labelSize: donut.look.labelSize,
            centreSize: donut.look.centreSize,
            showsLabels: donut.look.showsLabels,
            theme: donut.look.theme.rawValue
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
