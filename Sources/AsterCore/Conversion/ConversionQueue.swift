import Foundation

/// Extra options for one queued job: explicit output path, quality, a joined
/// source list and what to do with the original after success.
public struct ConversionEnqueueOptions {
    public var outputURL: URL?
    public var overwrite: Bool
    public var quality: Double?
    public var maxHeight: Int?
    public var mergeSources: [URL]
    public var mergeOrder: ConversionMergeOrder?
    /// Called after success for single-file jobs. A throw keeps both files
    /// and records a notice on the job.
    public var trashOriginal: ((URL) throws -> Void)?

    public init(
        outputURL: URL? = nil,
        overwrite: Bool = false,
        quality: Double? = nil,
        maxHeight: Int? = nil,
        mergeSources: [URL] = [],
        mergeOrder: ConversionMergeOrder? = nil,
        trashOriginal: ((URL) throws -> Void)? = nil
    ) {
        self.outputURL = outputURL
        self.overwrite = overwrite
        self.quality = quality
        self.maxHeight = maxHeight
        self.mergeSources = mergeSources
        self.mergeOrder = mergeOrder
        self.trashOriginal = trashOriginal
    }
}

/// Runs conversion jobs through a helper transport with a concurrency limit.
/// Jobs start in the order they were added. Progress, completion and errors
/// are reported per job. Callbacks may arrive on a background thread.
public final class ConversionQueue {
    private let lock = NSRecursiveLock()
    private let transport: ConversionHelperTransport
    private let maxConcurrentJobs: Int
    private var storage: [ConversionJob] = []
    private var pendingIDs: [String] = []
    private var runningIDs: Set<String> = []
    private var jobOptions: [String: ConversionEnqueueOptions] = [:]

    /// Called whenever a job is added, starts, reports progress or finishes.
    public var onChange: (([ConversionJob]) -> Void)?
    /// Called once when a job ends as succeeded, failed or cancelled.
    public var onJobFinished: ((ConversionJob) -> Void)?

    public init(transport: ConversionHelperTransport, maxConcurrentJobs: Int = 2) {
        self.transport = transport
        self.maxConcurrentJobs = max(1, maxConcurrentJobs)
        transport.onEvent = { [weak self] event in
            self?.handle(event)
        }
        transport.onTermination = { [weak self] reason in
            self?.handleTermination(reason: reason)
        }
    }

    /// Snapshot of all jobs in the order they were added.
    public var jobs: [ConversionJob] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    /// Adds one plain conversion job next to its source.
    @discardableResult
    public func enqueue(source: URL, target: FileFormat) -> ConversionJob {
        if let job = enqueue(sources: [source], target: target, options: ConversionEnqueueOptions()) {
            return job
        }
        fatalError("Could not enqueue a conversion job")
    }

    /// Adds one job. When `options.mergeSources` has several files the job
    /// joins them into one output; `sources` is used for plain jobs.
    @discardableResult
    public func enqueue(
        sources: [URL],
        target: FileFormat,
        options: ConversionEnqueueOptions = ConversionEnqueueOptions()
    ) -> ConversionJob? {
        let merged = options.mergeSources.count > 1 ? options.mergeSources : []
        let allSources = merged.isEmpty ? sources : merged
        guard let first = allSources.first else { return nil }
        let extensionName = ConversionSupport.outputExtension(forFormatID: target.id)
            ?? target.extensions.first
            ?? "out"
        let id = UUID().uuidString

        lock.lock()
        let reserved = Set(storage.map { $0.outputURL.standardizedFileURL.path })
        let output: URL
        if let explicit = options.outputURL {
            output = explicit
        } else {
            output = ConversionOutputNaming.outputURL(
                for: first,
                targetExtension: extensionName,
                reserved: reserved,
                fileExists: options.overwrite ? { path in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
                } : { FileManager.default.fileExists(atPath: $0) }
            )
        }
        let job = ConversionJob(
            id: id,
            sourceURL: first,
            targetFormatID: target.id,
            targetName: target.name,
            outputURL: output,
            batchSources: merged,
            batchOrder: merged.isEmpty ? nil : options.mergeOrder
        )
        storage.append(job)
        pendingIDs.append(id)
        jobOptions[id] = options
        let snapshot = storage
        let handler = onChange
        lock.unlock()

        handler?(snapshot)
        startPendingJobs()
        return job
    }

