import AppKit
import SwiftUI
import AsterCore

@MainActor
final class ConversionsWindowController: NSWindowController {
    init(center: ConversionCenter) {
        let view = ConversionsView(center: center)
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 440),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Conversions"
        panel.minSize = NSSize(width: 480, height: 320)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentViewController = hosting
        panel.center()
        super.init(window: panel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
struct ConversionsView: View {
    @ObservedObject var center: ConversionCenter

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if center.jobs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle")
                        .font(.system(size: 34, weight: .regular))
                        .foregroundStyle(.tertiary)
                    Text("No Conversions Yet")
                        .font(.headline)
                    Text("Right-click a file and choose Convert to… to change its format. Progress and results appear here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
                .frame(maxWidth: .infinity, maxHeight: 180)
                .padding(24)
            } else {
                List(center.jobs) { job in
                    ConversionJobRow(
                        job: job,
                        onCancel: { center.cancel(job) },
                        onReveal: { center.reveal(job) },
                        onOpen: { center.open(job) }
                    )
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
            }
            if center.showsHistory {
                Divider()
                historySection
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(center.hasActiveJobs ? "\(center.activeJobCount) active" : "No active conversions")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button("Cancel All") { center.cancelAllJobs() }
                    .disabled(!center.hasActiveJobs)
                Button("Clear Finished") { center.clearFinishedJobs() }
                    .disabled(center.finishedJobs.isEmpty)
                Divider()
                Button("Reveal Last Output") { center.revealLastOutput() }
                    .disabled(center.lastSucceededJob == nil)
                Button("Open Last Output") { center.openLastOutput() }
                    .disabled(center.lastSucceededJob == nil)
            } label: {
                Label("Actions", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Conversion actions")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("History")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Clear History") { center.clearHistory() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(center.historyEntries.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)
            if center.historyEntries.isEmpty {
                Text("Finished conversions appear here for quick reference.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(center.historyEntries) { entry in
                            ConversionHistoryRow(entry: entry, onReveal: {
                                center.revealHistoryEntry(entry)
                            })
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
    }
}

@MainActor
private struct ConversionHistoryRow: View {
    let entry: ConversionHistoryEntry
    let onReveal: () -> Void

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.jobName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(entry.sourcePath)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(entry.result.capitalized) · \(Self.timeFormatter.string(from: entry.timestamp))")
                    .font(.system(size: 10))
                    .foregroundStyle(entry.result == "failed" ? Color.red : Color.secondary)
                    .lineLimit(1)
                if let outputPath = entry.outputPath {
                    Text(outputPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            if entry.outputPath != nil {
                Button("Reveal") { onReveal() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

@MainActor
struct ConversionJobRow: View {
    let job: ConversionJob
    let onCancel: () -> Void
    let onReveal: () -> Void
    let onOpen: () -> Void

    private var statusColor: Color {
        switch job.state {
        case .queued, .running: return .accentColor
        case .succeeded: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        }
    }

    private var statusSymbol: String {
        switch job.state {
        case .queued: return "clock.fill"
        case .running: return "arrow.triangle.2.circlepath.circle.fill"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }

    private var statusText: String {
        switch job.state {
        case .queued: return "Waiting"
        case .running: return job.isCancelling ? "Cancelling…" : "Converting… \(Int((job.fraction * 100).rounded()))%"
        case .succeeded: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusSymbol)
                .font(.system(size: 18))
                .foregroundStyle(statusColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.displayName)
                    .font(.headline)
                    .lineLimit(1)
                if job.isBatch {
                    Text("Merge order: \(job.mergeOrderText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityLabel("Merge order: \(job.mergeOrderText)")
                }
                if job.state == .running {
                    ProgressView(value: min(max(job.fraction, 0), 1))
                        .progressViewStyle(.linear)
                }
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let error = job.error, job.state == .failed {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let notice = job.notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer()
                    if job.state.isActive {
                        Button(job.isCancelling ? "Cancelling…" : "Cancel") {
                            onCancel()
                        }
                        .disabled(job.isCancelling)
                    }
                    if job.state == .succeeded {
                        Button("Reveal in Finder") {
                            onReveal()
                        }
                        Button("Open") {
                            onOpen()
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
    }
}
