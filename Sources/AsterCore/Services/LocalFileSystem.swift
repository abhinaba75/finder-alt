import Foundation

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

public enum FileSystemError: LocalizedError, Sendable, Equatable {
    case notFound(String)
    case notDirectory(String)
    case permissionDenied(String)
    case notReadable(String)
    case alreadyExists(String)
    case invalidName(String)
    case cannotModify(String)
    case underlying(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let path): "“\(Self.display(path))” no longer exists."
        case .notDirectory(let path): "“\(Self.display(path))” is not a folder."
        case .permissionDenied: "You do not have permission to open this folder."
        case .notReadable(let path): "“\(Self.display(path))” cannot be read."
        case .alreadyExists(let name): "An item named “\(name)” already exists in this folder."
        case .invalidName(let reason): reason
        case .cannotModify(let path): "“\(Self.display(path))” cannot be changed."
        case .underlying(let message): message
        }
    }

    private static func display(_ path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty ? path : name
    }
}

/// Local, one-level and recursive file helpers with no UI dependencies.
public enum LocalFileSystem {
    #if canImport(Darwin)
    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
        .isReadableKey, .isWritableKey,
        .fileSizeKey, .contentModificationDateKey, .creationDateKey,
        .addedToDirectoryDateKey, .tagNamesKey
    ]
    #else
    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey,
        .fileSizeKey, .contentModificationDateKey, .creationDateKey
    ]
    #endif

    // MARK: Listing

    public static func contents(of directory: URL, includeHidden: Bool = false) throws -> [FileItem] {
        let url = directory.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw FileSystemError.notFound(url.path)
        }
        guard isDirectory.boolValue else {
            throw FileSystemError.notDirectory(url.path)
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw FileSystemError.permissionDenied(url.path)
        }

        do {
            let items = try CoordinatedFile.read(at: url) { () -> [FileItem] in
                let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
                let urls = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: resourceKeys,
                    options: options
                )
                return urls.map { makeItem(at: $0) }
            }
            if includeHidden { return items }
            return items.filter { !$0.isHidden }
        } catch {
            throw map(error, path: url.path)
        }
    }

    public static func makeItem(at url: URL) -> FileItem {
        let standardized = url.standardizedFileURL
        let values = try? standardized.resourceValues(forKeys: Set(resourceKeys))
        // The resource values already carry type, dates, size and permissions
        // on Darwin. Only fall back to a second stat when they are missing
        // (for example on platforms with a smaller URL resource key set).
        let needsAttributes = values == nil || (!(values?.isDirectory ?? false) && values?.fileSize == nil)
        let attributes = needsAttributes ? (try? FileManager.default.attributesOfItem(atPath: standardized.path)) : nil
        let resolvedIsLink = values?.isSymbolicLink ?? (attributes?[.type] as? FileAttributeType == .typeSymbolicLink) ?? false
        let resolvedIsDirectory = values?.isDirectory ?? (attributes?[.type] as? FileAttributeType == .typeDirectory) ?? false
        let isPackage: Bool = {
            #if canImport(Darwin)
            return values?.isPackage ?? false
            #else
            return false
            #endif
        }()
        let isHidden = (values?.isHidden ?? false) || standardized.lastPathComponent.hasPrefix(".")
        let sizeValue: Int64?
        if let resourceSize = values?.fileSize {
            sizeValue = Int64(resourceSize)
        } else {
            sizeValue = (attributes?[.size] as? NSNumber)?.int64Value
        }
        let rawSize: Int64? = (isDirectory && !isPackage) ? nil : sizeValue
        let modificationDate = values?.contentModificationDate ?? attributes?[.modificationDate] as? Date
        let creationDate = values?.creationDate ?? attributes?[.creationDate] as? Date
        let dateAdded: Date? = {
            #if canImport(Darwin)
            return values?.addedToDirectoryDate ?? creationDate
            #else
            return creationDate
            #endif
        }()
        let isReadable = values?.isReadable ?? FileManager.default.isReadableFile(atPath: standardized.path)
        let isWritable = values?.isWritable ?? FileManager.default.isWritableFile(atPath: standardized.path)
        let tags: [String] = {
            #if canImport(Darwin)
            return values?.tagNames ?? []
            #else
            return []
            #endif
        }()

        let name = displayName(for: standardized)
        return FileItem(
            url: standardized,
            name: name,
            isDirectory: resolvedIsDirectory,
            isPackage: isPackage,
            isSymbolicLink: resolvedIsLink,
            isHidden: isHidden,
            isReadable: isReadable,
            isWritable: isWritable,
            size: rawSize,
            modificationDate: modificationDate,
            creationDate: creationDate,
            dateAdded: dateAdded,
            kind: kindDescription(url: standardized, isDirectory: resolvedIsDirectory, isPackage: isPackage, isSymbolicLink: resolvedIsLink),
            tags: tags
        )
    }

    private static func displayName(for url: URL) -> String {
        let name = url.lastPathComponent
        if !name.isEmpty { return name }
        return url.path == "/" ? "/" : url.path
    }

    private final class KindCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]
        func value(for key: String, make: () -> String) -> String {
            lock.lock()
            if let cached = values[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()
            let made = make()
            lock.lock()
            if values.count > 512 { values.removeAll(keepingCapacity: true) }
            values[key] = made
            lock.unlock()
            return made
        }
    }

    private static let kindCache = KindCache()

    private static func kindDescription(url: URL, isDirectory: Bool, isPackage: Bool, isSymbolicLink: Bool) -> String {
        if isSymbolicLink { return "Symbolic Link" }
        if isPackage { return "Package" }
        if isDirectory { return "Folder" }
        let ext = url.pathExtension
        guard !ext.isEmpty else { return "Document" }
        let key = ext.lowercased()
        return kindCache.value(for: key) {
            #if canImport(UniformTypeIdentifiers)
            if let type = UTType(filenameExtension: ext) {
                return type.localizedDescription ?? "\(ext.uppercased()) file"
            }
            #endif
            return "\(ext.uppercased()) file"
        }
    }

    // MARK: Sorting and filtering

    public static func sort(_ items: [FileItem], by order: FileSortOrder) -> [FileItem] {
        items.sorted { lhs, rhs in
            if order.foldersFirst {
                let leftGroup = (lhs.isDirectory && !lhs.isPackage) ? 0 : 1
                let rightGroup = (rhs.isDirectory && !rhs.isPackage) ? 0 : 1
                if leftGroup != rightGroup { return leftGroup < rightGroup }
            }

            // Unknown size or date always sorts last, in either direction.
            switch order.field {
            case .size where lhs.size == nil || rhs.size == nil:
                if lhs.size == nil && rhs.size == nil { return compareNames(lhs, rhs, ascending: order.ascending) }
                return lhs.size != nil
            case .dateModified where lhs.modificationDate == nil || rhs.modificationDate == nil:
                if lhs.modificationDate == nil && rhs.modificationDate == nil {
                    return compareNames(lhs, rhs, ascending: order.ascending)
                }
                return lhs.modificationDate != nil
            case .dateAdded where lhs.dateAdded == nil || rhs.dateAdded == nil:
                if lhs.dateAdded == nil && rhs.dateAdded == nil {
                    return compareNames(lhs, rhs, ascending: order.ascending)
                }
                return lhs.dateAdded != nil
            case .tags where lhs.tags.isEmpty || rhs.tags.isEmpty:
                if lhs.tags.isEmpty && rhs.tags.isEmpty {
                    return compareNames(lhs, rhs, ascending: order.ascending)
                }
                return !lhs.tags.isEmpty
            default:
                break
            }

            let primary = comparePrimary(lhs, rhs, field: order.field)
            if primary != .orderedSame {
                return order.ascending ? primary == .orderedAscending : primary == .orderedDescending
            }
            return compareNames(lhs, rhs, ascending: order.ascending)
        }
    }

    private static func compareNames(_ lhs: FileItem, _ rhs: FileItem, ascending: Bool) -> Bool {
        let byName = lhs.name.localizedStandardCompare(rhs.name)
        if byName != .orderedSame {
            return ascending ? byName == .orderedAscending : byName == .orderedDescending
        }
        return lhs.url.path < rhs.url.path
    }

    private static func comparePrimary(_ lhs: FileItem, _ rhs: FileItem, field: SortField) -> ComparisonResult {
        switch field {
        case .name:
            return lhs.name.localizedStandardCompare(rhs.name)
        case .kind:
            return lhs.kind.localizedCaseInsensitiveCompare(rhs.kind)
        case .dateModified:
            return (lhs.modificationDate ?? .distantPast).compare(rhs.modificationDate ?? .distantPast)
        case .dateAdded:
            return (lhs.dateAdded ?? .distantPast).compare(rhs.dateAdded ?? .distantPast)
        case .tags:
            let left = lhs.tags.sorted().joined(separator: ", ")
            let right = rhs.tags.sorted().joined(separator: ", ")
            return left.localizedCaseInsensitiveCompare(right)
        case .size:
            let left = lhs.size ?? 0
            let right = rhs.size ?? 0
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        }
    }

    public static func filter(_ items: [FileItem], query: String) -> [FileItem] {
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return items }
        return items.filter { item in
            tokens.allSatisfy { item.name.localizedCaseInsensitiveContains($0) }
        }
    }

    public static func matches(name: String, query: String) -> Bool {
        let tokens = query.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return false }
        return tokens.allSatisfy { name.localizedCaseInsensitiveContains(String($0)) }
    }

    // MARK: Names

    /// Returns a name that does not exist in the item's current parent folder.
    public static func uniqueDestination(for url: URL, isDirectory: Bool) -> URL {
        let parent = url.deletingLastPathComponent()
        let candidateName = url.lastPathComponent
        if !FileManager.default.fileExists(atPath: url.path) { return url }

        let parts = splitName(candidateName, isDirectory: isDirectory)
        var counter = 2
        while true {
            let name = "\(parts.base) \(counter)\(parts.ext)"
            let candidate = parent.appendingPathComponent(name, isDirectory: isDirectory)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    public static func uniqueDestination(for url: URL, in directory: URL, isDirectory: Bool) -> URL {
        uniqueDestination(for: directory.appendingPathComponent(url.lastPathComponent, isDirectory: isDirectory), isDirectory: isDirectory)
    }

    private static func splitName(_ name: String, isDirectory: Bool) -> (base: String, ext: String) {
        if isDirectory { return (name, "") }
        let ns = name as NSString
        let ext = ns.pathExtension
        // A leading dot marks a hidden file, not an extension, unless there is
        // another dot after it (for example ".photo.png").
        if ext.isEmpty || (name.hasPrefix(".") && name.dropFirst().contains(".") == false) {
            return (name, "")
        }
        return (ns.deletingPathExtension, ".\(ext)")
    }

    /// Validates a single item name. Path separators and reserved names are rejected.
    public static func validate(name: String) throws -> String {
        if name.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw FileSystemError.invalidName("A name cannot be empty.")
        }
        if name == "." || name == ".." {
            throw FileSystemError.invalidName("That name is reserved.")
        }
        if name.contains("/") || name.contains(":") || name.contains("\0") {
            throw FileSystemError.invalidName("A name cannot contain “/” or “:”.")
        }
        if name.utf8.count > 255 {
            throw FileSystemError.invalidName("That name is too long.")
        }
        return name
    }

    // MARK: Mutations

    @discardableResult
    public static func createFolder(named name: String, in directory: URL) throws -> URL {
        let clean = try validate(name: name)
        let parent = directory.standardizedFileURL
        let destination = parent.appendingPathComponent(clean, isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            throw FileSystemError.alreadyExists(clean)
        }
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            return destination
        } catch {
            throw map(error, path: destination.path)
        }
    }

    @discardableResult
    public static func rename(at url: URL, to newName: String) throws -> URL {
        let clean = try validate(name: newName)
        let source = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw FileSystemError.notFound(source.path)
        }
        if clean == source.lastPathComponent { return source }

        let destination = source.deletingLastPathComponent().appendingPathComponent(clean)
        if FileManager.default.fileExists(atPath: destination.path) {
            // Permit a case-only rename on a case-insensitive volume. Other
            // collisions must be resolved by the user first.
            guard clean.caseInsensitiveCompare(source.lastPathComponent) == .orderedSame else {
                throw FileSystemError.alreadyExists(clean)
            }
            let temporary = source.deletingLastPathComponent()
                .appendingPathComponent(".aster-rename-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: source, to: temporary)
                do {
                    try FileManager.default.moveItem(at: temporary, to: destination)
                    return destination
                } catch {
                    try? FileManager.default.moveItem(at: temporary, to: source)
                    throw error
                }
            } catch {
                throw map(error, path: destination.path)
            }
        }

        do {
            try FileManager.default.moveItem(at: source, to: destination)
            return destination
        } catch {
            throw map(error, path: destination.path)
        }
    }

    @discardableResult
    public static func duplicate(at url: URL, isDirectory: Bool) throws -> URL {
        let source = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw FileSystemError.notFound(source.path)
        }
        let destination = uniqueDestination(for: source, isDirectory: isDirectory)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            throw map(error, path: destination.path)
        }
    }

    /// Moves one item to the system Trash. This never falls back to permanent deletion.
    @discardableResult
    public static func moveToTrash(at url: URL) throws -> URL? {
        let source = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw FileSystemError.notFound(source.path)
        }
        #if canImport(Darwin)
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: source, resultingItemURL: &resulting)
            return resulting as URL?
        } catch {
            throw map(error, path: source.path)
        }
        #else
        throw FileSystemError.cannotModify("The Trash is not available on this platform.")
        #endif
    }

    public static func freeSpace(at url: URL) -> Int64? {
        #if canImport(Darwin)
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage {
            return capacity
        }
        #endif
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
           let free = attributes[.systemFreeSize] as? NSNumber {
            return free.int64Value
        }
        return nil
    }

    public static func isSameItem(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.resolvingSymlinksInPath().path == rhs.standardizedFileURL.resolvingSymlinksInPath().path
    }

    public static func parentFolders(of url: URL) -> [URL] {
        var result: [URL] = []
        var current = url.standardizedFileURL
        while true {
            result.append(current)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path || parent.path.isEmpty { break }
            current = parent
        }
        return result.reversed()
    }

    // MARK: Errors

    public static func map(_ error: Error, path: String? = nil) -> FileSystemError {
        if let known = error as? FileSystemError { return known }
        let nsError = error as NSError
        let posix = (error as? POSIXError)?.code
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileNoSuchFileError: return .notFound(path ?? "")
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError: return .permissionDenied(path ?? "")
            case NSFileWriteFileExistsError: return .alreadyExists(URL(fileURLWithPath: path ?? "").lastPathComponent)
            case NSFileReadUnknownError, NSFileReadInvalidFileNameError: return .notReadable(path ?? "")
            case NSFileWriteUnknownError, NSFileWriteInvalidFileNameError, NSFileWriteVolumeReadOnlyError:
                return .cannotModify(path ?? "")
            default: break
            }
        }
        if let posix {
            switch posix {
            case .ENOENT, .ENOTDIR: return .notFound(path ?? "")
            case .EACCES, .EPERM, .EROFS: return .permissionDenied(path ?? "")
            case .EEXIST: return .alreadyExists(URL(fileURLWithPath: path ?? "").lastPathComponent)
            case .ENOSPC: return .underlying("The disk is full.")
            case .ENAMETOOLONG: return .invalidName("That name is too long.")
            default: break
            }
        }
        return .underlying(nsError.localizedDescription)
    }
}
