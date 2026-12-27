import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum TransferOperation: String, Sendable {
    case copy
    case move
}

public enum ConflictResolution: Sendable, Equatable {
    case keepBoth
    case skip
    case cancel
}

public struct TransferConflict: Sendable, Equatable {
    public let sourceURL: URL
    public let destinationURL: URL
    public let isDirectory: Bool

    public init(sourceURL: URL, destinationURL: URL, isDirectory: Bool) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.isDirectory = isDirectory
    }
}

public struct TransferProgress: Sendable, Equatable {
    public let completedItems: Int
    public let totalItems: Int
    public let completedBytes: Int64
    public let totalBytes: Int64
    public let currentItemName: String?

    public var fractionCompleted: Double? {
        if totalBytes > 0 {
            return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
        }
        if totalItems > 0 {
            return min(1, max(0, Double(completedItems) / Double(totalItems)))
        }
        return nil
    }

    public init(completedItems: Int, totalItems: Int, completedBytes: Int64, totalBytes: Int64, currentItemName: String? = nil) {
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.currentItemName = currentItemName
    }
}

public enum TransferIssueKind: String, Sendable, Hashable {
    case fileSystem
    case sourceChanged
    case sourceNotRemoved
}

public struct TransferIssue: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: TransferIssueKind
    public let sourceURL: URL
    public let destinationURL: URL?
    public let message: String

    public init(id: UUID = UUID(), kind: TransferIssueKind, sourceURL: URL, destinationURL: URL?, message: String) {
        self.id = id
        self.kind = kind
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.message = message
    }
}

public struct TransferCompletion: Equatable, Sendable {
    public let sourceURL: URL
    public let destinationURL: URL

    public init(sourceURL: URL, destinationURL: URL) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
    }
}

public struct TransferSummary: Sendable {
    public let operation: TransferOperation
    public let completed: [URL]
    public let completedPairs: [TransferCompletion]
    public let skipped: [URL]
    public let failures: [TransferIssue]
    public let warnings: [TransferIssue]
    public let cancelled: Bool

    public var didFail: Bool { !failures.isEmpty }
    public var isCompleteSuccess: Bool { failures.isEmpty && !cancelled && warnings.isEmpty }
}

public struct TransferCallbacks: Sendable {
    public var onProgress: @Sendable (TransferProgress) async -> Void
    public var onConflict: @Sendable (TransferConflict) async -> ConflictResolution

    public init(
        onProgress: @escaping @Sendable (TransferProgress) async -> Void = { _ in },
        onConflict: @escaping @Sendable (TransferConflict) async -> ConflictResolution = { _ in .skip }
    ) {
        self.onProgress = onProgress
        self.onConflict = onConflict
    }
}

public enum TransferError: LocalizedError, Equatable, Sendable {
    case destinationNotFound(String)
    case destinationNotDirectory(String)
    case destinationNotWritable(String)
    case destinationInsideSource(String)
    case sourceUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .destinationNotFound: "The destination folder no longer exists."
        case .destinationNotDirectory: "The destination is not a folder."
        case .destinationNotWritable: "The destination folder is read-only."
        case .destinationInsideSource: "A folder cannot be copied or moved into itself."
        case .sourceUnavailable(let name): "“\(name)” is no longer available."
        }
    }
}

private enum TransferRunError: LocalizedError {
    case sourceChanged(String)
    case sourceUnavailable(String)
    case couldNotCreate(String)
    case alreadyExists(String)
    case unsupportedItem(String)
    case incompleteWrite(String)
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .sourceChanged(let name): "“\(name)” changed during the transfer. The source was kept."
        case .sourceUnavailable(let name): "“\(name)” is no longer available."
        case .couldNotCreate(let name): "A temporary copy of “\(name)” could not be created."
        case .alreadyExists(let name): "An item named “\(name)” already exists in the destination."
        case .unsupportedItem(let name): "“\(name)” is not a regular file, folder or link."
        case .incompleteWrite(let name): "The copy of “\(name)” is incomplete."
        case .verificationFailed(let name): "The copy of “\(name)” did not match the source."
        }
    }
}