    /// Cancels a queued or running job. A queued job stops at once. A running
    /// job asks the helper to stop and ends when the helper answers.
    public func cancel(id: String) {
        lock.lock()
        guard let index = storage.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        var finished: ConversionJob?
        var askTransport = false
        var changed = false
        switch storage[index].state {
        case .queued:
            pendingIDs.removeAll { $0 == id }
            storage[index].state = .cancelled
            storage[index].isCancelling = false
            jobOptions[id] = nil
            finished = storage[index]
            changed = true
        case .running:
            if !storage[index].isCancelling {
                storage[index].isCancelling = true
                askTransport = true
                changed = true
            }
        case .succeeded, .failed, .cancelled:
            break
        }
        let snapshot = storage
        let changeHandler = onChange
        let finishHandler = onJobFinished
        lock.unlock()

        if askTransport {
            transport.cancel(id: id)
        }
        if changed {
            changeHandler?(snapshot)
        }
        if let finished {
            finishHandler?(finished)
        }
    }

    /// Cancels every queued or running job.
    public func cancelAll() {
        let ids = jobs.filter { $0.state.isActive && !$0.isCancelling }.map(\.id)
        for id in ids {
            cancel(id: id)
        }
    }

    /// Removes finished jobs from the list. History keeps its entries.
    public func clearFinished() {
        lock.lock()
        let before = storage.count
        let finishedIDs = storage.filter { !$0.state.isActive }.map(\.id)
        storage.removeAll { !$0.state.isActive }
        for id in finishedIDs {
            jobOptions[id] = nil
        }
        let changed = storage.count != before
        let snapshot = storage
        let handler = onChange
        lock.unlock()
        if changed {
            handler?(snapshot)
        }
    }

    /// Stops the helper and forgets queued jobs. Active jobs end as failed.
    public func shutdown(reason: String = "Conversion was stopped.") {
        lock.lock()
        let queued = pendingIDs
        pendingIDs.removeAll()
        var finished: [ConversionJob] = []
        for id in queued {
            guard let index = storage.firstIndex(where: { $0.id == id }) else { continue }
            storage[index].state = .failed
            storage[index].error = reason
            storage[index].errorCode = ConversionErrorCode.cancelled.rawValue
            jobOptions[id] = nil
            finished.append(storage[index])
        }
        let snapshot = storage
        let changeHandler = onChange
        let finishHandler = onJobFinished
        lock.unlock()

        transport.stop()
        changeHandler?(snapshot)
        for job in finished {
            finishHandler?(job)
        }
    }

    // MARK: Private

    private func startPendingJobs() {
        lock.lock()
        var jobsToStart: [(ConversionJob, ConversionHelperRequest)] = []
        while runningIDs.count < maxConcurrentJobs, !pendingIDs.isEmpty {
            let id = pendingIDs.removeFirst()
            guard let index = storage.firstIndex(where: { $0.id == id }),
                  storage[index].state == .queued else { continue }
            storage[index].state = .running
            storage[index].fraction = 0
            storage[index].error = nil
            storage[index].errorCode = nil
            storage[index].notice = nil
            runningIDs.insert(id)
            let job = storage[index]
            let options = jobOptions[id]
            let request: ConversionHelperRequest
            if let merge = options?.mergeSources, merge.count > 1 {
                request = ConversionHelperRequest(
                    type: .merge,
                    id: job.id,
                    sources: merge.map(\.path),
                    target: job.targetFormatID,
                    output: job.outputURL.path,
                    quality: options?.quality,
                    maxHeight: options?.maxHeight
                )
            } else {
                request = ConversionHelperRequest(
                    type: .convert,
                    id: job.id,
                    source: job.sourceURL.path,
                    target: job.targetFormatID,
                    output: job.outputURL.path,
                    quality: options?.quality,
                    maxHeight: options?.maxHeight
                )
            }
            jobsToStart.append((job, request))
        }
        let snapshot = storage
        let changeHandler = onChange
        lock.unlock()

        guard !jobsToStart.isEmpty else { return }
        changeHandler?(snapshot)
        for (job, request) in jobsToStart {
            do {
                try transport.send(request)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                finishJob(id: job.id, state: .failed, error: message, errorCode: ConversionErrorCode.helper.rawValue)
            }
        }
    }

