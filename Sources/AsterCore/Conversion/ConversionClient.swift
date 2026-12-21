import Foundation

/// The transport `ConversionQueue` uses to talk to a helper process. Tests
/// inject a fake transport; the app uses `ConversionClient`.
public protocol ConversionHelperTransport: AnyObject {
    var onEvent: ((ConversionHelperEvent) -> Void)? { get set }
    var onTermination: ((String?) -> Void)? { get set }
    func send(_ request: ConversionHelperRequest) throws
    func cancel(id: String)
    func stop()
}

/// Starts the bundled AsterConvert helper and exchanges JSON lines with it.
/// One helper process serves all jobs; requests and events are matched by id.
public final class ConversionClient: ConversionHelperTransport, @unchecked Sendable {
    public enum ClientError: Error, LocalizedError {
        case helperNotFound
        case startFailed(String)
        case notRunning
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .helperNotFound:
                return "The conversion helper is missing from the app."
            case .startFailed(let reason):
                return "The conversion helper could not start. \(reason)"
            case .notRunning:
                return "The conversion helper is not running."
            case .writeFailed(let reason):
                return "The conversion helper did not accept the job. \(reason)"
            }
        }
    }

    public let helperURL: URL?
    public var onEvent: ((ConversionHelperEvent) -> Void)?
    public var onTermination: ((String?) -> Void)?

    private let lock = NSRecursiveLock()
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var lineBuffer = JSONLineBuffer()
    private var isStopping = false
    private var reportedTermination = false

    public init(helperURL: URL? = nil) {
        self.helperURL = helperURL ?? Self.locateHelper()
    }

    deinit {
        stop()
    }

    /// Finds the helper inside the app bundle, next to the executable, or at
    /// the path given by ASTER_CONVERT_HELPER.
    public static func locateHelper() -> URL? {
        let fileManager = FileManager.default
        if let override = ProcessInfo.processInfo.environment["ASTER_CONVERT_HELPER"],
           !override.isEmpty,
           fileManager.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        if let executable = Bundle.main.executableURL {
            let directory = executable.deletingLastPathComponent()
            let candidates = [
                executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Helpers/AsterConvert"),
                directory.appendingPathComponent("AsterConvert")
            ]
            for candidate in candidates where fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/AsterConvert")
        if fileManager.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        return nil
    }

    public func send(_ request: ConversionHelperRequest) throws {
        lock.lock()
        defer { lock.unlock() }
        try startIfNeededLocked()
        guard let stdinHandle else { throw ClientError.notRunning }
        var data = try JSONEncoder().encode(request)
        data.append(0x0A)
        do {
            try stdinHandle.write(contentsOf: data)
        } catch {
            throw ClientError.writeFailed(error.localizedDescription)
        }
    }

    public func cancel(id: String) {
        let request = ConversionHelperRequest(type: .cancel, id: id)
        try? send(request)
    }

    public func stop() {
        lock.lock()
        isStopping = true
        let runningProcess = process
        let stdin = stdinHandle
        let stdout = stdoutHandle
        let stderr = stderrHandle
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        lineBuffer = JSONLineBuffer()
        lock.unlock()

        stdout?.readabilityHandler = nil
        stderr?.readabilityHandler = nil
        try? stdin?.close()
        if let runningProcess, runningProcess.isRunning {
            runningProcess.terminate()
        }
    }

    // MARK: Private

    private func startIfNeededLocked() throws {
        if let process, process.isRunning { return }
        guard let helperURL, FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            throw ClientError.helperNotFound
        }
        cleanUpLocked()

        let newProcess = Process()
        newProcess.executableURL = helperURL
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        newProcess.standardInput = inputPipe
        newProcess.standardOutput = outputPipe
        newProcess.standardError = errorPipe
        newProcess.terminationHandler = { [weak self] finished in
            self?.handleTermination(exitCode: finished.terminationStatus)
        }

        isStopping = false
        reportedTermination = false
        lineBuffer = JSONLineBuffer()

        do {
            try newProcess.run()
        } catch {
            throw ClientError.startFailed(error.localizedDescription)
        }

        process = newProcess
        stdinHandle = inputPipe.fileHandleForWriting
        stdoutHandle = outputPipe.fileHandleForReading
        stderrHandle = errorPipe.fileHandleForReading

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                self?.handleStandardOutputClosed(handle)
            } else {
                self?.handleStandardOutput(data)
            }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            // Drain stderr so the helper can never block on a full pipe.
            _ = handle.availableData
        }
    }

    private func cleanUpLocked() {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        if let process, process.isRunning {
            process.terminationHandler = nil
            process.terminate()
        }
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
    }

    private func handleStandardOutput(_ data: Data) {
        lock.lock()
        let lines = lineBuffer.append(data)
        lock.unlock()
        let decoder = JSONDecoder()
        for line in lines {
            guard let event = try? decoder.decode(ConversionHelperEvent.self, from: line) else { continue }
            onEvent?(event)
        }
    }

    private func handleStandardOutputClosed(_ handle: FileHandle) {
        handle.readabilityHandler = nil
    }

    private func handleTermination(exitCode: Int32) {
        lock.lock()
        let shouldReport = !isStopping && !reportedTermination
        if shouldReport {
            reportedTermination = true
        }
        let hadProcess = process != nil
        cleanupAfterUnexpectedExitLocked()
        let handler = onTermination
        lock.unlock()
        if shouldReport && hadProcess {
            handler?("The conversion helper stopped unexpectedly (exit \(exitCode)).")
        }
    }

    private func cleanupAfterUnexpectedExitLocked() {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        try? stdinHandle?.close()
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        lineBuffer = JSONLineBuffer()
    }
}
