import Foundation
import XCTest
@testable import AsterCore

final class SortingAndHistoryTests: XCTestCase {
    private func item(_ name: String, folder: Bool = false, dateAdded: Date? = nil, tags: [String] = []) -> FileItem {
        FileItem(
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            name: name,
            isDirectory: folder,
            dateAdded: dateAdded,
            tags: tags
        )
    }

    func testSortByTagsAndDateAddedWithFoldersFirst() {
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 200)
        let red = item("red.txt", dateAdded: t2, tags: ["Red"])
        let blue = item("blue.txt", dateAdded: t1, tags: ["Blue"])
        let untagged = item("plain.txt", dateAdded: nil, tags: [])
        let folder = item("Folder", folder: true, dateAdded: nil, tags: ["Green"])

        let byDateAdded = LocalFileSystem.sort([red, untagged, blue, folder], by: FileSortOrder(field: .dateAdded, ascending: true, foldersFirst: false))
        XCTAssertEqual(byDateAdded.map(\.name), ["blue.txt", "red.txt", "Folder", "plain.txt"])

        let byDateAddedDescending = LocalFileSystem.sort([red, untagged, blue], by: FileSortOrder(field: .dateAdded, ascending: false, foldersFirst: true))
        XCTAssertEqual(byDateAddedDescending.map(\.name), ["red.txt", "blue.txt", "plain.txt"])

        let byTags = LocalFileSystem.sort([red, untagged, blue, folder], by: FileSortOrder(field: .tags, ascending: true, foldersFirst: true))
        XCTAssertEqual(byTags.map(\.name), ["Folder", "blue.txt", "red.txt", "plain.txt"])

        let foldersLast = LocalFileSystem.sort([red, folder], by: FileSortOrder(field: .name, ascending: true, foldersFirst: false))
        XCTAssertEqual(foldersLast.map(\.name), ["Folder", "red.txt"])
        let foldersFirst = LocalFileSystem.sort([red, folder], by: FileSortOrder(field: .name, ascending: true, foldersFirst: true))
        XCTAssertEqual(foldersFirst.map(\.name), ["Folder", "red.txt"])
    }

    func testSortFieldTitlesCoverAllFields() {
        XCTAssertEqual(SortField.allCases.map(\.title), ["Name", "Kind", "Date Modified", "Date Added", "Size", "Tags"])
        XCTAssertEqual(SortField.dateAdded.rawValue, "dateAdded")
        XCTAssertEqual(SortField.tags.rawValue, "tags")
    }

    func testFolderSortMemoryRoundTripsAndKeepsFoldersIndependent() throws {
        let downloads = URL(fileURLWithPath: "/Users/e075/Downloads", isDirectory: true)
        let documents = URL(fileURLWithPath: "/Users/e075/Documents", isDirectory: true)
        var memory = FolderSortMemory()
        XCTAssertNil(memory.order(for: downloads))
        memory.set(FileSortOrder(field: .dateAdded, ascending: false, foldersFirst: false), for: downloads)
        memory.set(FileSortOrder(field: .tags, ascending: true, foldersFirst: true), for: documents)
        XCTAssertEqual(memory.order(for: downloads)?.field, .dateAdded)
        XCTAssertEqual(memory.order(for: documents)?.field, .tags)

        let data = try XCTUnwrap(memory.encoded())
        let restored = FolderSortMemory(data: data)
        XCTAssertEqual(restored, memory)
        memory.remove(for: downloads)
        XCTAssertNil(memory.order(for: downloads))
        XCTAssertEqual(memory.order(for: documents)?.field, .tags)
        XCTAssertTrue(FolderSortMemory(data: Data("not json".utf8)).isEmpty)
    }

    func testHistoryBackForwardAndTruncation() {
        var history = PaneHistory(initialURL: URL(fileURLWithPath: "/Users/e075"))
        XCTAssertFalse(history.canGoBack)
        history.visit(URL(fileURLWithPath: "/Users/e075/Downloads"))
        history.visit(URL(fileURLWithPath: "/Users/e075/Documents"))
        XCTAssertEqual(history.goBack()?.path, "/Users/e075/Downloads")
        XCTAssertTrue(history.canGoForward)
        history.visit(URL(fileURLWithPath: "/Applications"))
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.entries.map(\.path), ["/Users/e075", "/Users/e075/Downloads", "/Applications"])
        XCTAssertEqual(history.goBack()?.path, "/Users/e075/Downloads")
        XCTAssertEqual(history.goBack()?.path, "/Users/e075")
        XCTAssertNil(history.goBack())
        XCTAssertEqual(history.goForward()?.path, "/Users/e075/Downloads")
    }
}
