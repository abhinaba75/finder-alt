import Combine
import Foundation
import AsterCore

@MainActor
final class AppSettings: ObservableObject {
    static let cacheLimitOptions = [0, 128, 256, 512, 1024]

    @Published var showHiddenFiles: Bool {
        didSet { defaults.set(showHiddenFiles, forKey: Key.showHiddenFiles) }
    }

    @Published var foldersFirst: Bool {
        didSet { defaults.set(foldersFirst, forKey: Key.foldersFirst) }
    }

    @Published var copyVerifiesContents: Bool {
        didSet { defaults.set(copyVerifiesContents, forKey: Key.copyVerifiesContents) }
    }

    /// Windows-style paths (C:\Users\...) are on by default. The Mac
    /// breadcrumb path bar remains one click away.
    @Published var pathStyle: PathStyle {
        didSet { defaults.set(pathStyle.rawValue, forKey: Key.pathStyle) }
    }

    @Published var cacheLimitMiB: Int {
        didSet {
            let safe = Self.cacheLimitOptions.contains(cacheLimitMiB) ? cacheLimitMiB : 256
            if safe != cacheLimitMiB {
                cacheLimitMiB = safe
                return
            }
            defaults.set(cacheLimitMiB, forKey: Key.cacheLimitMiB)
        }
    }

    private enum Key {
        static let showHiddenFiles = "aster.settings.showHiddenFiles"
        static let foldersFirst = "aster.settings.foldersFirst"
        static let copyVerifiesContents = "aster.settings.copyVerifiesContents"
        static let pathStyle = "aster.settings.pathStyle"
        static let cacheLimitMiB = "aster.settings.cacheLimitMiB"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.showHiddenFiles = defaults.bool(forKey: Key.showHiddenFiles)
        self.foldersFirst = defaults.object(forKey: Key.foldersFirst) as? Bool ?? true
        self.copyVerifiesContents = defaults.object(forKey: Key.copyVerifiesContents) as? Bool ?? false
        let storedStyle = defaults.string(forKey: Key.pathStyle).flatMap(PathStyle.init(rawValue:)) ?? .windows
        self.pathStyle = storedStyle
        let storedLimit = defaults.object(forKey: Key.cacheLimitMiB) as? Int ?? 256
        self.cacheLimitMiB = Self.cacheLimitOptions.contains(storedLimit) ? storedLimit : 256
    }
}

@MainActor
final class AppContext {
    let settings: AppSettings
    let favorites: FavoritesStore
    let transfers: TransferCenter
    let thumbnails: ThumbnailService

    init(settings: AppSettings, favorites: FavoritesStore, transfers: TransferCenter, thumbnails: ThumbnailService) {
        self.settings = settings
        self.favorites = favorites
        self.transfers = transfers
        self.thumbnails = thumbnails
    }
}
