import Foundation
import XCTest
@testable import AsterCore

final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("aster-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func directory(_ path: String) throws -> URL {
        let target = url.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    @discardableResult
    func file(_ path: String, data: Data = Data("hello".utf8)) throws -> URL {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        return target
    }

    func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }
}

actor ProgressCollector {
    private(set) var updates: [TransferProgress] = []

    func append(_ progress: TransferProgress) {
        updates.append(progress)
    }

    func last() -> TransferProgress? { updates.last }
    func count() -> Int { updates.count }
}

actor MutableFlag {
    private(set) var value = false
    private(set) var count = 0

    @discardableResult
    func set() -> Bool {
        count += 1
        if value { return false }
        value = true
        return true
    }
}
