import AppKit
import Combine
import Foundation
import AsterCore

/// App-facing owner of the conversion queue. Reads the Filee switches from
/// the same defaults as Settings and forwards UI actions to the queue.
@MainActor
final class ConversionCenter: ObservableObject {
    @Published private(set) var jobs: [ConversionJob] = []
    let settings: ConversionSettingsStore
    private let client: ConversionClient
    private let queue: ConversionQueue

    /// Shows the Conversions window. Set by the coordinator.
    var onShowWindow: (() -> Void)?
    /// Selects a finished output in a visible pane. Returns false when no pane
    /// shows its folder, so the caller can reveal it in Finder instead.
    var onRevealOutput: ((URL) -> Bool)?

    init(defaults: UserDefaults = .standard, helperURL: URL? = nil) {
        let settings = ConversionSettingsStore(defaults: defaults)
        self.settings = settings
        let client = ConversionClient(helperURL: helperURL)
        self.client = client
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 2)
        self.queue = queue
        queue.onChange = { [weak self] jobs in
            Task { @MainActor [weak self] in
                self?.jobs = jobs
            }
        }
        queue.onJobFinished = { [weak self] job in
            Task { @MainActor [weak self] in
                self?.handleFinished(job)
            }
        }
    }

    /// The Convert to submenu plan for a selection, or nil when the entry
    /// point is turned off.
    func menuPlan(for sources: [URL]) -> ConversionMenuPlan? {
        ConversionMenuBuilder.plan(for: sources) { [settings] key in
            settings.isOn(key: key)
        }
    }

    /// Queues one job per selected file and opens the Conversions window.
    /// Refuses to run when the master switch or a family switch is off.
    func enqueue(sources: [URL], targetFormatID: String) {
        guard settings.isOn(key: "enabled"),
              let target = FileFormatCatalogue.format(forID: targetFormatID) else { return }
        if let targetFamily = ConversionSupport.familyKey(forTarget: target),
           !settings.isOn(key: targetFamily) {
            return
        }
        var added = false
        for source in sources {
            guard let sourceFamily = ConversionSupport.familyKey(forSourceAt: source),
                  settings.isOn(key: sourceFamily),
                  ConversionSupport.route(sourceURL: source, targetFormatID: targetFormatID) != nil else {
                continue
            }
            _ = queue.enqueue(source: source, target: target)
            added = true
        }
        guard added else { return }
        onShowWindow?()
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
        queue.shutdown(reason: "Conversion stopped because Aster quit.")
    }

    private func handleFinished(_ job: ConversionJob) {
        switch job.state {
        case .succeeded:
            guard settings.isOn(key: "ui.revealResult") else { return }
            if !(onRevealOutput?(job.outputURL) ?? false) {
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
}
