import Foundation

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

    /// Adds one job and starts it when a slot is free.
    @discardableResult
    public func enqueue(source: URL, target: FileFormat) -> ConversionJob {
        let extensionName = ConversionSupport.outputExtension(forFormatID: target.id)
            ?? target.extensions.first
            ?? "out"
        let id = UUID().uuidString

        lock.lock()
        let reserved = Set(storage.map { $0.outputURL.standardizedFileURL.path })
        let output = ConversionOutputNaming.outputURL(for: source, targetExtension: extensionName, reserved: reserved)
        let job = ConversionJob(
            id: id,
            sourceURL: source,
            targetFormatID: target.id,
            targetName: target.name,
            outputURL: output
        )
        storage.append(job)
        pendingIDs.append(id)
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
        storage.removeAll { !$0.state.isActive }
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
        var jobsToStart: [ConversionJob] = []
        while runningIDs.count < maxConcurrentJobs, !pendingIDs.isEmpty {
            let id = pendingIDs.removeFirst()
            guard let index = storage.firstIndex(where: { $0.id == id }),
                  storage[index].state == .queued else { continue }
            storage[index].state = .running
            storage[index].fraction = 0
            storage[index].error = nil
            storage[index].errorCode = nil
            runningIDs.insert(id)
            jobsToStart.append(storage[index])
        }
        let snapshot = storage
        let changeHandler = onChange
        lock.unlock()

        guard !jobsToStart.isEmpty else { return }
        changeHandler?(snapshot)
        for job in jobsToStart {
            let request = ConversionHelperRequest(
                type: .convert,
                id: job.id,
                source: job.sourceURL.path,
                target: job.targetFormatID,
                output: job.outputURL.path
            )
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
            if state == .succeeded {
                storage[index].fraction = 1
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
