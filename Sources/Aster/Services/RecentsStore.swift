import Combine
import Foundation
import AsterCore

struct RecentEntry: Codable, Hashable, Identifiable {
    let path: String
    let date: Date

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}

/// Remembers files and folders opened in Aster. Only paths and dates are
/// stored; items that no longer exist are skipped when the list is shown.
@MainActor
final class RecentsStore: ObservableObject {
    @Published private(set) var entries: [RecentEntry] = []
    private let defaults: UserDefaults
    private let key = "aster.recents.v1"
    private let limit = 60

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([RecentEntry].self, from: data) {
            entries = decoded
        }
    }

    func note(_ url: URL) {
        guard url.isFileURL else { return }
        let path = url.standardizedFileURL.path
        entries.removeAll { $0.path == path }
        entries.insert(RecentEntry(path: path, date: Date()), at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        persist()
    }

    func fileItems() -> [FileItem] {
        var seen = Set<String>()
        return entries.compactMap { entry in
            let url = entry.url.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            guard seen.insert(url.path).inserted else { return nil }
            return LocalFileSystem.makeItem(at: url)
        }
    }

    func clear() {
        entries = []
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }
}
