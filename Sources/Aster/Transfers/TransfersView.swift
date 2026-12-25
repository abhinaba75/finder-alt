import AppKit
import SwiftUI
import AsterCore

@MainActor
struct TransfersView: View {
    @ObservedObject var center: TransferCenter
    let onReveal: (TransferJob) -> Void
    @Namespace private var glassNamespace

    var body: some View {
        VStack(spacing: 0) {
            if center.jobs.isEmpty {
                emptyState
            } else {
                jobList
            }
        }
        .frame(minWidth: 460, minHeight: 320)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            GlassIconBadge(size: 76) {
                Image(systemName: "arrow.up.arrow.down.circle")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Text("No Transfers Yet")
                .font(.headline)
            Text("Copy or move items between panes, or paste files into a folder. Progress appears here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 330)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    @ViewBuilder
    private var jobList: some View {
        if GlassSupport.isAvailable {
            AsterGlassGroup(spacing: 10) {
                List(center.jobs) { job in
                    TransferJobRow(
                        job: job,
                        onStop: { center.cancelJob(job.id) },
                        onRetry: { center.retryJob(job.id) },
                        onReveal: { onReveal(job) },
                        onClear: { center.removeJob(job.id) }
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
                TransferJobRow(
                    job: job,
                    onStop: { center.cancelJob(job.id) },
                    onRetry: { center.retryJob(job.id) },
                    onReveal: { onReveal(job) },
                    onClear: { center.removeJob(job.id) }
                )
                .padding(.vertical, 6)
            }
            .listStyle(.inset)
        }
    }
}

@MainActor
struct TransferJobRow: View {
    let job: TransferJob
    let onStop: () -> Void
    let onRetry: () -> Void
    let onReveal: () -> Void
    let onClear: () -> Void

    private var statusColor: Color {
        switch job.state {
        case .preparing, .running, .waiting: return .accentColor
        case .completed: return .green
        case .completedWithWarnings: return .orange
        case .failed: return .red
        case .cancelled: return .secondary
        }
    }

    private var statusSymbol: String {
        switch job.state {
        case .preparing, .running: return "arrow.up.arrow.down.circle.fill"
        case .waiting: return "questionmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .completedWithWarnings: return "exclamationmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusSymbol)
                .font(.system(size: 18))
                .foregroundStyle(statusColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.title)
                    .font(.headline)
                    .lineLimit(1)
                if job.state.isActive {
                    if let fraction = job.progress.fractionCompleted {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
                Text(job.stateTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let detail = job.statusDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(job.failureCount > 0 ? Color.red : Color.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if job.skippedCount > 0, job.failureCount == 0 {
                    Text("Completed: \(job.completedCount) · Skipped: \(job.skippedCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Spacer()
                    if job.state.isActive {
                        Button(job.isStopping ? "Stopping…" : "Stop") {
                            onStop()
                        }
                        .disabled(job.isStopping)
                    } else {
                        if job.state == .failed || job.state == .cancelled || job.state == .completedWithWarnings {
                            Button("Retry") {
                                onRetry()
                            }
                        }
                        if job.completedCount > 0 {
                            Button("Show in Finder") {
                                onReveal()
                            }
                        }
                        Button("Clear") {
                            onClear()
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
