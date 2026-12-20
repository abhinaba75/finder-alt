import Combine
import Foundation
import AsterCore

enum PaneViewMode: String, CaseIterable {
    case icons
    case list
    case columns
    case gallery
}

enum PaneSearchScope: String, CaseIterable {
    case folder
    case subfolders
    case thisMac
}

enum PaneLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// State and background work for one folder pane. The model never touches UI
/// controls, so the same logic can be tested or reused by another window.
@MainActor
final class PaneModel: ObservableObject {
    @Published private(set) var currentURL: URL
    @Published private(set) var items: [FileItem] = [] {
        didSet { itemsRevision &+= 1 }
    }
    /// Bumped whenever the visible items change, so a hidden view can tell
    /// whether its rows are still current without comparing every item.
    private(set) var itemsRevision = 0
    @Published private(set) var state: PaneLoadState = .idle
    @Published var selectedIDs: Set<FileItem.ID> = []
    @Published var viewMode: PaneViewMode = .list
    @Published var sortOrder: FileSortOrder {
        didSet {
            guard oldValue != sortOrder else { return }
            guard !isApplyingStoredSort else { return }
            if virtualTitle == nil {
                sortDidChange(currentURL, sortOrder)
            }
            scheduleDisplayRebuild()
        }
    }
    @Published var searchScope: PaneSearchScope = .folder
    @Published var filterText: String = "" {
        didSet {
            if oldValue != filterText, !suppressFilterChange { filterDidChange() }
        }
    }
    @Published var showHiddenFiles: Bool {
        didSet {
            if oldValue != showHiddenFiles { refresh() }
        }
    }

    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isSearching = false
    @Published private(set) var isRecursiveSearch = false
    @Published private(set) var searchSummary: String?
    @Published private(set) var virtualTitle: String?

    private(set) var folderItems: [FileItem] = []
    private(set) var searchItems: [FileItem] = []
    /// The folder whose items are currently on screen. While another folder is
    /// loading this still points at the last-known-good folder, so the view can
    /// stay in place instead of flashing blank.
    private(set) var loadedFolderURL: URL?
    private var indexByID: [FileItem.ID: Int] = [:]
    private var history: PaneHistory
    private let sortProvider: (URL) -> FileSortOrder
    private let sortDidChange: (URL, FileSortOrder) -> Void

    private var loadTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var watchDebounceTask: Task<Void, Never>?
    private var watcher: DirectoryWatcher?
    private var virtualReload: (() -> Void)?

    private var loadGeneration = 0
    private var rebuildGeneration = 0
    private var searchGeneration = 0
    private var suppressFilterChange = false
    private var isApplyingStoredSort = false
    private var pendingSelectionID: String?
    private var resumeSearchAfterLoad = false

    init(
        initialURL: URL,
        showHiddenFiles: Bool = false,
        sortProvider: @escaping (URL) -> FileSortOrder,
        sortDidChange: @escaping (URL, FileSortOrder) -> Void
    ) {
        let url = initialURL.standardizedFileURL
        self.currentURL = url
        self.history = PaneHistory(initialURL: url)
        self.showHiddenFiles = showHiddenFiles
        self.sortProvider = sortProvider
        self.sortDidChange = sortDidChange
        self.sortOrder = sortProvider(url)
        startLoad(clearExisting: true)
    }

    // MARK: Derived values

    func index(for id: FileItem.ID) -> Int? {
        indexByID[id]
    }

    var selectedItems: [FileItem] {
        guard !selectedIDs.isEmpty else { return [] }
        if selectedIDs.count == 1 {
            guard let id = selectedIDs.first, let index = indexByID[id], items.indices.contains(index) else { return [] }
            return [items[index]]
        }
        let indexes = selectedIDs.compactMap { indexByID[$0] }.filter { items.indices.contains($0) }.sorted()
        return indexes.map { items[$0] }
    }

    /// True while the pane still shows the previous folder and the new folder
    /// has not finished loading yet.
    var isShowingStaleContent: Bool {
        virtualTitle == nil && state == .loading && loadedFolderURL != nil
            && loadedFolderURL?.standardizedFileURL != currentURL.standardizedFileURL
    }

    var canGoUp: Bool {
        virtualTitle == nil && currentURL.path != "/" && currentURL.deletingLastPathComponent().path != currentURL.path
    }

    var searchQuery: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isFiltering: Bool {
        isRecursiveSearch || !searchQuery.isEmpty
    }

