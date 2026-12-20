import Foundation

/// Thread-safe, least-recently-used cache with cost and entry-count limits.
/// Used for in-memory icons and thumbnails; it never touches disk or user data.
public final class CostLimitedCache<Value>: @unchecked Sendable {
    private struct Entry {
        var value: Value
        var cost: Int
        var order: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var clock: UInt64 = 0
    public let costLimit: Int
    public let countLimit: Int

    public init(costLimit: Int, countLimit: Int) {
        self.costLimit = max(0, costLimit)
        self.countLimit = max(0, countLimit)
    }

    public func value(forKey key: String) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.order = clock
        entries[key] = entry
        return entry.value
    }

    public func insert(_ value: Value, forKey key: String, cost: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard costLimit > 0, countLimit > 0, cost <= costLimit else { return }
        if let existing = entries[key] {
            removeLocked(key, cost: existing.cost)
        }
        while !entries.isEmpty && (totalCostLocked + cost > costLimit || entries.count >= countLimit) {
            guard let oldest = entries.min(by: { $0.value.order < $1.value.order })?.key else { break }
            removeLocked(oldest, cost: entries[oldest]?.cost ?? 0)
        }
        clock &+= 1
        entries[key] = Entry(value: value, cost: max(0, cost), order: clock)
    }

    public func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var totalCost: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCostLocked
    }

    private var totalCostLocked: Int {
        entries.values.reduce(0) { $0 + $1.cost }
    }

    private func removeLocked(_ key: String, cost: Int) {
        entries.removeValue(forKey: key)
    }
}
