import AppKit
import SwiftUI
import AsterCore

/// Settings sections for donut profiles, look controls and the conversion
/// language. Each section is gated by its matching Filee switch.
struct ConversionDonutSettingsSection: View {
    @ObservedObject var preferences: FileePreferences
    @State private var editingProfile: DonutProfile?

    private var profiles: [DonutProfile] {
        preferences.isKeyOn("ui.customProfiles") ? preferences.profileList : DonutProfile.builtIns
    }

    var body: some View {
        Section("Donut profiles") {
            if !preferences.isKeyOn("ui.customProfiles") {
                Text("Custom donut profiles are off. Built-in profiles are read-only and the default donut is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(profiles) { profile in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.system(size: 13, weight: preferences.isProfileActive(profile.id) ? .semibold : .regular))
                            if preferences.isProfileActive(profile.id) {
                                Text("Active")
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .asterGlassSurface(
                                        in: Capsule(),
                                        tint: .accentColor,
                                        fallbackFill: Color.accentColor.opacity(0.16),
                                        fallbackStroke: nil
                                    )
                            }
                            if !profile.isBuiltIn {
                                Text("Custom")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(profileSummary(profile))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button(preferences.isProfileActive(profile.id) ? "Active" : "Use") {
                        _ = preferences.setActiveProfile(profile.id)
                    }
                    .controlSize(.small)
                    .disabled(!preferences.isKeyOn("ui.customProfiles") || preferences.isProfileActive(profile.id) || !profile.isEnabled || !profile.isValid)
                    Toggle("Enabled", isOn: Binding(
                        get: { profile.isEnabled },
                        set: { _ = preferences.setProfileEnabled($0, id: profile.id) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!preferences.isKeyOn("ui.customProfiles"))
                    .accessibilityLabel("\(profile.name) enabled")
                    Button("Edit") { editingProfile = profile }
                        .controlSize(.small)
                        .disabled(!preferences.isKeyOn("ui.customProfiles"))
                    if !profile.isBuiltIn {
                        Button("Delete") { _ = preferences.deleteProfile(id: profile.id) }
                            .controlSize(.small)
                            .foregroundStyle(Color.red)
                            .disabled(!preferences.isKeyOn("ui.customProfiles"))
                    }
                }
                .padding(.vertical, 2)
                .accessibilityIdentifier("conversion.profile.\(profile.id)")
            }
            HStack(spacing: 8) {
                Button("Add Profile") {
                    editingProfile = DonutProfile(
                        id: "custom.\(UUID().uuidString)",
                        name: "Custom Profile",
                        isEnabled: true,
                        slots: DonutProfile.everything.slots
                    )
                }
                .disabled(!preferences.isKeyOn("ui.customProfiles"))
                Button("Reset Profiles") { preferences.resetProfiles() }
                    .disabled(!preferences.isKeyOn("ui.customProfiles"))
                Spacer()
            }
            .controlSize(.small)
            if !preferences.profileErrors.isEmpty {
                ForEach(preferences.profileErrors, id: \.self) { error in
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }
        }
        .sheet(item: $editingProfile) { profile in
            DonutProfileEditorView(preferences: preferences, profile: profile)
        }

        Section("Donut look") {
            if preferences.isKeyOn("ui.appearance") {
                lookSlider(
                    "Ring thickness",
                    value: preferences.look.ringThickness,
                    range: DonutLookSettings.ringThicknessRange,
                    suffix: " pt",
                    set: { preferences.setRingThickness($0) }
                )
                lookSlider(
                    "Slot gap",
                    value: preferences.look.slotGap,
                    range: DonutLookSettings.slotGapRange,
                    suffix: "°",
                    set: { preferences.setSlotGap($0) }
                )
                lookSlider(
                    "Label size",
                    value: preferences.look.labelSize,
                    range: DonutLookSettings.labelSizeRange,
                    suffix: " pt",
                    set: { preferences.setLabelSize($0) }
                )
                lookSlider(
                    "Centre size",
                    value: preferences.look.centreSize,
                    range: DonutLookSettings.centreSizeRange,
                    suffix: " pt",
                    set: { preferences.setCentreSize($0) }
                )
                Toggle("Show labels", isOn: Binding(
                    get: { preferences.look.showsLabels },
                    set: { preferences.setShowsLabels($0) }
                ))
                .font(.system(size: 13))
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dark and light")
                            .font(.system(size: 13))
                        Text("System follows the Mac. Light and Dark force the donut colours.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Picker("Dark and light", selection: Binding(
                        get: { preferences.look.theme },
                        set: { preferences.setTheme($0) }
                    )) {
                        ForEach(DonutThemeMode.allCases, id: \.self) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 120)
                    .accessibilityIdentifier("conversion.look.theme")
                }
                HStack {
                    Text("Values outside the safe ranges are clamped automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Look") { preferences.resetLook() }
                        .controlSize(.small)
                }
            } else {
                Text("Donut appearance is off. The donut uses the default ring thickness, gap, labels and system colours.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        Section("Donut language") {
            if preferences.isKeyOn("ui.localization") {
                Picker("Donut language", selection: Binding<ConversionLanguage?>(
                    get: { preferences.language },
                    set: { preferences.setLanguage($0) }
                )) {
                    Text("System default").tag(ConversionLanguage?.none)
                    ForEach(ConversionLanguage.allCases) { language in
                        Text(language.title).tag(Optional(language))
                    }
                }
                .accessibilityIdentifier("conversion.language")
                Text("The donut and Conversions window use this language. Aster keeps its English shell. Right-to-left languages mirror the ring and menus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Donut language is off. The donut and Conversions window use English and left-to-right layouts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func profileSummary(_ profile: DonutProfile) -> String {
        let parts = profile.slots.map { slot -> String in
            if slot.isGroup {
                return "\(slot.displayLabel) (\(slot.members.map(\.displayLabel).joined(separator: ", ")))"
            }
            return slot.displayLabel
        }
        let state = profile.isEnabled ? "" : "Off · "
        return state + "\(profile.slots.count) slots · " + parts.joined(separator: " · ")
    }

    private func lookSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        suffix: String,
        set: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Text("\(Int(value.rounded()))\(suffix)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 2)
    }
}

/// Editor for one donut profile: name, enabled switch, drag-reorderable slots,
/// group member order, labels, icons from Aster's SF Symbols, and live preview.
struct DonutProfileEditorView: View {
    @ObservedObject var preferences: FileePreferences
    @Environment(\.dismiss) private var dismiss
    @State private var profile: DonutProfile
    @State private var selectedSlotID: String?
    @State private var localErrors: [String] = []

    init(preferences: FileePreferences, profile: DonutProfile) {
        self.preferences = preferences
        _profile = State(initialValue: profile)
        _selectedSlotID = State(initialValue: profile.slots.first?.id)
    }

    private var selectedIndex: Int? {
        guard let selectedSlotID else { return nil }
        return profile.slots.firstIndex(where: { $0.id == selectedSlotID })
    }

    private var availableFormats: [String] {
        DonutProfile.knownFormatIDs.filter { !profile.allFormatIDs.contains($0) }
    }

    private var shownErrors: [String] {
        var lines = localErrors
        for error in profile.validationErrors where !lines.contains(error) {
            lines.append(error)
        }
        return lines
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Profile name")
                    .font(.system(size: 13))
                TextField("Profile name", text: $profile.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("conversion.profile.name")
                Spacer()
                Toggle("Enabled", isOn: $profile.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(12)
            Divider()
            HStack(spacing: 0) {
                slotList
                    .frame(minWidth: 360)
                Divider()
                detailPane
                    .frame(width: 320)
            }
            Divider()
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if shownErrors.isEmpty {
                        Text("Profile is valid. At most \(DonutProfile.maxSlots) slots and \(DonutProfile.maxGroupMembers) formats per group.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(shownErrors, id: \.self) { error in
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(Color.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!profile.isValid)
            }
            .padding(12)
        }
        .frame(width: 760, height: 540)
        .onAppear {
            if selectedSlotID == nil {
                selectedSlotID = profile.slots.first?.id
            }
        }
    }

    private var slotList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Slots")
                    .font(.headline)
                Spacer()
                Text("Drag to reorder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
            List(selection: $selectedSlotID) {
                ForEach(profile.slots) { slot in
                    HStack(spacing: 8) {
                        Image(systemName: slot.icon)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slot.displayLabel)
                            Text(slot.isGroup
                                ? "Group · \(slot.members.map(\.displayLabel).joined(separator: ", "))"
                                : "Format · \(slot.formatID ?? "")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .tag(slot.id)
                    .accessibilityIdentifier("conversion.profile.slot.\(slot.id)")
                }
                .onMove { indices, newOffset in
                    profile.slots.move(fromOffsets: indices, toOffset: newOffset)
                    localErrors = []
                }
            }
            .listStyle(.bordered)
            HStack(spacing: 8) {
                Menu("Add Format") {
                    if availableFormats.isEmpty {
                        Text("All formats are in this profile")
                    } else {
                        ForEach(availableFormats, id: \.self) { formatID in
                            Button("\(ConversionSupport.shortLabel(forFormatID: formatID)) (\(formatID))") {
                                addFormat(formatID)
                            }
                        }
                    }
                }
                .disabled(profile.slots.count >= DonutProfile.maxSlots)
                Button("Add Group") { addGroup() }
                Spacer()
                Button("Remove Slot") { removeSelectedSlot() }
                    .disabled(selectedSlotID == nil)
            }
            .controlSize(.small)
            .padding(8)
        }
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live preview")
                    .font(.headline)
                Spacer()
                Text("\(profile.slots.count)/\(DonutProfile.maxSlots) slots")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            DonutPreviewView(snapshot: preferences.previewSnapshot(for: profile))
                .frame(width: 290, height: 270)
                .accessibilityIdentifier("conversion.donut.preview")
            if let index = selectedIndex {
                Divider()
                Text("Selected slot")
                    .font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    Text("Label")
                        .font(.system(size: 12))
                        .frame(width: 44, alignment: .leading)
                    TextField("Label", text: Binding(
                        get: { profile.slots[index].label },
                        set: {
                            profile.slots[index].label = $0
                            localErrors = []
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("conversion.profile.slot.label")
                }
                HStack(spacing: 8) {
                    Text("Icon")
                        .font(.system(size: 12))
                        .frame(width: 44, alignment: .leading)
                    DonutIconPicker(selection: Binding(
                        get: { profile.slots[index].icon },
                        set: {
                            profile.slots[index].icon = $0
                            localErrors = []
                        }
                    ))
                    .accessibilityIdentifier("conversion.profile.slot.icon")
                }
                if profile.slots[index].isGroup {
                    groupMemberEditor(slotIndex: index)
                } else {
                    Text("Format: \(profile.slots[index].formatID ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Select a slot to edit its label and icon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    @ViewBuilder private func groupMemberEditor(slotIndex: Int) -> some View {
        let members = profile.slots[slotIndex].members
        Text("Group formats (\(members.count)/\(DonutProfile.maxGroupMembers))")
            .font(.system(size: 12, weight: .semibold))
        List {
            ForEach(members) { member in
                HStack(spacing: 6) {
                    DonutIconPicker(selection: Binding(
                        get: {
                            profile.slots[slotIndex].members.first(where: { $0.formatID == member.formatID })?.icon ?? member.icon
                        },
                        set: { icon in
                            if let memberIndex = profile.slots[slotIndex].members.firstIndex(where: { $0.formatID == member.formatID }) {
                                profile.slots[slotIndex].members[memberIndex].icon = icon
                            }
                            localErrors = []
                        }
                    ))
                    .controlSize(.small)
                    TextField("Label", text: Binding(
                        get: {
                            profile.slots[slotIndex].members.first(where: { $0.formatID == member.formatID })?.label ?? member.label
                        },
                        set: { label in
                            if let memberIndex = profile.slots[slotIndex].members.firstIndex(where: { $0.formatID == member.formatID }) {
                                profile.slots[slotIndex].members[memberIndex].label = label
                            }
                            localErrors = []
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    Button {
                        removeMember(formatID: member.formatID, slotIndex: slotIndex)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove format from group")
                }
                .tag(member.formatID)
            }
            .onMove { indices, newOffset in
                guard profile.slots.indices.contains(slotIndex) else { return }
                profile.slots[slotIndex].members.move(fromOffsets: indices, toOffset: newOffset)
                localErrors = []
            }
        }
        .listStyle(.bordered)
        .frame(height: 120)
        Menu("Add Format to Group") {
            let remaining = availableFormats
            if remaining.isEmpty || members.count >= DonutProfile.maxGroupMembers {
                Text("No more formats can be added")
            } else {
                ForEach(remaining, id: \.self) { formatID in
                    Button("\(ConversionSupport.shortLabel(forFormatID: formatID)) (\(formatID))") {
                        addMember(formatID: formatID, slotIndex: slotIndex)
                    }
                }
            }
        }
        .controlSize(.small)
        .disabled(members.count >= DonutProfile.maxGroupMembers)
    }

    // MARK: Edits

    private func addFormat(_ formatID: String) {
        var copy = profile
        let errors = DonutProfileEditing.addFormat(formatID, to: &copy)
        localErrors = errors
        guard errors.isEmpty else { return }
        profile = copy
        selectedSlotID = copy.slots.last?.id
    }

    private func addGroup() {
        var copy = profile
        let errors = DonutProfileEditing.addGroup(to: &copy)
        localErrors = errors
        guard errors.isEmpty else { return }
        profile = copy
        selectedSlotID = copy.slots.last?.id
    }

    private func removeSelectedSlot() {
        guard let selectedSlotID else { return }
        var copy = profile
        let errors = DonutProfileEditing.removeSlot(id: selectedSlotID, from: &copy)
        localErrors = errors
        guard errors.isEmpty else { return }
        profile = copy
        self.selectedSlotID = copy.slots.first?.id
    }

    private func addMember(formatID: String, slotIndex: Int) {
        guard profile.slots.indices.contains(slotIndex) else { return }
        let slotID = profile.slots[slotIndex].id
        var copy = profile
        let errors = DonutProfileEditing.addMember(formatID, toGroupWithID: slotID, in: &copy)
        localErrors = errors
        guard errors.isEmpty else { return }
        profile = copy
    }

    private func removeMember(formatID: String, slotIndex: Int) {
        guard profile.slots.indices.contains(slotIndex) else { return }
        let slotID = profile.slots[slotIndex].id
        var copy = profile
        let errors = DonutProfileEditing.removeMember(formatID: formatID, fromGroupWithID: slotID, in: &copy)
        localErrors = errors
        guard errors.isEmpty else { return }
        profile = copy
    }

    private func save() {
        let errors = preferences.saveProfile(profile)
        if errors.isEmpty {
            dismiss()
        } else {
            localErrors = errors
        }
    }
}

/// Icon picker limited to the SF Symbols Aster already uses.
struct DonutIconPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Icon", selection: $selection) {
            ForEach(DonutProfileSymbols.allowed, id: \.self) { symbol in
                Label(symbol, systemImage: symbol).tag(symbol)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }
}

/// Draws the real donut ring view for the editor's live preview.
struct DonutPreviewView: NSViewRepresentable {
    let snapshot: DonutPreviewSnapshot

    func makeNSView(context: Context) -> DonutRingView {
        let view = DonutRingView(frame: NSRect(x: 0, y: 0, width: 290, height: 270))
        view.setAccessibilityElement(true)
        view.setAccessibilityLabel("Donut preview")
        return view
    }

    func updateNSView(_ view: DonutRingView, context: Context) {
        let look = snapshot.look.clamped()
        var geometry = look.geometry()
        geometry.isRightToLeft = snapshot.isRightToLeft
        let hasGroups = snapshot.slots.contains(where: \.isGroup)
        let panelSize = geometry.panelSize(hasGroups: hasGroups)
        let side = max(1, Double(min(view.bounds.width, view.bounds.height)) - 12)
        let scale = min(1.0, max(0.2, side / max(panelSize.width, panelSize.height)))
        view.geometry = geometry.scaled(by: scale)
        view.displayScale = CGFloat(scale)
        view.slots = Array(snapshot.slots.prefix(DonutBuilder.maxSlots))
        view.highlighted = .hub
        view.openGroupIndex = nil
        view.face = .actions
        view.look = look
        view.isRightToLeft = snapshot.isRightToLeft
        view.language = snapshot.language
        view.hubTitle = ConversionLocalizer.text(.convert, language: snapshot.language)
        view.hubSubtitle = ConversionLocalizer.text(.dragToFormat, language: snapshot.language)
        view.appearance = look.theme.nsAppearance
        view.needsDisplay = true
    }
}
