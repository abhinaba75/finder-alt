import AppKit
import Combine
import Foundation

struct FavoriteItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let symbolName: String
    let isBuiltIn: Bool

    var id: String { url.standardizedFileURL.path }
}

@MainActor
final class FavoritesStore: ObservableObject {
    @Published private(set) var favorites: [FavoriteItem] = []

    private let defaults: UserDefaults
    private let storageKey = "aster.favorites.custom.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        rebuild()
    }

    var customFavorites: [FavoriteItem] {
        favorites.filter { !$0.isBuiltIn }
    }

    func isFavorite(_ url: URL) -> Bool {
        let path = Self.normalized(url).path
        return favorites.contains { $0.url.path == path }
    }

    /// Adds a folder to the sidebar. Returns false if it is already present.
    @discardableResult
    func add(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let normalized = Self.normalized(url)
        if isFavorite(normalized) { return false }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalized.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        let name = normalized.path == "/" ? DisplayFormat.folderName(for: normalized) : normalized.lastPathComponent
        let item = FavoriteItem(url: normalized, name: name, symbolName: "folder", isBuiltIn: false)
        favorites.append(item)
        persistCustom()
        return true
    }

    func remove(id: String) {
        guard let index = favorites.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        favorites.remove(at: index)
        persistCustom()
    }

    private func rebuild() {
        var items: [FavoriteItem] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        items.append(FavoriteItem(url: home, name: "Home", symbolName: "house", isBuiltIn: true))

        let known: [(FileManager.SearchPathDirectory, String, String)] = [
            (.desktopDirectory, "Desktop", "desktopcomputer"),
            (.documentDirectory, "Documents", "doc.text"),
            (.downloadsDirectory, "Downloads", "arrow.down.circle")
        ]
        for (directory, name, symbol) in known {
            if let url = FileManager.default.urls(for: directory, in: .userDomainMask).first {
                let normalized = Self.normalized(url)
                if !items.contains(where: { $0.id == normalized.path }) {
                    items.append(FavoriteItem(url: normalized, name: name, symbolName: symbol, isBuiltIn: true))
                }
            }
        }

        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: applications.path, isDirectory: &isDirectory), isDirectory.boolValue {
            items.append(FavoriteItem(url: applications, name: "Applications", symbolName: "square.grid.2x2", isBuiltIn: true))
        }

        let customPaths = defaults.stringArray(forKey: storageKey) ?? []
        for path in customPaths {
            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard !items.contains(where: { $0.id == url.path }) else { continue }
            let name = url.path == "/" ? DisplayFormat.folderName(for: url) : url.lastPathComponent
            items.append(FavoriteItem(url: url, name: name, symbolName: "folder", isBuiltIn: false))
        }
        favorites = items
    }

    private func persistCustom() {
        defaults.set(customFavorites.map(\.url.path), forKey: storageKey)
    }

    static var iCloudDriveURL: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return url.standardizedFileURL
    }

    static var airDropAppURL: URL? {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var trashURL: URL {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        return url.standardizedFileURL
    }

    private static func normalized(_ url: URL) -> URL {
        url.standardizedFileURL
    }
}
