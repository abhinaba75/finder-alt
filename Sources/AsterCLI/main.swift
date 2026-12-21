import Foundation
import AsterCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

nonisolated(unsafe) var asterCLISignalReceived: Int32 = 0

private func writeStandardOutput(_ text: String) {
    if let data = text.data(using: .utf8) {
        FileHandle.standardOutput.write(data)
    }
}

private func writeStandardError(_ text: String) {
    if let data = text.data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

signal(SIGINT, { _ in
    asterCLISignalReceived = 1
})

let environment = ProcessInfo.processInfo.environment
let currentDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let executablePath = CommandLine.arguments.first ?? "aster"
let installation = CLIInstallation.resolve(
    executablePath: executablePath,
    environment: environment,
    currentDirectory: currentDirectory
)

// Read the same settings domain as the app. Tests and the audit can point
// ASTER_CLI_DEFAULTS_SUITE at an isolated suite.
let suiteName = environment["ASTER_CLI_DEFAULTS_SUITE"]?.trimmingCharacters(in: .whitespacesAndNewlines)
let defaults: UserDefaults
if let suiteName, !suiteName.isEmpty, suiteName != "standard" {
    defaults = UserDefaults(suiteName: suiteName) ?? .standard
} else if suiteName == "standard" {
    defaults = .standard
} else {
    defaults = UserDefaults(suiteName: "app.aster.files") ?? .standard
}

let control = CLIRunControl(externalCheck: { asterCLISignalReceived != 0 })
let cliEnvironment = CLIEnvironment(
    defaults: defaults,
    output: writeStandardOutput,
    errorOutput: writeStandardError,
    environment: environment,
    installation: installation,
    currentDirectory: currentDirectory
)
let exitCode = ConversionCLI.run(arguments: CommandLine.arguments, environment: cliEnvironment, control: control)
exit(exitCode)
