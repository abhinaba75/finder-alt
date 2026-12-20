import Foundation

/// One item in a folder listing.
///
/// Values are snapshots. Callers must reload an item before an action that
/// depends on its size, date, kind or permissions.
public struct FileItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymbolicLink: Bool
    public let isHidden: Bool
    public let isReadable: Bool
    public let isWritable: Bool
    public let size: Int64?
    public let modificationDate: Date?
    public let creationDate: Date?
    public let kind: String
    public let tags: [String]

    public var id: String { url.standardizedFileURL.path }
    public var isBrowsableDirectory: Bool { isDirectory && !isPackage && !isSymbolicLink }
    public var parentURL: URL { url.deletingLastPathComponent() }

    public init(
        url: URL,
        name: String? = nil,
        isDirectory: Bool = false,
        isPackage: Bool = false,
        isSymbolicLink: Bool = false,
        isHidden: Bool = false,
        isReadable: Bool = true,
        isWritable: Bool = true,
        size: Int64? = nil,
        modificationDate: Date? = nil,
        creationDate: Date? = nil,
        kind: String = "File",
        tags: [String] = []
    ) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymbolicLink = isSymbolicLink
        self.isHidden = isHidden
        self.isReadable = isReadable
        self.isWritable = isWritable
        self.size = size
        self.modificationDate = modificationDate
        self.creationDate = creationDate
        self.kind = kind
        self.tags = tags
    }
}

public enum SortField: String, CaseIterable, Sendable {
    case name
    case dateModified
    case size
    case kind
}

public struct FileSortOrder: Equatable, Sendable {
    public var field: SortField
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(field: SortField = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.field = field
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    public var isDefault: Bool {
        field == .name && ascending && foldersFirst
    }
}
