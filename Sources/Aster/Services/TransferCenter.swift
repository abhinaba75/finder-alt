import AppKit
import Combine
import Foundation
import AsterCore

extension Notification.Name {
    static let asterTransferDidFinish = Notification.Name("app.aster.transferDidFinish")
}

enum TransferJobState: Equatable {
    case preparing
    case running
    case waiting
    case completed
    case completedWithWarnings
    case failed
    case cancelled

    var isActive: Bool {
        self == .preparing || self == .running || self == .waiting
    }
}

struct TransferJob: Identifiable, Equatable {
    let id: UUID
    let sources: [URL]
    let destination: URL
    let operation: TransferOperation
    let verifyContents: Bool

    var state: TransferJobState
    var progress: TransferProgress
    var completedURLs: [URL] = []
    var completedPairs: [TransferCompletion] = []
    var completedCount: Int = 0
    var skippedCount: Int = 0
    var failureCount: Int = 0
    var statusDetail: String?
    var isStopping: Bool = false

    var title: String {
        let verb = operation == .copy ? "Copy" : "Move"
        let noun = sources.count == 1 ? "Item" : "Items"
        return "\(verb) \(sources.count) \(noun) to \(DisplayFormat.folderName(for: destination))"
    }

    var stateTitle: String {
        switch state {
        case .preparing: return "Checking source and destination…"
        case .running: return isStopping ? "Stopping safely…" : runningDetail
        case .waiting: return "Waiting for your decision"
        case .completed: return "Complete"
        case .completedWithWarnings: return "Complete with a warning"
        case .failed: return "Needs attention"
        case .cancelled: return "Stopped"
        }
    }

    private var runningDetail: String {
        let verb = operation == .copy ? "Copying" : "Moving"
        guard let fraction = progress.fractionCompleted else {
            return progress.currentItemName.map { "\(verb) \($0)…" } ?? "Preparing…"
        }
        return "\(Int((fraction * 100).rounded()))% · \(DisplayFormat.bytes(progress.completedBytes)) of \(DisplayFormat.bytes(progress.totalBytes))"
    }
}

@MainActor
final class TransferCenter: ObservableObject {
    @Published private(set) var jobs: [TransferJob] = []

    /// Supplies the window used for conflict sheets.
    var windowProvider: (() -> NSWindow?)?

    /// Called on the main actor after a job finishes, including failures and
    /// cancellation, so callers can register undo or refresh views.
    var onJobFinished: ((TransferJob) -> Void)?

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var conflictTail: Task<ConflictResolution, Never>?
    private var conflictTailID = UUID()

    var hasActiveJobs: Bool {
        jobs.contains { $0.state.isActive }
    }

    var activeJobCount: Int {
        jobs.filter { $0.state.isActive }.count
    }

    @discardableResult
    func enqueue(
        sources: [URL],
        destination: URL,
        operation: TransferOperation,
        verifyContents: Bool
    ) -> UUID? {
        let normalized = TransferService.normalizedTopLevelSources(sources)
        guard !normalized.isEmpty else { return nil }
        let id = UUID()
        let job = TransferJob(
            id: id,
            sources: normalized,
            destination: destination.standardizedFileURL,
            operation: operation,
            verifyContents: verifyContents,
            state: .preparing,
            progress: TransferProgress(completedItems: 0, totalItems: 0, completedBytes: 0, totalBytes: 0)
        )
        jobs.insert(job, at: 0)

        let task = Task { [weak self] in
            guard let self else { return }
            await self.run(id: id)
        }
        tasks[id] = task
        return id
    }

    /// True while at least one job can still be stopped.
    var activeJobIDs: [UUID] {
        jobs.filter { $0.state.isActive }.map(\.id)
    }

    func cancelJob(_ id: UUID) {
        guard let task = tasks[id] else { return }
        updateJob(id) { job in
            job.isStopping = true
        }
        task.cancel()
    }

    /// Stops every running job and waits until no task can change a file.
    func cancelAllAndWait() async {
        let running = Array(tasks.values)
        for task in running { task.cancel() }
        for task in running {
            await task.value
        }
    }

