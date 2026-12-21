import Foundation

/// Exit codes used by the `aster` command. They match Filee's CLI contract.
public enum CLIExitCode: Int32, Sendable {
    case success = 0
    case failed = 1
    case usage = 2
    case blocked = 3
}

/// A problem with arguments, input files, or a gate. The CLI prints it and
/// exits with `exit`.
public struct CLIError: Error, Equatable, Sendable {
    public let code: String
    public let message: String
    public let exit: Int32

    public init(code: String, message: String, exit: Int32) {
        self.code = code
        self.message = message
        self.exit = exit
    }
}

/// A cancel flag shared between the signal handler and the running command.
public final class CLIRunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private let externalCheck: (() -> Bool)?

    public init(externalCheck: (() -> Bool)? = nil) {
        self.externalCheck = externalCheck
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        let local = cancelled
        lock.unlock()
        if local { return true }
        return externalCheck?() ?? false
    }
}

/// Where the `aster` binary lives after resolving symlinks. The app bundle is
/// found from the real executable path, not from the symlink location.
public struct CLIInstallation: Equatable, Sendable {
    public let realExecutableURL: URL
    public let helperURL: URL?
    public let appBundleURL: URL?
    public let resourcesURL: URL?

    public init(realExecutableURL: URL, helperURL: URL?, appBundleURL: URL?, resourcesURL: URL?) {
        self.realExecutableURL = realExecutableURL
        self.helperURL = helperURL
        self.appBundleURL = appBundleURL
        self.resourcesURL = resourcesURL
    }

    public static func resolve(
        executablePath: String,
        environment: [String: String] = [:],
        currentDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> CLIInstallation {
        let base = currentDirectory ?? URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
        let rawURL: URL
        if executablePath.hasPrefix("/") {
            rawURL = URL(fileURLWithPath: executablePath)
        } else {
            rawURL = base.appendingPathComponent(executablePath)
        }
        let realURL = rawURL.resolvingSymlinksInPath().standardizedFileURL
        let realDirectory = realURL.deletingLastPathComponent()

        // Find the enclosing .app bundle from the real path.
        let parts = realURL.pathComponents
        var appBundle: URL?
        func appPath(through index: Int) -> String {
            let pieces = parts[0...index].filter { $0 != "/" }
            return "/" + pieces.joined(separator: "/")
        }
        for index in parts.indices where parts[index].hasSuffix(".app") {
            let candidate = URL(fileURLWithPath: appPath(through: index), isDirectory: true)
            if fileManager.fileExists(atPath: candidate.path) {
                appBundle = candidate
                break
            }
        }
        if appBundle == nil, let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) {
            appBundle = URL(fileURLWithPath: appPath(through: index), isDirectory: true)
        }

        let resources = appBundle?.appendingPathComponent("Contents/Resources", isDirectory: true)

        var candidates: [URL] = []
        if let override = environment["ASTER_CONVERT_HELPER"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        // Sibling first: Contents/Helpers/aster next to Contents/Helpers/AsterConvert.
        candidates.append(realDirectory.appendingPathComponent("AsterConvert"))
        if let appBundle {
            candidates.append(appBundle.appendingPathComponent("Contents/Helpers/AsterConvert"))
            candidates.append(appBundle.appendingPathComponent("Contents/MacOS/AsterConvert"))
        }
        let helper = candidates.first { fileManager.isExecutableFile(atPath: $0.path) }

        return CLIInstallation(
            realExecutableURL: realURL,
            helperURL: helper,
            appBundleURL: appBundle,
            resourcesURL: resources
        )
    }
}

/// Inputs to one CLI run. Tests fill this with a temp defaults suite, temp
/// folders and a fake helper; the executable fills it from the environment.
public struct CLIEnvironment: @unchecked Sendable {
    public var defaults: UserDefaults
    public var output: (String) -> Void
    public var errorOutput: (String) -> Void
    public var environment: [String: String]
    public var installation: CLIInstallation
    public var helperURL: URL?
    public var engineManager: ConversionEngineManager?
    public var currentDirectory: URL
    public var watchPollInterval: TimeInterval
    public var watchSettle: TimeInterval
    public var cancelGrace: TimeInterval
    public var fileManager: FileManager

    public init(
        defaults: UserDefaults,
        output: @escaping (String) -> Void,
        errorOutput: @escaping (String) -> Void,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        installation: CLIInstallation = CLIInstallation(
            realExecutableURL: URL(fileURLWithPath: CommandLine.arguments.first ?? "aster"),
            helperURL: nil,
            appBundleURL: nil,
            resourcesURL: nil
        ),
        helperURL: URL? = nil,
        engineManager: ConversionEngineManager? = nil,
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
        watchPollInterval: TimeInterval = 0.1,
        watchSettle: TimeInterval = 0.2,
        cancelGrace: TimeInterval = 0.75,
        fileManager: FileManager = .default
    ) {
        self.defaults = defaults
        self.output = output
        self.errorOutput = errorOutput
        self.environment = environment
        self.installation = installation
        self.helperURL = helperURL
        self.engineManager = engineManager
        self.currentDirectory = currentDirectory
        self.watchPollInterval = watchPollInterval
        self.watchSettle = watchSettle
        self.cancelGrace = cancelGrace
        self.fileManager = fileManager
    }
}

/// The `aster` command-line tool. It talks to the same helper and reads the
/// same settings domain as the app, and it never bypasses app switches.
public enum ConversionCLI {
    public static let toolName = "aster"
    public static let toolVersion = "0.4.0"
    public static let protocolVersion = 1

    public static func run(
        arguments: [String],
        environment: CLIEnvironment,
        control: CLIRunControl = CLIRunControl()
    ) -> Int32 {
        let args = Array(arguments.dropFirst())
        let wantsJSON = args.contains("--json")
        let wantsQuiet = args.contains("--quiet")
        let out = CLIOutput(
            json: wantsJSON,
            quiet: wantsQuiet,
            writeOut: environment.output,
            writeErr: environment.errorOutput
        )
        do {
            let context = CLIContext(environment: environment, control: control, output: out)
            return try dispatch(args, context: context)
        } catch let error as CLIError {
            return out.fail(code: error.code, message: error.message, exit: error.exit)
        } catch {
            return out.fail(code: "cli.usage", message: error.localizedDescription, exit: CLIExitCode.usage.rawValue)
        }
    }

    // MARK: - Dispatch

    private static func dispatch(_ args: [String], context: CLIContext) throws -> Int32 {
        guard let command = args.first else {
            return try runHelp([], context: context)
        }
        let rest = Array(args.dropFirst())
        switch command {
        case "help", "--help", "-h":
            return try runHelp(rest, context: context)
        case "version", "--version", "-V":
            return runVersion(context: context)
        case "convert":
            return try runConvert(rest, context: context)
        case "watch":
            return try runWatch(rest, context: context)
        case "formats":
            return try runFormats(rest, context: context)
        case "presets":
            return try runPresets(rest, context: context)
        case "engines":
            return try runEngines(rest, context: context)
        default:
            if command.hasPrefix("-") {
                throw CLIError(code: "cli.usage", message: "Unknown option “\(command)”. Run “aster help”.", exit: CLIExitCode.usage.rawValue)
            }
            throw CLIError(code: "cli.usage", message: "Unknown command “\(command)”. Run “aster help”.", exit: CLIExitCode.usage.rawValue)
        }
    }

    // MARK: - Help and version

    private static let commandSummaries: [(name: String, summary: String)] = [
        ("convert", "Convert files or folders to a target format or with a preset."),
        ("watch", "Watch a folder and convert new files as they appear."),
        ("formats", "List the format catalogue. Filter with --category or a format id."),
        ("presets", "List presets or validate a settings file with “presets check <file>”."),
        ("engines", "Show detected engines and versions. Install offline or remove managed copies."),
        ("help", "Show this help or help for one command."),
        ("version", "Show the tool, helper and protocol versions.")
    ]

