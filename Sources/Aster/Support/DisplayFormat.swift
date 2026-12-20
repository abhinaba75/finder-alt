import AppKit
import AsterCore

enum DisplayFormat {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.isAdaptive = true
        return formatter
    }()

    private static let datePartFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private static let timePartFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let preciseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .medium
        return formatter
    }()

    static func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "—" }
        return byteFormatter.string(fromByteCount: value)
    }

    static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        // Compact enough for a narrow two-pane list while staying localized
        // and readable ("Dec 15, 2026 5:02 AM").
        return "\(datePartFormatter.string(from: date)) \(timePartFormatter.string(from: date))"
    }

    static func preciseDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return preciseDateFormatter.string(from: date)
    }

    static func folderName(for url: URL) -> String {
        let name = url.lastPathComponent
        if !name.isEmpty { return name }
        if url.path == "/" {
            if let volumeName = (try? url.resourceValues(forKeys: [.volumeNameKey]))?.volumeName, !volumeName.isEmpty {
                return volumeName
            }
            return "Macintosh HD"
        }
        return url.path
    }

    static func relativeParent(of url: URL, under root: URL) -> String? {
        let parent = url.deletingLastPathComponent().standardizedFileURL
        let base = root.standardizedFileURL
        guard parent.path != base.path else { return nil }
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard parent.path.hasPrefix(basePath) else { return parent.path }
        let relative = String(parent.path.dropFirst(basePath.count))
        return relative.isEmpty ? nil : relative
    }
}

@MainActor
enum SystemSymbol {
    static func image(_ name: String, accessibilityDescription: String? = nil, pointSize: CGFloat = 14, weight: NSFont.Weight = .regular) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)?.withSymbolConfiguration(configuration)
    }

    static func icon(for item: FileItem, size: CGFloat) -> NSImage {
        PerformanceProbe.shared.measure("IconLookup", detail: item.url.pathExtension) {
            let source = NSWorkspace.shared.icon(forFile: item.url.path)
            let image = (source.copy() as? NSImage) ?? source
            image.size = NSSize(width: size, height: size)
            return image
        }
    }
}
