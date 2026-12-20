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
        isCancelling: Bool = false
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
    }

    public var sourceName: String { sourceURL.lastPathComponent }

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
        var candidate = directory.appendingPathComponent("\(base).\(ext)")
        var counter = 2
        while reserved.contains(candidate.standardizedFileURL.path) || fileExists(candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
