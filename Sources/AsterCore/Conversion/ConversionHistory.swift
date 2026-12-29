import Foundation

/// One finished conversion kept in the local history store.
public struct ConversionHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    /// Short job name, such as "photo.png → PDF".
    public let jobName: String
    public let sourcePath: String
    public let targetFormatID: String
    public let targetLabel: String
    public let timestamp: Date
    /// "succeeded", "failed" or "cancelled".
    public let result: String
    public let outputPath: String?
    public let error: String?

    public init(
        id: String = UUID().uuidString,
        jobName: String,
        sourcePath: String,
        targetFormatID: String,
        targetLabel: String,
        timestamp: Date = Date(),
        result: String,
        outputPath: String? = nil,
        error: String? = nil
    ) {
        self.id = id
        self.jobName = jobName
        self.sourcePath = sourcePath
        self.targetFormatID = targetFormatID
        self.targetLabel = targetLabel
        self.timestamp = timestamp
        self.result = result
        self.outputPath = outputPath
        self.error = error
    }

    /// Builds an entry from a finished job. Active jobs return nil.
    public init?(job: ConversionJob, timestamp: Date = Date()) {
        guard !job.state.isActive else { return nil }
        self.init(
            jobName: job.displayName,
            sourcePath: job.sourceURL.path,
            targetFormatID: job.targetFormatID,
            targetLabel: job.targetLabel,
            timestamp: timestamp,
            result: job.state.rawValue,
            outputPath: job.state == .succeeded ? job.outputURL.path : nil,
            error: job.error
        )
    }

    public var sourceURL: URL { URL(fileURLWithPath: sourcePath) }
    public var outputURL: URL? { outputPath.map { URL(fileURLWithPath: $0) } }
}

/// Small JSON history file in Application Support. It keeps the newest entries
/// up to `limit`, and renames a corrupt file to `*.broken` so it can recover
/// with an empty list.
public final class ConversionHistoryStore {
    public let fileURL: URL
    public let limit: Int
    public private(set) var entries: [ConversionHistoryEntry] = []
    public private(set) var recoveredCorruptFile = false

    public init(fileURL: URL? = nil, limit: Int = 200) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.limit = max(1, limit)
        load()
    }

    public static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base
            .appendingPathComponent("Aster", isDirectory: true)
            .appendingPathComponent("Conversion", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    public var brokenFileURL: URL {
        fileURL.appendingPathExtension("broken")
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            entries = []
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder.history.decode([ConversionHistoryEntry].self, from: data)
            entries = Array(decoded.suffix(limit))
            recoveredCorruptFile = false
        } catch {
            entries = []
            let broken = brokenFileURL
            try? FileManager.default.removeItem(at: broken)
            try? FileManager.default.moveItem(at: fileURL, to: broken)
            recoveredCorruptFile = true
        }
    }

    private func save() {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder.history.encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // History is optional data. A write failure never blocks a job.
        }
    }

    /// Adds one finished job entry and trims the oldest entries past `limit`.
    public func add(_ entry: ConversionHistoryEntry) {
        entries.append(entry)
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
        save()
    }

    /// Adds a finished job. Active jobs are ignored.
    @discardableResult
    public func add(job: ConversionJob, timestamp: Date = Date()) -> ConversionHistoryEntry? {
        guard let entry = ConversionHistoryEntry(job: job, timestamp: timestamp) else { return nil }
        add(entry)
        return entry
    }

    /// Deletes all history entries and the history file. Outputs are kept.
    public func clear() {
        entries = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Reloads the store from disk, for example when the history switch turns
    /// back on.
    public func reload() {
        load()
    }
}

private extension JSONEncoder {
    static var history: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var history: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Decides when a finished conversion output gets an Undo entry. Only a new
/// output that exists and is not the source gets one.
public enum ConversionUndoPolicy {
    public static func shouldRegisterUndo(job: ConversionJob, outputExists: Bool) -> Bool {
        guard job.state == .succeeded, outputExists else { return false }
        return job.outputURL.standardizedFileURL.path != job.sourceURL.standardizedFileURL.path
    }

    public static func undoTitle(for job: ConversionJob) -> String {
        "Convert “\(job.sourceName)”"
    }
}

public enum FinderServiceError: Error, Equatable, LocalizedError, Sendable {
    case disabled
    case noFiles
    case noTargets

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "Conversion is turned off in Aster Settings."
        case .noFiles:
            return "Select one or more files in Finder first."
        case .noTargets:
            return "No supported conversion fits the selected files."
        }
    }
}

/// Validates Finder Service requests: file URLs from the pasteboard, the
/// master and Finder Service switches, and at least one usable target.
public enum ConversionFinderService {
    public static func urls(fromFilenames filenames: [String]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for name in filenames {
            guard !name.isEmpty else { continue }
            let url = URL(fileURLWithPath: name).standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            result.append(url)
        }
        return result
    }

    public static func validate(
        urls: [URL],
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool
    ) -> Result<ConversionMenuPlan, FinderServiceError> {
        guard isSwitchOn("enabled"), isSwitchOn("entry.finderService") else {
            return .failure(.disabled)
        }
        let files = self.urls(fromFilenames: urls.map(\.path))
        guard !files.isEmpty else { return .failure(.noFiles) }
        guard let plan = ConversionMenuBuilder.donutPlan(
            for: files,
            engineAvailable: engineAvailable,
            isSwitchOn: isSwitchOn
        ), plan.isEnabled else {
            return .failure(.noTargets)
        }
        return .success(plan)
    }
}
