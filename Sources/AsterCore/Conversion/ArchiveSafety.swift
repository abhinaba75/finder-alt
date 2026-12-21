import Foundation

/// Path checks shared by archive listing, extraction and creation. Archive
/// entries may never escape the destination folder, be absolute, or name a
/// Windows drive. Nothing from an archive is ever executed.
public enum ArchiveSafety {
    /// Normalizes an archive entry path and returns nil when the entry could
    /// escape or is not a useful relative path.
    public static func safeEntryPath(_ raw: String) -> String? {
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        if unified.isEmpty || unified.contains("\0") { return nil }
        if unified.hasPrefix("/") || unified.hasPrefix("~") { return nil }
        if unified.count >= 2 {
            let chars = Array(unified.prefix(2))
            if chars[0].isLetter, chars[1] == ":" { return nil }
        }
        var parts: [String] = []
        for component in unified.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." { return nil }
            parts.append(String(component))
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "/")
    }

    public static func isSafeEntryPath(_ raw: String) -> Bool {
        safeEntryPath(raw) != nil
    }

    /// True when the path is inside the folder, not equal to it and not a
    /// sibling whose name merely shares the folder prefix.
    public static func isWithin(_ candidate: URL, root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let candidatePath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath.hasPrefix(prefix)
    }

    /// Safe destination for an archive entry under a root folder.
    public static func destinationURL(forEntry entry: String, in root: URL) -> URL? {
        guard let safe = safeEntryPath(entry) else { return nil }
        let candidate = root.appendingPathComponent(safe)
        guard isWithin(candidate, root: root) else { return nil }
        return candidate
    }

    /// True when every entry path in the list is safe.
    public static func allEntriesSafe(_ entries: [String]) -> Bool {
        entries.allSatisfy { isSafeEntryPath($0) }
    }
}
