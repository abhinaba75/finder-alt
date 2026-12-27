import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Runs a child process with stdout and stderr redirected to temporary files
/// so a chatty child can never block on a full pipe. Polls cancellation and an
/// optional timeout, terminating the process when either fires.
public enum SubprocessRunner {
    public struct Result: Sendable {
        public let status: Int32
        public let stdout: Data
        public let stderr: Data
        public let cancelled: Bool
        public let timedOut: Bool
    }

    public enum Failure: Error, LocalizedError, Sendable {
        case launchFailed(String)
        case outputUnavailable(String)

        public var errorDescription: String? {
            switch self {
            case .launchFailed(let message): return message
            case .outputUnavailable(let message): return message
            }
        }
    }

    public static func run(
        executable: URL,
        arguments: [String],
        currentDirectory: URL? = nil,
        environment: [String: String]? = nil,
        stdoutFile: FileHandle? = nil,
        timeout: TimeInterval? = nil,
        isCancelled: () -> Bool = { false },
        pollInterval: TimeInterval = 0.03
    ) throws -> Result {
        let fileManager = FileManager.default
        let token = UUID().uuidString
        let tempDirectory = fileManager.temporaryDirectory
        let outURL = tempDirectory.appendingPathComponent("aster-subprocess-\(token).out")
        let errURL = tempDirectory.appendingPathComponent("aster-subprocess-\(token).err")
        var createdOut = false
        var createdErr = false
        var outHandle: FileHandle?
        var errHandle: FileHandle?
        defer {
            try? outHandle?.close()
            try? errHandle?.close()
            if createdOut { try? fileManager.removeItem(at: outURL) }
            if createdErr { try? fileManager.removeItem(at: errURL) }
        }

        let standardOutput: Any
        if let stdoutFile {
            standardOutput = stdoutFile
        } else {
            guard fileManager.createFile(atPath: outURL.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: outURL) else {
                throw Failure.outputUnavailable("The process output could not be captured.")
            }
            createdOut = true
            outHandle = handle
            standardOutput = handle
        }
        guard fileManager.createFile(atPath: errURL.path, contents: nil),
              let errorHandle = try? FileHandle(forWritingTo: errURL) else {
            throw Failure.outputUnavailable("The process output could not be captured.")
        }
        createdErr = true
        errHandle = errorHandle

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = errorHandle
        do {
            try process.run()
        } catch {
            throw Failure.launchFailed(error.localizedDescription)
        }

        let deadline = timeout.map { Date().addingTimeInterval($0) }
        var cancelled = false
        var timedOut = false
        while process.isRunning {
            if isCancelled() {
                cancelled = true
                terminate(process)
                break
            }
            if let deadline, Date() >= deadline {
                timedOut = true
                terminate(process)
                break
            }
            Thread.sleep(forTimeInterval: pollInterval)
        }
        process.waitUntilExit()
        let stdout: Data
        if outHandle == nil {
            stdout = Data()
        } else {
            do {
                stdout = try Data(contentsOf: outURL)
            } catch {
                throw Failure.outputUnavailable(error.localizedDescription)
            }
        }
        let stderr: Data
        do {
            stderr = try Data(contentsOf: errURL)
        } catch {
            throw Failure.outputUnavailable(error.localizedDescription)
        }
        return Result(
            status: process.terminationStatus,
            stdout: stdout,
            stderr: stderr,
            cancelled: cancelled,
            timedOut: timedOut
        )
    }

    private static func terminate(_ process: Process) {
        process.terminate()
        let grace = Date().addingTimeInterval(2)
        while process.isRunning && Date() < grace {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }
}