    private static func runHelp(_ args: [String], context: CLIContext) throws -> Int32 {
        let topic = args.first(where: { !$0.hasPrefix("-") })
        if let topic, !commandSummaries.contains(where: { $0.name == topic }) {
            throw CLIError(code: "cli.usage", message: "Unknown help topic “\(topic)”.", exit: CLIExitCode.usage.rawValue)
        }
        if context.out.json {
            var fields: [String: Any] = [
                "event": "help",
                "name": toolName,
                "version": toolVersion,
                "usage": "aster <command> [options]"
            ]
            if let topic {
                fields["command"] = topic
                fields["summary"] = commandSummaries.first(where: { $0.name == topic })?.summary ?? ""
            } else {
                fields["commands"] = commandSummaries.map { ["name": $0.name, "summary": $0.summary] }
            }
            context.out.emit(fields)
            return CLIExitCode.success.rawValue
        }
        if let topic {
            context.out.writeOut(helpText(for: topic))
        } else {
            context.out.writeOut(generalHelpText())
        }
        return CLIExitCode.success.rawValue
    }

    private static func generalHelpText() -> String {
        var lines = [
            "Usage: aster <command> [options]",
            "",
            "Commands:"
        ]
        for item in commandSummaries {
            lines.append("  \(item.name.padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.summary)")
        }
        lines += [
            "",
            "Global output options:",
            "  --json     Print one JSON object per line.",
            "  --quiet    Print errors only in human mode.",
            "",
            "Exit codes: 0 success, 1 conversion failed, 2 bad usage or input, 3 blocked by settings, family, AI or policy gates.",
            ""
        ]
        return lines.joined(separator: "\n")
    }

    private static func helpText(for topic: String) -> String {
        switch topic {
        case "convert":
            return """
            Usage: aster convert <paths…> (--to <format> | --preset <id>) [options]

            Options:
              -o, --output <folder>   Write outputs into this folder.
              --overwrite             Replace an existing output file.
              --skip                  Skip a file when its output name exists.
              -q, --quality <1-100>   Set image quality.
              --name-pattern <text>   Name pattern such as {name}.{ext}.
              -r, --recursive         Include files in subfolders.
              --json                  Print one JSON object per line.
              --quiet                 Print errors only.

            """
        case "watch":
            return """
            Usage: aster watch <folder> (--to <format> | --preset <id>) [options]

            Watches for new files until Ctrl-C. The same output options as convert apply.
            Use --settle <seconds> to wait before converting a new file.
            Press Ctrl-C to stop cleanly. An active conversion is cancelled and its partial output is removed.

            """
        case "formats":
            return """
            Usage: aster formats [<format>] [--category <category>] [--json]

            Lists the catalogue. A format id or extension filters to one entry.
            Categories: \(FileCategory.allCases.map(\.rawValue).joined(separator: ", ")).

            """
        case "presets":
            return """
            Usage: aster presets [list] [--json]
                   aster presets check <file> [--json]

            Lists presets or validates an Aster conversion settings file.
            presets check exits 0 when valid, 1 for problems, 2 for a missing file.

            """
        case "engines":
            return """
            Usage: aster engines [--json]
                   aster engines install <id> --from <path> [--json]
                   aster engines remove <id> [--json]

            Shows detected engines and versions. The CLI never downloads an engine
            by itself. Install uses a file or folder you already downloaded, and
            refuses when managed policy disables installs.

            """
        case "version":
            return "Usage: aster version [--json]\n"
        default:
            return "Usage: aster help [<command>]\n"
        }
    }

    private static func runVersion(context: CLIContext) -> Int32 {
        let helper = context.helperURL?.path
        if context.out.json {
            context.out.emit([
                "event": "version",
                "name": toolName,
                "version": toolVersion,
                "protocol": protocolVersion,
                "helper": jsonValue(helper),
                "appBundle": jsonValue(context.environment.installation.appBundleURL?.path)
            ])
            return CLIExitCode.success.rawValue
        }
        context.out.writeOut("\(toolName) \(toolVersion) (helper protocol \(protocolVersion))\n")
        return CLIExitCode.success.rawValue
    }

    // MARK: - Formats

    private static func runFormats(_ args: [String], context: CLIContext) throws -> Int32 {
        var categoryFilter: String?
        var formatFilter: String?
        var index = 0
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--json", "--quiet":
                break
            case "--category":
                categoryFilter = try nextValue(args, &index, option: "--category")
            case "--help", "-h":
                context.out.writeOut(helpText(for: "formats"))
                return CLIExitCode.success.rawValue
            default:
                if arg.hasPrefix("-") {
                    throw CLIError(code: "cli.usage", message: "Unknown option “\(arg)” for formats.", exit: CLIExitCode.usage.rawValue)
                }
                if formatFilter != nil {
                    throw CLIError(code: "cli.usage", message: "Give at most one format filter.", exit: CLIExitCode.usage.rawValue)
                }
                formatFilter = arg
            }
            index += 1
        }

