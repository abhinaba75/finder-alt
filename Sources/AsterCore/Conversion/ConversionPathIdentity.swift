import Foundation

/// Compares conversion paths the way the volume does: case-insensitively on
/// case-insensitive volumes (the default APFS setup) and case-sensitively
/// elsewhere. Used to protect sources and detect output collisions.
public enum ConversionPathIdentity {
    /// A key that is equal for two URLs that name the same path on the
    /// volume. The path is standardized and case-folded when the volume
    /// ignores case.
    public static func key(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        return isCaseInsensitiveVolume(for: url) ? path.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")) : path
    }

    /// True when two URLs name the same path on the volume.
    public static func matches(_ lhs: URL, _ rhs: URL) -> Bool {
        key(for: lhs) == key(for: rhs)
    }

    /// True when the volume that holds `url` ignores case in file names.
    /// Non-existent paths are resolved against their nearest existing
    /// ancestor so planned outputs get the same answer as their folder.
    public static func isCaseInsensitiveVolume(for url: URL) -> Bool {
        #if canImport(Darwin)
        var candidate = url.standardizedFileURL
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
