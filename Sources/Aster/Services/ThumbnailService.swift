import AppKit
import Combine
import Foundation
import QuickLookThumbnailing
import AsterCore

/// Keeps preview images separate from file data. Browser and icon images are
/// cached in memory with a hard cost limit. Optional disk entries are private
/// PNG files that can always be recreated.
@MainActor
final class ThumbnailService: ObservableObject {
    @Published private(set) var diskUsageBytes: Int64 = 0
    @Published private(set) var isClearing = false

    private let settings: AppSettings
    private let memoryCache = NSCache<NSString, NSImage>()
    private let diskCache: DiskCache
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings, cacheDirectory: URL? = nil) {
        self.settings = settings
        let base = cacheDirectory ?? Self.defaultCacheDirectory()
        self.diskCache = DiskCache(directory: base, limitBytes: Int64(settings.cacheLimitMiB) * 1_048_576)
        memoryCache.totalCostLimit = 32 * 1_048_576
        memoryCache.countLimit = 400

        settings.$cacheLimitMiB
            .dropFirst()
            .sink { [weak self] limit in
                Task { await self?.applyCacheLimit(limit) }
            }
            .store(in: &cancellables)

        Task { await refreshUsage() }
    }

    static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("app.aster.files", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
    }

    var diskLimitBytes: Int64 { Int64(settings.cacheLimitMiB) * 1_048_576 }

    /// The image used for list rows. System icons are cheap and match the Mac.
    func icon(for item: FileItem) -> NSImage {
        SystemSymbol.icon(for: item, size: 18)
    }

    /// Quick Look thumbnails for the icon grid. Folders and links use their
    /// system icon without reading file content.
    func thumbnail(for item: FileItem, size: CGSize) async -> NSImage? {
        if item.isDirectory || item.isSymbolicLink { return nil }
        // Headless UI audit runs do not have a Quick Look thumbnail service.
        // The grid falls back to the system icon, which keeps layout checks
        // deterministic and avoids waiting on a background thumbnail agent.
        if CommandLine.arguments.contains("--ui-audit") { return nil }

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = cacheKey(for: item, size: size, scale: scale)
        let memoryKey = key as NSString
        if let cached = memoryCache.object(forKey: memoryKey) { return cached }

        if settings.cacheLimitMiB > 0,
           let data = await diskCache.data(forKey: key),
           let image = NSImage(data: data) {
            memoryCache.setObject(image, forKey: memoryKey, cost: Int(size.width * size.height * 4))
            return image
        }

        guard let image = await generateThumbnail(url: item.url, size: size, scale: scale) else {
            return nil
        }
        memoryCache.setObject(image, forKey: memoryKey, cost: Int(size.width * size.height * 4))

        if settings.cacheLimitMiB > 0, let png = Self.pngData(from: image) {
            await diskCache.store(png, forKey: key)
            await refreshUsage()
        }
        return image
    }

    func clearCache() async -> Int64 {
        isClearing = true
        defer { isClearing = false }
        memoryCache.removeAllObjects()
        let removed = await diskCache.removeAll()
        await refreshUsage()
        return removed
    }

    func refreshUsage() async {
        diskUsageBytes = await diskCache.totalBytes()
    }

    private func applyCacheLimit(_ limitMiB: Int) async {
        let bytes = Int64(limitMiB) * 1_048_576
        if bytes == 0 {
            memoryCache.removeAllObjects()
        }
        await diskCache.setLimit(bytes)
        await refreshUsage()
    }

    private func cacheKey(for item: FileItem, size: CGSize, scale: CGFloat) -> String {
        let modified = item.modificationDate?.timeIntervalSince1970 ?? 0
        let fileSize = item.size ?? -1
        return CacheKey.make([
            "thumbnail-v1",
            item.url.standardizedFileURL.path,
            String(modified),
            String(fileSize),
            "\(Int(size.width))x\(Int(size.height))",
            String(format: "%.2f", scale)
        ])
    }

    private func generateThumbnail(url: URL, size: CGSize, scale: CGFloat) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.nsImage)
            }
        }
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
