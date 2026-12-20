import Combine
import Foundation
import AsterCore

enum PaneViewMode: String {
    case list
    case icons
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
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var state: PaneLoadState = .idle
    @Published var selectedIDs: Set<FileItem.ID> = []
    @Published var viewMode: PaneViewMode = .list
    @Published var sortOrder: FileSortOrder {
        didSet {
            if oldValue != sortOrder { scheduleDisplayRebuild() }
        }
    }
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

    private(set) var folderItems: [FileItem] = []
    private(set) var searchItems: [FileItem] = []
    private var history: PaneHistory

    private var loadTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?

    private var loadGeneration = 0
    private var rebuildGeneration = 0
    private var searchGeneration = 0
    private var suppressFilterChange = false
    private var pendingSelectionID: String?

    init(initialURL: URL, showHiddenFiles: Bool = false, foldersFirst: Bool = true) {
        let url = initialURL.standardizedFileURL
        self.currentURL = url
        self.history = PaneHistory(initialURL: url)
        self.showHiddenFiles = showHiddenFiles
        self.sortOrder = FileSortOrder(field: .name, ascending: true, foldersFirst: foldersFirst)
        startLoad(clearExisting: true)
    }

    // MARK: Derived values

    var selectedItems: [FileItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var canGoUp: Bool {
        currentURL.path != "/" && currentURL.deletingLastPathComponent().path != currentURL.path
    }

    var searchQuery: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isFiltering: Bool {
        isRecursiveSearch || !searchQuery.isEmpty
    }

    var displayName: String {
        DisplayFormat.folderName(for: currentURL)
    }

    // MARK: Navigation

    func navigate(to url: URL) {
        guard url.isFileURL else { return }
        let target = url.standardizedFileURL
        if target == currentURL {
            refresh()
            return
        }
        history.visit(target)
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        startLoad(clearExisting: true)
    }

    func goBack() {
        guard let target = history.goBack() else { return }
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        startLoad(clearExisting: true)
    }

    func goForward() {
        guard let target = history.goForward() else { return }
        currentURL = target
        updateHistoryFlags()
        prepareForDifferentFolder()
        startLoad(clearExisting: true)
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: currentURL.deletingLastPathComponent())
    }

    func refresh(selecting id: String? = nil) {
        if let id { pendingSelectionID = id }
        cancelRecursiveSearch(clearResults: true)
        startLoad(clearExisting: false)
    }

    /// Goes to a known folder and selects an item after loading.
    func revealInFolder(_ url: URL, selecting itemID: String? = nil) {
        let folder = url.standardizedFileURL
        if folder == currentURL {
            refresh(selecting: itemID)
        } else {
            navigate(to: folder)
            pendingSelectionID = itemID
        }
    }

    private func updateHistoryFlags() {
        canGoBack = history.canGoBack
        canGoForward = history.canGoForward
    }

    private func prepareForDifferentFolder() {
        pendingSelectionID = nil
        cancelRecursiveSearch(clearResults: true)
        suppressFilterChange = true
        filterText = ""
        suppressFilterChange = false
        folderItems = []
        searchItems = []
        items = []
        selectedIDs = []
    }

    // MARK: Folder loading

    private func startLoad(clearExisting: Bool) {
        loadGeneration += 1
        let generation = loadGeneration
        loadTask?.cancel()

        if clearExisting {
            folderItems = []
            items = []
            selectedIDs = []
        }
        state = .loading

        let url = currentURL
        let includeHidden = showHiddenFiles
        loadTask = Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try LocalFileSystem.contents(of: url, includeHidden: includeHidden)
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
        folderItems = loaded
        state = .loaded

        let validIDs = Set(loaded.map(\.id))
        if let pending = pendingSelectionID {
            pendingSelectionID = nil
            selectedIDs = validIDs.contains(pending) ? [pending] : []
        } else {
            selectedIDs = selectedIDs.intersection(validIDs)
        }
        scheduleDisplayRebuild()
    }

    private func failLoad(_ error: Error) {
        cancelRecursiveSearch(clearResults: true)
        folderItems = []
        searchItems = []
        items = []
        selectedIDs = []
        state = .failed(error.localizedDescription)
    }

    // MARK: Visible items, sorting and name filtering

    private func scheduleDisplayRebuild() {
        rebuildGeneration += 1
        let generation = rebuildGeneration
        rebuildTask?.cancel()

        let source = isRecursiveSearch ? searchItems : folderItems
        let order = sortOrder
        let query = searchQuery

        rebuildTask = Task { [weak self] in
            let rebuilt: [FileItem] = await Task.detached(priority: .userInitiated) {
                var list = source
                if !query.isEmpty {
                    list = LocalFileSystem.filter(list, query: query)
                }
                return LocalFileSystem.sort(list, by: order)
            }.value

            guard let self, !Task.isCancelled, self.rebuildGeneration == generation else { return }
            let newIDs = Set(rebuilt.map(\.id))
            self.items = rebuilt
            self.selectedIDs = self.selectedIDs.intersection(newIDs)
        }
    }

    private func filterDidChange() {
        let query = searchQuery
        if query.isEmpty {
            searchDebounceTask?.cancel()
            if isRecursiveSearch { cancelRecursiveSearch(clearResults: true) }
            scheduleDisplayRebuild()
            return
        }

        scheduleDisplayRebuild()
        if isRecursiveSearch {
            scheduleRecursiveSearchAfterDelay()
        }
    }

    // MARK: Recursive search

    func beginRecursiveSearch() {
        guard !searchQuery.isEmpty else { return }
        isRecursiveSearch = true
        startRecursiveSearch(query: searchQuery)
    }

    private func scheduleRecursiveSearchAfterDelay() {
        searchDebounceTask?.cancel()
        let query = searchQuery
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard let self, !Task.isCancelled, self.isRecursiveSearch, !query.isEmpty else { return }
            self.startRecursiveSearch(query: query)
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

    private func receiveSearchBatch(_ batch: [FileItem], generation: Int) {
        guard generation == searchGeneration, isRecursiveSearch else { return }
        searchItems.append(contentsOf: batch)
        if isSearching {
            searchSummary = "Searching… \(searchItems.count) found"
        }
        scheduleDisplayRebuild()
    }

    private func cancelRecursiveSearch(clearResults: Bool) {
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
