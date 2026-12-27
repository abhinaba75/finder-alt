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
        panel.title = ConversionLocalizer.text(.conversionsWindow, language: center.conversionLanguage)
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
    @Namespace private var glassNamespace

    private var language: ConversionLanguage { center.conversionLanguage }
    private func t(_ key: ConversionString) -> String {
        ConversionLocalizer.text(key, language: language)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if center.jobs.isEmpty {
                emptyState
            } else {
                jobList
            }
            if center.showsHistory {
                Divider()
                historySection
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .environment(\.layoutDirection, center.conversionIsRightToLeft ? .rightToLeft : .leftToRight)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            GlassIconBadge(size: 76) {
                Image(systemName: "arrow.triangle.2.circlepath.circle")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Text(t(.noConversionsYet))
                .font(.headline)
            Text(t(.emptyConversionsHint))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: 180)
        .padding(24)
    }

    @ViewBuilder
    private var jobList: some View {
        if GlassSupport.isAvailable {
            AsterGlassGroup(spacing: 10) {
                List(center.jobs) { job in
                    ConversionJobRow(
                        job: job,
                        language: language,
                        onCancel: { center.cancel(job) },
                        onReveal: { center.reveal(job) },
                        onOpen: { center.open(job) }
                    )
                    .padding(12)
                    .asterGlassSurface(in: RoundedRectangle(cornerRadius: 14))
                    .asterGlassID(job.id, in: glassNamespace)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            List(center.jobs) { job in
                ConversionJobRow(
                    job: job,
                    language: language,
                    onCancel: { center.cancel(job) },
                    onReveal: { center.reveal(job) },
                    onOpen: { center.open(job) }
                )
                .padding(.vertical, 6)
            }
            .listStyle(.inset)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(center.hasActiveJobs ? "\(center.activeJobCount) \(t(.activeCount))" : t(.noActiveConversions))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button(t(.cancelAll)) { center.cancelAllJobs() }
                    .disabled(!center.hasActiveJobs)
                Button(t(.clearFinished)) { center.clearFinishedJobs() }
                    .disabled(center.finishedJobs.isEmpty)
                Divider()
                Button(t(.revealLastOutput)) { center.revealLastOutput() }
                    .disabled(center.lastSucceededJob == nil)
                Button(t(.openLastOutput)) { center.openLastOutput() }
                    .disabled(center.lastSucceededJob == nil)
            } label: {
                Label(t(.actions), systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(t(.conversionActions))
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(t(.history))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(t(.clearHistory)) { center.clearHistory() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(center.historyEntries.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)
            if center.historyEntries.isEmpty {
                Text(t(.historyEmpty))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(center.historyEntries) { entry in
                            ConversionHistoryRow(entry: entry, language: language, onReveal: {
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
    let language: ConversionLanguage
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
                Button(ConversionLocalizer.text(.reveal, language: language)) { onReveal() }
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
    var language: ConversionLanguage = .english
    let onCancel: () -> Void
    let onReveal: () -> Void
    let onOpen: () -> Void

    private func t(_ key: ConversionString) -> String {
        ConversionLocalizer.text(key, language: language)
    }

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
        case .queued: return t(.waiting)
        case .running:
            if job.isCancelling { return t(.cancelling) }
            if language == .english {
                return "Converting… \(Int((job.fraction * 100).rounded()))%"
            }
            return "\(t(.converting)) \(Int((job.fraction * 100).rounded()))%"
        case .succeeded: return t(.doneStatus)
        case .failed: return t(.failedStatus)
        case .cancelled: return t(.cancelled)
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
                    Text("\(t(.mergeOrder)): \(job.mergeOrderText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityLabel("\(t(.mergeOrder)): \(job.mergeOrderText)")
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
                        Button(job.isCancelling ? t(.cancelling) : t(.cancel)) {
                            onCancel()
                        }
                        .disabled(job.isCancelling)
                    }
                    if job.state == .succeeded {
                        Button(t(.revealInFinder)) {
                            onReveal()
                        }
                        Button(t(.open)) {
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
