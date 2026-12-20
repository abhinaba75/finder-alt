import Foundation

/// How Aster shows folder paths in the path bar and when copying paths.
public enum PathStyle: String, CaseIterable, Hashable, Sendable {
    /// A POSIX path with slash separators, such as `/Users/alex/Documents`.
    case macOS
    /// A Windows-style path with drive letters and backslashes, such as
    /// `C:\Users\alex\Documents`. The startup volume is `C:` and mounted
    /// volumes under `/Volumes` get `D:`, `E:` and so on in name order.
    case windows
}

/// One drive letter used by the Windows-style path display.
public struct WindowsDrive: Equatable, Sendable {
    public let letter: Character
    public let name: String
    public let url: URL

    public init(letter: Character, name: String, url: URL) {
        self.letter = letter
        self.name = name
        self.url = url
    }
}

/// Converts between macOS file URLs and a Windows-style path view.
///
/// The mapping is a display and typing convenience only. It never changes
/// files. `C:` always means `/`. Other drives are the non-hidden real folders
/// in `/Volumes`, sorted by name and assigned `D:` through `Z:`.
public enum WindowsPath {
    public static let defaultVolumesDirectory = URL(fileURLWithPath: "/Volumes", isDirectory: true)

    private static let extraDriveLetters = Array("DEFGHIJKLMNOPQRSTUVWXYZ")

    /// Returns the drive-letter table. `C:` is always the startup volume.
    public static func drives(volumesDirectory: URL = defaultVolumesDirectory) -> [WindowsDrive] {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let rootName = (try? root.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
        var result = [WindowsDrive(letter: "C", name: rootName.isEmpty ? "Macintosh HD" : rootName, url: root)]

        let entries = (try? fm.contentsOfDirectory(
            at: volumesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        let mounted = entries.filter { url in
            // Check the entry itself without reading file contents. This keeps
            // the lookup local, and it skips symlinks such as a link back to /.
            guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                  let type = attributes[.type] as? FileAttributeType else { return false }
            return type == .typeDirectory
        }.sorted { lhs, rhs in
            let left = lhs.lastPathComponent
            let right = rhs.lastPathComponent
            let foldedLeft = left.lowercased()
            let foldedRight = right.lowercased()
            if foldedLeft != foldedRight { return foldedLeft < foldedRight }
            return left < right
        }

        for (offset, url) in mounted.enumerated() where offset < extraDriveLetters.count {
            let name = url.lastPathComponent
            result.append(
                WindowsDrive(
                    letter: extraDriveLetters[offset],
                    name: name.isEmpty ? "Volume" : name,
                    url: url.standardizedFileURL
                )
            )
        }
        return result
    }

    /// Returns the Windows-style path for `url`, for example `C:\Users\alex`
    /// or `D:\Photos`. Trailing separators are omitted except for a drive root.
    public static func windowsPath(for url: URL, volumesDirectory: URL = defaultVolumesDirectory) -> String {
        windowsPath(for: url, drives: drives(volumesDirectory: volumesDirectory))
    }

    /// Same as `windowsPath(for:volumesDirectory:)`, but reuses a drive table
    /// from `drives(volumesDirectory:)` so bulk operations scan `/Volumes` once.
    public static func windowsPath(for url: URL, drives: [WindowsDrive]) -> String {
        let path = url.standardizedFileURL.path
        guard let drive = bestDrive(for: path, in: drives) else {
            return "C:\\" + path.split(separator: "/").joined(separator: "\\")
        }

        // Match components, not string prefixes, so a case variant such as
        // /Volumes/usb on a case-insensitive disk still maps to the USB drive.
        let mountComponents = drive.url.path.split(separator: "/").map(String.init)
        let pathComponents = path.split(separator: "/").map(String.init)
        let matchesMount = zip(mountComponents, pathComponents).allSatisfy { mounted, actual in
            mounted.caseInsensitiveCompare(actual) == .orderedSame
        }
        let components = matchesMount ? Array(pathComponents.dropFirst(mountComponents.count)) : []
        let prefix = "\(drive.letter):"
        if components.isEmpty {
            return prefix + "\\"
        }
        return prefix + "\\" + components.joined(separator: "\\")
    }

    /// Parses a Windows-style path into a file URL. Returns nil when the text
    /// is not a Windows path, uses an unknown drive letter, or names an unknown
    /// volume in a UNC path. Supported forms include `C:\Users\alex`,
    /// `c:/Users/alex`, `C:`, `D:\Photos`, `\Users\alex`, `Users\alex`,
    /// `\\VolumeName\Photos` and quoted paths copied by Windows.
    public static func url(fromWindowsPath input: String, volumesDirectory: URL = defaultVolumesDirectory) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }

        // Extended-length paths such as \\?\C:\Users\alex. Extended UNC
        // paths (\\?\UNC\server\share) are not mapped.
        if text.hasPrefix("\\\\?\\") {
            text = String(text.dropFirst(4))
            let lower = text.lowercased()
            guard !text.isEmpty, !lower.hasPrefix("unc\\"), !lower.hasPrefix("unc/") else { return nil }
        } else if text.hasPrefix("\\\\.\\") || text == "\\\\." {
            // Device namespace paths are not file paths.
            return nil
        }

        let table = drives(volumesDirectory: volumesDirectory)
        guard let root = table.first else { return nil }

        // UNC-style paths: \\VolumeName\folder
        if text.hasPrefix("\\\\") {
            let components = splitComponents(String(text.dropFirst(2)))
            guard let volumeName = components.first else { return nil }
            guard let drive = table.dropFirst().first(where: {
                $0.name.caseInsensitiveCompare(volumeName) == .orderedSame
            }) else { return nil }
            return buildURL(mount: drive.url, components: Array(components.dropFirst()))
        }

        let characters = Array(text)

        // Drive paths: C:\folder, C:/folder, C:folder or just C:
        if characters.count >= 2, characters[1] == ":", isASCIILetter(characters[0]) {
            let letter = Character(String(characters[0]).uppercased())
            guard let drive = table.first(where: { $0.letter == letter }) else { return nil }
            let remainder = String(characters.dropFirst(2))
            return buildURL(mount: drive.url, components: splitComponents(remainder))
        }

        // Root-relative Windows paths and paths that use backslashes without a
        // drive are resolved on C:, the startup volume.
        if text.hasPrefix("\\") || (!text.hasPrefix("/") && text.contains("\\")) {
            return buildURL(mount: root.url, components: splitComponents(text))
        }

        return nil
    }

    // MARK: Helpers

    private static func bestDrive(for path: String, in drives: [WindowsDrive]) -> WindowsDrive? {
        guard path.hasPrefix("/") else { return nil }
        let pathComponents = path.split(separator: "/").map(String.init)
        var best: WindowsDrive?
        var bestDepth = -1
        var bestIsExact = false
        for drive in drives {
            let mountComponents = drive.url.path.split(separator: "/").map(String.init)
            guard pathComponents.count >= mountComponents.count else { continue }
            let pairs = zip(mountComponents, pathComponents)
            let isExact = pairs.allSatisfy { mounted, actual in mounted == actual }
            let matches = isExact || pairs.allSatisfy { mounted, actual in
                mounted.caseInsensitiveCompare(actual) == .orderedSame
            }
            guard matches else { continue }
            // Longer mounts win (D:\Photos beats C:\). An exact-case match
            // breaks ties between volumes whose names differ only by case.
            if mountComponents.count > bestDepth
                || (mountComponents.count == bestDepth && isExact && !bestIsExact) {
                best = drive
                bestDepth = mountComponents.count
                bestIsExact = isExact
            }
        }
        return best
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter
    }

    private static func splitComponents(_ text: String) -> [String] {
        var result: [String] = []
        for raw in text.split(whereSeparator: { $0 == "\\" || $0 == "/" }) {
            let part = String(raw)
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                if !result.isEmpty { result.removeLast() }
                continue
            }
            result.append(part)
        }
        return result
    }

