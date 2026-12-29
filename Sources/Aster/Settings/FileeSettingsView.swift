import AppKit
import SwiftUI
import AsterCore

/// Publishes the Filee switches and conversion options from UserDefaults to SwiftUI.
final class FileePreferences: ObservableObject {
    private let defaults: UserDefaults
    private let store: ConversionSettingsStore
    private let options: ConversionPreferences
    private let rules: ConversionRuleStore
    private let presets: ConversionPresetStore
    private let profiles: DonutProfileStore
    private let lookStore: DonutLookStore
    private let languageStore: ConversionLanguageStore
    @Published private(set) var values: [String: Bool]
    @Published private(set) var gestureModifier: ConversionGestureModifier
    @Published private(set) var shortcut: ConversionShortcut
    @Published private(set) var shortcutConflict: String?
    @Published private(set) var outputRule: ConversionOutputRule
    @Published private(set) var overwriteConfirmed: Bool
    @Published private(set) var trashOriginalConfirmed: Bool
    @Published private(set) var presetList: [ConversionPreset]
    @Published private(set) var presetErrors: [String] = []
    @Published private(set) var dataMessage: String?
    @Published private(set) var profileList: [DonutProfile]
    @Published private(set) var activeProfileID: String
    @Published private(set) var profileErrors: [String] = []
    @Published private(set) var look: DonutLookSettings
    @Published private(set) var language: ConversionLanguage?

    /// Audit and tests can replace the confirmation alert.
    var confirmationHandler: ((String, String, String) -> Bool)?

    init(defaults: UserDefaults = .standard) {
        let store = ConversionSettingsStore(defaults: defaults)
        let options = ConversionPreferences(defaults: defaults)
        let rules = ConversionRuleStore(defaults: defaults)
        let presets = ConversionPresetStore(defaults: defaults)
        let profiles = DonutProfileStore(defaults: defaults)
        let lookStore = DonutLookStore(defaults: defaults)
        let languageStore = ConversionLanguageStore(defaults: defaults)
        self.defaults = defaults
        self.store = store
        self.options = options
        self.rules = rules
        self.presets = presets
        self.profiles = profiles
        self.lookStore = lookStore
        self.languageStore = languageStore
        self.values = store.allValues
        self.gestureModifier = options.gestureModifier
        self.shortcut = options.resolvedShortcut
        self.outputRule = rules.rule
        self.overwriteConfirmed = rules.overwriteConfirmed
        self.trashOriginalConfirmed = rules.trashOriginalConfirmed
        self.presetList = presets.presets
        self.profileList = profiles.profiles
        self.activeProfileID = profiles.activeProfileID
        self.look = lookStore.look
        self.language = languageStore.selected
    }

    func isOn(_ toggle: ConversionToggle) -> Bool {
        store.isOn(toggle)
    }

    func isKeyOn(_ key: String) -> Bool {
        store.isOn(key: key)
    }

    func clearShortcutConflict() {
        shortcutConflict = nil
    }

    func set(_ isOn: Bool, for toggle: ConversionToggle) {
        store.set(isOn, for: toggle)
        values[toggle.key] = store.isOn(toggle)
    }