/// Copies and moves local items with conflict checks, temporary staging and
/// progress. The original is kept when a result is uncertain.
public enum TransferService {
    /// Validates the destination and runs a transfer. The returned summary
    /// includes item failures and cancellation; only invalid requests throw.
    public static func transfer(
        sources: [URL],
        destinationDirectory: URL,
        operation: TransferOperation,
        verifyContents: Bool = false,
        callbacks: TransferCallbacks = TransferCallbacks()
    ) async throws -> TransferSummary {
        let destination = destinationDirectory.standardizedFileURL
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: destination.path, isDirectory: &isDirectory) else {
            throw TransferError.destinationNotFound(destination.lastPathComponent)
        }
        guard isDirectory.boolValue else {
            throw TransferError.destinationNotDirectory(destination.lastPathComponent)
        }
        guard fm.isWritableFile(atPath: destination.path) else {
            throw TransferError.destinationNotWritable(destination.lastPathComponent)
        }

        let uniqueSources = normalizedTopLevelSources(sources)
        let resolvedDestination = destination.resolvingSymlinksInPath()
        let resolvedDestinationComponents = resolvedDestination.pathComponents

        for source in uniqueSources {
            let standardized = source.standardizedFileURL
            guard fm.fileExists(atPath: standardized.path) else {
                throw TransferError.sourceUnavailable(standardized.lastPathComponent)
            }
            let item = LocalFileSystem.makeItem(at: standardized)
            if item.isDirectory, !item.isSymbolicLink {
                let resolvedSource = standardized.resolvingSymlinksInPath().pathComponents
                if resolvedDestinationComponents.count >= resolvedSource.count,
                   Array(resolvedDestinationComponents.prefix(resolvedSource.count)) == resolvedSource {
                    throw TransferError.destinationInsideSource(standardized.lastPathComponent)
                }
            }
        }

        let run = TransferRun(
            destination: destination,
            operation: operation,
            verifyContents: verifyContents,
            callbacks: callbacks
        )
        return await run.run(sources: uniqueSources)
    }

    /// Drops duplicate sources and items whose parent folder is also selected.
    public static func normalizedTopLevelSources(_ sources: [URL]) -> [URL] {
        var seen = Set<String>()
        let unique = sources
            .map { $0.standardizedFileURL }
            .filter { seen.insert($0.path).inserted }

        let directoryPaths = unique
            .filter { itemIsRealDirectory($0) }
            .map { $0.path.hasSuffix("/") ? $0.path : $0.path + "/" }

        return unique.filter { url in
            !directoryPaths.contains { directory in
                url.path.hasPrefix(directory) && url.path != String(directory.dropLast())
            }
        }
    }

    private static func itemIsRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}

