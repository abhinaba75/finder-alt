import Foundation

/// A small browser history. It stores locations only, never folder contents.
public struct PaneHistory: Sendable {
    public private(set) var entries: [URL]
    public private(set) var currentIndex: Int

    public init(initialURL: URL? = nil) {
        if let initialURL {
            entries = [initialURL]
            currentIndex = 0
        } else {
            entries = []
            currentIndex = -1
        }
    }

    public var currentURL: URL? {
        guard entries.indices.contains(currentIndex) else { return nil }
        return entries[currentIndex]
    }

    public var canGoBack: Bool { currentIndex > 0 }
    public var canGoForward: Bool { currentIndex >= 0 && currentIndex < entries.count - 1 }

    /// Adds a location after the current entry and removes forward history.
    public mutating func visit(_ url: URL) {
        if currentURL?.standardizedFileURL == url.standardizedFileURL { return }
        if currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)...)
        }
        entries.append(url)
        currentIndex = entries.count - 1
    }

    public mutating func replaceCurrent(with url: URL) {
        guard entries.indices.contains(currentIndex) else {
            visit(url)
            return
        }
        if entries[currentIndex] != url {
            entries[currentIndex] = url
            if currentIndex < entries.count - 1 {
                entries.removeSubrange((currentIndex + 1)...)
            }
        }
    }

    public mutating func goBack() -> URL? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return entries[currentIndex]
    }

    public mutating func goForward() -> URL? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return entries[currentIndex]
    }
}
