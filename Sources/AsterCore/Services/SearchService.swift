import Foundation

public struct SearchOptions: Sendable {
    public var maxResults: Int
    public var maxScannedItems: Int
    public var includeHidden: Bool
    public var descendIntoPackages: Bool
    public var batchSize: Int
    public var batchInterval: TimeInterval

    public init(
        maxResults: Int = 5_000,
        maxScannedItems: Int = 250_000,
        includeHidden: Bool = false,
        descendIntoPackages: Bool = false,
        batchSize: Int = 32,
        batchInterval: TimeInterval = 0.08
    ) {
        self.maxResults = max(1, maxResults)
        self.maxScannedItems = max(1, maxScannedItems)
        self.includeHidden = includeHidden
        self.descendIntoPackages = descendIntoPackages
        self.batchSize = max(1, batchSize)
        self.batchInterval = max(0, batchInterval)
    }
}

public struct SearchSummary: Sendable, Equatable {
    public let scannedCount: Int
    public let matchCount: Int
    public let unreadableDirectories: Int
    public let truncated: Bool

    public init(scannedCount: Int, matchCount: Int, unreadableDirectories: Int, truncated: Bool) {
        self.scannedCount = scannedCount
        self.matchCount = matchCount
        self.unreadableDirectories = unreadableDirectories
        self.truncated = truncated
    }
}

/// A cancellable filename search below one local folder.
///
/// It does not follow symbolic links, runs no shell command and never reads
/// file contents. Hidden items are skipped unless requested.
public enum FilenameSearch {
    public static func search(
        root: URL,
        query: String,
        options: SearchOptions = SearchOptions(),
        onBatch: @escaping @Sendable ([FileItem]) async -> Void
    ) async throws -> SearchSummary {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchSummary(scannedCount: 0, matchCount: 0, unreadableDirectories: 0, truncated: false)
        }

        var stack: [URL] = [root.standardizedFileURL]
        var scanned = 0
        var matched = 0
        var unreadable = 0
        var truncated = false
        var pending: [FileItem] = []
        var lastFlush = Date()

        func flush() async {
            guard !pending.isEmpty else { return }
            let batch = pending
            pending.removeAll(keepingCapacity: true)
            await onBatch(batch)
            lastFlush = Date()
        }

        while let directory = stack.popLast() {
            try Task.checkCancellation()
            guard scanned < options.maxScannedItems else {
                truncated = true
                break
            }

            let items: [FileItem]
            do {
                items = try LocalFileSystem.contents(of: directory, includeHidden: options.includeHidden)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                unreadable += 1
                continue
            }

            var descend: [URL] = []
            for item in items {
                try Task.checkCancellation()
                if scanned >= options.maxScannedItems {
                    truncated = true
                    break
                }
                scanned += 1

                if LocalFileSystem.matches(name: item.name, query: trimmed) {
                    pending.append(item)
                    matched += 1
                }

                if item.isDirectory, !item.isSymbolicLink {
                    if !item.isPackage || options.descendIntoPackages {
                        descend.append(item.url)
                    }
                }

                if matched >= options.maxResults {
                    truncated = true
                    break
                }
                if pending.count >= options.batchSize || Date().timeIntervalSince(lastFlush) >= options.batchInterval {
                    await flush()
                }
            }

            // Push in reverse so the next visited folder is the first child.
            for url in descend.reversed() where !truncated {
                stack.append(url)
            }
            if truncated { break }
        }

        await flush()
        return SearchSummary(
            scannedCount: scanned,
            matchCount: matched,
            unreadableDirectories: unreadable,
            truncated: truncated
        )
    }
}
