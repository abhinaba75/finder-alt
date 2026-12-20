import Foundation

/// Stable, non-cryptographic keys for disposable cache entries.
public enum CacheKey {
    /// A deterministic key from arbitrary strings. Use this for cache lookup
    /// only; it is not suitable for passwords, signatures or identity proofs.
    public static func make(_ parts: [String]) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for (partIndex, part) in parts.enumerated() {
            if partIndex > 0 {
                hash ^= 0x1f
                hash = hash &* 0x100000001b3
            }
            for byte in part.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
        }
        return String(format: "%016llx", hash)
    }
}

/// A size-limited on-disk store for data that can be recreated.
///
/// The cache owns a private folder. It removes only its own `.cache` files.
/// Job records, downloads, credentials and user files belong elsewhere.
public actor DiskCache {
    public static let fileExtension = "cache"

    public let directory: URL
    private var limitBytes: Int64
    private var lastCleanupError: String?

    public init(directory: URL, limitBytes: Int64) {
        self.directory = directory.standardizedFileURL
        self.limitBytes = max(0, limitBytes)
    }

    public var currentLimit: Int64 { limitBytes }

    public var lastError: String? { lastCleanupError }

    public func setLimit(_ bytes: Int64) async {
        limitBytes = max(0, bytes)
        await evictIfNeeded()
    }

    public func data(forKey key: String) -> Data? {
        guard limitBytes > 0, let url = fileURL(forKey: key) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Touch for least-recently-used eviction.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    public func store(_ data: Data, forKey key: String) async {
        guard limitBytes > 0, Int64(data.count) <= limitBytes else { return }
        guard let url = fileURL(forKey: key) else { return }
        do {
            try ensureDirectory()
            try data.write(to: url, options: .atomic)
            await evictIfNeeded()
        } catch {
            lastCleanupError = error.localizedDescription
        }
    }

    public func remove(forKey key: String) {
        guard let url = fileURL(forKey: key) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes every cache file owned by this store. Returns bytes removed.
    public func removeAll() -> Int64 {
        var removed: Int64 = 0
        for entry in entries() {
            do {
                try FileManager.default.removeItem(at: entry.url)
                removed += entry.size
            } catch {
                lastCleanupError = error.localizedDescription
            }
        }
        return removed
    }

    public func totalBytes() -> Int64 {
        entries().reduce(0) { $0 + $1.size }
    }

    /// Removes the least recently used entries until use drops to `fraction`
    /// of the limit. The default leaves 20% headroom.
    public func evictIfNeeded(targetFraction: Double = 0.8) async {
        guard limitBytes > 0 else {
            _ = removeAll()
            return
        }
        let current = entries()
        var total = current.reduce(0) { $0 + $1.size }
        guard total > limitBytes else { return }
        let target = Int64(Double(limitBytes) * min(max(targetFraction, 0), 1))
        for entry in current.sorted(by: { $0.modified < $1.modified }) {
            guard total > target else { break }
            do {
                try FileManager.default.removeItem(at: entry.url)
                total -= entry.size
            } catch {
                lastCleanupError = error.localizedDescription
            }
        }
    }

    private struct Entry {
        let url: URL
        let size: Int64
        let modified: Date
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(forKey key: String) -> URL? {
        guard !key.isEmpty else { return nil }
        let name = CacheKey.make([key]) + "." + Self.fileExtension
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    private func entries() -> [Entry] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return urls.compactMap { url in
            guard url.pathExtension == Self.fileExtension else { return nil }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { return nil }
            return Entry(
                url: url,
                size: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate ?? .distantPast
            )
        }
    }
}
