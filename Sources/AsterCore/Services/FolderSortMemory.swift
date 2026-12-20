import Foundation

/// Stores the chosen sort order for each folder. A folder without an entry uses
/// the caller's default order.
public struct FolderSortMemory: Codable, Equatable, Sendable {
    private var orders: [String: FileSortOrder]

    public init(orders: [String: FileSortOrder] = [:]) {
        self.orders = orders
    }

    public init(data: Data?) {
        guard let data, let decoded = try? JSONDecoder().decode(FolderSortMemory.self, from: data) else {
            self.orders = [:]
            return
        }
        self.orders = decoded.orders
    }

    public var isEmpty: Bool { orders.isEmpty }

    public func order(for folder: URL) -> FileSortOrder? {
        orders[Self.key(for: folder)]
    }

    public mutating func set(_ order: FileSortOrder, for folder: URL) {
        orders[Self.key(for: folder)] = order
    }

    public mutating func remove(for folder: URL) {
        orders.removeValue(forKey: Self.key(for: folder))
    }

    public mutating func removeAll() {
        orders.removeAll()
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    private static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path
    }
}
