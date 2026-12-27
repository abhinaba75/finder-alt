import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Keyboard modifier that changes a drag-and-drop operation.
public enum DropModifier: Sendable, Equatable {
    case none
    case copy
    case move
}

/// One source item and the operation chosen for it.
public struct DropAction: Equatable, Sendable {
    public let source: URL
    public let operation: TransferOperation

    public init(source: URL, operation: TransferOperation) {
        self.source = source
        self.operation = operation
    }
}

public struct DropPlan: Equatable, Sendable {
    public let destinationDirectory: URL
    public let actions: [DropAction]
    /// Sources that would be moved into the folder they already live in.
    public let skipped: [URL]

    public var isEmpty: Bool { actions.isEmpty }
    public var hasCopy: Bool { actions.contains { $0.operation == .copy } }
    public var hasMove: Bool { actions.contains { $0.operation == .move } }
}

public enum DropPlanError: LocalizedError, Equatable, Sendable {
    case noItems
    case destinationNotDirectory(String)
    case destinationInsideSource(String)

    public var errorDescription: String? {
        switch self {
        case .noItems:
            return "No files or folders were dropped."
        case .destinationNotDirectory(let name):
            return "“\(name)” is not a folder."
        case .destinationInsideSource(let name):
            return "“\(name)” cannot be dropped into itself or one of its own folders."
        }
    }
}

/// Decides copy versus move for a drop, following Finder behaviour:
/// dragging inside one volume moves by default, dragging to another volume
/// copies by default, Option forces copy and Command forces move.
public enum DropPlanner {
    public static func plan(
        sources: [URL],
        destinationDirectory: URL,
        modifier: DropModifier,
        sameVolume: (URL, URL) -> Bool = DropPlanner.defaultSameVolume
    ) throws -> DropPlan {
        let destination = destinationDirectory.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DropPlanError.destinationNotDirectory(destination.lastPathComponent)
        }

        let unique = TransferService.normalizedTopLevelSources(sources)
        guard !unique.isEmpty else { throw DropPlanError.noItems }

        let resolvedDestination = destination.resolvingSymlinksInPath().pathComponents
        for source in unique {
            let item = LocalFileSystem.makeItem(at: source)
            if item.isDirectory, !item.isSymbolicLink {
                let resolvedSource = source.standardizedFileURL.resolvingSymlinksInPath().pathComponents
                if resolvedDestination.count >= resolvedSource.count,
                   Array(resolvedDestination.prefix(resolvedSource.count)) == resolvedSource {
                    throw DropPlanError.destinationInsideSource(source.lastPathComponent)
                }
            }
        }

        var actions: [DropAction] = []
        var skipped: [URL] = []
        for source in unique {
            let parent = source.deletingLastPathComponent().standardizedFileURL
            let operation: TransferOperation
            switch modifier {
            case .copy:
                operation = .copy
            case .move:
                operation = .move
            case .none:
                operation = sameVolume(source, destination) ? .move : .copy
            }
            if operation == .move, parent.path == destination.path {
                skipped.append(source)
                continue
            }
            actions.append(DropAction(source: source, operation: operation))
        }
        return DropPlan(destinationDirectory: destination, actions: actions, skipped: skipped)
    }

    public static func defaultSameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = deviceID(for: lhs, followSymlinks: false),
              let right = deviceID(for: rhs, followSymlinks: true) else { return false }
        return left == right
    }

    private static func deviceID(for url: URL, followSymlinks: Bool) -> UInt64? {
        let path = url.standardizedFileURL.path
        var info = stat()
        let status = path.withCString { pointer -> Int32 in
            if followSymlinks {
                return stat(pointer, &info)
            }
            return lstat(pointer, &info)
        }
        guard status == 0 else { return nil }
        return UInt64(info.st_dev)
    }
}
