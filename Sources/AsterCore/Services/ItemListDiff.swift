import Foundation

/// Describes how a visible item list changed between two renders.
///
/// Insertions and removals can be applied to AppKit table and collection
/// views without rebuilding every cell. Reordering or duplicate identifiers
/// ask the caller to reload instead.
public struct ItemListDiff: Equatable, Sendable {
    /// Old row indexes to remove, in descending order so removals keep earlier
    /// indexes valid while a table or collection applies them.
    public let removedOldIndexes: [Int]
    /// New row indexes to insert, in ascending order.
    public let insertedNewIndexes: [Int]
    /// True when the common items changed relative order, or identifiers repeat.
    public let requiresReload: Bool
    /// True when nothing about the visible identifiers changed.
    public var isEmpty: Bool {
        removedOldIndexes.isEmpty && insertedNewIndexes.isEmpty && !requiresReload
    }
    public var canApplyIncrementally: Bool {
        !requiresReload && !isEmpty
    }

    public static let unchanged = ItemListDiff(
        removedOldIndexes: [],
        insertedNewIndexes: [],
        requiresReload: false
    )

    public static func make(old: [String], new: [String]) -> ItemListDiff {
        if old == new { return .unchanged }
        let oldSet = Set(old)
        let newSet = Set(new)
        if old.count != oldSet.count || new.count != newSet.count {
            return ItemListDiff(removedOldIndexes: [], insertedNewIndexes: [], requiresReload: true)
        }
        let oldCommon = old.filter { newSet.contains($0) }
        let newCommon = new.filter { oldSet.contains($0) }
        let removed = old.enumerated()
            .compactMap { newSet.contains($1) ? nil : $0 }
            .sorted(by: >)
        let inserted = new.enumerated()
            .compactMap { oldSet.contains($1) ? nil : $0 }
            .sorted()
        if oldCommon != newCommon {
            return ItemListDiff(
                removedOldIndexes: removed,
                insertedNewIndexes: inserted,
                requiresReload: true
            )
        }
        if removed.isEmpty && inserted.isEmpty {
            return .unchanged
        }
        return ItemListDiff(
            removedOldIndexes: removed,
            insertedNewIndexes: inserted,
            requiresReload: false
        )
    }
}