        var category: FileCategory?
        if let categoryFilter {
            let wanted = categoryFilter.lowercased()
            category = FileCategory.allCases.first { $0.rawValue.lowercased() == wanted }
            if category == nil {
                throw CLIError(
                    code: "cli.usage",
                    message: "Unknown category “\(categoryFilter)”. Pick one of: \(FileCategory.allCases.map(\.rawValue).joined(separator: ", ")).",
                    exit: CLIExitCode.usage.rawValue
                )
            }
        }
        var formats = FileFormatCatalogue.formats
        if let category {
            formats = formats.filter { $0.category == category }
        }
        if let formatFilter {
            let format = FileFormatCatalogue.format(forID: formatFilter.lowercased())
                ?? FileFormatCatalogue.format(forExtension: formatFilter.lowercased())
            guard let format else {
                throw CLIError(code: "cli.unknown_format", message: "Unknown format “\(formatFilter)”.", exit: CLIExitCode.usage.rawValue)
            }
            formats = formats.filter { $0.id == format.id }
        }
        for format in formats {
            if context.out.json {
                context.out.emit([
                    "event": "format",
                    "id": format.id,
                    "name": format.name,
                    "category": format.category.rawValue,
                    "extensions": format.extensions
                ])
            } else {
                context.out.writeOut("\(format.id)\t\(format.name)\t\(format.category.rawValue)\t\(format.extensions.joined(separator: ","))\n")
            }
        }
        return CLIExitCode.success.rawValue
    }

    // MARK: - Presets

    private static func runPresets(_ args: [String], context: CLIContext) throws -> Int32 {
        var action = "list"
        var filePath: String?
        var index = 0
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--json", "--quiet":
                break
            case "--help", "-h":
                context.out.writeOut(helpText(for: "presets"))
                return CLIExitCode.success.rawValue
            default:
                if arg.hasPrefix("-") {
                    throw CLIError(code: "cli.usage", message: "Unknown option “\(arg)” for presets.", exit: CLIExitCode.usage.rawValue)
                }
                if action == "list" && (arg == "list" || arg == "check") {
                    action = arg
                } else if action == "check" && filePath == nil {
                    filePath = arg
                } else {
                    throw CLIError(code: "cli.usage", message: "Unexpected argument “\(arg)” for presets.", exit: CLIExitCode.usage.rawValue)
                }
            }
            index += 1
        }
        if action == "check" {
            guard let filePath else {
                throw CLIError(code: "cli.usage", message: "presets check needs a settings file path.", exit: CLIExitCode.usage.rawValue)
            }
            return try runPresetsCheck(path: filePath, context: context)
        }
        context.presets.reload()
        let presets = context.presets.presets
        for preset in presets {
            if context.out.json {
                context.out.emit([
                    "event": "preset",
                    "id": preset.id,
                    "name": preset.name,
                    "sourceFamily": preset.sourceFamily,
                    "targetFormat": preset.targetFormatID,
                    "quality": jsonValue(preset.quality),
                    "valid": preset.isValid,
                    "errors": preset.validationErrors
                ])
            } else {
                let state = preset.isValid ? "" : " (invalid: \(preset.validationErrors.joined(separator: "; ")))"
                let family = preset.sourceFamily.isEmpty ? "any" : preset.sourceFamily
                context.out.writeOut("\(preset.id)\t\(preset.name)\t\(family) -> \(preset.targetFormatID)\(state)\n")
            }
        }
        return CLIExitCode.success.rawValue
    }

    private static func runPresetsCheck(path: String, context: CLIContext) throws -> Int32 {
        let url = context.resolve(path)
        guard context.fileManager.fileExists(atPath: url.path) else {
            let message = "Settings file not found: \(url.path)"
            if context.out.json {
                context.out.emit([
                    "event": "presetsCheck",
                    "ok": false,
                    "file": url.path,
                    "errors": [message]
                ])
            } else {
                context.out.writeOut("Presets check failed: \(message)\n")
            }
            return CLIExitCode.usage.rawValue
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CLIError(code: "cli.not_found", message: "Cannot read settings file: \(error.localizedDescription)", exit: CLIExitCode.usage.rawValue)
        }
        var errors: [String] = []
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let archive = try decoder.decode(ConversionSettingsArchive.self, from: data)
            try archive.validate()
        } catch let error as ConversionSettingsArchiveError {
            errors.append(error.localizedDescription)
        } catch {
            errors.append(ConversionSettingsArchiveError.malformedJSON.localizedDescription)
        }
        let ok = errors.isEmpty
        if context.out.json {
            context.out.emit([
                "event": "presetsCheck",
                "ok": ok,
                "file": url.path,
                "errors": errors
            ])
        } else if ok {
            context.out.writeOut("Settings file is valid: \(url.path)\n")
        } else {
            context.out.writeOut("Settings file has problems:\n")
            for error in errors {
                context.out.writeOut("  - \(error)\n")
            }
        }
        return ok ? CLIExitCode.success.rawValue : CLIExitCode.failed.rawValue
    }

    // MARK: - Engines

    private static func runEngines(_ args: [String], context: CLIContext) throws -> Int32 {
        var action = "list"
        var engineID: String?
        var fromPaths: [String] = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--json", "--quiet":
                break
            case "--help", "-h":
                context.out.writeOut(helpText(for: "engines"))
                return CLIExitCode.success.rawValue
            case "--from":
                fromPaths.append(try nextValue(args, &index, option: "--from"))
            default:
                if arg.hasPrefix("-") {
                    throw CLIError(code: "cli.usage", message: "Unknown option “\(arg)” for engines.", exit: CLIExitCode.usage.rawValue)
                }
                if action == "list" && (arg == "list" || arg == "install" || arg == "remove") {
                    action = arg
                } else if action != "list" && engineID == nil {
                    engineID = arg
                } else {
                    throw CLIError(code: "cli.usage", message: "Unexpected argument “\(arg)” for engines.", exit: CLIExitCode.usage.rawValue)
                }
            }
            index += 1
        }
        switch action {
        case "install":
            guard let engineID else {
                throw CLIError(code: "cli.usage", message: "engines install needs an engine id.", exit: CLIExitCode.usage.rawValue)
            }
            return try runEngineInstall(engineID: engineID, fromPaths: fromPaths, context: context)
        case "remove":
            guard let engineID else {
                throw CLIError(code: "cli.usage", message: "engines remove needs an engine id.", exit: CLIExitCode.usage.rawValue)
            }
            return try runEngineRemove(engineID: engineID, context: context)
        default:
            if engineID != nil || !fromPaths.isEmpty {
                throw CLIError(code: "cli.usage", message: "Unexpected argument for engines.", exit: CLIExitCode.usage.rawValue)
            }
            return runEngineList(context: context)
        }
    }

    private static func runEngineList(context: CLIContext) -> Int32 {
        let statuses = context.manager.statuses()
        for status in statuses {
            let descriptor = status.descriptor
            if context.out.json {
                context.out.emit([
                    "event": "engine",
                    "id": descriptor.id,
                    "name": descriptor.name,
                    "collection": "optional",
                    "state": status.state.rawValue,
                    "enabled": status.enabled,
                    "source": status.source.rawValue,
                    "path": jsonValue(status.path),
                    "version": jsonValue(status.version),
                    "brew": descriptor.brewCommand,
                    "license": descriptor.licenseName,
                    "message": status.isReady ? "" : status.missingMessage
                ])
            } else {
                let state = status.isReady ? "ready" : status.state.rawValue
                if let path = status.path {
                    let version = status.version.map { " \($0)" } ?? ""
                    context.out.writeOut("\(descriptor.name): \(state) (\(status.source.rawValue)) \(path)\(version)\n")
                } else {
                    context.out.writeOut("\(descriptor.name): \(state)\n")
                }
            }
        }
        if context.out.json {
            for descriptor in ConversionEngineManifest.aiDescriptors {
                context.out.emit([
                    "event": "engine",
                    "id": descriptor.id,
                    "name": descriptor.name,
                    "collection": "ai",
                    "state": "managedByAI",
                    "enabled": false,
                    "source": "missing",
                    "path": NSNull(),
                    "version": NSNull(),
                    "brew": descriptor.brewCommand,
                    "license": descriptor.licenseName,
                    "message": "Managed by AI features"
                ])
            }
        } else {
            let names = ConversionEngineManifest.aiDescriptors.map(\.name).joined(separator: ", ")
            context.out.writeOut("\(names): Managed by AI features.\n")
        }
        return CLIExitCode.success.rawValue
    }

    private static func runEngineInstall(engineID: String, fromPaths: [String], context: CLIContext) throws -> Int32 {
        try requireSwitch(context, key: "entry.cli", message: "The command-line tool is turned off in Aster settings (entry.cli).")
        try requireSwitch(context, key: "enabled", message: "Filee tools are turned off in Aster settings (enabled).")
        try requireSwitch(context, key: "engines.optional", message: "Optional conversion engines are turned off in Aster settings (engines.optional).")

        if let ai = ConversionEngineManifest.aiDescriptors.first(where: { $0.id == engineID }) {
            try requireSwitch(context, key: "ai.enabled", message: "AI features are turned off in Aster settings (ai.enabled).")
            throw CLIError(
                code: "engine.disabled",
                message: "\(ai.name) is managed by AI features and cannot be installed with this command.",
                exit: CLIExitCode.blocked.rawValue
            )
        }
        guard let descriptor = context.manager.descriptor(id: engineID) else {
            throw CLIError(code: "cli.unknown_engine", message: "Unknown engine “\(engineID)”.", exit: CLIExitCode.usage.rawValue)
        }
        let policy = context.manager.installPolicy()
        if policy.installsDisabled {
            throw CLIError(code: "policy.managed_off", message: policy.reason ?? "Engine installs are disabled by managed policy.", exit: CLIExitCode.blocked.rawValue)
        }
        guard descriptor.isManagedInstallable else {
            let hint = descriptor.brewCommand.isEmpty ? "Use your own copy in Settings." : "Use Homebrew: \(descriptor.brewCommand)"
            throw CLIError(
                code: "cli.usage",
                message: "\(descriptor.name) is not a managed engine. \(hint)",
                exit: CLIExitCode.usage.rawValue
            )
        }
        guard let from = fromPaths.first, !from.isEmpty else {
            throw CLIError(
                code: "cli.usage",
                message: "engines install needs --from <path> with a file or folder you already downloaded. The CLI never downloads an engine by itself.",
                exit: CLIExitCode.usage.rawValue
            )
        }
        let input = context.resolve(from)
        guard context.fileManager.fileExists(atPath: input.path) else {
            throw CLIError(code: "cli.not_found", message: "Install source not found: \(input.path)", exit: CLIExitCode.usage.rawValue)
        }
        do {
            let installed = try context.manager.installOffline(engineID: engineID, from: input) { progress in
                if context.out.json {
                    context.out.emit([
                        "event": "engineInstallProgress",
                        "id": engineID,
                        "phase": progress.phase.rawValue,
                        "fraction": progress.fraction,
                        "message": progress.message
                    ])
                } else if !context.out.quiet {
                    context.out.writeOut("\(progress.message)\n")
                }
            }
            if context.out.json {
                context.out.emit([
                    "event": "engineInstall",
                    "ok": true,
                    "id": engineID,
                    "path": installed.path
                ])
            } else {
                context.out.writeOut("Installed \(descriptor.name) at \(installed.path)\n")
            }
            return CLIExitCode.success.rawValue
        } catch let error as ConversionEngineError {
            switch error {
            case .policyDisabled:
                throw CLIError(code: "policy.managed_off", message: error.localizedDescription, exit: CLIExitCode.blocked.rawValue)
            case .unknownEngine:
                throw CLIError(code: "cli.unknown_engine", message: error.localizedDescription, exit: CLIExitCode.usage.rawValue)
            case .wrongFile, .sizeMismatch, .hashMismatch, .invalidLayout, .notManaged:
                throw CLIError(code: "cli.usage", message: error.localizedDescription, exit: CLIExitCode.usage.rawValue)
            default:
                throw CLIError(code: "conversion.failed", message: error.localizedDescription, exit: CLIExitCode.failed.rawValue)
            }
        }
    }

    private static func runEngineRemove(engineID: String, context: CLIContext) throws -> Int32 {
        try requireSwitch(context, key: "entry.cli", message: "The command-line tool is turned off in Aster settings (entry.cli).")
        try requireSwitch(context, key: "enabled", message: "Filee tools are turned off in Aster settings (enabled).")
        if let ai = ConversionEngineManifest.aiDescriptors.first(where: { $0.id == engineID }) {
            try requireSwitch(context, key: "ai.enabled", message: "AI features are turned off in Aster settings (ai.enabled).")
            throw CLIError(
                code: "engine.disabled",
                message: "\(ai.name) is managed by AI features and cannot be removed with this command.",
                exit: CLIExitCode.blocked.rawValue
            )
        }
        guard let descriptor = context.manager.descriptor(id: engineID) else {
            throw CLIError(code: "cli.unknown_engine", message: "Unknown engine “\(engineID)”.", exit: CLIExitCode.usage.rawValue)
        }
        let policy = context.manager.installPolicy()
        if policy.installsDisabled {
            throw CLIError(code: "policy.managed_off", message: policy.reason ?? "Engine changes are disabled by managed policy.", exit: CLIExitCode.blocked.rawValue)
        }
        guard descriptor.isManagedInstallable else {
            throw CLIError(code: "cli.usage", message: "\(descriptor.name) is not a managed engine and has no Aster copy to remove.", exit: CLIExitCode.usage.rawValue)
        }
        do {
            let removed = try context.manager.remove(engineID: engineID)
            if context.out.json {
                context.out.emit([
                    "event": "engineRemove",
                    "ok": true,
                    "id": engineID,
                    "removed": removed
                ])
            } else {
                context.out.writeOut(removed ? "Removed \(descriptor.name).\n" : "No managed copy of \(descriptor.name) was found.\n")
            }
            return CLIExitCode.success.rawValue
        } catch let error as ConversionEngineError {
            switch error {
            case .inUse:
                throw CLIError(code: "conversion.failed", message: error.localizedDescription, exit: CLIExitCode.failed.rawValue)
            case .unknownEngine:
                throw CLIError(code: "cli.unknown_engine", message: error.localizedDescription, exit: CLIExitCode.usage.rawValue)
            case .notManaged:
                throw CLIError(code: "cli.usage", message: error.localizedDescription, exit: CLIExitCode.usage.rawValue)
            default:
                throw CLIError(code: "conversion.failed", message: error.localizedDescription, exit: CLIExitCode.failed.rawValue)
            }
        }
    }

    // MARK: - Convert and watch argument parsing

    private struct ParsedConversion {
        var to: String?
        var preset: String?
        var output: String?
        var overwrite = false
        var skip = false
        var recursive = false
        var quality: Double?
        var namePattern: String?
        var settle: Double?
        var json = false
        var quiet = false
        var paths: [String] = []
    }

    private static func parseConversionArgs(_ args: [String], allowWatch: Bool) throws -> ParsedConversion {
        var parsed = ParsedConversion()
        var index = 0
        var endOfOptions = false
        while index < args.count {
            let arg = args[index]
            if endOfOptions {
                parsed.paths.append(arg)
                index += 1
                continue
            }
            switch arg {
            case "--":
                endOfOptions = true
            case "--json":
                parsed.json = true
            case "--quiet":
                parsed.quiet = true
            case "--to":
                if parsed.to != nil {
                    throw CLIError(code: "cli.usage", message: "Give --to only once.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.to = try nextValue(args, &index, option: "--to")
            case "--preset":
                if parsed.preset != nil {
                    throw CLIError(code: "cli.usage", message: "Give --preset only once.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.preset = try nextValue(args, &index, option: "--preset")
            case "-o", "--output":
                parsed.output = try nextValue(args, &index, option: arg)
            case "--overwrite":
                parsed.overwrite = true
            case "--skip":
                parsed.skip = true
            case "-r", "--recursive":
                parsed.recursive = true
            case "-q", "--quality":
                let raw = try nextValue(args, &index, option: arg)
                guard let value = Double(raw), value >= 1, value <= 100 else {
                    throw CLIError(code: "cli.usage", message: "Quality must be a number from 1 to 100.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.quality = value / 100.0
            case "--name-pattern":
                let value = try nextValue(args, &index, option: "--name-pattern")
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw CLIError(code: "cli.usage", message: "The name pattern cannot be empty.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.namePattern = value
            case "--settle":
                guard allowWatch else {
                    throw CLIError(code: "cli.usage", message: "--settle is only for watch.", exit: CLIExitCode.usage.rawValue)
                }
                let raw = try nextValue(args, &index, option: "--settle")
                guard let value = Double(raw), value >= 0 else {
                    throw CLIError(code: "cli.usage", message: "Settle must be zero or more seconds.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.settle = value
            default:
                if arg.hasPrefix("-") && arg != "-" {
                    throw CLIError(code: "cli.usage", message: "Unknown option “\(arg)”.", exit: CLIExitCode.usage.rawValue)
                }
                parsed.paths.append(arg)
            }
            index += 1
        }
        if parsed.to != nil && parsed.preset != nil {
            throw CLIError(code: "cli.usage", message: "Give either --to <format> or --preset <id>, not both.", exit: CLIExitCode.usage.rawValue)
        }
        if parsed.to == nil && parsed.preset == nil {
            throw CLIError(code: "cli.usage", message: "Give --to <format> or --preset <id>.", exit: CLIExitCode.usage.rawValue)
        }
        if parsed.overwrite && parsed.skip {
            throw CLIError(code: "cli.usage", message: "Give either --overwrite or --skip, not both.", exit: CLIExitCode.usage.rawValue)
        }
        return parsed
    }

    private struct PreparedConversion {
        let target: FileFormat
        let preset: ConversionPreset?
        let rule: ConversionOutputRule
        let presetName: String?
        let json: Bool
        let quiet: Bool
        let quality: Double?
    }

    /// Checks the output flags, target or preset, and target family switch.
    private static func prepareConversion(_ parsed: ParsedConversion, context: CLIContext) throws -> PreparedConversion {
        try requireSwitch(context, key: "entry.cli", message: "The command-line tool is turned off in Aster settings (entry.cli).")
        try requireSwitch(context, key: "enabled", message: "Filee tools are turned off in Aster settings (enabled).")
        if parsed.output != nil {
            try requireSwitch(context, key: "output.location", message: "The output location switch is turned off in Aster settings (output.location).")
        }
        if parsed.overwrite || parsed.skip {
            try requireSwitch(context, key: "output.collision", message: "The collision switch is turned off in Aster settings (output.collision).")
        }
        if parsed.namePattern != nil {
            try requireSwitch(context, key: "output.naming", message: "The output naming switch is turned off in Aster settings (output.naming).")
        }

        let target: FileFormat
        let preset: ConversionPreset?
        var rule: ConversionOutputRule
        let presetName: String?
        if let presetID = parsed.preset {
            try requireSwitch(context, key: "presets.custom", message: "Custom presets are turned off in Aster settings (presets.custom).")
            context.presets.reload()
            guard let found = context.presets.preset(id: presetID) ?? context.presets.presets.first(where: { $0.name == presetID }) else {
                throw CLIError(code: "cli.unknown_preset", message: "Unknown preset “\(presetID)”. Run “aster presets” to list presets.", exit: CLIExitCode.usage.rawValue)
            }
            let errors = found.validationErrors
            guard errors.isEmpty else {
                throw CLIError(code: "cli.usage", message: "Preset “\(found.name)” is not valid: \(errors.joined(separator: " "))", exit: CLIExitCode.usage.rawValue)
            }
            if !found.sourceFamily.isEmpty {
                try requireSwitch(context, key: found.sourceFamily, message: "The \(found.sourceFamily) switch is turned off in Aster settings.")
            }
            guard let format = FileFormatCatalogue.format(forID: found.targetFormatID) else {
                throw CLIError(code: "cli.unknown_format", message: "Preset “\(found.name)” uses an unknown format “\(found.targetFormatID)”.", exit: CLIExitCode.usage.rawValue)
            }
            target = format
            preset = found
            rule = found.outputRule
            presetName = found.name
        } else if let rawTarget = parsed.to {
            guard let format = resolveFormat(rawTarget) else {
                throw CLIError(code: "cli.unknown_format", message: "Unknown target format “\(rawTarget)”. Run “aster formats” to list formats.", exit: CLIExitCode.usage.rawValue)
            }
            target = format
            preset = nil
            rule = ConversionRuleStore(defaults: context.defaults).rule
            presetName = nil
        } else {
            throw CLIError(code: "cli.usage", message: "Give --to <format> or --preset <id>.", exit: CLIExitCode.usage.rawValue)
        }

        if let targetFamily = ConversionSupport.familyKey(forTarget: target) {
            try requireSwitch(context, key: targetFamily, message: "The \(targetFamily) switch is turned off in Aster settings.")
        }

        if let output = parsed.output {
            let destination = context.resolve(output)
            rule.locationKind = .chosenFolder
            rule.chosenFolderPath = destination.path
        }
        if parsed.overwrite {
            rule.collisionPolicy = .overwrite
        } else if parsed.skip {
            rule.collisionPolicy = .skip
        } else if rule.collisionPolicy == .ask {
            // The CLI never prompts. The default non-ask choice is Add Number.
            rule.collisionPolicy = .addNumber
        }
        if let pattern = parsed.namePattern {
            rule.namePattern = pattern
        }
        if let quality = parsed.quality {
            rule.quality = quality
        }
        let ruleErrors = rule.validationErrors
        if let first = ruleErrors.first {
            throw CLIError(code: "cli.usage", message: first, exit: CLIExitCode.usage.rawValue)
        }
        return PreparedConversion(
            target: target,
            preset: preset,
            rule: rule,
            presetName: presetName,
            json: parsed.json,
            quiet: parsed.quiet,
            quality: parsed.quality
        )
    }

    // MARK: - Convert

    private static func runConvert(_ args: [String], context: CLIContext) throws -> Int32 {
        if args.contains("--help") || args.contains("-h") {
            context.out.writeOut(helpText(for: "convert"))
            return CLIExitCode.success.rawValue
        }
        let parsed = try parseConversionArgs(args, allowWatch: false)
        guard !parsed.paths.isEmpty else {
            throw CLIError(code: "cli.usage", message: "convert needs at least one file or folder.", exit: CLIExitCode.usage.rawValue)
        }
        let prepared = try prepareConversion(parsed, context: context)
        let sources = try expandInputs(parsed.paths, recursive: parsed.recursive, context: context)
        let outcome = try runPreparedConversion(
            sources: sources,
            prepared: prepared,
            context: context,
            skipUnsupported: true,
            watchMode: false
        )
        return outcome.exitCode
    }

    private static func expandInputs(_ paths: [String], recursive: Bool, context: CLIContext) throws -> [URL] {
        var files: [URL] = []
        var seen = Set<String>()
        let manager = context.fileManager
        for raw in paths {
            let url = context.resolve(raw)
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw CLIError(code: "cli.not_found", message: "No such file or folder: \(url.path)", exit: CLIExitCode.usage.rawValue)
            }
            if isDirectory.boolValue {
                let found = scanFolder(url, recursive: recursive, context: context)
                guard !found.isEmpty else {
                    throw CLIError(code: "cli.no_files", message: "No files found in folder: \(url.path)", exit: CLIExitCode.usage.rawValue)
                }
                for file in found where seen.insert(file.standardizedFileURL.path).inserted {
                    files.append(file)
                }
            } else {
                if seen.insert(url.standardizedFileURL.path).inserted {
                    files.append(url)
                }
            }
        }
        guard !files.isEmpty else {
            throw CLIError(code: "cli.no_files", message: "No input files to convert.", exit: CLIExitCode.usage.rawValue)
        }
        return files
    }

    private static func scanFolder(_ folder: URL, recursive: Bool, context: CLIContext) -> [URL] {
        let manager = context.fileManager
        var found: [URL] = []
        if recursive {
            if let enumerator = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in enumerator {
                    if isRegularFile(url, manager: manager) {
                        found.append(url)
                    }
                }
            }
        } else if let items = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            found = items.filter { isRegularFile($0, manager: manager) }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func isRegularFile(_ url: URL, manager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
        return true
    }

    private struct ConversionRunOutcome {
        let exitCode: Int32
        let interrupted: Bool
        let outputs: [String]
    }

    private static func runPreparedConversion(
        sources: [URL],
        prepared: PreparedConversion,
        context: CLIContext,
        skipUnsupported: Bool,
        watchMode: Bool
    ) throws -> ConversionRunOutcome {
        let target = prepared.target
        let engineAvailable: (String) -> Bool = { id in
            guard let status = context.manager.status(for: id) else { return false }
            return status.isReady && status.enabled
        }

        // Gate every source before any job starts.
        var usableSources: [URL] = []
        var skippedItems: [[String: Any]] = []
        for source in sources {
            let detection = FormatDetector.detect(fileURL: source)
            if detection.isFolder || detection.format == nil {
                if skipUnsupported {
                    let item: [String: Any] = [
                        "source": source.path,
                        "state": "skipped",
                        "output": NSNull(),
                        "error": "This file type cannot be converted.",
                        "code": "cli.unknown_format"
                    ]
                    skippedItems.append(item)
                    context.out.emit(
                        ["event": "job", "jobId": NSNull(), "source": source.path, "target": target.id, "state": "skipped", "fraction": 0, "output": NSNull(), "error": "This file type cannot be converted.", "code": "cli.unknown_format"],
                        human: "Skipped \(source.lastPathComponent): unknown file type."
                    )
                    continue
                }
                throw CLIError(code: "cli.unknown_format", message: "Cannot convert \(source.lastPathComponent): unknown file type.", exit: CLIExitCode.usage.rawValue)
            }
            guard let sourceFamily = ConversionSupport.familyKey(forSourceAt: source) else {
                throw CLIError(code: "cli.unknown_format", message: "Cannot convert \(source.lastPathComponent): unknown file family.", exit: CLIExitCode.usage.rawValue)
            }
            if !context.settings.isOn(key: sourceFamily) {
                throw CLIError(
                    code: "conversion.disabled",
                    message: "The \(sourceFamily) switch is turned off in Aster settings.",
                    exit: CLIExitCode.blocked.rawValue
                )
            }
            if let preset = prepared.preset, !preset.sourceFamily.isEmpty, preset.sourceFamily != sourceFamily {
                if skipUnsupported {
                    let error = "Preset “\(preset.name)” does not apply to \(source.lastPathComponent)."
                    skippedItems.append([
                        "source": source.path,
                        "state": "skipped",
                        "output": NSNull(),
                        "error": error,
                        "code": "cli.usage"
                    ])
                    context.out.emit(
                        ["event": "job", "jobId": NSNull(), "source": source.path, "target": target.id, "state": "skipped", "fraction": 0, "output": NSNull(), "error": error, "code": "cli.usage"],
                        human: "Skipped \(source.lastPathComponent): \(error)"
                    )
                    continue
                }
                throw CLIError(code: "cli.usage", message: "Preset “\(preset.name)” does not apply to \(source.lastPathComponent).", exit: CLIExitCode.usage.rawValue)
            }
            if let engineID = ConversionSupport.engineRequirement(sourceURL: source, targetFormatID: target.id) {
                if !context.settings.isOn(key: "engines.optional") {
                    throw CLIError(
                        code: "conversion.disabled",
                        message: "Optional conversion engines are turned off in Aster settings (engines.optional).",
                        exit: CLIExitCode.blocked.rawValue
                    )
                }
                let status = context.manager.status(for: engineID) ?? context.manager.probe(id: engineID)
                let ready = status?.isReady == true
                let enabled = status?.enabled ?? false
                if ready && !enabled {
                    throw CLIError(
                        code: "conversion.disabled",
                        message: "\(status?.descriptor.name ?? engineID) is turned off in Aster Settings > Filee > Engines.",
                        exit: CLIExitCode.blocked.rawValue
                    )
                }
                if !ready && ConversionSupport.missingEngineMessage(sourceURL: source, targetFormatID: target.id, engineAvailable: engineAvailable) != nil {
                    let message = ConversionSupport.missingEngineMessage(sourceURL: source, targetFormatID: target.id, engineAvailable: engineAvailable)
                        ?? "\(engineID) is not installed."
                    throw CLIError(code: "engine.missing:\(engineID)", message: message, exit: CLIExitCode.usage.rawValue)
                }
            }
            if ConversionSupport.route(sourceURL: source, targetFormatID: target.id, engineAvailable: engineAvailable) == nil {
                if skipUnsupported {
                    let error = "Cannot convert \(source.lastPathComponent) to \(ConversionSupport.shortLabel(forFormatID: target.id))."
                    skippedItems.append([
                        "source": source.path,
                        "state": "skipped",
                        "output": NSNull(),
                        "error": error,
                        "code": "cli.usage"
                    ])
                    context.out.emit(
                        ["event": "job", "jobId": NSNull(), "source": source.path, "target": target.id, "state": "skipped", "fraction": 0, "output": NSNull(), "error": error, "code": "cli.usage"],
                        human: "Skipped \(source.lastPathComponent): \(error)"
                    )
                    continue
                }
                throw CLIError(
                    code: "cli.usage",
                    message: "Cannot convert \(source.lastPathComponent) to \(ConversionSupport.shortLabel(forFormatID: target.id)).",
                    exit: CLIExitCode.usage.rawValue
                )
            }
            usableSources.append(source)
        }

        if usableSources.isEmpty {
            if watchMode && !skippedItems.isEmpty {
                return ConversionRunOutcome(exitCode: CLIExitCode.success.rawValue, interrupted: false, outputs: [])
            }
            throw CLIError(code: "cli.no_files", message: "No files can be converted with these options.", exit: CLIExitCode.usage.rawValue)
        }

        guard let helperURL = context.helperURL, context.fileManager.isExecutableFile(atPath: helperURL.path) else {
            throw CLIError(
                code: "cli.helper_missing",
                message: "The conversion helper was not found. Run aster from Aster.app/Contents/Helpers or set ASTER_CONVERT_HELPER.",
                exit: CLIExitCode.usage.rawValue
            )
        }

        // Make sure the output folder exists before planning.
        if prepared.rule.locationKind == .chosenFolder, let chosen = prepared.rule.chosenFolderURL {
            do {
                try context.fileManager.createDirectory(at: chosen, withIntermediateDirectories: true)
            } catch {
                throw CLIError(code: "cli.not_found", message: "Cannot create output folder \(chosen.path): \(error.localizedDescription)", exit: CLIExitCode.usage.rawValue)
            }
        }

        let join = usableSources.count > 1 && ConversionBatchJoin.canJoin(
            sources: usableSources,
            targetFormatID: target.id,
            isSwitchOn: { context.settings.isOn(key: $0) }
        )
        var plans: [ConversionPlannedJob]
        if join {
            plans = ConversionOutputPlanner.plan(
                sources: usableSources,
                targetFormatID: target.id,
                rule: prepared.rule,
                presetName: prepared.presetName
            )
        } else {
            plans = usableSources.flatMap { source in
                ConversionOutputPlanner.plan(
                    sources: [source],
                    targetFormatID: target.id,
                    rule: prepared.rule,
                    presetName: prepared.presetName
                )
            }
        }
        plans = plans.map { plan in
            if let conflict = plan.conflict {
                switch conflict {
                case .overwrite:
                    return ConversionOutputPlanner.resolve(plan, decision: .overwrite)
                case .ask:
                    return ConversionOutputPlanner.resolve(plan, decision: .addNumber)
                default:
                    return plan
                }
            }
            return plan
        }

        struct RunnablePlan {
            let plan: ConversionPlannedJob
            let outputURL: URL
            let existedBefore: Bool
        }
        var runnable: [RunnablePlan] = []
        var skippedFinal: [[String: Any]] = []
        for plan in plans where plan.skippedReason != nil {
            let reason = plan.skippedReason ?? "Output already exists."
            let source = plan.sources.first?.path ?? ""
            skippedFinal.append([
                "source": source,
                "state": "skipped",
                "output": NSNull(),
                "error": reason,
                "code": "conversion.skipped"
            ])
            context.out.emit(
                ["event": "job", "jobId": NSNull(), "source": source, "target": target.id, "state": "skipped", "fraction": 0, "output": NSNull(), "error": reason, "code": "conversion.skipped"],
                human: "Skipped \(plan.sources.first?.lastPathComponent ?? "file"): \(reason)"
            )
        }
        for plan in plans {
            guard plan.skippedReason == nil, let outputURL = plan.outputURL else { continue }
            // Create a run folder or nested output folder when needed.
            let directory = outputURL.deletingLastPathComponent()
            if !context.fileManager.fileExists(atPath: directory.path) {
                do {
                    try context.fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                } catch {
                    throw CLIError(code: "cli.not_found", message: "Cannot create output folder \(directory.path): \(error.localizedDescription)", exit: CLIExitCode.usage.rawValue)
                }
            }
            runnable.append(RunnablePlan(
                plan: plan,
                outputURL: outputURL,
                existedBefore: context.fileManager.fileExists(atPath: outputURL.path)
            ))
        }

        if runnable.isEmpty {
            if skippedFinal.isEmpty {
                throw CLIError(code: "cli.no_files", message: "Nothing to convert.", exit: CLIExitCode.usage.rawValue)
            }
            emitSummary(items: skippedFinal, skippedCount: skippedFinal.count, context: context, quiet: prepared.quiet, ok: true, exitCode: 0, interrupted: false)
            return ConversionRunOutcome(exitCode: CLIExitCode.success.rawValue, interrupted: false, outputs: [])
        }

        // Remember temp files already in each output folder so cleanup only
        // removes files created by this run.
        var tempBefore: [String: Set<String>] = [:]
        for item in runnable {
            let dir = item.outputURL.deletingLastPathComponent().path
            if tempBefore[dir] == nil {
                let names = (try? context.fileManager.contentsOfDirectory(atPath: dir)) ?? []
                tempBefore[dir] = Set(names.filter { $0.hasPrefix(".aster-tmp-") })
            }
        }

        let client = ConversionClient(helperURL: helperURL)
        let queue = ConversionQueue(transport: client, maxConcurrentJobs: 1)
        var enqueued: [(jobID: String, item: RunnablePlan)] = []
        for item in runnable {
            let options = ConversionEnqueueOptions(
                outputURL: item.outputURL,
                overwrite: prepared.rule.collisionPolicy == .overwrite,
                quality: prepared.quality,
                maxHeight: prepared.rule.maxHeight,
                mergeSources: item.plan.isJoin ? item.plan.sources : [],
                mergeOrder: item.plan.isJoin ? prepared.rule.mergeOrder : nil
            )
            if let job = queue.enqueue(sources: item.plan.sources, target: target, options: options) {
                enqueued.append((job.id, item))
            }
        }

        var emittedState: [String: ConversionJobState] = [:]
        var emittedFraction: [String: Int] = [:]
        var cancelledByUser = false
        var graceStart: Date?
        var leftoverActive = false

        func emitJob(_ job: ConversionJob) {
            let fields: [String: Any] = [
                "event": "job",
                "jobId": job.id,
                "source": job.sourceURL.path,
                "target": job.targetFormatID,
                "state": job.state.rawValue,
                "fraction": job.fraction,
                "output": job.state == .succeeded ? job.outputURL.path : NSNull(),
                "error": jsonValue(job.error),
                "code": jsonValue(job.errorCode)
            ]
            var human: String?
            switch job.state {
            case .running:
                human = "Converting \(job.sourceName) → \(ConversionSupport.shortLabel(forFormatID: job.targetFormatID))…"
            case .succeeded:
                human = "Done: \(job.outputURL.path)"
            case .failed:
                human = "Failed: \(job.sourceName): \(job.error ?? "Conversion failed.")"
            case .cancelled:
                human = "Cancelled: \(job.sourceName)"
            case .queued:
                human = nil
            }
            context.out.emit(fields, human: human)
        }

        func report(_ jobs: [ConversionJob]) {
            for job in jobs {
                let previous = emittedState[job.id]
                if previous != job.state {
                    emittedState[job.id] = job.state
                    if job.state != .queued {
                        emitJob(job)
                    }
                    if job.state == .running {
                        emittedFraction[job.id] = 0
                    }
                } else if job.state == .running {
                    let bucket = Int((job.fraction * 10).rounded())
                    if emittedFraction[job.id] != bucket {
                        emittedFraction[job.id] = bucket
                        if context.out.json {
                            emitJob(job)
                        }
                    }
                }
            }
        }

        while true {
            let jobs = queue.jobs
            report(jobs)
            let active = jobs.filter { $0.state.isActive }
            if active.isEmpty { break }
            if context.control.isCancelled {
                if !cancelledByUser {
                    cancelledByUser = true
                    queue.cancelAll()
                }
                if graceStart == nil { graceStart = Date() }
                if let graceStart, Date().timeIntervalSince(graceStart) >= context.environment.cancelGrace {
                    leftoverActive = true
                    queue.shutdown(reason: "Cancelled.")
                    break
                }
            }
            Thread.sleep(forTimeInterval: 0.03)
        }

        let finalJobs = queue.jobs
        var items: [[String: Any]] = []
        var itemStates: [String: String] = [:]
        var outputs: [String] = []
        for entry in enqueued {
            guard let job = finalJobs.first(where: { $0.id == entry.jobID }) else { continue }
            var state = job.state.rawValue
            var error = job.error
            var code = job.errorCode
            if job.state.isActive && cancelledByUser {
                state = "cancelled"
                error = error ?? "Cancelled."
                code = code ?? "conversion.cancelled"
                if emittedState[job.id] != .cancelled {
                    emittedState[job.id] = .cancelled
                    if context.out.json {
                        emitJob(ConversionJob(
                            id: job.id,
                            sourceURL: job.sourceURL,
                            targetFormatID: job.targetFormatID,
                            targetName: job.targetName,
                            outputURL: job.outputURL,
                            state: .cancelled,
                            fraction: job.fraction,
                            error: error,
                            errorCode: code
                        ))
                    } else {
                        context.out.emit([:], human: "Cancelled: \(job.sourceName)")
                    }
                }
            }
            itemStates[job.id] = state
            if state == "succeeded" {
                outputs.append(job.outputURL.path)
            }
            items.append([
                "source": job.sourceURL.path,
                "state": state,
                "output": state == "succeeded" ? job.outputURL.path : NSNull(),
                "error": jsonValue(error),
                "code": jsonValue(code)
            ])
        }
        items.append(contentsOf: skippedFinal)

        // Clean up partial outputs and temp files from cancelled or failed jobs.
        let hasFailure = cancelledByUser || leftoverActive || items.contains { item in
            let state = item["state"] as? String
            return state == "failed" || state == "cancelled"
        }
        if hasFailure {
            for entry in enqueued {
                let state = itemStates[entry.jobID] ?? "failed"
                guard state != "succeeded" else { continue }
                let outputURL = entry.item.outputURL
                if !entry.item.existedBefore, context.fileManager.fileExists(atPath: outputURL.path) {
                    try? context.fileManager.removeItem(at: outputURL)
                }
                let dir = outputURL.deletingLastPathComponent()
                let before = tempBefore[dir.path] ?? []
                if let names = try? context.fileManager.contentsOfDirectory(atPath: dir.path) {
                    for name in names where name.hasPrefix(".aster-tmp-") && !before.contains(name) {
                        try? context.fileManager.removeItem(at: dir.appendingPathComponent(name))
                    }
                }
            }
        }
        client.stop()

        let ok = !hasFailure
        let exitCode = ok ? CLIExitCode.success.rawValue : CLIExitCode.failed.rawValue
        emitSummary(items: items, skippedCount: skippedFinal.count, context: context, quiet: prepared.quiet, ok: ok, exitCode: exitCode, interrupted: cancelledByUser || leftoverActive)
        return ConversionRunOutcome(exitCode: exitCode, interrupted: cancelledByUser || leftoverActive, outputs: outputs)
    }

    private static func emitSummary(
        items: [[String: Any]],
        skippedCount: Int,
        context: CLIContext,
        quiet: Bool,
        ok: Bool,
        exitCode: Int32,
        interrupted: Bool
    ) {
        let succeeded = items.filter { ($0["state"] as? String) == "succeeded" }.count
        let failed = items.filter { ($0["state"] as? String) == "failed" }.count
        let cancelled = items.filter { ($0["state"] as? String) == "cancelled" }.count
        let outputs = items.compactMap { item -> String? in
            guard (item["state"] as? String) == "succeeded" else { return nil }
            return item["output"] as? String
        }
        if context.out.json {
            context.out.emit([
                "event": "summary",
                "ok": ok,
                "exitCode": Int(exitCode),
                "cancelled": cancelled > 0 || interrupted,
                "counts": [
                    "total": items.count,
                    "succeeded": succeeded,
                    "failed": failed,
                    "cancelled": cancelled,
                    "skipped": skippedCount
                ],
                "outputs": outputs,
                "items": items,
                "needsEngines": [String]()
            ])
        } else if !quiet {
            if interrupted || cancelled > 0 {
                context.out.writeErr("Conversion cancelled. Partial output was removed.\n")
            } else if ok {
                if succeeded == 0 && skippedCount > 0 {
                    context.out.writeOut("Nothing converted. \(skippedCount) file(s) skipped.\n")
                } else {
                    context.out.writeOut("Converted \(succeeded) file(s).\n")
                }
            } else {
                let message = failed > 0 ? "\(failed) file(s) failed." : "Conversion failed."
                context.out.writeErr("\(message)\n")
            }
        }
    }

    // MARK: - Watch

    private static func runWatch(_ args: [String], context: CLIContext) throws -> Int32 {
        if args.contains("--help") || args.contains("-h") {
            context.out.writeOut(helpText(for: "watch"))
            return CLIExitCode.success.rawValue
        }
        let parsed = try parseConversionArgs(args, allowWatch: true)
        guard parsed.paths.count == 1, let folderPath = parsed.paths.first else {
            throw CLIError(code: "cli.usage", message: "watch needs exactly one folder.", exit: CLIExitCode.usage.rawValue)
        }
        let prepared = try prepareConversion(parsed, context: context)
        let folder = context.resolve(folderPath)
        var isDirectory: ObjCBool = false
        guard context.fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CLIError(code: "cli.not_found", message: "Watch folder not found: \(folder.path)", exit: CLIExitCode.usage.rawValue)
        }
        guard let helperURL = context.helperURL, context.fileManager.isExecutableFile(atPath: helperURL.path) else {
            throw CLIError(
                code: "cli.helper_missing",
                message: "The conversion helper was not found. Run aster from Aster.app/Contents/Helpers or set ASTER_CONVERT_HELPER.",
                exit: CLIExitCode.usage.rawValue
            )
        }
        let settle = parsed.settle ?? context.environment.watchSettle
        var seen = Set(scanFolder(folder, recursive: parsed.recursive, context: context).map { $0.standardizedFileURL.path })
        context.out.emit(
            [
                "event": "started",
                "folder": folder.path,
                "target": prepared.target.id,
                "recursive": parsed.recursive
            ],
            human: "Watching \(folder.path) for new files. Press Ctrl-C to stop."
        )
        var sawFailure = false
        while !context.control.isCancelled {
            let current = scanFolder(folder, recursive: parsed.recursive, context: context)
            var newFiles: [URL] = []
            for url in current {
                let path = url.standardizedFileURL.path
                if !seen.contains(path) {
                    seen.insert(path)
                    newFiles.append(url)
                }
            }
            for file in newFiles {
                if context.control.isCancelled { break }
                if settle > 0 {
                    let deadline = Date().addingTimeInterval(settle)
                    while Date() < deadline && !context.control.isCancelled {
                        Thread.sleep(forTimeInterval: min(0.05, max(0.01, deadline.timeIntervalSinceNow)))
                    }
                    if context.control.isCancelled { break }
                    guard context.fileManager.fileExists(atPath: file.path) else { break }
                }
                let outcome = try runPreparedConversion(
                    sources: [file],
                    prepared: prepared,
                    context: context,
                    skipUnsupported: true,
                    watchMode: true
                )
                for output in outcome.outputs {
                    seen.insert(URL(fileURLWithPath: output).standardizedFileURL.path)
                }
                if outcome.exitCode == CLIExitCode.blocked.rawValue {
                    return outcome.exitCode
                }
                if context.control.isCancelled {
                    break
                }
                if outcome.exitCode != CLIExitCode.success.rawValue {
                    sawFailure = true
                }
            }
            let poll = max(0.01, context.environment.watchPollInterval)
            let step = min(poll, 0.05)
            let deadline = Date().addingTimeInterval(poll)
            while Date() < deadline && !context.control.isCancelled {
                Thread.sleep(forTimeInterval: step)
            }
        }
        context.out.emit(["event": "stopped", "ok": true], human: "Stopped watching \(folder.path).")
        return sawFailure ? CLIExitCode.failed.rawValue : CLIExitCode.success.rawValue
    }

    // MARK: - Shared helpers

    private static func resolveFormat(_ raw: String) -> FileFormat? {
        let lower = raw.lowercased()
        return FileFormatCatalogue.format(forID: lower)
            ?? FileFormatCatalogue.format(forExtension: lower)
    }

    private static func requireSwitch(_ context: CLIContext, key: String, message: String) throws {
        guard context.settings.isOn(key: key) else {
            throw CLIError(code: "conversion.disabled", message: message, exit: CLIExitCode.blocked.rawValue)
        }
    }

    private static func nextValue(_ args: [String], _ index: inout Int, option: String) throws -> String {
        let next = index + 1
        guard next < args.count else {
            throw CLIError(code: "cli.usage", message: "Option \(option) needs a value.", exit: CLIExitCode.usage.rawValue)
        }
        index = next
        return args[next]
    }

    private static func jsonValue(_ value: String?) -> Any {
        value ?? NSNull()
    }

    private static func jsonValue(_ value: Double?) -> Any {
        value ?? NSNull()
    }
}

/// Per-run state: defaults, settings, presets, engine manager and output.
private struct CLIContext {
    let environment: CLIEnvironment
    let control: CLIRunControl
    let out: CLIOutput
    let fileManager: FileManager
    let currentDirectory: URL
    let defaults: UserDefaults
    let settings: ConversionSettingsStore
    let presets: ConversionPresetStore
    let manager: ConversionEngineManager

    init(environment: CLIEnvironment, control: CLIRunControl, output: CLIOutput) {
        self.environment = environment
        self.control = control
        self.out = output
        self.fileManager = environment.fileManager
        self.currentDirectory = environment.currentDirectory
        self.defaults = environment.defaults
        self.settings = ConversionSettingsStore(defaults: environment.defaults)
        self.presets = ConversionPresetStore(defaults: environment.defaults)
        if let injected = environment.engineManager {
            self.manager = injected
        } else {
            self.manager = ConversionEngineManager(defaults: environment.defaults, environment: environment.environment)
        }
    }

    var helperURL: URL? {
        environment.helperURL ?? environment.installation.helperURL
    }

    func resolve(_ path: String) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        if path == "~" || path.hasPrefix("~/") {
            let home = fileManager.homeDirectoryForCurrentUser
            let rest = path == "~" ? "" : String(path.dropFirst(2))
            return home.appendingPathComponent(rest).standardizedFileURL
        }
        return currentDirectory.appendingPathComponent(path).standardizedFileURL
    }
}

/// Writes human text or one JSON object per line.
private final class CLIOutput {
    let json: Bool
    let quiet: Bool
    private let writeOut: (String) -> Void
    private let writeErr: (String) -> Void

    init(json: Bool, quiet: Bool, writeOut: @escaping (String) -> Void, writeErr: @escaping (String) -> Void) {
        self.json = json
        self.quiet = quiet
        self.writeOut = writeOut
        self.writeErr = writeErr
    }

    func writeOut(_ text: String) {
        writeOut(text)
    }

    func writeErr(_ text: String) {
        writeErr(text)
    }

    func emit(_ fields: [String: Any], human: String? = nil) {
        if json {
            if let line = Self.jsonLine(fields) {
                writeOut(line)
            }
        } else if !quiet, let human {
            writeOut(human + "\n")
        }
    }

    func fail(code: String, message: String, exit: Int32) -> Int32 {
        if json {
            if let line = Self.jsonLine([
                "event": "error",
                "ok": false,
                "code": code,
                "message": message,
                "exitCode": Int(exit)
            ]) {
                writeOut(line)
            }
        } else {
            writeErr("aster: \(message)\n")
        }
        return exit
    }

    static func jsonLine(_ fields: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(fields),
              let data = try? JSONSerialization.data(withJSONObject: fields, options: []),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text + "\n"
    }
}
