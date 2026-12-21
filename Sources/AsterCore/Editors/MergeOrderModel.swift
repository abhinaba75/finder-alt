import Foundation

/// One file in a merged output, in the order it will join.
public struct MergeOrderItem: Equatable, Codable, Sendable, Identifiable {
    public let path: String

    public init(path: String) {
        self.path = path
    }

    public init(url: URL) {
        self.path = url.standardizedFileURL.path
    }

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

/// Editor model for the order of files in a batch join. It supports reorder,
/// remove, undo/redo and a live text preview before the batch starts.
public struct MergeOrderModel: Equatable {
    public private(set) var items: [MergeOrderItem]
    private let originalItems: [MergeOrderItem]
    private var history: EditorUndoStack<[MergeOrderItem]>

    public init(urls: [URL]) {
        self.init(items: urls.map(MergeOrderItem.init(url:)))
    }

    public init(items: [MergeOrderItem]) {
        self.items = items
        self.originalItems = items
        self.history = EditorUndoStack(initial: items)
    }

    public var orderedURLs: [URL] { items.map(\.url) }
    public var fileNames: [String] { items.map(\.name) }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }
    public var canRemove: Bool { items.count > 1 }
    public var undoCount: Int { history.undoCount }

    /// Reorder with table semantics: the row at `from` is removed and inserted
    /// at `to` in the final list.
    @discardableResult
    public mutating func move(from: Int, to: Int) -> Bool {
        guard items.indices.contains(from), to >= 0, to < items.count, from != to else { return false }
        var next = items
        let item = next.remove(at: from)
        next.insert(item, at: min(to, next.count))
        return commit(next)
    }

    @discardableResult
    public mutating func moveUp(_ index: Int) -> Bool {
        move(from: index, to: index - 1)
    }

    @discardableResult
    public mutating func moveDown(_ index: Int) -> Bool {
        move(from: index, to: index + 1)
    }

    /// Removes one item unless it is the last remaining one. Joining needs at
    /// least one file, so the last item stays with the exact reason returned by
    /// `removeDisabledReason(at:)`.
    @discardableResult
    public mutating func remove(at index: Int) -> Bool {
        guard items.indices.contains(index), items.count > 1 else { return false }
        var next = items
        next.remove(at: index)
        return commit(next)
    }

    public func removeDisabledReason(at index: Int) -> String? {
        guard items.indices.contains(index) else { return "No item is selected" }
        guard items.count > 1 else { return "Keep at least one file in the join" }
        return nil
    }

    @discardableResult
    public mutating func restore(_ removed: MergeOrderItem, at index: Int) -> Bool {
        guard !removed.path.isEmpty, !items.contains(removed) else { return false }
        var next = items
        next.insert(removed, at: min(max(index, 0), next.count))
        return commit(next)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard history.undo() else { return false }
        items = history.current
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard history.redo() else { return false }
        items = history.current
        return true
    }

    @discardableResult
    public mutating func reset() -> Bool {
        commit(originalItems)
    }

    /// Live preview lines "1. name", "2. name" before the batch writes output.
    public var previewLines: [String] {
        items.enumerated().map { index, item in "\(index + 1). \(item.name)" }
    }

    /// One-line live order preview shown in the editor panel and audit.
    public var previewText: String {
        items.map(\.name).joined(separator: " → ")
    }

    public var summary: String {
        let count = items.count
        return count == 1 ? "1 file in join order" : "\(count) files in join order"
    }

    /// Merge Order has no external engine; only the switch and item count gate it.
    public static func readiness(
        settings: ConversionSettingsStore,
        itemCount: Int
    ) -> EditorReadiness {
        if let reason = EditorToolAvailability.reason(for: .mergeOrder, settings: settings) {
            return .blocked(reason)
        }
        guard itemCount > 0 else { return .blocked(EditorToolAvailability.emptySelectionReason) }
        return .ready()
    }

    private mutating func commit(_ next: [MergeOrderItem]) -> Bool {
        guard history.commit(next) else { return false }
        items = next
        return true
    }
}

/// Remembers the last merge order for each batch of source files. A batch is
/// keyed by the set of source paths, so a different selection never inherits
/// the order of another batch.
public final class MergeOrderMemory {
    public static let defaultsKey = "aster.editor.mergeOrder.memory"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func batchKey(for urls: [URL]) -> String {
        urls.map { $0.standardizedFileURL.path }.sorted().joined(separator: "\n")
    }

    public func savedPaths(for urls: [URL]) -> [String]? {
        batchKey(for: urls).isEmpty ? nil : stored()[batchKey(for: urls)]
    }

    /// Returns the input URLs in the remembered order. Saved items come first;
    /// files that were removed or newly added to the batch keep their input
    /// order after them. Returns unchanged when none of the saved files match.
    public func reordered(_ urls: [URL]) -> [URL] {
        guard let saved = savedPaths(for: urls), !saved.isEmpty else { return urls }
        let current = Dictionary(uniqueKeysWithValues: urls.map { ($0.standardizedFileURL.path, $0) })
        let ordered = saved.compactMap { current[$0] }
        guard !ordered.isEmpty else { return urls }
        let keptPaths = Set(ordered.map { $0.standardizedFileURL.path })
        return ordered + urls.filter { !keptPaths.contains($0.standardizedFileURL.path) }
    }

    public func model(for urls: [URL]) -> MergeOrderModel {
        MergeOrderModel(urls: reordered(urls))
    }

    /// Stores the current item order as the last order for this batch.
    public func remember(_ model: MergeOrderModel, for urls: [URL]) {
        let key = batchKey(for: urls)
        guard !key.isEmpty else { return }
        var records = stored()
        records[key] = model.items.map(\.path)
        defaults.set(records, forKey: Self.defaultsKey)
    }

    public func remember(items: [MergeOrderItem], for urls: [URL]) {
        let key = batchKey(for: urls)
        guard !key.isEmpty else { return }
        var records = stored()
        records[key] = items.map(\.path)
        defaults.set(records, forKey: Self.defaultsKey)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func stored() -> [String: [String]] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String]] ?? [:]
    }
}
