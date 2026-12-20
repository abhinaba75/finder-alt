import Foundation
import XCTest
@testable import AsterCore

final class DiskCacheTests: XCTestCase {
    func testStoreReadTouchAndClear() async throws {
        let temp = try TemporaryDirectory()
        let cache = DiskCache(directory: temp.url.appendingPathComponent("cache"), limitBytes: 1_000)
        let payload = Data(repeating: 1, count: 300)
        await cache.store(payload, forKey: "photo:1")
        let first = await cache.data(forKey: "photo:1")
        XCTAssertEqual(first, payload)
        let total = await cache.totalBytes()
        XCTAssertEqual(total, 300)
        let removed = await cache.removeAll()
        XCTAssertEqual(removed, 300)
        let after = await cache.totalBytes()
        XCTAssertEqual(after, 0)
        let missing = await cache.data(forKey: "photo:1")
        XCTAssertNil(missing)
    }

    func testEvictionRemovesLeastRecentlyUsedAndUsesLimit() async throws {
        let temp = try TemporaryDirectory()
        let cacheDirectory = temp.url.appendingPathComponent("cache")
        let cache = DiskCache(directory: cacheDirectory, limitBytes: 1_000)
        let old = Data(repeating: 1, count: 600)
        let new = Data(repeating: 2, count: 600)
        await cache.store(old, forKey: "old")
        let oldURL = cacheDirectory.appendingPathComponent(CacheKey.make(["old"]) + ".cache")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldURL.path)
        await cache.store(new, forKey: "new")

        let oldData = await cache.data(forKey: "old")
        let newData = await cache.data(forKey: "new")
        XCTAssertNil(oldData)
        XCTAssertEqual(newData, new)
        let total = await cache.totalBytes()
        XCTAssertLessThanOrEqual(total, 1_000)
    }

    func testDisabledCacheWritesNothingAndClearsOldEntries() async throws {
        let temp = try TemporaryDirectory()
        let cache = DiskCache(directory: temp.url.appendingPathComponent("cache"), limitBytes: 2_000)
        await cache.store(Data(repeating: 4, count: 100), forKey: "entry")
        await cache.setLimit(0)
        let cleared = await cache.data(forKey: "entry")
        XCTAssertNil(cleared)
        await cache.store(Data(repeating: 5, count: 100), forKey: "blocked")
        let blocked = await cache.data(forKey: "blocked")
        XCTAssertNil(blocked)
        let total = await cache.totalBytes()
        XCTAssertEqual(total, 0)
    }

    func testOversizedEntryIsNotStored() async throws {
        let temp = try TemporaryDirectory()
        let cache = DiskCache(directory: temp.url.appendingPathComponent("cache"), limitBytes: 100)
        await cache.store(Data(repeating: 1, count: 101), forKey: "too-large")
        let value = await cache.data(forKey: "oversized")
        XCTAssertNil(value)
        let total = await cache.totalBytes()
        XCTAssertEqual(total, 0)
    }

    func testRemoveAllLeavesUnrelatedFiles() async throws {
        let temp = try TemporaryDirectory()
        let cacheDirectory = temp.url.appendingPathComponent("cache")
        let cache = DiskCache(directory: cacheDirectory, limitBytes: 1_000)
        await cache.store(Data([1, 2, 3]), forKey: "one")
        let note = try temp.file("cache/keep.txt", data: Data("not cache".utf8))
        _ = await cache.removeAll()
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
    }

    func testCacheKeyIsDeterministicAndSeparatesParts() {
        XCTAssertEqual(CacheKey.make(["a", "b"]), CacheKey.make(["a", "b"]))
        XCTAssertNotEqual(CacheKey.make(["a", "b"]), CacheKey.make(["ab", ""]))
        XCTAssertNotEqual(CacheKey.make(["a", "b"]), CacheKey.make(["a", "c"]))
        XCTAssertEqual(CacheKey.make(["a/b", "c"]).count, 16)
    }
}

final class SearchServiceTests: XCTestCase {
    private actor SearchCollector {
        var items: [FileItem] = []
        var batchSizes: [Int] = []
        func add(_ batch: [FileItem]) {
            batchSizes.append(batch.count)
            items.append(contentsOf: batch)
        }
    }

    func testRecursiveSearchFindsMatchesAndSkipsHiddenAndSymlinks() async throws {
        let temp = try TemporaryDirectory()
        try temp.file("Report Final.pdf")
        try temp.file("notes/report-draft.txt")
        try temp.file("notes/Readme.md")
        try temp.file(".hidden-report.txt")
        let deep = try temp.directory("a/b")
        try temp.file("a/b/very/deep/REPORT.xlsx")
        let loop = deep.appendingPathComponent("loop")
        try FileManager.default.createSymbolicLink(at: loop, withDestinationURL: temp.url)

        let collector = SearchCollector()
        let summary = try await FilenameSearch.search(
            root: temp.url,
            query: "report",
            options: SearchOptions(batchSize: 2, batchInterval: 0)
        ) { batch in
            await collector.add(batch)
        }

        let found = await collector.items
        XCTAssertEqual(Set(found.map(\.name)), Set(["Report Final.pdf", "report-draft.txt", "REPORT.xlsx"]))
        XCTAssertEqual(summary.matchCount, 3)
        XCTAssertFalse(summary.truncated)
        XCTAssertEqual(summary.unreadableDirectories, 0)
        XCTAssertLessThan(summary.scannedCount, 20)
        let batches = await collector.batchSizes
        XCTAssertGreaterThanOrEqual(batches.count, 2)
    }

    func testSearchRespectsResultLimitAndSetsTruncated() async throws {
        let temp = try TemporaryDirectory()
        for index in 0..<12 {
            try temp.file("match-\(index).txt")
        }
        let collector = SearchCollector()
        let summary = try await FilenameSearch.search(
            root: temp.url,
            query: "match",
            options: SearchOptions(maxResults: 5, batchSize: 2, batchInterval: 0)
        ) { batch in
            await collector.add(batch)
        }
        let found = await collector.items
        XCTAssertEqual(found.count, 5)
        XCTAssertEqual(summary.matchCount, 5)
        XCTAssertTrue(summary.truncated)
    }

    func testSearchScansHiddenOnlyWhenRequested() async throws {
        let temp = try TemporaryDirectory()
        try temp.file(".secret-draft.txt")
        let hiddenDirectory = try temp.directory(".hidden")
        try temp.file(".hidden/draft.txt")
        let collector = SearchCollector()
        let summary = try await FilenameSearch.search(
            root: temp.url,
            query: "draft",
            options: SearchOptions(includeHidden: true, batchSize: 1, batchInterval: 0)
        ) { batch in
            await collector.add(batch)
        }
        let names = await collector.items.map(\.name).sorted()
        XCTAssertEqual(names, [".secret-draft.txt", "draft.txt"])
        XCTAssertEqual(summary.matchCount, 2)
    }

    func testEmptyQueryReturnsImmediately() async throws {
        let temp = try TemporaryDirectory()
        let summary = try await FilenameSearch.search(root: temp.url, query: "   ") { _ in
            XCTFail("No batch expected")
        }
        XCTAssertEqual(summary.scannedCount, 0)
    }
}
