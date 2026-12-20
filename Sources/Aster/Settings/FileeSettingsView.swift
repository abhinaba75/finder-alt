import SwiftUI
import AsterCore

/// Publishes the Filee switches from `ConversionSettingsStore` to SwiftUI.
final class FileePreferences: ObservableObject {
    private let store: ConversionSettingsStore
    @Published private(set) var values: [String: Bool]

    init(defaults: UserDefaults = .standard) {
        let store = ConversionSettingsStore(defaults: defaults)
        self.store = store
        self.values = store.allValues
    }

    func isOn(_ toggle: ConversionToggle) -> Bool {
        values[toggle.key] ?? true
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
        values = store.allValues
    }
}

@MainActor
struct FileeSettingsView: View {
    @StateObject private var preferences = FileePreferences()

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
                    .help("Turn every Filee tool back on.")
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            List {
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