private actor TransferRun {
    private struct Workload: Sendable {
        let url: URL
        let itemCount: Int
        let byteCount: Int64
        let isDirectory: Bool
        let isSymbolicLink: Bool
    }

    private struct FileSnapshot: Equatable {
        let type: FileAttributeType?
        let size: Int64?
        let modificationDate: Date?
        let permissions: Int?
    }

    private struct SourceEntry: Equatable {
        let path: String
        let snapshot: FileSnapshot
        let linkTarget: String?
    }

    private final class SourceManifest {
        private var entries: [SourceEntry] = []

        func record(_ entry: SourceEntry) {
            entries.append(entry)
        }

        func sortedEntries() -> [SourceEntry] {
            entries.sorted { $0.path < $1.path }
        }
    }

    private let destination: URL
    private let operation: TransferOperation
    private let verifyContents: Bool
    private let callbacks: TransferCallbacks

    private var totalItems = 0
    private var totalBytes: Int64 = 0
    private var processedItems = 0
    private var processedBytes: Int64 = 0
    private var lastProgressEmit = Date.distantPast
    private var currentName: String?

    private var completed: [URL] = []
    private var completedPairs: [TransferCompletion] = []
    private var skipped: [URL] = []
    private var failures: [TransferIssue] = []
    private var warnings: [TransferIssue] = []
    private var cancelled = false

    private let chunkSize = 1024 * 1024

    init(destination: URL, operation: TransferOperation, verifyContents: Bool, callbacks: TransferCallbacks) {
        self.destination = destination
        self.operation = operation
        self.verifyContents = verifyContents
        self.callbacks = callbacks
    }

    func run(sources: [URL]) async -> TransferSummary {
        var plans: [Workload] = []

        for source in sources {
            do {
                let plan = try await estimate(source)
                plans.append(plan)
                totalItems += plan.itemCount
                totalBytes += plan.byteCount
            } catch is CancellationError {
                cancelled = true
                break
            } catch {
                failures.append(issue(error, source: source, kind: .fileSystem))
            }
        }

        await emitProgress(force: true)
        printIfDebug("Planning complete: \(totalItems) items, \(totalBytes) bytes")

        if !cancelled {
            for plan in plans {
                if Task.isCancelled {
                    cancelled = true
                    break
                }
                currentName = plan.url.lastPathComponent
                await emitProgress(force: true)
                do {
                    try await processTopLevel(plan)
                } catch is CancellationError {
                    cancelled = true
                    break
                } catch {
                    failures.append(issue(error, source: plan.url, kind: failureKind(error)))
                }
            }
        }

        currentName = nil
        await emitProgress(force: true)
        return TransferSummary(
            operation: operation,
            completed: completed,
            completedPairs: completedPairs,
            skipped: skipped,
            failures: failures,
            warnings: warnings,
            cancelled: cancelled
        )
    }

    // MARK: Planning

    private func estimate(_ source: URL) async throws -> Workload {
        try Task.checkCancellation()
        guard let snapshot = fileSnapshot(at: source) else {
            throw TransferRunError.sourceUnavailable(source.lastPathComponent)
        }
        let isLink = snapshot.type == .typeSymbolicLink
        let isDirectory = snapshot.type == .typeDirectory
        var items = 1
        var bytes: Int64 = (!isDirectory && !isLink) ? max(0, snapshot.size ?? 0) : 0

        if isDirectory && !isLink {
            let children = try LocalFileSystem.contents(of: source, includeHidden: true)
            for child in children {
                let childPlan = try await estimate(child.url)
                items += childPlan.itemCount
                bytes += childPlan.byteCount
            }
        }
        return Workload(
            url: source,
            itemCount: items,
            byteCount: bytes,
            isDirectory: isDirectory,
            isSymbolicLink: isLink
        )
    }

    // MARK: Top-level item

    private func processTopLevel(_ plan: Workload) async throws {
        let source = plan.url
        let initialDestination = destination.appendingPathComponent(
            source.lastPathComponent,
            isDirectory: plan.isDirectory
        )

        guard let freeDestination = try await chooseDestination(
            source: source,
            initialDestination: initialDestination,
            isDirectory: plan.isDirectory
        ) else {
            skipped.append(source)
            advance(items: plan.itemCount, bytes: plan.byteCount)
            await emitProgress(force: true)
            return
        }

        if operation == .move, isSameVolume(source, destination) {
            // Fast path: one rename, only when source and destination share a
            // device. If it fails, fall back to a staged copy and remove the
            // source only after publishing.
            do {
                try FileManager.default.moveItem(at: source, to: freeDestination)
                completed.append(freeDestination)
                completedPairs.append(TransferCompletion(sourceURL: source, destinationURL: freeDestination))
                advance(items: plan.itemCount, bytes: plan.byteCount)
                await emitProgress(force: true)
                return
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if !FileManager.default.fileExists(atPath: source.path) {
                    // The source vanished after the attempt. Do not guess.
                    throw TransferRunError.sourceChanged(source.lastPathComponent)
                }
                // Continue with staged copy. A racing destination is checked again.
            }
        }
        // Cross-volume moves skip the rename attempt. FileManager.moveItem
        // copies and then deletes when devices differ, which would bypass
        // progress, cancellation, verification and source-change checks.

        let stageURL = destination.appendingPathComponent(".aster-\(UUID().uuidString).partial")
        var removeStage = true
        defer {
            if removeStage { try? FileManager.default.removeItem(at: stageURL) }
        }

        let manifest: SourceManifest? = operation == .move ? SourceManifest() : nil

        if plan.isSymbolicLink {
            let snapshot = fileSnapshot(at: source)
            let linkTarget = try copySymbolicLink(from: source, to: stageURL)
            if let snapshot {
                manifest?.record(SourceEntry(path: "", snapshot: snapshot, linkTarget: linkTarget))
            }
            advance(items: 1)
        } else if plan.isDirectory {
            let snapshot = fileSnapshot(at: source)
            try FileManager.default.createDirectory(at: stageURL, withIntermediateDirectories: false)
            if let snapshot {
                manifest?.record(SourceEntry(path: "", snapshot: snapshot, linkTarget: nil))
            }
            try await populateDirectory(source: source, destination: stageURL, manifest: manifest, relativePath: "")
            if let snapshot {
                applyAttributes(from: snapshot, to: stageURL)
            }
        } else {
            let copied = try await copyRegularFile(from: source, to: stageURL)
            manifest?.record(SourceEntry(path: "", snapshot: copied, linkTarget: nil))
        }

        try Task.checkCancellation()

        // The destination can change while an item is staged. Check the
        // resolved target again immediately before publishing.
        guard let finalDestination = try await chooseDestination(
            source: source,
            initialDestination: freeDestination,
            isDirectory: plan.isDirectory
        ) else {
            skipped.append(source)
            advance(items: plan.itemCount, bytes: plan.byteCount)
            await emitProgress(force: true)
            return
        }

        do {
            try FileManager.default.moveItem(at: stageURL, to: finalDestination)
            removeStage = false
        } catch {
            throw error
        }

        if plan.isDirectory {
            advance(items: 1)
        }
        completed.append(finalDestination)
        completedPairs.append(TransferCompletion(sourceURL: source, destinationURL: finalDestination))
        await emitProgress(force: true)

        if operation == .move {
            if let manifest {
                switch checkSourceMetadata(source, manifest: manifest) {
                case .missing:
                    // The source disappeared after publishing; there is nothing to remove.
                    return
                case .unverifiable:
                    await warnKeptSource(
                        kind: .sourceNotRemoved,
                        message: "Copied, but the original was kept because it could not be verified.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                case .changed:
                    await warnKeptSource(
                        kind: .sourceChanged,
                        message: "Copied, but the original was kept because it changed during the move.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                case .matches:
                    break
                }
                let contentCheck: SourceContentCheck
                do {
                    contentCheck = try sourceContentsMatchPublished(
                        source: source,
                        destination: finalDestination,
                        manifest: manifest
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    contentCheck = .unverifiable
                }
                switch contentCheck {
                case .match:
                    break
                case .changed:
                    await warnKeptSource(
                        kind: .sourceChanged,
                        message: "Copied, but the original was kept because it changed during the move.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                case .unverifiable:
                    await warnKeptSource(
                        kind: .sourceNotRemoved,
                        message: "Copied, but the original was kept because it could not be verified.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                }
                switch checkSourceMetadata(source, manifest: manifest) {
                case .missing:
                    return
                case .unverifiable:
                    await warnKeptSource(
                        kind: .sourceNotRemoved,
                        message: "Copied, but the original was kept because it could not be verified.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                case .changed:
                    await warnKeptSource(
                        kind: .sourceChanged,
                        message: "Copied, but the original was kept because it changed during the move.",
                        source: source,
                        destination: finalDestination
                    )
                    return
                case .matches:
                    break
                }
            }
            do {
                try FileManager.default.removeItem(at: source)
            } catch {
                warnings.append(
                    TransferIssue(
                        kind: .sourceNotRemoved,
                        sourceURL: source,
                        destinationURL: finalDestination,
                        message: "Copied, but the original was kept: \(error.localizedDescription)"
                    )
                )
                await emitProgress(force: true)
            }
        }
    }

    private func chooseDestination(
        source: URL,
        initialDestination: URL,
        isDirectory: Bool
    ) async throws -> URL? {
        let fm = FileManager.default
        var candidate = initialDestination
        while fm.fileExists(atPath: candidate.path) {
            let resolution = await callbacks.onConflict(
                TransferConflict(sourceURL: source, destinationURL: candidate, isDirectory: isDirectory)
            )
            try Task.checkCancellation()
            switch resolution {
            case .skip:
                return nil
            case .cancel:
                throw CancellationError()
            case .keepBoth:
                candidate = LocalFileSystem.uniqueDestination(for: candidate, isDirectory: isDirectory)
            }
        }
        return candidate
    }

    // MARK: Directory content

    private func populateDirectory(
        source: URL,
        destination: URL,
        manifest: SourceManifest?,
        relativePath: String
    ) async throws {
        let fm = FileManager.default
        let before = directoryModificationDate(source)
        let children = try LocalFileSystem.contents(of: source, includeHidden: true)

        for child in children {
            try Task.checkCancellation()
            currentName = child.name
            let target = destination.appendingPathComponent(child.name, isDirectory: child.isDirectory)
            let childRelativePath = relativePath.isEmpty ? child.name : relativePath + "/" + child.name
            if pathExists(at: target) {
                throw TransferRunError.alreadyExists(child.name)
            }
            let snapshot = fileSnapshot(at: child.url)

            if child.isSymbolicLink || snapshot?.type == .typeSymbolicLink {
                let linkTarget = try copySymbolicLink(from: child.url, to: target)
                if let snapshot {
                    manifest?.record(SourceEntry(path: childRelativePath, snapshot: snapshot, linkTarget: linkTarget))
                }
                advance(items: 1)
            } else if child.isDirectory || snapshot?.type == .typeDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                if let snapshot {
                    manifest?.record(SourceEntry(path: childRelativePath, snapshot: snapshot, linkTarget: nil))
                }
                try await populateDirectory(
                    source: child.url,
                    destination: target,
                    manifest: manifest,
                    relativePath: childRelativePath
                )
                if let snapshot {
                    applyAttributes(from: snapshot, to: target)
                }
                advance(items: 1)
            } else if snapshot?.type == .typeRegular {
                let copied = try await copyRegularFile(from: child.url, to: target)
                manifest?.record(SourceEntry(path: childRelativePath, snapshot: copied, linkTarget: nil))
            } else {
                throw TransferRunError.unsupportedItem(child.name)
            }
            await emitProgress(force: false)
        }

        let after = directoryModificationDate(source)
        if before != after {
            throw TransferRunError.sourceChanged(source.lastPathComponent)
        }
    }

    // MARK: Bytes and links

    @discardableResult
    private func copyRegularFile(from source: URL, to destination: URL) async throws -> FileSnapshot {
        guard let before = fileSnapshot(at: source) else {
            throw TransferRunError.sourceUnavailable(source.lastPathComponent)
        }
        guard before.type == .typeRegular else {
            throw TransferRunError.unsupportedItem(source.lastPathComponent)
        }
        let descriptor = destination.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        }
        guard descriptor >= 0 else {
            if errno == EEXIST {
                throw TransferRunError.alreadyExists(source.lastPathComponent)
            }
            throw TransferRunError.couldNotCreate(source.lastPathComponent)
        }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let input = try FileHandle(forReadingFrom: source)
        defer {
            try? input.close()
            try? output.close()
        }

        var written: Int64 = 0
        while true {
            try Task.checkCancellation()
            let data = try input.read(upToCount: chunkSize) ?? Data()
            if data.isEmpty { break }
            try output.write(contentsOf: data)
            written += Int64(data.count)
            advance(bytes: Int64(data.count))
            // Emit the first chunk immediately so the interface can show
            // progress and cancellation can act during a large file.
            await emitProgress(force: written <= Int64(chunkSize))
        }
        try output.synchronize()
        try output.close()
        try input.close()

        guard let after = fileSnapshot(at: source) else {
            throw TransferRunError.sourceUnavailable(source.lastPathComponent)
        }
        if before.size != after.size || before.modificationDate != after.modificationDate {
            throw TransferRunError.sourceChanged(source.lastPathComponent)
        }
        if let expected = before.size, expected != written {
            throw TransferRunError.incompleteWrite(source.lastPathComponent)
        }
        if verifyContents {
            let equal = try filesHaveEqualBytes(source, destination)
            guard equal else {
                throw TransferRunError.verificationFailed(source.lastPathComponent)
            }
            guard let afterVerification = fileSnapshot(at: source),
                  afterVerification.size == before.size,
                  afterVerification.modificationDate == before.modificationDate else {
                throw TransferRunError.sourceChanged(source.lastPathComponent)
            }
        }

        applyAttributes(from: before, to: destination)
        advance(items: 1)
        return before
    }

    @discardableResult
    private func copySymbolicLink(from source: URL, to destination: URL) throws -> String {
        let fm = FileManager.default
        let linkTarget = try fm.destinationOfSymbolicLink(atPath: source.path)
        do {
            try fm.createSymbolicLink(atPath: destination.path, withDestinationPath: linkTarget)
        } catch {
            if pathExists(at: destination) {
                throw TransferRunError.alreadyExists(source.lastPathComponent)
            }
            throw error
        }
        return linkTarget
    }

    private func filesHaveEqualBytes(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let left = try FileHandle(forReadingFrom: lhs)
        let right = try FileHandle(forReadingFrom: rhs)
        defer {
            try? left.close()
            try? right.close()
        }
        while true {
            try Task.checkCancellation()
            let a = try left.read(upToCount: chunkSize) ?? Data()
            let b = try right.read(upToCount: chunkSize) ?? Data()
            if a != b { return false }
            if a.isEmpty { return true }
        }
    }

    private func applyAttributes(from snapshot: FileSnapshot, to destination: URL) {
        var selected: [FileAttributeKey: Any] = [:]
        if let permissions = snapshot.permissions {
            selected[.posixPermissions] = permissions
        }
        if let modified = snapshot.modificationDate {
            selected[.modificationDate] = modified
        }
        if !selected.isEmpty {
            try? FileManager.default.setAttributes(selected, ofItemAtPath: destination.path)
        }
    }

    // MARK: Metadata snapshots

    private func fileSnapshot(at url: URL) -> FileSnapshot? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let type = attributes[.type] as? FileAttributeType
        let size = (attributes[.size] as? NSNumber)?.int64Value
        let modified = attributes[.modificationDate] as? Date
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        return FileSnapshot(type: type, size: size, modificationDate: modified, permissions: permissions)
    }

    private func pathExists(at url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private func directoryModificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private enum SourcePresence {
        case present
        case missing
        case unreadable
    }

    private enum SourceMetadataCheck {
        case matches
        case missing
        case changed
        case unverifiable
    }

    private func checkSourceMetadata(_ source: URL, manifest: SourceManifest) -> SourceMetadataCheck {
        switch sourcePresence(at: source) {
        case .missing:
            return .missing
        case .unreadable:
            return .unverifiable
        case .present:
            guard let current = currentManifest(at: source) else { return .unverifiable }
            return current == manifest.sortedEntries() ? .matches : .changed
        }
    }

    private func sourcePresence(at url: URL) -> SourcePresence {
        #if canImport(Darwin) || canImport(Glibc)
        var info = stat()
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &info)
        }
        if result == 0 { return .present }
        switch errno {
        case ENOENT, ENOTDIR:
            return .missing
        default:
            return .unreadable
        }
        #else
        return FileManager.default.fileExists(atPath: url.path) ? .present : .missing
        #endif
    }

    private func warnKeptSource(
        kind: TransferIssueKind,
        message: String,
        source: URL,
        destination: URL
    ) async {
        warnings.append(
            TransferIssue(
                kind: kind,
                sourceURL: source,
                destinationURL: destination,
                message: message
            )
        )
        await emitProgress(force: true)
    }

    private func currentManifest(at source: URL) -> [SourceEntry]? {
        guard let snapshot = fileSnapshot(at: source) else { return nil }
        var entries: [SourceEntry] = []
        guard appendManifestEntries(for: source, relativePath: "", snapshot: snapshot, to: &entries) else {
            return nil
        }
        return entries.sorted { $0.path < $1.path }
    }

    private enum SourceContentCheck {
        case match
        case changed
        case unverifiable
    }

    private func sourceContentsMatchPublished(
        source: URL,
        destination: URL,
        manifest: SourceManifest
    ) throws -> SourceContentCheck {
        for entry in manifest.sortedEntries() where entry.snapshot.type == .typeRegular {
            let sourceURL = relativeURL(base: source, path: entry.path)
            let destinationURL = relativeURL(base: destination, path: entry.path)
            do {
                if try !filesHaveEqualBytes(sourceURL, destinationURL) {
                    return .changed
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .unverifiable
            }
        }
        return .match
    }

    private func relativeURL(base: URL, path: String) -> URL {
        guard !path.isEmpty else { return base }
        return path.split(separator: "/").reduce(base) { url, component in
            url.appendingPathComponent(String(component))
        }
    }

    private func appendManifestEntries(
        for url: URL,
        relativePath: String,
        snapshot: FileSnapshot,
        to entries: inout [SourceEntry]
    ) -> Bool {
        let linkTarget: String?
        if snapshot.type == .typeSymbolicLink {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else {
                return false
            }
            linkTarget = target
        } else {
            linkTarget = nil
        }
        entries.append(SourceEntry(path: relativePath, snapshot: snapshot, linkTarget: linkTarget))
        if snapshot.type == .typeDirectory {
            guard let children = try? LocalFileSystem.contents(of: url, includeHidden: true) else {
                return false
            }
            for child in children {
                guard let childSnapshot = fileSnapshot(at: child.url) else { return false }
                let childPath = relativePath.isEmpty ? child.name : relativePath + "/" + child.name
                if !appendManifestEntries(for: child.url, relativePath: childPath, snapshot: childSnapshot, to: &entries) {
                    return false
                }
            }
        }
        return true
    }

    /// True when both paths are on the same mounted device, so renaming the
    /// source to the destination is a fast, atomic move. The destination is
    /// resolved so a symlink to another volume is not treated as local.
    private func isSameVolume(_ source: URL, _ destination: URL) -> Bool {
        #if canImport(Darwin) || canImport(Glibc)
        guard let left = deviceID(at: source, followSymlinks: false),
              let right = deviceID(at: destination, followSymlinks: true) else { return false }
        return left == right
        #else
        return false
        #endif
    }

    #if canImport(Darwin) || canImport(Glibc)
    private func deviceID(at url: URL, followSymlinks: Bool) -> UInt64? {
        var info = stat()
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            if followSymlinks {
                return stat(path, &info)
            }
            return lstat(path, &info)
        }
        guard result == 0 else { return nil }
        return UInt64(info.st_dev)
    }
    #endif

    // MARK: Counters and reporting

    private func advance(items: Int = 0, bytes: Int64 = 0) {
        processedItems += items
        processedBytes += bytes
    }

    private func emitProgress(force: Bool) async {
        let now = Date()
        if !force, now.timeIntervalSince(lastProgressEmit) < 0.08 { return }
        lastProgressEmit = now
        let progress = TransferProgress(
            completedItems: min(processedItems, max(totalItems, processedItems)),
            totalItems: max(totalItems, processedItems),
            completedBytes: min(processedBytes, max(totalBytes, processedBytes)),
            totalBytes: max(totalBytes, processedBytes),
            currentItemName: currentName
        )
        await callbacks.onProgress(progress)
    }

    private func failureKind(_ error: Error) -> TransferIssueKind {
        if case TransferRunError.sourceChanged = error { return .sourceChanged }
        return .fileSystem
    }

    private func issue(_ error: Error, source: URL, kind: TransferIssueKind) -> TransferIssue {
        TransferIssue(
            kind: kind,
            sourceURL: source,
            destinationURL: nil,
            message: error.localizedDescription
        )
    }

    private func printIfDebug(_ message: String) {
        #if DEBUG
        _ = message
        #endif
    }
}