    func binding(for toggle: ConversionToggle) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.isOn(toggle) ?? true },
            set: { [weak self] newValue in self?.set(newValue, for: toggle) }
        )
    }

    func setGestureModifier(_ modifier: ConversionGestureModifier) {
        options.gestureModifier = modifier
        gestureModifier = options.gestureModifier
        shortcut = options.resolvedShortcut
    }

    /// Records a shortcut. Returns the conflict text when the chord is refused.
    @discardableResult
    func recordShortcut(_ candidate: ConversionShortcut) -> String? {
        if let conflict = options.setShortcut(candidate) {
            shortcutConflict = conflict
            return conflict
        }
        shortcutConflict = nil
        shortcut = options.resolvedShortcut
        return nil
    }

    func clearShortcut() {
        options.clearShortcut()
        shortcutConflict = nil
        shortcut = options.resolvedShortcut
    }

    func turnOffAll() {
        store.turnOffAll()
        values = store.allValues
    }

    func turnOffMasterOnly() {
        store.turnOffMasterOnly()
        values = store.allValues
    }

    func resetToDefaults() {
        store.resetToDefaults()
        options.resetToDefaults()
        rules.resetToDefaults()
        values = store.allValues
        gestureModifier = options.gestureModifier
        shortcut = options.resolvedShortcut
        shortcutConflict = nil
        outputRule = rules.rule
        overwriteConfirmed = rules.overwriteConfirmed
        trashOriginalConfirmed = rules.trashOriginalConfirmed
        presetErrors = []
        dataMessage = nil
        lookStore.resetToDefaults()
        look = lookStore.look
        languageStore.resetToDefaults()
        language = nil
        profiles.reload()
        profileList = profiles.profiles
        activeProfileID = profiles.effectiveActiveProfileID(customProfilesEnabled: isKeyOn("ui.customProfiles"))
        profileErrors = []
        NotificationCenter.default.post(name: .conversionDonutLookChanged, object: nil)
        NotificationCenter.default.post(name: .conversionLanguageChanged, object: nil)
    }

    // MARK: Donut profiles

    /// Profiles shown by the settings list. Built-ins are read-only when
    /// custom profiles are off and custom profiles stay on disk.
    var visibleProfiles: [DonutProfile] {
        profiles.effectiveProfiles(customProfilesEnabled: isKeyOn("ui.customProfiles"))
    }

    func isProfileActive(_ id: String) -> Bool {
        isKeyOn("ui.customProfiles") && id == activeProfileID
    }

    private func publishProfiles() {
        profileList = profiles.profiles
        activeProfileID = profiles.effectiveActiveProfileID(customProfilesEnabled: isKeyOn("ui.customProfiles"))
        NotificationCenter.default.post(name: .conversionDonutProfilesChanged, object: nil)
    }

    private func requireCustomProfiles() -> [String]? {
        isKeyOn("ui.customProfiles") ? nil : ["Turn on Custom donut profiles to edit profiles."]
    }

    /// Switches the active profile. Returns validation errors when refused.
    @discardableResult
    func setActiveProfile(_ id: String) -> [String] {
        if let error = requireCustomProfiles() {
            profileErrors = error
            return error
        }
        let errors = profiles.setActive(id)
        profileErrors = errors
        if errors.isEmpty { publishProfiles() }
        return errors
    }

    @discardableResult
    func addProfile(_ profile: DonutProfile) -> [String] {
        if let error = requireCustomProfiles() {
            profileErrors = error
            return error
        }
        let errors = profiles.add(profile)
        profileErrors = errors
        if errors.isEmpty { publishProfiles() }
        return errors
    }

    @discardableResult
    func saveProfile(_ profile: DonutProfile) -> [String] {
        if let error = requireCustomProfiles() {
            profileErrors = error
            return error
        }
        let errors = profiles.save(profile)
        profileErrors = errors
        if errors.isEmpty { publishProfiles() }
        return errors
    }

    @discardableResult
    func deleteProfile(id: String) -> [String] {
        if let error = requireCustomProfiles() {
            profileErrors = error
            return error
        }
        let errors = profiles.remove(id: id)
        profileErrors = errors
        if errors.isEmpty { publishProfiles() }
        return errors
    }

    @discardableResult
    func setProfileEnabled(_ isEnabled: Bool, id: String) -> [String] {
        if let error = requireCustomProfiles() {
            profileErrors = error
            return error
        }
        let errors = profiles.setEnabled(isEnabled, forProfileID: id)
        profileErrors = errors
        if errors.isEmpty { publishProfiles() }
        return errors
    }

    @discardableResult
    func moveProfileSlot(profileID: String, from index: Int, to target: Int) -> [String] {
        guard let profile = profiles.profile(id: profileID) else { return ["Profile not found."] }
        guard profile.slots.indices.contains(index) else { return ["Slot position is out of range."] }
        var copy = profile
        let errors = DonutProfileEditing.moveSlot(id: copy.slots[index].id, toIndex: target, in: &copy)
        guard errors.isEmpty else {
            profileErrors = errors
            return errors
        }
        return saveProfile(copy)
    }

    @discardableResult
    func moveProfileMember(profileID: String, slotID: String, from index: Int, to target: Int) -> [String] {
        guard let profile = profiles.profile(id: profileID),
              let slot = profile.slots.first(where: { $0.id == slotID }),
              slot.members.indices.contains(index) else { return ["Group member position is out of range."] }
        var copy = profile
        let errors = DonutProfileEditing.moveMember(formatID: slot.members[index].formatID, inGroupWithID: slotID, toIndex: target, in: &copy)
        guard errors.isEmpty else {
            profileErrors = errors
            return errors
        }
        return saveProfile(copy)
    }

    @discardableResult
    func addFormatToProfile(profileID: String, formatID: String, slotID: String? = nil) -> [String] {
        guard let profile = profiles.profile(id: profileID) else { return ["Profile not found."] }
        var copy = profile
        let errors: [String]
        if let slotID {
            errors = DonutProfileEditing.addMember(formatID, toGroupWithID: slotID, in: &copy)
        } else {
            errors = DonutProfileEditing.addFormat(formatID, to: &copy)
        }
        guard errors.isEmpty else {
            profileErrors = errors
            NotificationCenter.default.post(name: .conversionDonutProfilesChanged, object: nil)
            return errors
        }
        return saveProfile(copy)
    }

    @discardableResult
    func addGroupToProfile(profileID: String) -> [String] {
        guard let profile = profiles.profile(id: profileID) else { return ["Profile not found."] }
        var copy = profile
        let errors = DonutProfileEditing.addGroup(to: &copy)
        guard errors.isEmpty else {
            profileErrors = errors
            return errors
        }
        return saveProfile(copy)
    }

    @discardableResult
    func removeSlotFromProfile(profileID: String, slotID: String) -> [String] {
        guard let profile = profiles.profile(id: profileID) else { return ["Profile not found."] }
        var copy = profile
        let errors = DonutProfileEditing.removeSlot(id: slotID, from: &copy)
        guard errors.isEmpty else {
            profileErrors = errors
            return errors
        }
        return saveProfile(copy)
    }

    @discardableResult
    func removeMemberFromProfile(profileID: String, slotID: String, formatID: String) -> [String] {
        guard let profile = profiles.profile(id: profileID) else { return ["Profile not found."] }
        var copy = profile
        let errors = DonutProfileEditing.removeMember(formatID: formatID, fromGroupWithID: slotID, in: &copy)
        guard errors.isEmpty else {
            profileErrors = errors
            return errors
        }
        return saveProfile(copy)
    }

    func resetProfiles() {
        profiles.resetToDefaults()
        profileErrors = []
        publishProfiles()
    }

    /// The live preview uses the same builder and look as the real donut.
    func previewSlots(for profile: DonutProfile) -> [DonutSlot] {
        DonutBuilder.previewSlots(for: profile, groupsEnabled: isKeyOn("ui.groups"))
    }

    func previewSnapshot(for profile: DonutProfile) -> DonutPreviewSnapshot {
        DonutPreviewSnapshot(
            slots: previewSlots(for: profile),
            look: effectiveLook,
            isRightToLeft: effectiveLanguage.isRightToLeft,
            language: effectiveLanguage,
            groupsEnabled: isKeyOn("ui.groups")
        )
    }

    // MARK: Donut look

    var effectiveLook: DonutLookSettings {
        isKeyOn("ui.appearance") ? look : .defaultValue
    }

    var effectiveLanguage: ConversionLanguage {
        guard isKeyOn("ui.localization") else { return .english }
        return language ?? languageStore.resolved()
    }

    private func setLook(_ newValue: DonutLookSettings) {
        look = lookStore.save(newValue)
        NotificationCenter.default.post(name: .conversionDonutLookChanged, object: nil)
    }

    func setRingThickness(_ value: Double) {
        var copy = look
        copy.ringThickness = value
        setLook(copy)
    }

    func setSlotGap(_ value: Double) {
        var copy = look
        copy.slotGap = value
        setLook(copy)
    }

    func setLabelSize(_ value: Double) {
        var copy = look
        copy.labelSize = value
        setLook(copy)
    }

    func setCentreSize(_ value: Double) {
        var copy = look
        copy.centreSize = value
        setLook(copy)
    }

    func setShowsLabels(_ value: Bool) {
        var copy = look
        copy.showsLabels = value
        setLook(copy)
    }

    func setTheme(_ value: DonutThemeMode) {
        var copy = look
        copy.theme = value
        setLook(copy)
    }

    func resetLook() {
        lookStore.resetToDefaults()
        look = lookStore.look
        NotificationCenter.default.post(name: .conversionDonutLookChanged, object: nil)
    }

    // MARK: Donut language

    func setLanguage(_ newValue: ConversionLanguage?) {
        languageStore.selected = newValue
        language = languageStore.selected
        NotificationCenter.default.post(name: .conversionLanguageChanged, object: nil)
    }

    // MARK: Output rule

    private func updateRule(_ change: (inout ConversionOutputRule) -> Void) {
        var rule = rules.rule
        change(&rule)
        rules.rule = rule
        outputRule = rule
    }

    func setLocationKind(_ kind: ConversionOutputLocationKind) {
        updateRule { $0.locationKind = kind }
    }

    func applyChosenFolder(_ url: URL) {
        updateRule {
            $0.locationKind = .chosenFolder
            $0.chosenFolderPath = url.path
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where converted files will be written."
        if panel.runModal() == .OK, let url = panel.url {
            applyChosenFolder(url)
        }
    }

    func setRunFolderName(_ name: String) {
        updateRule { $0.runFolderName = name }
    }

    func setNamePattern(_ pattern: String) {
        updateRule { $0.namePattern = pattern }
    }

    func setMergeOrder(_ order: ConversionMergeOrder) {
        updateRule { $0.mergeOrder = order }
    }

    private func confirm(title: String, informative: String, confirmTitle: String) -> Bool {
        if let handler = confirmationHandler {
            return handler(title, informative, confirmTitle)
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = informative
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Changes the collision policy. Overwrite asks for confirmation the first
    /// time; a cancelled confirmation keeps the old policy.
    @discardableResult
    func setCollisionPolicy(_ policy: ConversionCollisionPolicy) -> Bool {
        if policy == .overwrite, !rules.overwriteConfirmed {
            let confirmed = confirm(
                title: "Overwrite Existing Files?",
                informative: "The output may replace an existing file with the same name. The source file is never overwritten.",
                confirmTitle: "Use Overwrite"
            )
            guard confirmed else {
                objectWillChange.send()
                return false
            }
            rules.confirmOverwrite()
            overwriteConfirmed = true
        }
        updateRule { $0.collisionPolicy = policy }
        return true
    }

    /// Changes what happens to originals. Trash handling asks for confirmation
    /// the first time; a cancelled confirmation keeps the old handling.
    @discardableResult
    func setOriginalHandling(_ handling: ConversionOriginalHandling) -> Bool {
        if handling.removesOriginal, !rules.trashOriginalConfirmed {
            let confirmed = confirm(
                title: "Move Originals to Trash?",
                informative: "The original file will move to the Trash after the new file is written. Aster never deletes files permanently.",
                confirmTitle: "Allow Trash"
            )
            guard confirmed else {
                objectWillChange.send()
                return false
            }
            rules.confirmTrashOriginal()
            trashOriginalConfirmed = true
        }
        updateRule { $0.originalHandling = handling }
        return true
    }

    // MARK: Presets, data and archive

    @discardableResult
    func savePreset(_ preset: ConversionPreset) -> [String] {
        let errors = presets.save(preset)
        presetErrors = errors
        if errors.isEmpty {
            presetList = presets.presets
            NotificationCenter.default.post(name: .conversionPresetsChanged, object: nil)
        }
        return errors
    }

    func deletePreset(id: String) {
        presets.remove(id: id)
        presetList = presets.presets
        NotificationCenter.default.post(name: .conversionPresetsChanged, object: nil)
    }

    func resetPresets() {
        presets.resetToDefaults()
        presetList = presets.presets
        presetErrors = []
        dataMessage = "Presets reset to the built-in defaults."
        NotificationCenter.default.post(name: .conversionPresetsChanged, object: nil)
    }

    func clearHistory() {
        ConversionHistoryStore().clear()
        dataMessage = "Conversion history cleared."
        NotificationCenter.default.post(name: .conversionHistoryCleared, object: nil)
    }

    func exportSettingsData() throws -> Data {
        try ConversionSettingsArchive.exportData(defaults: defaults)
    }

    func importSettingsData(_ data: Data) throws {
        _ = try ConversionSettingsArchive.importData(data, defaults: defaults)
        reloadAll()
        dataMessage = "Settings imported."
        NotificationCenter.default.post(name: .conversionPresetsChanged, object: nil)
    }

    private func reloadAll() {
        values = store.allValues
        gestureModifier = options.gestureModifier
        shortcut = options.resolvedShortcut
        shortcutConflict = nil
        outputRule = rules.rule
        overwriteConfirmed = rules.overwriteConfirmed
        trashOriginalConfirmed = rules.trashOriginalConfirmed
        presets.reload()
        presetList = presets.presets
        presetErrors = []
        profiles.reload()
        profileList = profiles.profiles
        activeProfileID = profiles.effectiveActiveProfileID(customProfilesEnabled: isKeyOn("ui.customProfiles"))
        profileErrors = []
        look = lookStore.look
        language = languageStore.selected
    }
}

/// Snapshot of the editor preview, shared by the preview view and the audit.
struct DonutPreviewSnapshot: Equatable {
    let slots: [DonutSlot]
    let look: DonutLookSettings
    let isRightToLeft: Bool
    let language: ConversionLanguage
    let groupsEnabled: Bool
}

@MainActor
struct FileeSettingsView: View {
    @StateObject private var preferences = FileePreferences()
    @StateObject private var enginePreferences = ConversionEnginePreferences()
    @State private var recordingShortcut = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("All Filee tools are on by default. Turn off what you do not need.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Turn Off All") { preferences.turnOffAll() }
                    .help("Turn off the master switch and every tool.")
                Button("Master Only") { preferences.turnOffMasterOnly() }
                    .help("Turn off only the master switch and keep your choices.")
                Button("Reset") { preferences.resetToDefaults() }
                    .help("Turn every Filee tool back on and restore options to defaults.")
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            List {
                ConversionDonutSettingsSection(preferences: preferences)
                ConversionEngineSettingsSection(filee: preferences, engines: enginePreferences)
                ConversionRuleSettingsSections(preferences: preferences)
                ConversionPresetSettingsSection(preferences: preferences)
                ConversionDataSettingsSection(preferences: preferences)
                Section("Drag gesture and shortcut") {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gesture modifier")
                                .font(.system(size: 13))
                            Text("Hold this key while dragging files to open the format donut.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Picker("Gesture modifier", selection: Binding(
                            get: { preferences.gestureModifier },
                            set: { preferences.setGestureModifier($0) }
                        )) {
                            ForEach(ConversionGestureModifier.allCases, id: \.self) { modifier in
                                Text("\(modifier.title) (\(modifier.symbol))").tag(modifier)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 140)
                        .disabled(!preferences.isKeyOn("entry.dragGesture"))
                        .accessibilityIdentifier("conversion.option.gestureModifier")
                    }
                    .padding(.vertical, 2)

                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Convert Selection shortcut")
                                .font(.system(size: 13))
                            Text("Control-Option-Space by default. Control-click a chord to change it.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let conflict = preferences.shortcutConflict {
                                Text(conflict)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.red)
                            }
                        }
                        Spacer(minLength: 8)
                        Button(recordingShortcut ? "Press Keys…" : preferences.shortcut.displayString) {
                            preferences.clearShortcutConflict()
                            recordingShortcut.toggle()
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("conversion.option.recordShortcut")
                        .accessibilityLabel("Record Convert Selection shortcut, current \(preferences.shortcut.displayString)")
                        if preferences.shortcut != ConversionShortcut(keyCode: ConversionShortcut.spaceKeyCode, modifiers: [.control, preferences.gestureModifier.modifierSet], keyEquivalent: " ") {
                            Button("Reset") { preferences.clearShortcut() }
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                    .background(
                        ShortcutRecorderMonitor(
                            recording: $recordingShortcut,
                            onRecord: { shortcut in
                                let conflict = preferences.recordShortcut(shortcut)
                                if conflict == nil {
                                    recordingShortcut = false
                                }
                            },
                            onCancel: { recordingShortcut = false }
                        )
                        .frame(width: 0, height: 0)
                    )
                }
                ForEach(ConversionToggleGroup.allCases, id: \.self) { group in
                    Section(group.title) {
                        ForEach(ConversionSettingsKeys.toggles(in: group)) { toggle in
                            FileeToggleRow(toggle: toggle, isOn: preferences.binding(for: toggle))
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { recordingShortcut = false }
    }
}

/// Watches key events while the shortcut recorder is armed. Escape cancels;
/// any other key with a strong modifier becomes a candidate chord.
struct ShortcutRecorderMonitor: NSViewRepresentable {
    @Binding var recording: Bool
    let onRecord: (ConversionShortcut) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = HostView(frame: .zero)
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.setRecording(recording)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
        coordinator.detach()
    }

    final class HostView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator {
        var parent: ShortcutRecorderMonitor
        private let controller = ShortcutRecorderController()

        init(_ parent: ShortcutRecorderMonitor) {
            self.parent = parent
            controller.onRecord = { [weak self] shortcut in
                self?.parent.onRecord(shortcut)
            }
            controller.onCancel = { [weak self] in
                self?.parent.onCancel()
            }
            controller.onWindowClose = { [weak self] in
                self?.parent.recording = false
            }
        }

        func attach(to window: NSWindow?) {
            controller.attach(to: window)
        }

        func setRecording(_ on: Bool) {
            controller.setRecording(on)
        }

        func stop() {
            controller.stop()
        }

        func detach() {
            controller.detach()
        }
    }
}

/// Owns the local key monitor for the shortcut recorder. The monitor only
/// intercepts keys for the window that hosts the recorder, and it is removed
/// when that window closes or the recorder stops.
@MainActor
final class ShortcutRecorderController {
    var onRecord: ((ConversionShortcut) -> Void)?
    var onCancel: (() -> Void)?
    var onWindowClose: (() -> Void)?

    private var monitor: Any?
    private weak var hostWindow: NSWindow?
    private var closeObserver: NSObjectProtocol?

    var isMonitoring: Bool { monitor != nil }

    deinit {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
    }

    func attach(to window: NSWindow?) {
        guard window !== hostWindow else { return }
        detach()
        hostWindow = window
        guard let window else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.windowWillClose()
            }
        }
    }

    func detach() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        hostWindow = nil
    }

    func setRecording(_ on: Bool) {
        if on, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return event }
                    return self.handle(event) ? nil : event
                }
            }
        } else if !on {
            stop()
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func windowWillClose() {
        stop()
        onWindowClose?()
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let hostWindow, event.windowNumber == hostWindow.windowNumber else { return false }
        // Ignore modifier-only presses.
        if [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(Int(event.keyCode)) {
            return true
        }
        if event.keyCode == 53 {
            onCancel?()
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: ConversionModifierSet = []
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let characters = event.charactersIgnoringModifiers ?? ""
        let key = characters.isEmpty ? "" : String(characters.prefix(1)).lowercased()
        let shortcut = ConversionShortcut(keyCode: Int(event.keyCode), modifiers: modifiers, keyEquivalent: key)
        onRecord?(shortcut)
        return true
    }
}

@MainActor
private struct FileeToggleRow: View {
    let toggle: ConversionToggle
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(toggle.title)
                    .font(.system(size: 13))
                Text(toggle.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(toggle.title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityIdentifier("conversion.\(toggle.key)")
        }
        .padding(.vertical, 2)
    }
}