    func removeJob(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), !job.state.isActive else { return }
        jobs.removeAll { $0.id == id }
    }

    @discardableResult
    func retryJob(_ id: UUID) -> UUID? {
        guard let job = jobs.first(where: { $0.id == id }), !job.state.isActive else { return nil }
        return enqueue(
            sources: job.sources,
            destination: job.destination,
            operation: job.operation,
            verifyContents: job.verifyContents
        )
    }

    // MARK: Running a job

    private func run(id: UUID) async {
        guard let job = jobs.first(where: { $0.id == id }) else {
            tasks[id] = nil
            return
        }

        let callbacks = TransferCallbacks(
            onProgress: { [weak self] progress in
                await self?.receiveProgress(progress, for: id)
            },
            onConflict: { [weak self] conflict in
                guard let self else { return ConflictResolution.cancel }
                return await self.resolveConflict(conflict, for: id)
            }
        )

        do {
            let summary = try await TransferService.transfer(
                sources: job.sources,
                destinationDirectory: job.destination,
                operation: job.operation,
                verifyContents: job.verifyContents,
                callbacks: callbacks
            )
            finish(id: id, summary: summary)
        } catch {
            fail(id: id, error: error)
        }
        tasks[id] = nil
    }

    private func receiveProgress(_ progress: TransferProgress, for id: UUID) {
        updateJob(id) { job in
            guard job.state == .preparing || job.state == .running else { return }
            job.progress = progress
            if progress.totalItems > 0 && job.state == .preparing {
                job.state = .running
            }
        }
    }

    private func finish(id: UUID, summary: TransferSummary) {
        var finishedJob: TransferJob?
        updateJob(id) { job in
            job.completedURLs = summary.completed
            job.completedPairs = summary.completedPairs
            job.completedCount = summary.completed.count
            job.skippedCount = summary.skipped.count
            job.failureCount = summary.failures.count
            job.isStopping = false

            if summary.cancelled {
                job.state = .cancelled
                let done = summary.completed.count
                job.statusDetail = done > 0
                    ? "Stopped after completing \(done) \(done == 1 ? "item" : "items"). The source is kept for unfinished items."
                    : "Stopped. The source is kept."
            } else if let firstFailure = summary.failures.first {
                job.state = .failed
                let more = summary.failures.count > 1 ? " (+\(summary.failures.count - 1) more)" : ""
                job.statusDetail = firstFailure.message + more
            } else if let firstWarning = summary.warnings.first {
                job.state = .completedWithWarnings
                job.statusDetail = firstWarning.message
            } else {
                job.state = .completed
                if summary.skipped.isEmpty {
                    job.statusDetail = nil
                } else {
                    let skipped = summary.skipped.count
                    job.statusDetail = "Skipped \(skipped) \(skipped == 1 ? "item" : "items") that already existed."
                }
            }
            finishedJob = job
        }

        if let finishedJob {
            pruneHistory()
            onJobFinished?(finishedJob)
            NotificationCenter.default.post(
                name: .asterTransferDidFinish,
                object: nil,
                userInfo: ["job": finishedJob]
            )
        }
    }

    private func fail(id: UUID, error: Error) {
        updateJob(id) { job in
            job.state = .failed
            job.isStopping = false
            job.statusDetail = error.localizedDescription
        }
    }

    private func updateJob(_ id: UUID, _ change: (inout TransferJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        var job = jobs[index]
        change(&job)
        jobs[index] = job
    }

    private func pruneHistory() {
        let limit = 40
        guard jobs.count > limit else { return }
        var toRemove = jobs.count - limit
        jobs = jobs.filter { job in
            if !job.state.isActive && toRemove > 0 {
                toRemove -= 1
                return false
            }
            return true
        }
    }

    // MARK: Conflicts

    private func resolveConflict(_ conflict: TransferConflict, for id: UUID) async -> ConflictResolution {
        updateJob(id) { job in
            if job.state != .waiting { job.state = .waiting }
        }
        let resolution = await requestConflict(conflict)
        updateJob(id) { job in
            if job.state == .waiting { job.state = .running }
        }
        return resolution
    }

    /// Presents one conflict sheet at a time so two jobs cannot stack sheets.
    /// The sheet is dismissed if the job is stopped while waiting for an answer.
    private func requestConflict(_ conflict: TransferConflict) async -> ConflictResolution {
        if Task.isCancelled { return .cancel }
        let previous = conflictTail
        let token = UUID()
        conflictTailID = token
        let task = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self, !Task.isCancelled else { return ConflictResolution.cancel }
            return await self.presentConflict(conflict)
        }
        conflictTail = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if conflictTailID == token {
            conflictTail = nil
        }
        return result
    }

    private func presentConflict(_ conflict: TransferConflict) async -> ConflictResolution {
        if Task.isCancelled { return .cancel }
        let destinationName = conflict.destinationURL.lastPathComponent
        let folderName = DisplayFormat.folderName(for: conflict.destinationURL.deletingLastPathComponent())
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(destinationName)” already exists in “\(folderName)”"
        alert.informativeText = """
        Keep Both adds your item with a new name. The existing item stays unchanged.
        Skip leaves the existing item unchanged. Cancel Transfer stops the remaining items.

        Source: \(conflict.sourceURL.path)
        Destination: \(conflict.destinationURL.path)
        """
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Skip")
        alert.addButton(withTitle: "Cancel Transfer")

        func map(_ response: NSApplication.ModalResponse) -> ConflictResolution {
            switch response {
            case .alertFirstButtonReturn: return .keepBoth
            case .alertSecondButtonReturn: return .skip
            default: return .cancel
            }
        }

        guard let window = windowProvider?() ?? NSApp.keyWindow,
              window.isVisible, !window.isMiniaturized, window.attachedSheet == nil else {
            return map(alert.runModal())
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { response in
                    continuation.resume(returning: map(response))
                }
            }
        } onCancel: {
            Task { @MainActor in
                if window.attachedSheet === alert.window {
                    window.endSheet(alert.window, returnCode: .alertThirdButtonReturn)
                }
            }
        }
    }
}
