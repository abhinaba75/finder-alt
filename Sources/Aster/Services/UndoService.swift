import Combine
import Foundation

/// A single-level history of reversible file actions. Each undo action checks
/// the current file state before it changes anything.
@MainActor
final class UndoService: ObservableObject {
    struct Entry {
        let title: String
        let action: @MainActor () async throws -> Void
    }

    @Published private(set) var canUndo = false

    var errorHandler: ((String) -> Void)?

    private var entries: [Entry] = []
    private let limit = 40

    var menuTitle: String {
        guard let title = entries.last?.title else { return "Undo" }
        return "Undo \(title)"
    }

    func register(title: String, action: @escaping @MainActor () async throws -> Void) {
        entries.append(Entry(title: title, action: action))
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
        canUndo = !entries.isEmpty
    }

    func clear() {
        entries.removeAll()
        canUndo = false
    }

    func undo() {
        guard let entry = entries.popLast() else { return }
        canUndo = !entries.isEmpty
        Task { @MainActor [weak self] in
            do {
                try await entry.action()
                NotificationCenter.default.post(name: .asterFileSystemDidChange, object: nil)
            } catch {
                self?.errorHandler?(error.localizedDescription)
            }
        }
    }
}

extension Notification.Name {
    static let asterFileSystemDidChange = Notification.Name("app.aster.fileSystemDidChange")
}
