import Foundation

/// Compares conversion paths the way the volume does: case-insensitively on
/// case-insensitive volumes (the default APFS setup) and case-sensitively
/// elsewhere. Used to protect sources and detect output collisions.
public enum ConversionPathIdentity {
    /// A key that is equal for two URLs that name the same path on the
    /// volume. Symlinks are resolved, the path is standardized and it is
    /// case-folded when the volume ignores case.
    public static func key(for url: URL) -> String {
        let resolved = resolvedURL(for: url)
        let path = resolved.path
        guard volumeIsCaseInsensitive(resolved) else { return path }
        return path.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// True when two URLs name the same path on the volume.
    public static func matches(_ lhs: URL, _ rhs: URL) -> Bool {
        key(for: lhs) == key(for: rhs)
    }

    /// True when the volume that holds `url` ignores case in file names.
    /// Non-existent paths are resolved against their nearest existing
    /// ancestor so planned outputs get the same answer as their folder.
    public static func isCaseInsensitiveVolume(for url: URL) -> Bool {
        volumeIsCaseInsensitive(resolvedURL(for: url))
    }

    /// Resolves symlinks in the existing prefix of `url` and appends the
    /// components that do not exist yet, so a planned output and its source
    /// get the same identity through a symlinked folder.
    private static func resolvedURL(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        var existing = standardized
        var remainder: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path) {
            let parent = existing.deletingLastPathComponent()
            if parent.path == existing.path { break }
            remainder.insert(existing.lastPathComponent, at: 0)
            existing = parent
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in remainder {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL
    }

    private static func volumeIsCaseInsensitive(_ url: URL) -> Bool {
        #if canImport(Darwin)
        var candidate = url
        while true {
            if let values = try? candidate.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
               let caseSensitive = values.volumeSupportsCaseSensitiveNames {
                return !caseSensitive
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { return false }
            candidate = parent
        }
        #else
        return false
        #endif
    }
}
