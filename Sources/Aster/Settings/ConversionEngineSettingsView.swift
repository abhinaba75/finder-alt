import AppKit
import SwiftUI
import AsterCore

/// Real network downloader used only when the user confirms an install.
/// The audit and unit tests never call it. It reports progress and cancels
/// when the manager's cancel flag is set.
final class URLSessionEngineDownloader: NSObject, ConversionEngineDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var progressHandler: ((Double) -> Void)?
    private var destination: URL?
    private var taskError: Error?
    private var cancelled = false
    private let finished = DispatchSemaphore(value: 0)

    func download(
        package: ConversionEnginePackage,
        to destination: URL,
        isCancelled: () -> Bool,
        progress: @escaping (Double) -> Void
    ) throws {
        guard let url = package.downloadURL else {
            throw ConversionEngineError.downloadFailed("This engine has no pinned download address. Install it with Homebrew or from downloaded files.")
        }
        lock.lock()
        progressHandler = progress
        self.destination = destination
        taskError = nil
        cancelled = false
        lock.unlock()

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 60 * 30
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: URLRequest(url: url))
        task.resume()
        progress(0)
        while finished.wait(timeout: .now() + 0.1) == .timedOut {
            if isCancelled() {
                lock.lock()
                cancelled = true
                lock.unlock()
                task.cancel()
                break
            }
        }
        session.finishTasksAndInvalidate()
        if cancelled || isCancelled() {
            throw ConversionEngineError.cancelled(package.expectedBinary)
        }
        if let taskError {
            throw ConversionEngineError.downloadFailed(taskError.localizedDescription)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        } else {
            fraction = 0
        }
        lock.lock()
        let handler = progressHandler
        lock.unlock()
        handler?(max(0, min(1, fraction)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        let target = destination
        lock.unlock()
        guard let target else { return }
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.copyItem(at: location, to: target)
        } catch {
            lock.lock()
            taskError = error
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        if let error, !cancelled {
            taskError = error
        }
        lock.unlock()
        finished.signal()
    }
}

/// Screen-facing state for Settings ▸ Engines. Every method forwards to the
/// same `ConversionEngineManager` methods used by the audit.
final class ConversionEnginePreferences: ObservableObject {
    let manager: ConversionEngineManager
    @Published private(set) var statuses: [ConversionEngineStatus] = []
    @Published private(set) var priority: [String] = []
    @Published private(set) var installPolicy: ConversionEngineInstallPolicy = .allowed
    @Published private(set) var installProgress: [String: ConversionEngineInstallProgress] = [:]
    @Published private(set) var messages: [String: String] = [:]
    @Published var pendingLicenceEngineID: String?

    init(defaults: UserDefaults = .standard, manager: ConversionEngineManager? = nil) {
        self.manager = manager ?? ConversionEngineManager(defaults: defaults, downloader: URLSessionEngineDownloader())
        refresh()
    }

    func refresh() {
        manager.reload()
        priority = manager.priority
        statuses = manager.statuses()
        installPolicy = manager.installPolicy()
        for status in statuses {
            if let progress = manager.installProgress(id: status.id) {
                installProgress[status.id] = progress
            }
            if let message = status.installMessage {
                messages[status.id] = message
            }
        }
    }

    func status(for id: String) -> ConversionEngineStatus? {
        statuses.first(where: { $0.id == id })
    }

    func rowStateText(for status: ConversionEngineStatus) -> String {
        if let progress = installProgress[status.id], !progress.isFinished {
            return "Installing… \(Int((progress.fraction * 100).rounded()))%"
        }
        if status.state == .ready, let source = status.selected?.source {
            switch source {
            case .ownCopy: return "Ready · own copy"
            case .managed: return "Ready · installed by Aster"
            case .appBundle: return "Ready · app bundle"
            case .system: return "Ready · system copy"
            case .homebrew: return "Ready · Homebrew"
            case .path: return "Ready · PATH"
            case .missing: return "Missing"
            }
        }
        return status.state.title
    }

