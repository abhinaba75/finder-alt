import Foundation

/// One JSON line sent to the AsterConvert helper.
public struct ConversionHelperRequest: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case convert
        case merge
        case cancel
    }

    public var type: String
    public var id: String
    public var source: String?
    public var sources: [String]?
    public var target: String?
    public var output: String?
    public var quality: Double?
    public var maxHeight: Int?

    public init(
        type: Kind,
        id: String,
        source: String? = nil,
        sources: [String]? = nil,
        target: String? = nil,
        output: String? = nil,
        quality: Double? = nil,
        maxHeight: Int? = nil
    ) {
        self.type = type.rawValue
        self.id = id
        self.source = source
        self.sources = sources
        self.target = target
        self.output = output
        self.quality = quality
        self.maxHeight = maxHeight
    }
}

/// One JSON line sent back by the AsterConvert helper.
public struct ConversionHelperEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case progress
        case result
    }

    public enum Status: String, Codable, Sendable {
        case succeeded
        case cancelled
        case failed
    }

    public var type: String
    public var id: String
    public var fraction: Double?
    public var message: String?
    public var status: String?
    public var output: String?
    public var error: String?
    public var code: String?

    public init(type: Kind, id: String, fraction: Double? = nil, message: String? = nil, status: Status? = nil, output: String? = nil, error: String? = nil, code: String? = nil) {
        self.type = type.rawValue
        self.id = id
        self.fraction = fraction
        self.message = message
        self.status = status?.rawValue
        self.output = output
        self.error = error
        self.code = code
    }
}

/// Error codes the helper uses in result events.
public enum ConversionErrorCode: String, Sendable {
    case unsupported
    case cancelled
    case unreadable = "read"
    case unwritable = "write"
    case invalid
    case unavailable
    case helper
}

/// Splits a byte stream into newline-terminated JSON lines. Handles partial
/// lines that arrive across several reads.
public struct JSONLineBuffer: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = buffer[buffer.startIndex..<newline]
            if line.last == 0x0D {
                line = line.dropLast()
            }
            if !line.isEmpty {
                lines.append(Data(line))
            }
            buffer = buffer[buffer.index(after: newline)...]
        }
        return lines
    }
}

/// Writes the helper's JSON lines to standard output without mixing bytes
/// from concurrent jobs.
public final class JSONLineWriter {
    private let lock = NSLock()
    private let handle: FileHandle

    public init(handle: FileHandle = .standardOutput) {
        self.handle = handle
    }

    public func send(_ event: ConversionHelperEvent) {
        let encoder = JSONEncoder()
        guard var data = try? encoder.encode(event) else { return }
        data.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        try? handle.write(contentsOf: data)
    }
}
