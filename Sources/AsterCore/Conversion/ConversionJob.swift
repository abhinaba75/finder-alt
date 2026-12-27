import Foundation

public enum ConversionJobState: String, Sendable {
    case queued
    case running
    case succeeded
    case failed
    case cancelled

    public var isActive: Bool { self == .queued || self == .running }
}

/// One conversion job tracked by `ConversionQueue` and shown in the
/// Conversions window.
public struct ConversionJob: Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceURL: URL
    public let targetFormatID: String
    public let targetName: String
    public var outputURL: URL
    public var state: ConversionJobState
    /// Progress from 0 to 1.
    public var fraction: Double
    public var error: String?
    public var errorCode: String?
    public var isCancelling: Bool
    /// Extra notice shown with a finished job, such as a Trash failure.
    public var notice: String?
    /// Sources in merge order when this job joins several files into one.
    public var batchSources: [URL]
    public var batchOrder: ConversionMergeOrder?

    public init(
        id: String,
        sourceURL: URL,
        targetFormatID: String,
        targetName: String,
        outputURL: URL,
        state: ConversionJobState = .queued,
        fraction: Double = 0,
        error: String? = nil,
        errorCode: String? = nil,
        isCancelling: Bool = false,
        notice: String? = nil,
        batchSources: [URL] = [],
        batchOrder: ConversionMergeOrder? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.targetFormatID = targetFormatID
        self.targetName = targetName
        self.outputURL = outputURL
        self.state = state
        self.fraction = fraction
        self.error = error
        self.errorCode = errorCode
        self.isCancelling = isCancelling
        self.notice = notice
        self.batchSources = batchSources
        self.batchOrder = batchOrder
    }

    public var sourceName: String { sourceURL.lastPathComponent }

    public var isBatch: Bool { batchSources.count > 1 }

    /// Job title shown in the Conversions window and history.
    public var displayName: String {
        if isBatch {
            return "\(batchSources.count) files → \(targetLabel)"
        }
        return "\(sourceName) → \(targetLabel)"
    }

    /// Sources in merge order for the Conversions window.
    public var mergeOrderNames: [String] {
        batchSources.map(\.lastPathComponent)
    }

    public var mergeOrderText: String {
        guard isBatch else { return "" }
        return mergeOrderNames.joined(separator: " → ")
    }

    public var targetLabel: String {
        outputURL.pathExtension.uppercased()
    }

    /// Short status line for the Conversions window.
    public var statusText: String {
        switch state {
        case .queued: return "Waiting"
        case .running: return isCancelling ? "Cancelling…" : "Converting… \(Int((fraction * 100).rounded()))%"
        case .succeeded: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Picks output file names next to the source without overwriting existing
/// files or other outputs in the same batch.
public enum ConversionOutputNaming {
    public static func outputURL(
        for source: URL,
        targetExtension: String,
        reserved: Set<String> = [],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let directory = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = targetExtension.lowercased()
        let reservedKeys = Set(reserved.map { ConversionPathIdentity.key(for: URL(fileURLWithPath: $0)) })
        let sourceKey = ConversionPathIdentity.key(for: source)
        var candidate = directory.appendingPathComponent("\(base).\(ext)")
        var counter = 2
        while reservedKeys.contains(ConversionPathIdentity.key(for: candidate))
            || ConversionPathIdentity.key(for: candidate) == sourceKey
            || fileExists(candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