    func installButtonTitle(for status: ConversionEngineStatus) -> String {
        if status.hasManagedCopy { return "Update" }
        return "Install"
    }

    func homebrewGuidance(for status: ConversionEngineStatus) -> String {
        "Homebrew: \(status.descriptor.brewCommand)"
    }

    func licenceSummary(for id: String) -> String {
        guard let descriptor = manager.descriptor(id: id), let package = descriptor.package else {
            return "No package is available for this engine."
        }
        return "\(descriptor.name) \(package.version) · \(package.sizeText) · Licence \(descriptor.licenseName). Aster downloads from the pinned upstream source and verifies the SHA-256 checksum before installing into Application Support. You can remove it later."
    }

    func packageSizeText(for id: String) -> String {
        manager.descriptor(id: id)?.package?.sizeText ?? "No download"
    }

    func message(for id: String) -> String? {
        messages[id]
    }

    func setEnabled(_ isOn: Bool, id: String) {
        do {
            try manager.setEngineEnabled(id, isOn)
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func moveUp(id: String) {
        do {
            try manager.movePriorityUp(id: id)
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func moveDown(id: String) {
        do {
            try manager.movePriorityDown(id: id)
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func setPriority(_ ids: [String]) {
        do {
            try manager.setPriority(ids)
            refresh()
        } catch {
            messages["priority"] = error.localizedDescription
        }
    }

    func selectOwnCopy(url: URL, id: String) {
        do {
            try manager.setOwnCopy(path: url.path, for: id)
            messages[id] = nil
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func clearOwnCopy(id: String) {
        do {
            try manager.clearOwnCopy(for: id)
            messages[id] = nil
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func requestInstall(id: String) -> Bool {
        let policy = manager.installPolicy()
        installPolicy = policy
        if policy.installsDisabled {
            messages[id] = policy.reason ?? "Engine installs are disabled by policy."
            return false
        }
        guard let descriptor = manager.descriptor(id: id), descriptor.isManagedInstallable else {
            messages[id] = "\(manager.descriptor(id: id)?.name ?? id) is not installed by Aster. Use Homebrew or choose your own copy."
            return false
        }
        pendingLicenceEngineID = id
        return true
    }

    func cancelPendingInstall() {
        pendingLicenceEngineID = nil
    }

    func confirmInstall(id: String) {
        pendingLicenceEngineID = nil
        let policy = manager.installPolicy()
        installPolicy = policy
        guard !policy.installsDisabled else {
            messages[id] = policy.reason ?? "Engine installs are disabled by policy."
            return
        }
        messages[id] = nil
        installProgress[id] = ConversionEngineInstallProgress(phase: .downloading, fraction: 0, message: "Starting install…")
        let manager = self.manager
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<URL, Error>
            do {
                let url = try manager.install(engineID: id) { progress in
                    Task { @MainActor [weak self] in
                        self?.installProgress[id] = progress
                    }
                }
                result = .success(url)
            } catch {
                result = .failure(error)
            }
            Task { @MainActor [weak self] in
                self?.finishInstall(result, id: id)
            }
        }
    }

    func cancelInstall(id: String) {
        manager.cancelInstall(id: id)
        messages[id] = "Cancelling install…"
    }

    func installOffline(url: URL, id: String) {
        let policy = manager.installPolicy()
        installPolicy = policy
        guard !policy.installsDisabled else {
            messages[id] = policy.reason ?? "Engine installs are disabled by policy."
            return
        }
        messages[id] = nil
        installProgress[id] = ConversionEngineInstallProgress(phase: .verifying, fraction: 0, message: "Checking downloaded files…")
        let manager = self.manager
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<URL, Error>
            do {
                let output = try manager.installOffline(engineID: id, from: url) { progress in
                    Task { @MainActor [weak self] in
                        self?.installProgress[id] = progress
                    }
                }
                result = .success(output)
            } catch {
                result = .failure(error)
            }
            Task { @MainActor [weak self] in
                self?.finishInstall(result, id: id)
            }
        }
    }

    private func finishInstall(_ result: Result<URL, Error>, id: String) {
        switch result {
        case .success(let url):
            messages[id] = "Installed at \(url.path)."
            installProgress[id] = ConversionEngineInstallProgress(phase: .completed, fraction: 1, message: "Installed.")
        case .failure(let error):
            messages[id] = error.localizedDescription
        }
        refresh()
    }

    func remove(id: String) {
        do {
            let removed = try manager.remove(engineID: id)
            messages[id] = removed ? "Managed copy removed." : "No managed copy to remove."
            installProgress[id] = nil
            refresh()
        } catch {
            messages[id] = error.localizedDescription
        }
    }

    func copyHomebrewCommand(for id: String) {
        guard let descriptor = manager.descriptor(id: id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(descriptor.brewCommand, forType: .string)
        messages[id] = "Copied \(descriptor.brewCommand). Aster never runs Homebrew for you."
    }

    /// AI engines are only labelled here; they are managed by AI features.
    var aiManagedLabel: String { "Managed by AI features" }

    var aiEngineNames: [String] {
        ConversionEngineManifest.aiDescriptors.map(\.name)
    }

    var aiSummaryLine: String {
        "\(aiEngineNames.joined(separator: ", ")): \(aiManagedLabel)."
    }
}

/// Settings section with one status card per optional engine, a priority
/// order the user can change, own-copy pickers, managed install controls,
/// Homebrew guidance and the managed policy state.
struct ConversionEngineSettingsSection: View {
    @ObservedObject var filee: FileePreferences
    @ObservedObject var engines: ConversionEnginePreferences

    var body: some View {
        Section("Engines") {
            if !filee.isKeyOn("engines.optional") {
                Text("Optional engines are off. Aster does not detect, download or install them, and engine-backed routes stay hidden until you turn this switch on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if engines.installPolicy.installsDisabled {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(Color.orange)
                        Text(engines.installPolicy.summary)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("conversion.engines.policy")
                }
                Text("Priority: \(engines.priority.joined(separator: " › ")). Use Up and Down to change the order.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(engines.statuses.indices), id: \.self) { index in
                    let status = engines.statuses[index]
                    EngineStatusCardView(
                        engines: engines,
                        status: status,
                        canMoveUp: index > 0,
                        canMoveDown: index < engines.statuses.count - 1
                    )
                }
            }
        }
        Section("AI engines") {
            Text(engines.aiSummaryLine)
                .font(.system(size: 13))
                .accessibilityIdentifier("conversion.engines.ai")
            Text("AI engines are not installed here. They are managed by AI features and appear only when those features are on.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { engines.refresh() }
    }
}

private struct EngineStatusCardView: View {
    @ObservedObject var engines: ConversionEnginePreferences
    let status: ConversionEngineStatus
    let canMoveUp: Bool
    let canMoveDown: Bool

    private var descriptor: ConversionEngineDescriptor { status.descriptor }
    private var isInstalling: Bool {
        guard let progress = engines.installProgress[status.id] else { return false }
        return !progress.isFinished
    }
    private var progress: ConversionEngineInstallProgress? { engines.installProgress[status.id] }
    private var installsBlocked: Bool { engines.installPolicy.installsDisabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(descriptor.name)
                    .font(.system(size: 13, weight: .semibold))
                Text(engines.rowStateText(for: status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Up") { engines.moveUp(id: status.id) }
                    .controlSize(.small)
                    .disabled(!canMoveUp || isInstalling)
                    .accessibilityLabel("Move \(descriptor.name) up")
                Button("Down") { engines.moveDown(id: status.id) }
                    .controlSize(.small)
                    .disabled(!canMoveDown || isInstalling)
                    .accessibilityLabel("Move \(descriptor.name) down")
                Toggle("Enabled", isOn: Binding(
                    get: { status.enabled },
                    set: { engines.setEnabled($0, id: status.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isInstalling)
                .accessibilityLabel("\(descriptor.name) enabled")
            }
            Text(descriptor.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(descriptor.enabledRoutes)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let path = status.path {
                Text(path)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    if let version = status.version {
                        Text("Version \(version)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("Source: \(status.sourceTitle)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if status.source == .system || status.source == .homebrew || status.source == .path {
                        Text("Aster did not install this")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if status.state == .missing || status.hasOwnCopy || status.hasManagedCopy {
                Text(missingOrManagedText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let progress {
                VStack(alignment: .leading, spacing: 2) {
                    if !progress.isFinished {
                        ProgressView(value: max(0, min(1, progress.fraction)))
                    }
                    Text(progress.message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("conversion.engine.progress.\(status.id)")
            }
            if descriptor.distribution == .detectOnly || status.state == .missing {
                HStack(spacing: 6) {
                    Text(engines.homebrewGuidance(for: status))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Copy") { engines.copyHomebrewCommand(for: status.id) }
                        .controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                if isInstalling {
                    Button("Cancel") { engines.cancelInstall(id: status.id) }
                        .controlSize(.small)
                } else {
                    if descriptor.isManagedInstallable {
                        Button(engines.installButtonTitle(for: status)) {
                            _ = engines.requestInstall(id: status.id)
                        }
                        .controlSize(.small)
                        .disabled(installsBlocked)
                        .accessibilityIdentifier("conversion.engine.install.\(status.id)")
                        Button("Install from Files…") { chooseOfflineFile() }
                            .controlSize(.small)
                            .disabled(installsBlocked)
                        Button("Install from Folder…") { chooseOfflineFolder() }
                            .controlSize(.small)
                            .disabled(installsBlocked)
                    }
                    Button(status.hasOwnCopy ? "Change my copy…" : "Use my copy…") { chooseOwnCopy() }
                        .controlSize(.small)
                    if status.hasOwnCopy {
                        Button("Stop using my copy") { engines.clearOwnCopy(id: status.id) }
                            .controlSize(.small)
                    }
                    if status.hasManagedCopy {
                        Button("Remove") { engines.remove(id: status.id) }
                            .controlSize(.small)
                            .foregroundStyle(Color.red)
                    }
                    Button("Check Again") { engines.refresh() }
                        .controlSize(.small)
                }
            }
            if let message = engines.message(for: status.id) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("conversion.engine.\(status.id)")
        .alert(
            "Install \(descriptor.name)?",
            isPresented: Binding(
                get: { engines.pendingLicenceEngineID == status.id },
                set: { if !$0 { engines.cancelPendingInstall() } }
            )
        ) {
            Button("Cancel", role: .cancel) { engines.cancelPendingInstall() }
            Button("Install") { engines.confirmInstall(id: status.id) }
        } message: {
            Text(engines.licenceSummary(for: status.id))
        }
    }

    private var stateColor: Color {
        if isInstalling { return .accentColor }
        if status.state == .ready { return .green }
        if status.state == .disabled { return .secondary }
        return .orange
    }

    private var missingOrManagedText: String {
        if status.hasOwnCopy { return "Using your chosen copy. Aster never changes or removes it." }
        if status.hasManagedCopy { return "Managed copy in Aster Application Support. Remove deletes only this Aster-installed copy." }
        return status.missingMessage
    }

    private func chooseOwnCopy() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose your \(descriptor.name) binary, app or folder. Aster only reads it."
        panel.prompt = "Use This Copy"
        if panel.runModal() == .OK, let url = panel.url {
            engines.selectOwnCopy(url: url, id: status.id)
        }
    }

    private func chooseOfflineFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the downloaded \(descriptor.name) package. Aster checks its name, size and SHA-256 before installing."
        panel.prompt = "Install from File"
        if panel.runModal() == .OK, let url = panel.url {
            engines.installOffline(url: url, id: status.id)
        }
    }

    private func chooseOfflineFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the downloaded \(descriptor.name) folder or app. Aster checks it before installing."
        panel.prompt = "Install from Folder"
        if panel.runModal() == .OK, let url = panel.url {
            engines.installOffline(url: url, id: status.id)
        }
    }
}
