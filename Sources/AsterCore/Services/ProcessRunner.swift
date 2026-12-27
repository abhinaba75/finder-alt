import Foundation

/// Runs a command-line tool and captures its combined standard output and
/// standard error.
///
/// The pipe is drained while the child runs. Waiting for exit before reading
/// deadlocks as soon as the child writes more than the pipe buffer (about
/// 64 KB), which zip and ditto can do when they report many warnings.
public enum ProcessRunner {
    public struct Output: Sendable {
        public let terminationStatus: Int32
        public let data: Data

        public init(terminationStatus: Int32, data: Data) {
            self.terminationStatus = terminationStatus
            self.data = data
        }
    }

    public static func run(
        executable: URL,
        arguments: [String],
        currentDirectory: URL? = nil
    ) throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Output(terminationStatus: process.terminationStatus, data: data)
    }
}
