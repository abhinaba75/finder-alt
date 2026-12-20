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

    @Published var showPreviewPane: Bool {
        didSet { defaults.set(showPreviewPane, forKey: Key.showPreviewPane) }
    }

    @Published var sidebarWidth: Double {
        didSet {
            let clamped = min(320, max(190, sidebarWidth))
            if clamped != sidebarWidth {
                sidebarWidth = clamped
                return
            }
            defaults.set(sidebarWidth, forKey: Key.sidebarWidth)
        }
    }

    @Published private(set) var sortMemory: FolderSortMemory

    private let defaults: UserDefaults
    private var defaultSortField: SortField
    private var defaultSortAscending: Bool

    private enum Key {
        static let showHiddenFiles = "aster.settings.showHiddenFiles"
        static let foldersFirst = "aster.settings.foldersFirst"
        static let copyVerifiesContents = "aster.settings.copyVerifiesContents"
        static let showPreviewPane = "aster.settings.showPreviewPane"
        static let sidebarWidth = "aster.settings.sidebarWidth"
        static let defaultSortField = "aster.settings.defaultSortField"
        static let defaultSortAscending = "aster.settings.defaultSortAscending"
        static let folderSortMemory = "aster.settings.folderSortMemory.v2"
        static let cacheLimitMiB = "aster.settings.cacheLimitMiB"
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.showHiddenFiles = defaults.bool(forKey: Key.showHiddenFiles)
        self.foldersFirst = defaults.object(forKey: Key.foldersFirst) as? Bool ?? true
        self.copyVerifiesContents = defaults.object(forKey: Key.copyVerifiesContents) as? Bool ?? false
        self.showPreviewPane = defaults.object(forKey: Key.showPreviewPane) as? Bool ?? false
        let storedWidth = defaults.object(forKey: Key.sidebarWidth) as? Double ?? 200
        self.sidebarWidth = min(320, max(190, storedWidth))
        let fieldRaw = defaults.string(forKey: Key.defaultSortField) ?? SortField.name.rawValue
        self.defaultSortField = SortField(rawValue: fieldRaw) ?? .name
        self.defaultSortAscending = defaults.object(forKey: Key.defaultSortAscending) as? Bool ?? true
        self.sortMemory = FolderSortMemory(data: defaults.data(forKey: Key.folderSortMemory))
        let storedLimit = defaults.object(forKey: Key.cacheLimitMiB) as? Int ?? 256
        self.cacheLimitMiB = Self.cacheLimitOptions.contains(storedLimit) ? storedLimit : 256
    }

    /// Sort order to use when a folder opens. A folder's remembered field and
    /// direction win; the global folders-first choice always applies.
    func sortOrder(for folder: URL) -> FileSortOrder {
        var order = sortMemory.order(for: folder)
            ?? FileSortOrder(field: defaultSortField, ascending: defaultSortAscending, foldersFirst: foldersFirst)
        order.foldersFirst = foldersFirst
        return order
    }

    func setSortOrder(_ order: FileSortOrder, for folder: URL) {
        guard folder.isFileURL, folder.path.hasPrefix("/") else { return }
        var memory = sortMemory
        memory.set(order, for: folder)
        sortMemory = memory
        defaults.set(memory.encoded(), forKey: Key.folderSortMemory)
    }

    func setDefaultSortOrder(_ order: FileSortOrder) {
        defaultSortField = order.field
        defaultSortAscending = order.ascending
        defaults.set(order.field.rawValue, forKey: Key.defaultSortField)
        defaults.set(order.ascending, forKey: Key.defaultSortAscending)
        if foldersFirst != order.foldersFirst {
            foldersFirst = order.foldersFirst
        }
    }

    func resetFolderSortMemory() {
        var memory = sortMemory
        memory.removeAll()
        sortMemory = memory
        defaults.removeObject(forKey: Key.folderSortMemory)
    }
}

/// Shared state for file cut and paste. File URLs are also written to the
/// general pasteboard so other apps can paste them.
@MainActor
final class ClipboardState {
    private var cutURLs: [URL] = []

    func markCut(_ urls: [URL]) {
        cutURLs = urls.map(\.standardizedFileURL)
    }

    func clearCut() {
        cutURLs.removeAll()
    }

    /// Returns true when the pasted URLs are the files most recently cut.
    func consumeCutIfMatching(_ urls: [URL]) -> Bool {
        let incoming = urls.map(\.standardizedFileURL.path).sorted()
        let cut = cutURLs.map(\.path).sorted()
        guard !cut.isEmpty, incoming == cut else { return false }
        cutURLs.removeAll()
        return true
    }
}

@MainActor
final class AppContext {
    let settings: AppSettings
    let favorites: FavoritesStore
    let transfers: TransferCenter
    let thumbnails: ThumbnailService
    let recents: RecentsStore
    let undo: UndoService
    let clipboard: ClipboardState
    let dragFeedback: DragFeedbackPresenter
    let volumes: VolumeCenter
    let conversion: ConversionCenter

    init(
        settings: AppSettings,
        favorites: FavoritesStore,
        transfers: TransferCenter,
        thumbnails: ThumbnailService,
        recents: RecentsStore,
        undo: UndoService,
        clipboard: ClipboardState,
        dragFeedback: DragFeedbackPresenter? = nil,
        volumes: VolumeCenter,
        conversion: ConversionCenter
    ) {
        self.settings = settings
        self.favorites = favorites
        self.transfers = transfers
        self.thumbnails = thumbnails
        self.recents = recents
        self.undo = undo
        self.clipboard = clipboard
        self.dragFeedback = dragFeedback ?? DragFeedbackPresenter()
        self.volumes = volumes
        self.conversion = conversion
    }
}