    var isVirtual: Bool {
        virtualTitle != nil
    }

    var displayName: String {
        if let virtualTitle { return virtualTitle }
        return DisplayFormat.folderName(for: currentURL)
    }

    // MARK: Navigation

    func navigate(to url: URL) {
        guard url.isFileURL else { return }
        let target = url.standardizedFileURL
        if target == currentURL {
            if virtualTitle != nil {
                leaveVirtualLocation()
                startLoad(clearExisting: false)
            } else {
                refresh()
            }
            return
        }
        history.visit(target)
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        applyStoredSort(for: target)
        startLoad(clearExisting: false)
    }

    func goBack() {
        guard let target = history.goBack() else { return }
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        applyStoredSort(for: target)
        startLoad(clearExisting: false)
    }

    func goForward() {
        guard let target = history.goForward() else { return }
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        applyStoredSort(for: target)
        startLoad(clearExisting: false)
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: currentURL.deletingLastPathComponent())
    }

    func refresh(selecting id: String? = nil) {
        if let reload = virtualReload, virtualTitle != nil {
            if let id { pendingSelectionID = id }
            reload()
            return
        }
        if let id { pendingSelectionID = id }
        resumeSearchAfterLoad = isRecursiveSearch && !searchQuery.isEmpty && searchScope != .folder
        cancelSearch(clearResults: true)
        startLoad(clearExisting: false)
    }

    /// Goes to a known folder and selects an item after loading.
    func revealInFolder(_ url: URL, selecting itemID: String? = nil) {
        let folder = url.standardizedFileURL
        if folder == currentURL, virtualTitle == nil {
            refresh(selecting: itemID)
        } else {
            navigate(to: folder)
            pendingSelectionID = itemID
        }
    }

    func applyStoredSort(for folder: URL) {
        let order = sortProvider(folder)
        guard order != sortOrder else { return }
        isApplyingStoredSort = true
        sortOrder = order
        isApplyingStoredSort = false
    }

    private func updateHistoryFlags() {
        canGoBack = history.canGoBack
        canGoForward = history.canGoForward
    }

    private func leaveVirtualLocation() {
        virtualTitle = nil
        virtualReload = nil
        watcher?.cancel()
        watcher = nil
    }

    private func prepareForDifferentFolder() {
        pendingSelectionID = nil
        resumeSearchAfterLoad = false
        cancelSearch(clearResults: true)
        leaveVirtualLocation()
        suppressFilterChange = true
        filterText = ""
        suppressFilterChange = false
        searchItems = []
        if !selectedIDs.isEmpty { selectedIDs = [] }
    }

    // MARK: Virtual folders (Recents, Tags)

    func showVirtual(title: String, items newItems: [FileItem], reload: @escaping () -> Void) {
        pendingSelectionID = nil
        cancelSearch(clearResults: true)
        watcher?.cancel()
        watcher = nil
        suppressFilterChange = true
        filterText = ""
        suppressFilterChange = false
        isRecursiveSearch = false
        searchItems = []
        searchSummary = nil
        virtualTitle = title
        virtualReload = reload
        loadedFolderURL = nil
        folderItems = newItems
        if !selectedIDs.isEmpty { selectedIDs = [] }
        items = []
        indexByID = [:]
        state = .loading
        scheduleDisplayRebuild(markLoaded: true, loadedURL: nil, selectionAfterApply: [])
    }

    func updateVirtualItems(_ newItems: [FileItem]) {
        guard virtualTitle != nil else { return }
        folderItems = newItems
        loadedFolderURL = nil
        scheduleDisplayRebuild(markLoaded: true, loadedURL: nil, selectionAfterApply: nil)
    }

    // MARK: Folder loading

    private func startLoad(clearExisting: Bool) {
        loadGeneration += 1
        let generation = loadGeneration
        loadTask?.cancel()
        watcher?.cancel()
        watcher = nil

        if clearExisting {
            folderItems = []
            searchItems = []
            items = []
            indexByID = [:]
            loadedFolderURL = nil
            selectedIDs = []
        }
        state = .loading

        let url = currentURL
        let includeHidden = showHiddenFiles
        loadTask = Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let token = PerformanceProbe.shared.beginPhase("FolderLoad", detail: url.lastPathComponent)
                    defer { PerformanceProbe.shared.endPhase(token) }
                    return try LocalFileSystem.contents(of: url, includeHidden: includeHidden)
                }.value
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.finishLoad(loaded)
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.failLoad(error)
            }
        }
    }

    private func finishLoad(_ loaded: [FileItem]) {
        guard virtualTitle == nil else { return }
        let phase = PerformanceProbe.shared.beginPhase("FinishLoad", detail: "\(loaded.count) items")
        defer { PerformanceProbe.shared.endPhase(phase) }
        folderItems = loaded

        // Selection is resolved when the sorted list is applied so the old
        // folder stays on screen, untouched, until the new one is ready.
        let nextSelection: Set<FileItem.ID>
        if let pending = pendingSelectionID {
            pendingSelectionID = nil
            nextSelection = [pending]
        } else {
            nextSelection = selectedIDs
        }
        scheduleDisplayRebuild(
            markLoaded: true,
            loadedURL: currentURL,
            selectionAfterApply: nextSelection
        )
        startWatching()
        if resumeSearchAfterLoad {
            resumeSearchAfterLoad = false
            beginSearch()
        }
    }

    private func failLoad(_ error: Error) {
        cancelSearch(clearResults: true)
        watcher?.cancel()
        watcher = nil
        folderItems = []
        searchItems = []
        items = []
        indexByID = [:]
        loadedFolderURL = nil
        selectedIDs = []
        state = .failed(error.localizedDescription)
    }

    // MARK: Live folder updates

    private func startWatching() {
        watcher?.cancel()
        watcher = nil
        let url = currentURL
        watcher = DirectoryWatcher(url: url) { [weak self] in
            Task { @MainActor [weak self] in
                self?.watcherDidFire(for: url)
            }
        }
    }

    private func watcherDidFire(for url: URL) {
        guard virtualTitle == nil, currentURL.standardizedFileURL == url.standardizedFileURL else { return }
        watchDebounceTask?.cancel()
        watchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled, self.virtualTitle == nil else { return }
            self.refresh()
        }
    }

    // MARK: Visible items, sorting and name filtering

    private struct RebuiltList {
        let items: [FileItem]
        let indexByID: [FileItem.ID: Int]
    }

    private func scheduleDisplayRebuild(
        markLoaded: Bool = false,
        loadedURL: URL? = nil,
        selectionAfterApply: Set<FileItem.ID>? = nil
    ) {
        rebuildGeneration += 1
        let generation = rebuildGeneration
        rebuildTask?.cancel()

        let source = isRecursiveSearch ? searchItems : folderItems
        let order = sortOrder
        let query = searchQuery

        rebuildTask = Task { [weak self] in
            let rebuilt: RebuiltList = await Task.detached(priority: .userInitiated) {
                let token = PerformanceProbe.shared.beginPhase("SortFilter", detail: "\(source.count) items")
                defer { PerformanceProbe.shared.endPhase(token) }
                var list = source
                if !query.isEmpty {
                    list = LocalFileSystem.filter(list, query: query)
                }
                list = LocalFileSystem.sort(list, by: order)
                var indexes: [FileItem.ID: Int] = [:]
                indexes.reserveCapacity(list.count)
                for (index, item) in list.enumerated() {
                    indexes[item.id] = index
                }
                return RebuiltList(items: list, indexByID: indexes)
            }.value

            guard let self, !Task.isCancelled, self.rebuildGeneration == generation else { return }
            let phase = PerformanceProbe.shared.beginPhase("FinishLoad", detail: "apply sorted items")
            defer { PerformanceProbe.shared.endPhase(phase) }
            self.items = rebuilt.items
            self.indexByID = rebuilt.indexByID
            let baseSelection = selectionAfterApply ?? self.selectedIDs
            let newSelection = baseSelection.filter { rebuilt.indexByID[$0] != nil }
            if newSelection != self.selectedIDs {
                self.selectedIDs = newSelection
            }
            if markLoaded {
                self.loadedFolderURL = loadedURL
                self.state = .loaded
            }
        }
    }

    private func filterDidChange() {
        let query = searchQuery
        if query.isEmpty {
            searchDebounceTask?.cancel()
            if isRecursiveSearch { cancelSearch(clearResults: true) }
            scheduleDisplayRebuild()
            return
        }

        scheduleDisplayRebuild()
        guard virtualTitle == nil else { return }
        switch searchScope {
        case .folder:
            break
        case .subfolders, .thisMac:
            scheduleSearchAfterDelay()
        }
    }

    // MARK: Search

    func beginRecursiveSearch() {
        beginSearch()
    }

    func beginSearch() {
        guard !searchQuery.isEmpty else { return }
        guard virtualTitle == nil else {
            scheduleDisplayRebuild()
            return
        }
        switch searchScope {
        case .folder:
            scheduleDisplayRebuild()
        case .subfolders:
            startRecursiveSearch(query: searchQuery)
        case .thisMac:
            startSpotlightSearch(query: searchQuery)
        }
    }

    func setSearchScope(_ scope: PaneSearchScope) {
        searchScope = scope
        guard virtualTitle == nil else { return }
        let query = searchQuery
        guard !query.isEmpty else {
            cancelSearch(clearResults: true)
            scheduleDisplayRebuild()
            return
        }
        switch scope {
        case .folder:
            cancelSearch(clearResults: true)
            scheduleDisplayRebuild()
        case .subfolders:
            startRecursiveSearch(query: query)
        case .thisMac:
            startSpotlightSearch(query: query)
        }
    }

    private func scheduleSearchAfterDelay() {
        searchDebounceTask?.cancel()
        let query = searchQuery
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard let self, !Task.isCancelled, !query.isEmpty, self.virtualTitle == nil,
                  self.searchScope != .folder, self.searchQuery == query else { return }
            switch self.searchScope {
            case .subfolders:
                self.startRecursiveSearch(query: query)
            case .thisMac:
                self.startSpotlightSearch(query: query)
            case .folder:
                break
            }
        }
    }

    private func startRecursiveSearch(query: String) {
        searchGeneration += 1
        let generation = searchGeneration
        searchTask?.cancel()
        searchDebounceTask?.cancel()

        isRecursiveSearch = true
        isSearching = true
        searchItems = []
        searchSummary = "Searching…"
        scheduleDisplayRebuild()

        let root = currentURL
        let includeHidden = showHiddenFiles
        let options = SearchOptions(maxResults: 5_000, includeHidden: includeHidden)

        searchTask = Task { [weak self] in
            do {
                let summary = try await FilenameSearch.search(
                    root: root,
                    query: query,
                    options: options
                ) { [weak self] batch in
                    await self?.receiveSearchBatch(batch, generation: generation)
                }
                guard let self, self.searchGeneration == generation, !Task.isCancelled else { return }
                self.isSearching = false
                self.searchSummary = Self.summaryText(summary)
                self.scheduleDisplayRebuild()
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.searchGeneration == generation, !Task.isCancelled else { return }
                self.isSearching = false
                self.searchSummary = "Search stopped: \(error.localizedDescription)"
                self.scheduleDisplayRebuild()
            }
        }
    }

    private func startSpotlightSearch(query: String) {
        searchGeneration += 1
        let generation = searchGeneration
        searchTask?.cancel()
        searchDebounceTask?.cancel()

        isRecursiveSearch = true
        isSearching = true
        searchItems = []
        searchSummary = "Searching with Spotlight…"
        scheduleDisplayRebuild()

        searchTask = Task { [weak self] in
            let found = await SpotlightService.items(named: query)
            guard let self, self.searchGeneration == generation, !Task.isCancelled else { return }
            self.isSearching = false
            self.searchItems = found
            self.searchSummary = found.isEmpty
                ? "No matches"
                : "\(found.count) \(found.count == 1 ? "match" : "matches") · Spotlight"
            self.scheduleDisplayRebuild()
        }
    }

    private func receiveSearchBatch(_ batch: [FileItem], generation: Int) {
        guard generation == searchGeneration, isRecursiveSearch else { return }
        searchItems.append(contentsOf: batch)
        if isSearching {
            searchSummary = "Searching… \(searchItems.count) found"
        }
        scheduleDisplayRebuild()
    }

    private func cancelSearch(clearResults: Bool) {
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        isSearching = false
        if clearResults {
            isRecursiveSearch = false
            searchItems = []
            searchSummary = nil
        }
    }

    private static func summaryText(_ summary: SearchSummary) -> String {
        let noun = summary.matchCount == 1 ? "match" : "matches"
        var text = summary.matchCount == 0 ? "No matches" : "\(summary.matchCount) \(noun)"
        if summary.truncated {
            text += " · stopped after \(summary.scannedCount) items"
        }
        if summary.unreadableDirectories > 0 {
            let count = summary.unreadableDirectories
            text += " · \(count) \(count == 1 ? "folder" : "folders") could not be read"
        }
        return text
    }

    // MARK: Selection

    func selectAllVisible() {
        selectedIDs = Set(items.map(\.id))
    }
}
