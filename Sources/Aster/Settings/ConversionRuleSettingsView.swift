import AppKit
import SwiftUI
import AsterCore

struct ConversionRuleSettingsSections: View {
    @ObservedObject var preferences: FileePreferences

    private var anyRuleSwitchOn: Bool {
        preferences.isKeyOn("output.location")
            || preferences.isKeyOn("output.naming")
            || preferences.isKeyOn("output.collision")
            || preferences.isKeyOn("output.originalHandling")
            || preferences.isKeyOn("tools.mergeOrder")
    }

    var body: some View {
        Section("Output Rules") {
            if !anyRuleSwitchOn {
                Text("Output rule controls are off. Outputs use the same folder, {name}.{ext}, add a number on collision and keep originals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if preferences.isKeyOn("output.location") {
                locationRows
            }
            if preferences.isKeyOn("output.naming") {
                namingRows
            }
            if preferences.isKeyOn("output.collision") {
                collisionRows
            }
            if preferences.isKeyOn("output.originalHandling") {
                originalRows
            }
            if preferences.isKeyOn("tools.mergeOrder") {
                mergeOrderRow
            }
        }
    }

    @ViewBuilder private var locationRows: some View {
        Picker("Output location", selection: Binding(
            get: { preferences.outputRule.locationKind },
            set: { preferences.setLocationKind($0) }
        )) {
            ForEach(ConversionOutputLocationKind.allCases, id: \.self) { kind in
                Text(kind.title).tag(kind)
            }
        }
        if preferences.outputRule.locationKind == .chosenFolder {
            HStack {
                Text(preferences.outputRule.chosenFolderPath.isEmpty
                    ? "No folder chosen. You will be asked when a conversion runs."
                    : preferences.outputRule.chosenFolderPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Choose Folder…") { preferences.chooseFolder() }
            }
        }
        if preferences.outputRule.locationKind == .runFolder {
            TextField("Run folder name", text: Binding(
                get: { preferences.outputRule.runFolderName },
                set: { preferences.setRunFolderName($0) }
            ))
        }
        ruleErrors
    }

    @ViewBuilder private var namingRows: some View {
        TextField("Name pattern", text: Binding(
            get: { preferences.outputRule.namePattern },
            set: { preferences.setNamePattern($0) }
        ))
        Text("Tokens: {name}, {ext}, {format}, {date}, {time}, {counter}, {preset}")
            .font(.caption)
            .foregroundStyle(.secondary)
        let preview = ConversionNaming.fileName(
            rule: preferences.outputRule,
            source: URL(fileURLWithPath: "/Users/you/Pictures/photo.png"),
            targetFormatID: "jpeg",
            targetExtension: "jpg",
            presetName: "Preset"
        )
        Text("Example: \(preview)")
            .font(.caption)
            .foregroundStyle(.secondary)
        ruleErrors
    }

    @ViewBuilder private var collisionRows: some View {
        Picker("Name collisions", selection: Binding(
            get: { preferences.outputRule.collisionPolicy },
            set: { _ = preferences.setCollisionPolicy($0) }
        )) {
            ForEach(ConversionCollisionPolicy.allCases, id: \.self) { policy in
                Text(policy.title).tag(policy)
            }
        }
        Text(preferences.overwriteConfirmed
            ? "Overwrite confirmed for this app. Existing outputs can be replaced."
            : "Overwrite asks for confirmation the first time before replacing an output.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var originalRows: some View {
        Picker("Originals", selection: Binding(
            get: { preferences.outputRule.originalHandling },
            set: { _ = preferences.setOriginalHandling($0) }
        )) {
            ForEach(ConversionOriginalHandling.allCases, id: \.self) { handling in
                Text(handling.title).tag(handling)
            }
        }
        if preferences.outputRule.originalHandling.removesOriginal {
            Text(preferences.trashOriginalConfirmed
                ? "Trash confirmation given. Originals move to the Trash after the new file is written. Aster never deletes files permanently."
                : "Moving originals asks for confirmation the first time. Aster never deletes files permanently.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var mergeOrderRow: some View {
        Picker("Merge order", selection: Binding(
            get: { preferences.outputRule.mergeOrder },
            set: { preferences.setMergeOrder($0) }
        )) {
            ForEach(ConversionMergeOrder.allCases, id: \.self) { order in
                Text(order.title).tag(order)
            }
        }
        Text("Used when several files join into one output.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var ruleErrors: some View {
        let errors = preferences.outputRule.validationErrors
        if !errors.isEmpty {
            ForEach(errors, id: \.self) { error in
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
        }
    }
}

struct ConversionPresetSettingsSection: View {
    @ObservedObject var preferences: FileePreferences
    @State private var editorPreset: ConversionPreset?

    var body: some View {
        Section("Presets") {
            if preferences.isKeyOn("presets.custom") {
                if preferences.presetList.isEmpty {
                    Text("No presets yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(preferences.presetList) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name)
                            Text(presetSummary(preset))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Edit") { editorPreset = preset }
                        Button("Delete") { preferences.deletePreset(id: preset.id) }
                            .foregroundStyle(Color.red)
                    }
                }
                Button("Add Preset") {
                    editorPreset = ConversionPreset(
                        id: UUID().uuidString,
                        name: "",
                        sourceFamily: ConversionPreset.anySourceFamily,
                        targetFormatID: "jpeg",
                        outputRule: ConversionOutputRule()
                    )
                }
                if !preferences.presetErrors.isEmpty {
                    ForEach(preferences.presetErrors, id: \.self) { error in
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(Color.red)
                    }
                }
            } else {
                Text("Custom presets are off. Turn on Presets to edit, add or pick presets in Convert to and the donut.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editorPreset) { preset in
            PresetEditorView(preferences: preferences, preset: preset)
        }
    }

    private func presetSummary(_ preset: ConversionPreset) -> String {
        let source = ConversionPreset.knownSourceFamilies.first(where: { $0.key == preset.sourceFamily })?.title ?? "Any"
        let target = ConversionSupport.shortLabel(forFormatID: preset.targetFormatID)
        let quality = preset.quality.map { " · Quality \(Int(($0 * 100).rounded()))%" } ?? ""
        return "\(source) → \(target) · \(preset.outputRule.locationKind.title) · \(preset.outputRule.collisionPolicy.title) · \(preset.outputRule.originalHandling.title)\(quality)"
    }
}

struct ConversionDataSettingsSection: View {
    @ObservedObject var preferences: FileePreferences

    var body: some View {
        Section("Settings and Data") {
            HStack(spacing: 8) {
                Button("Export Settings…") { exportPanel() }
                Button("Import Settings…") { importPanel() }
                Button("Reset Presets") { preferences.resetPresets() }
                Button("Clear History") { preferences.clearHistory() }
            }
            Text("Settings export writes one JSON file with a version, switches, shortcut, output rule and presets. Import validates the file before applying it.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let message = preferences.dataMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func exportPanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Aster Conversion Settings.json"
        panel.canCreateDirectories = true
        panel.title = "Export Settings"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try preferences.exportSettingsData()
            try data.write(to: url, options: .atomic)
        } catch {
            presentError(error)
        }
    }

    private func importPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import Settings"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            try preferences.importSettingsData(data)
        } catch {
            presentError(error)
        }
    }

    private func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Settings File Problem"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

struct PresetEditorView: View {
    @ObservedObject var preferences: FileePreferences
    @Environment(\.dismiss) private var dismiss

    @State private var preset: ConversionPreset
    @State private var errors: [String] = []
    @State private var qualityEnabled: Bool
    @State private var qualityValue: Double

    private static let targetFormatIDs: [String] = {
        var ids: [String] = []
        for id in ConversionSupport.imageFormatIDs + ["pdf"] + ConversionSupport.textFormatIDs {
            if ConversionSupport.outputExtension(forFormatID: id) != nil, !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids
    }()

    init(preferences: FileePreferences, preset: ConversionPreset) {
        self.preferences = preferences
        _preset = State(initialValue: preset)
        _qualityEnabled = State(initialValue: preset.quality != nil)
        _qualityValue = State(initialValue: preset.quality ?? 0.8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Preset")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
            Form {
                Section("Preset") {
                    TextField("Name", text: $preset.name)
                    Picker("Source family", selection: $preset.sourceFamily) {
                        ForEach(0..<ConversionPreset.knownSourceFamilies.count, id: \.self) { index in
                            let family = ConversionPreset.knownSourceFamilies[index]
                            Text(family.title).tag(family.key)
                        }
                    }
                    Picker("Target format", selection: $preset.targetFormatID) {
                        ForEach(Self.targetFormatIDs, id: \.self) { id in
                            Text(ConversionSupport.shortLabel(forFormatID: id)).tag(id)
                        }
                    }
                    Toggle("Set image quality", isOn: $qualityEnabled)
                    if qualityEnabled {
                        HStack {
                            Slider(value: $qualityValue, in: 0.1...1.0)
                            Text("\(Int((qualityValue * 100).rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
                Section("Output Rule") {
                    Picker("Location", selection: Binding(
                        get: { preset.outputRule.locationKind },
                        set: { preset.outputRule.locationKind = $0 }
                    )) {
                        ForEach(ConversionOutputLocationKind.allCases, id: \.self) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    if preset.outputRule.locationKind == .chosenFolder {
                        TextField("Chosen folder path", text: Binding(
                            get: { preset.outputRule.chosenFolderPath },
                            set: { preset.outputRule.chosenFolderPath = $0 }
                        ))
                    }
                    if preset.outputRule.locationKind == .runFolder {
                        TextField("Run folder name", text: Binding(
                            get: { preset.outputRule.runFolderName },
                            set: { preset.outputRule.runFolderName = $0 }
                        ))
                    }
                    TextField("Name pattern", text: Binding(
                        get: { preset.outputRule.namePattern },
                        set: { preset.outputRule.namePattern = $0 }
                    ))
                    Picker("Name collisions", selection: Binding(
                        get: { preset.outputRule.collisionPolicy },
                        set: { preset.outputRule.collisionPolicy = $0 }
                    )) {
                        ForEach(ConversionCollisionPolicy.allCases, id: \.self) { policy in
                            Text(policy.title).tag(policy)
                        }
                    }
                    Picker("Originals", selection: Binding(
                        get: { preset.outputRule.originalHandling },
                        set: { preset.outputRule.originalHandling = $0 }
                    )) {
                        ForEach(ConversionOriginalHandling.allCases, id: \.self) { handling in
                            Text(handling.title).tag(handling)
                        }
                    }
                    Picker("Merge order", selection: Binding(
                        get: { preset.outputRule.mergeOrder },
                        set: { preset.outputRule.mergeOrder = $0 }
                    )) {
                        ForEach(ConversionMergeOrder.allCases, id: \.self) { order in
                            Text(order.title).tag(order)
                        }
                    }
                }
                if !errors.isEmpty || !preset.validationErrors.isEmpty {
                    Section {
                        ForEach(Array(Set(errors + preset.validationErrors)).sorted(), id: \.self) { error in
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(Color.red)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 560)
    }

    private func save() {
        preset.quality = qualityEnabled ? min(max(qualityValue, 0.1), 1.0) : nil
        let result = preferences.savePreset(preset)
        errors = result
        if result.isEmpty {
            dismiss()
        }
    }
}
