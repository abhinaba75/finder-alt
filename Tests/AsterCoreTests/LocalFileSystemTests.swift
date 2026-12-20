import Foundation
import XCTest
@testable import AsterCore

final class LocalFileSystemTests: XCTestCase {
    func testListingReadsMetadataAndHidesHiddenItemsByDefault() throws {
        let temp = try TemporaryDirectory()
        let folder = try temp.directory("Folder")
        let file = try temp.file("notes.txt", data: Data("12345".utf8))
        try temp.file(".hidden")

        let visible = try LocalFileSystem.contents(of: temp.url)
        XCTAssertEqual(visible.map(\.name).sorted(), ["Folder", "notes.txt"])
        XCTAssertEqual(visible.first(where: { $0.name == "notes.txt" })?.size, 5)
        XCTAssertEqual(visible.first(where: { $0.name == "Folder" })?.isDirectory, true)
        XCTAssertNotNil(visible.first(where: { $0.name == "notes.txt" })?.modificationDate)

        let all = try LocalFileSystem.contents(of: temp.url, includeHidden: true)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all.first(where: { $0.name == ".hidden" })?.isHidden, true)
        XCTAssertEqual(LocalFileSystem.makeItem(at: folder).isDirectory, true)
        XCTAssertEqual(LocalFileSystem.makeItem(at: file).size, 5)
    }

    func testListingMissingAndFilePathsGiveUsefulErrors() throws {
        let temp = try TemporaryDirectory()
        let file = try temp.file("plain.txt")
        XCTAssertThrowsError(try LocalFileSystem.contents(of: temp.url.appendingPathComponent("missing"))) { error in
            guard case FileSystemError.notFound = error else { return XCTFail("Wrong error: \(error)") }
        }
        XCTAssertThrowsError(try LocalFileSystem.contents(of: file)) { error in
            guard case FileSystemError.notDirectory = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testSortFoldersFirstAndColumns() throws {
        let url = URL(fileURLWithPath: "/tmp")
        let folder = FileItem(url: url.appendingPathComponent("Zeta"), name: "Zeta", isDirectory: true)
        let alpha = FileItem(url: url.appendingPathComponent("alpha.txt"), name: "alpha.txt", size: 30, modificationDate: Date(timeIntervalSince1970: 20))
        let beta = FileItem(url: url.appendingPathComponent("Beta.txt"), name: "Beta.txt", size: 10, modificationDate: Date(timeIntervalSince1970: 30))
        let unknown = FileItem(url: url.appendingPathComponent("mystery"), name: "mystery", size: nil, modificationDate: nil)

        let byName = LocalFileSystem.sort([beta, unknown, alpha, folder], by: FileSortOrder(field: .name, ascending: true, foldersFirst: true))
        XCTAssertEqual(byName.map(\.name), ["Zeta", "alpha.txt", "Beta.txt", "mystery"])

        let bySizeAscending = LocalFileSystem.sort([beta, unknown, alpha, folder], by: FileSortOrder(field: .size, ascending: true, foldersFirst: false))
        XCTAssertEqual(bySizeAscending.map(\.name), ["Beta.txt", "alpha.txt", "mystery", "Zeta"])

        let bySizeDescending = LocalFileSystem.sort([beta, unknown, alpha, folder], by: FileSortOrder(field: .size, ascending: false, foldersFirst: false))
        XCTAssertEqual(bySizeDescending.map(\.name), ["alpha.txt", "Beta.txt", "Zeta", "mystery"])

        let byDateDescending = LocalFileSystem.sort([beta, unknown, alpha, folder], by: FileSortOrder(field: .dateModified, ascending: false, foldersFirst: false))
        XCTAssertEqual(byDateDescending.first?.name, "Beta.txt")
        XCTAssertEqual(byDateDescending.last?.name, "mystery")
    }

    func testFilterUsesAllWordsIgnoringCase() throws {
        let url = URL(fileURLWithPath: "/tmp")
        let items = [
            FileItem(url: url.appendingPathComponent("Final Report 2026.pdf"), name: "Final Report 2026.pdf"),
            FileItem(url: url.appendingPathComponent("Report notes.txt"), name: "Report notes.txt"),
            FileItem(url: url.appendingPathComponent("Budget.csv"), name: "Budget.csv")
        ]
        XCTAssertEqual(LocalFileSystem.filter(items, query: "  report ").count, 2)
        XCTAssertEqual(LocalFileSystem.filter(items, query: "REPORT 2026").map(\.name), ["Final Report 2026.pdf"])
        XCTAssertEqual(LocalFileSystem.filter(items, query: "missing").count, 0)
        XCTAssertEqual(LocalFileSystem.filter(items, query: "   ").count, 3)
    }

    func testUniqueDestinationKeepsExtensionAndHiddenNames() throws {
        let temp = try TemporaryDirectory()
        let first = try temp.file("report.pdf")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: first, isDirectory: false).lastPathComponent, "report 2.pdf")
        let second = try temp.file("report 2.pdf")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: first, isDirectory: false).lastPathComponent, "report 3.pdf")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: second, isDirectory: false).lastPathComponent, "report 2 2.pdf")

        let hidden = try temp.file(".env")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: hidden, isDirectory: false).lastPathComponent, ".env 2")
        let dotPhoto = try temp.file(".photo.png")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: dotPhoto, isDirectory: false).lastPathComponent, ".photo 2.png")

        let folder = try temp.directory("archive.tar")
        XCTAssertEqual(LocalFileSystem.uniqueDestination(for: folder, isDirectory: true).lastPathComponent, "archive.tar 2")
    }

    func testCreateRenameDuplicateAndValidation() throws {
        let temp = try TemporaryDirectory()
        let created = try LocalFileSystem.createFolder(named: "New Folder", in: temp.url)
        XCTAssertEqual(created.lastPathComponent, "New Folder")
        XCTAssertThrowsError(try LocalFileSystem.createFolder(named: "New Folder", in: temp.url)) { error in
            XCTAssertEqual(error as? FileSystemError, .alreadyExists("New Folder"))
        }

        let file = try temp.file("draft.txt", data: Data("draft".utf8))
        let renamed = try LocalFileSystem.rename(at: file, to: "final.txt")
        XCTAssertEqual(renamed.lastPathComponent, "final.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: renamed), Data("draft".utf8))

        let duplicate = try LocalFileSystem.duplicate(at: renamed, isDirectory: false)
        XCTAssertEqual(duplicate.lastPathComponent, "final 2.txt")
        XCTAssertEqual(try Data(contentsOf: duplicate), Data("draft".utf8))

        XCTAssertThrowsError(try LocalFileSystem.rename(at: renamed, to: "../escape.txt")) { error in
            guard case FileSystemError.invalidName = error else { return XCTFail("Wrong error: \(error)") }
        }
        for bad in ["", "   ", ".", "..", "a/b", "a:b", String(repeating: "a", count: 256)] {
            XCTAssertThrowsError(try LocalFileSystem.validate(name: bad), "Expected rejection: \(bad)")
        }
        XCTAssertEqual(try LocalFileSystem.validate(name: "Photo 01 — Tōkyō.png"), "Photo 01 — Tōkyō.png")
    }

    func testRenameCollisionIsRejectedUnlessOnlyCaseChanges() throws {
        let temp = try TemporaryDirectory()
        let first = try temp.file("a.txt", data: Data("first".utf8))
        _ = try temp.file("b.txt", data: Data("second".utf8))
        XCTAssertThrowsError(try LocalFileSystem.rename(at: first, to: "b.txt")) { error in
            XCTAssertEqual(error as? FileSystemError, .alreadyExists("b.txt"))
        }
        XCTAssertEqual(try Data(contentsOf: first), Data("first".utf8))
    }

    func testTrashFailureNeverFallsBackToDeletion() throws {
        let missing = URL(fileURLWithPath: "/tmp/aster-does-not-exist-\(UUID().uuidString)")
        XCTAssertThrowsError(try LocalFileSystem.moveToTrash(at: missing))
    }
}

final class PaneHistoryTests: XCTestCase {
    func testBackForwardAndBranching() {
        let a = URL(fileURLWithPath: "/a")
        let b = URL(fileURLWithPath: "/b")
        let c = URL(fileURLWithPath: "/c")
        let d = URL(fileURLWithPath: "/d")
        var history = PaneHistory(initialURL: a)
        history.visit(b)
        history.visit(c)
        XCTAssertEqual(history.currentURL, c)
        XCTAssertEqual(history.goBack(), b)
        XCTAssertEqual(history.goBack(), a)
        XCTAssertNil(history.goBack())
        XCTAssertEqual(history.goForward(), b)
        history.visit(d)
        XCTAssertEqual(history.entries, [a, b, d])
        XCTAssertFalse(history.canGoForward)
        history.visit(d)
        XCTAssertEqual(history.entries.count, 3)
        XCTAssertEqual(history.goForward(), nil)
    }
}