    private static func buildURL(mount: URL, components: [String]) -> URL {
        var url = mount
        for component in components {
            url.appendPathComponent(component)
        }
        return url.standardizedFileURL
    }
}

/// Resolves typed path text from Go to Folder or the Windows-style path field.
/// Windows-style paths are tried first, then quoted POSIX paths, `~`, and paths
/// relative to `base`.
public enum PathInputResolver {
    public static func resolve(
        _ raw: String,
        relativeTo base: URL,
        volumesDirectory: URL = WindowsPath.defaultVolumesDirectory
    ) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let windowsURL = WindowsPath.url(fromWindowsPath: text, volumesDirectory: volumesDirectory) {
            return windowsURL.standardizedFileURL
        }

        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
        }

        // Never treat a mistyped Windows path (unknown drive, unknown UNC
        // volume or an extended UNC path) as a relative Mac path.
        if looksLikeWindowsPath(text) {
            return nil
        }

        let expanded = (text as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        return base.appendingPathComponent(expanded).standardizedFileURL
    }

    private static func looksLikeWindowsPath(_ text: String) -> Bool {
        let characters = Array(text)
        if characters.count >= 2, characters[1] == ":" {
            let first = characters[0]
            if first.isASCII, first.isLetter { return true }
        }
        if text.hasPrefix("\\") { return true }
        return !text.hasPrefix("/") && text.contains("\\")
    }
}
