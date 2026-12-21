import Foundation

/// Result of looking at a file URL or a folder.
public struct FormatDetection: Equatable, Sendable {
    /// Category of the detected format. Folders report `.other` and the
    /// browser viewer.
    public let category: FileCategory
    /// The catalogue entry, when one exists.
    public let format: FileFormat?
    /// The viewer that would open the file. `nil` means unsupported.
    public let viewer: FormatViewer?
    /// True when the URL is a folder.
    public let isFolder: Bool

    public init(category: FileCategory, format: FileFormat? = nil, viewer: FormatViewer?, isFolder: Bool = false) {
        self.category = category
        self.format = format
        self.viewer = viewer
        self.isFolder = isFolder
    }

    /// True when a viewer exists for this file or folder.
    public var isSupported: Bool { viewer != nil }

    /// Name of the viewer, or "unsupported" when none exists yet.
    public var viewerName: String { viewer?.displayName ?? "unsupported" }

    /// A folder opens in Aster's own browser.
    public static let folder = FormatDetection(category: .other, viewer: .browser, isFolder: true)

    /// A file with no known extension or no viewer yet.
    public static let unsupported = FormatDetection(category: .other, viewer: nil)
}

public enum FormatDetector {
    /// Detects a URL. A folder on disk reports the folder result; any other
    /// URL is treated as a file name and is not read from disk.
    public static func detect(url: URL) -> FormatDetection {
        var isDirectory: ObjCBool = false
        if url.isFileURL,
           FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return .folder
        }
        return detect(fileName: url.lastPathComponent)
    }

    /// Detects a folder URL directly.
    public static func detect(folderURL: URL) -> FormatDetection {
        .folder
    }

    /// Detects a file URL without checking the disk.
    public static func detect(fileURL: URL) -> FormatDetection {
        detect(fileName: fileURL.lastPathComponent)
    }

    /// Detects a file name. Matching is case-insensitive and uses the last
    /// dot segment. Dotfiles such as ".gitignore" have no extension.
    public static func detect(fileName: String) -> FormatDetection {
        guard let format = FileFormatCatalogue.format(forFileName: fileName) else {
            return .unsupported
        }
        return FormatDetection(category: format.category, format: format, viewer: format.viewer)
    }
}