    private func handle(_ event: ConversionHelperEvent) {
        lock.lock()
        guard let index = storage.firstIndex(where: { $0.id == event.id }) else {
            lock.unlock()
            return
        }
        switch event.type {
        case ConversionHelperEvent.Kind.progress.rawValue:
            guard storage[index].state == .running else {
                lock.unlock()
                return
            }
            let fraction = min(1, max(0, event.fraction ?? 0))
            storage[index].fraction = fraction
            let snapshot = storage
            let changeHandler = onChange
            lock.unlock()
            changeHandler?(snapshot)
        case ConversionHelperEvent.Kind.result.rawValue:
            guard storage[index].state == .running || storage[index].state == .queued else {
                lock.unlock()
                return
            }
            var state: ConversionJobState = .failed
            var error: String?
            var errorCode: String?
            switch event.status {
            case ConversionHelperEvent.Status.succeeded.rawValue:
                state = .succeeded
                if let output = event.output, !output.isEmpty {
                    storage[index].outputURL = URL(fileURLWithPath: output)
                }
            case ConversionHelperEvent.Status.cancelled.rawValue:
                state = .cancelled
            default:
                state = .failed
                error = event.error ?? "Conversion failed."
                errorCode = event.code ?? ConversionErrorCode.invalid.rawValue
            }
            runningIDs.remove(event.id)
            pendingIDs.removeAll { $0 == event.id }
            storage[index].state = state
            storage[index].isCancelling = false
            storage[index].error = error
            storage[index].errorCode = errorCode
            let options = jobOptions[event.id]
            jobOptions[event.id] = nil
            if state == .succeeded {
                storage[index].fraction = 1
                if let trash = options?.trashOriginal, (options?.mergeSources.count ?? 0) <= 1 {
                    if ConversionPathIdentity.key(for: storage[index].sourceURL) == ConversionPathIdentity.key(for: storage[index].outputURL) {
                        storage[index].notice = "Conversion finished, but the original was kept because the output is the same file."
                    } else {
                        do {
                            try trash(storage[index].sourceURL)
                        } catch {
                            storage[index].notice = "Conversion finished, but the original could not be moved to Trash. Both files are kept."
                        }
                    }
                }
            }
            let finished = storage[index]
            let snapshot = storage
            let changeHandler = onChange
            let finishHandler = onJobFinished
            lock.unlock()

            changeHandler?(snapshot)
            finishHandler?(finished)
            startPendingJobs()
        default:
            lock.unlock()
        }
    }

    private func finishJob(id: String, state: ConversionJobState, error: String?, errorCode: String?) {
        lock.lock()
        guard let index = storage.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        runningIDs.remove(id)
        pendingIDs.removeAll { $0 == id }
        jobOptions[id] = nil
        storage[index].state = state
        storage[index].isCancelling = false
        storage[index].error = error
        storage[index].errorCode = errorCode
        let finished = storage[index]
        let snapshot = storage
        let changeHandler = onChange
        let finishHandler = onJobFinished
        lock.unlock()

        changeHandler?(snapshot)
        finishHandler?(finished)
        startPendingJobs()
    }

    private func handleTermination(reason: String?) {
        let message = reason ?? "The conversion helper stopped unexpectedly."
        lock.lock()
        let activeIDs = Array(runningIDs)
        runningIDs.removeAll()
        var failed: [ConversionJob] = []
        for id in activeIDs {
            guard let index = storage.firstIndex(where: { $0.id == id }) else { continue }
            storage[index].state = .failed
            storage[index].isCancelling = false
            storage[index].error = message
            storage[index].errorCode = ConversionErrorCode.helper.rawValue
            jobOptions[id] = nil
            failed.append(storage[index])
        }
        let snapshot = storage
        let changeHandler = onChange
        let finishHandler = onJobFinished
        lock.unlock()

        guard !failed.isEmpty else { return }
        changeHandler?(snapshot)
        for job in failed {
            finishHandler?(job)
        }
        startPendingJobs()
    }
}
