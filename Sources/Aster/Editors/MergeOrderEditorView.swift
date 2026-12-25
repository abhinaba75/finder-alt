import SwiftUI
import AsterCore

/// Standalone Merge Order editor opened from the File > Tools menu. The order
/// is previewed live and only remembered when the user presses Save Order.
@MainActor
struct MergeOrderEditorView: View {
    let urls: [URL]
    @State private var model: MergeOrderModel
    @State private var selectedIndex: Int = 0
    @State private var status: String?

    private let memory: MergeOrderMemory
    private let settings: ConversionSettingsStore

    init(urls: [URL], memory: MergeOrderMemory = MergeOrderMemory(), settings: ConversionSettingsStore = ConversionSettingsStore()) {
        self.urls = urls
        self.memory = memory
        self.settings = settings
        _model = State(initialValue: memory.model(for: urls))
    }

    private var readiness: EditorReadiness {
        MergeOrderModel.readiness(settings: settings, itemCount: model.items.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reorder or remove files before the batch join. The preview shows the exact order the join will use.")
                .font(.callout)
                .foregroundStyle(.secondary)
            EditorReasonBanner(reason: readiness.reason)

            HSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    List {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            HStack {
                                Text("\(index + 1).")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, alignment: .trailing)
                                Text(item.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { selectedIndex = index }
                        }
                    }
                    .listStyle(.bordered)
                    .accessibilityLabel("Merge order items")

                    HStack(spacing: 6) {
                        Button("Move Up") { moveSelection(by: -1) }
                            .disabled(!readiness.canRun || selectedIndex <= 0)
                        Button("Move Down") { moveSelection(by: 1) }
                            .disabled(!readiness.canRun || selectedIndex >= model.items.count - 1)
                        Button("Remove") { removeSelected() }
                            .disabled(!readiness.canRun || model.removeDisabledReason(at: selectedIndex) != nil)
                        Spacer()
                        Button("Undo") {
                            if model.undo() { selectedIndex = min(selectedIndex, max(0, model.items.count - 1)) }
                        }
                        .disabled(!model.canUndo)
                    }
                    .controlSize(.small)
                    .padding(.top, 8)
                }
                .frame(minWidth: 220)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Live Order Preview")
                        .font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(model.previewLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.body, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                    .asterGlassSurface(
                        in: RoundedRectangle(cornerRadius: 6),
                        fallbackFill: Color(nsColor: .textBackgroundColor),
                        fallbackStroke: Color.secondary.opacity(0.25)
                    )
                    Text(model.previewText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .accessibilityLabel("Order preview")
                }
                .frame(minWidth: 220)
            }

            HStack {
                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore Original") {
                    if model.reset() { selectedIndex = 0 }
                }
                .disabled(!readiness.canRun || !model.canUndo)
                Button("Save Order") {
                    memory.remember(model, for: urls)
                    status = "Order saved for this batch: \(model.previewText)"
                }
                .disabled(!readiness.canRun)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 380)
    }

    private func moveSelection(by delta: Int) {
        let destination = selectedIndex + delta
        guard model.move(from: selectedIndex, to: destination) else { return }
        selectedIndex = destination
    }

    private func removeSelected() {
        guard model.remove(at: selectedIndex) else { return }
        selectedIndex = min(selectedIndex, max(0, model.items.count - 1))
    }
}
