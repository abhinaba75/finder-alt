import AppKit
import Foundation
import AsterCore

/// Spotlight-backed queries used for Finder tag collections and This Mac search.
@MainActor
enum SpotlightService {
    static func items(tagged tag: String, limit: Int = 500) async -> [FileItem] {
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemUserTags == %@", tag)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemFSName", ascending: true)]
        return await run(query, limit: limit)
    }

    static func items(named text: String, limit: Int = 500) async -> [FileItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", trimmed)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemFSName", ascending: true)]
        return await run(query, limit: limit)
    }

    private static func run(_ query: NSMetadataQuery, limit: Int) async -> [FileItem] {
        await withCheckedContinuation { continuation in
            var resumed = false
            var tokens: [NSObjectProtocol] = []

            func finish() {
                guard !resumed else { return }
                resumed = true
                query.disableUpdates()
                query.stop()
                for token in tokens {
                    NotificationCenter.default.removeObserver(token)
                }
                tokens.removeAll()
                let count = min(query.resultCount, limit)
                var items: [FileItem] = []
                items.reserveCapacity(count)
                for index in 0..<count {
                    guard let result = query.result(at: index) as? NSMetadataItem,
                          let path = result.value(forAttribute: "kMDItemPath") as? String else { continue }
                    let url = URL(fileURLWithPath: path)
                    guard FileManager.default.fileExists(atPath: url.path) else { continue }
                    items.append(LocalFileSystem.makeItem(at: url))
                }
                continuation.resume(returning: items)
            }

            tokens.append(NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering,
                object: query,
                queue: .main
            ) { _ in finish() })
            tokens.append(NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidUpdate,
                object: query,
                queue: .main
            ) { _ in finish() })
            query.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                finish()
            }
        }
    }
}
