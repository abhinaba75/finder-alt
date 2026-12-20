import Foundation

/// Reasons typed address text cannot be used as a folder location on this Mac.
public enum PathInputError: LocalizedError, Equatable, Sendable {
    case empty
    case windowsPathUnsupported
    case invalid

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Enter a folder path."
        case .windowsPathUnsupported:
            return "Windows drive paths such as C:\\Users do not exist on this Mac. Use a Mac path such as /Users/you/Documents or ~/Documents."
        case .invalid:
            return "That is not a valid Mac path."
        }
    }
}

/// Resolves typed address-bar text into a real macOS file URL.
///
/// Aster never invents Windows drive letters. Typed text must be a real Mac
/// path (`/Users/you/Downloads`), a home-relative path (`~/Downloads`), or a
/// path relative to the current folder. Windows drive and backslash paths are
/// rejected with `PathInputError.windowsPathUnsupported`.
public enum PathInputResolver {
    public static func resolve(
        _ raw: String,
        relativeTo base: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Result<URL, PathInputError> {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }

        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .failure(.empty) }
        }

        if looksLikeWindowsPath(text) {
            return .failure(.windowsPathUnsupported)
        }

        let expanded: String
        if text == "~" {
            expanded = homeDirectory.path
        } else if text.hasPrefix("~/") {
            let suffix = text.dropFirst(2)
            expanded = suffix.isEmpty ? homeDirectory.path : homeDirectory.path + "/" + suffix
        } else if text.hasPrefix("~") {
            return .failure(.invalid)
        } else {
            expanded = text
        }

        if expanded.hasPrefix("/") {
            return .success(URL(fileURLWithPath: expanded, isDirectory: false).standardizedFileURL)
        }
        if expanded.contains("\\") {
            return .failure(.windowsPathUnsupported)
        }
        return .success(base.appendingPathComponent(expanded).standardizedFileURL)
    }

    /// True for drive-letter paths (`C:\Users`, `c:/Users`, `D:`) and paths that
    /// use Windows separators or UNC prefixes (`\\server\share`, `\Users`).
    public static func looksLikeWindowsPath(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let characters = Array(trimmed)
        if characters.count >= 2, characters[1] == ":", characters[0].isASCII, characters[0].isLetter {
            return true
        }
        if trimmed.hasPrefix("\\") {
            return true
        }
        // A real POSIX path may legally contain a backslash in a file name.
        return !trimmed.hasPrefix("/") && trimmed.contains("\\")
    }
}

/// One clickable segment of the address bar.
public struct PathSegment: Equatable, Sendable {
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

/// Builds clickable real-path breadcrumb segments, from the startup volume root
/// down to the folder. No drive letters or backslashes are added.
public enum PathBreadcrumb {
    public static func segments(
        for url: URL,
        volumeName: (URL) -> String? = { root in
            (try? root.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
        }
    ) -> [PathSegment] {
        let standardized = url.standardizedFileURL
        let folders = parentFolders(of: standardized)
        return folders.enumerated().map { index, folder in
            if index == 0 {
                let raw = volumeName(folder)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = raw.isEmpty ? "Macintosh HD" : raw
                return PathSegment(title: title, url: folder)
            }
            return PathSegment(title: folder.lastPathComponent, url: folder)
        }
    }

    /// POSIX components from root to `url`, including `/` first. Built from
    /// path components so it terminates reliably on every platform.
    public static func parentFolders(of url: URL) -> [URL] {
        let path = url.standardizedFileURL.path
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        var result: [URL] = [root]
        guard path != "/" else { return result }
        var current = root
        for component in path.split(separator: "/") {
            current = current.appendingPathComponent(String(component), isDirectory: true)
            result.append(current)
        }
        return result
    }
}
