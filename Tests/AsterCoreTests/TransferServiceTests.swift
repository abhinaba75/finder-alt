import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import AsterCore

final class TransferServiceTests: XCTestCase {
    private func callbacks(
        progress: ProgressCollector? = nil,
        resolution: @escaping @Sendable (TransferConflict) async -> ConflictResolution = { _ in .keepBoth }
    ) -> TransferCallbacks {
        TransferCallbacks(
            onProgress: { update in
                await progress?.append(update)
            },
            onConflict: resolution
        )
    }

    func testCopyFilePreservesContentDateAndPermissions() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("destination")
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0) })
        let source = try temp.file("source/photo.bin", data: data)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date, .posixPermissions: 0o640], ofItemAtPath: source.path)

        let progress = ProgressCollector()
        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .copy,
            verifyContents: true,
            callbacks: callbacks(progress: progress)
        )

        XCTAssertTrue(summary.isCompleteSuccess)
        XCTAssertTrue(summary.completed.count == 1)
        XCTAssertTrue(summary.skipped.isEmpty)
        XCTAssertTrue(summary.failures.isEmpty)
        let copied = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(copied.lastPathComponent, "photo.bin")
        XCTAssertEqual(try Data(contentsOf: copied), data)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let copiedAttributes = try FileManager.default.attributesOfItem(atPath: copied.path)
        let copiedDate = try XCTUnwrap(copiedAttributes[.modificationDate] as? Date)
        XCTAssertEqual(copiedDate.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual((copiedAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
        let last = await progress.last()
        XCTAssertEqual(last?.completedItems, 1)
        XCTAssertEqual(last?.totalItems, 1)
        XCTAssertEqual(last?.totalBytes, Int64(data.count))
        let leftovers = temp.names(in: destination).filter { $0.hasSuffix(".partial") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testCopyFolderIncludesHiddenFilesAndPreservesSymlinks() async throws {
        let temp = try TemporaryDirectory()
        let sourceFolder = try temp.directory("Project")
        let destination = try temp.directory("Backup")
        try temp.file("Project/readme.txt", data: Data("readme".utf8))
        try temp.file("Project/.hidden", data: Data("hidden".utf8))
        try temp.file("Project/nested/image.dat", data: Data("image".utf8))
        let linkTarget = "nested/image.dat"
        try FileManager.default.createSymbolicLink(
            atPath: sourceFolder.appendingPathComponent("shortcut").path,
            withDestinationPath: linkTarget
        )
        // A link that points outside the folder must stay a link, not be followed.
        let outside = try temp.file("outside.txt", data: Data("outside".utf8))
        try FileManager.default.createSymbolicLink(
            atPath: sourceFolder.appendingPathComponent("outside-link").path,
            withDestinationPath: outside.path
        )

        let summary = try await TransferService.transfer(
            sources: [sourceFolder],
            destinationDirectory: destination,
            operation: .copy,
            verifyContents: true,
            callbacks: callbacks()
        )

        XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
        let copiedFolder = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(copiedFolder.lastPathComponent, "Project")
        XCTAssertEqual(try Data(contentsOf: copiedFolder.appendingPathComponent("readme.txt")), Data("readme".utf8))
        XCTAssertEqual(try Data(contentsOf: copiedFolder.appendingPathComponent(".hidden")), Data("hidden".utf8))
        XCTAssertEqual(try Data(contentsOf: copiedFolder.appendingPathComponent("nested/image.dat")), Data("image".utf8))
        let firstLink = try FileManager.default.destinationOfSymbolicLink(atPath: copiedFolder.appendingPathComponent("shortcut").path)
        XCTAssertEqual(firstLink, linkTarget)
        let secondLink = try FileManager.default.destinationOfSymbolicLink(atPath: copiedFolder.appendingPathComponent("outside-link").path)
        XCTAssertEqual(secondLink, outside.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceFolder.path))
    }

    func testConflictKeepBothLeavesExistingDestinationUntouched() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("Incoming")
        let source = try temp.file("Downloads/note.txt", data: Data("new".utf8))
        let existing = try temp.file("Incoming/note.txt", data: Data("old".utf8))

        actor Resolver: ConflictResolving {
            let resolution: ConflictResolution
            private(set) var conflicts: [TransferConflict] = []
            init(_ resolution: ConflictResolution) { self.resolution = resolution }
            func resolve(_ conflict: TransferConflict) async -> ConflictResolution {
                conflicts.append(conflict)
                return resolution
            }
        }
        let resolver = Resolver(.keepBoth)
        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .copy,
            callbacks: callbacks { conflict in await resolver.resolve(conflict) }
        )

        XCTAssertTrue(summary.isCompleteSuccess)
        XCTAssertEqual(try Data(contentsOf: existing), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("note 2.txt")), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("new".utf8))
        let conflicts = await resolver.conflicts
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.destinationURL.lastPathComponent, "note.txt")
    }

    func testConflictSkipAndCancelMakeNoChanges() async throws {
        actor Resolver: ConflictResolving {
            var resolutions: [ConflictResolution]
            init(_ resolutions: [ConflictResolution]) { self.resolutions = resolutions }
            func resolve(_ conflict: TransferConflict) async -> ConflictResolution {
                resolutions.isEmpty ? .skip : resolutions.removeFirst()
            }
        }

        for resolution in [ConflictResolution.skip, .cancel] {
            let temp = try TemporaryDirectory()
            let destination = try temp.directory("Destination")
            let source = try temp.file("Source/same.txt", data: Data("new".utf8))
            let existing = try temp.file("Destination/same.txt", data: Data("old".utf8))
            let resolver = Resolver([resolution])

            let summary = try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .copy,
                callbacks: callbacks { conflict in await resolver.resolve(conflict) }
            )

            XCTAssertEqual(try Data(contentsOf: existing), Data("old".utf8))
            XCTAssertEqual(try Data(contentsOf: source), Data("new".utf8))
            XCTAssertEqual(temp.names(in: destination), ["same.txt"])
            if resolution == .skip {
                XCTAssertEqual(summary.skipped, [source.standardizedFileURL])
                XCTAssertFalse(summary.cancelled)
                XCTAssertTrue(summary.completed.isEmpty)
            } else {
                XCTAssertTrue(summary.cancelled)
                XCTAssertTrue(summary.completed.isEmpty)
                XCTAssertTrue(summary.skipped.isEmpty)
            }
        }
    }

    func testMoveRenamesWithinVolumeAndRemovesSource() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("Destination")
        let source = try temp.file("Source/todo.md", data: Data("tasks".utf8))

        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .move,
            callbacks: callbacks()
        )
        XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), Data("tasks".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testMoveConflictKeepBothKeepsBothFiles() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("Destination")
        let source = try temp.file("Source/same.txt", data: Data("from source".utf8))
        let existing = try temp.file("Destination/same.txt", data: Data("already here".utf8))
        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .move,
            callbacks: callbacks { _ in .keepBoth }
        )
        XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
        XCTAssertEqual(try Data(contentsOf: existing), Data("already here".utf8))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("same 2.txt")), Data("from source".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testDestinationInsideFolderIsRejected() async throws {
        let temp = try TemporaryDirectory()
        let source = try temp.directory("Photos")
        let inside = try temp.directory("Photos/Export")
        do {
            _ = try await TransferService.transfer(
                sources: [source],
                destinationDirectory: inside,
                operation: .copy,
                callbacks: callbacks()
            )
            XCTFail("Expected rejection")
        } catch let error as TransferError {
            XCTAssertEqual(error, .destinationInsideSource("Photos"))
        }
        XCTAssertEqual(temp.names(in: source), ["Export"])
    }

    func testInvalidDestinationIsRejected() async throws {
        let temp = try TemporaryDirectory()
        let source = try temp.file("file.txt")
        do {
            _ = try await TransferService.transfer(
                sources: [source],
                destinationDirectory: temp.url.appendingPathComponent("missing"),
                operation: .copy
            )
            XCTFail("Expected rejection")
        } catch let error as TransferError {
            guard case .destinationNotFound = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testNestedSourcesAreReduced() throws {
        let temp = try TemporaryDirectory()
        let folder = try temp.directory("Folder")
        let child = try temp.file("Folder/child.txt")
        let other = try temp.file("other.txt")
        let normalized = TransferService.normalizedTopLevelSources([child, folder, other, folder, other])
        XCTAssertEqual(normalized, [folder.standardizedFileURL, other.standardizedFileURL])
    }

    func testSourceChangedDuringCopyFailsWithoutPublishing() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("Destination")
        let data = Data(repeating: 7, count: 5 * 1024 * 1024)
        let source = try temp.file("Source/large.bin", data: data)
        let changed = MutableFlag()

        let callbacks = TransferCallbacks(
            onProgress: { progress in
                if progress.completedBytes > 0 {
                    let shouldChange = await changed.set()
                    if shouldChange, let handle = try? FileHandle(forWritingTo: source) {
                        _ = try? handle.seekToEnd()
                        try? handle.write(contentsOf: Data([1, 2, 3]))
                        try? handle.close()
                    }
                }
            },
            onConflict: { _ in .keepBoth }
        )

        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .copy,
            callbacks: callbacks
        )
        XCTAssertTrue(summary.completed.isEmpty)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertEqual(summary.failures.first?.kind, .sourceChanged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("large.bin").path))
        XCTAssertEqual(temp.names(in: destination).filter { $0.contains(".partial") }.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let flagCount = await changed.count
        XCTAssertGreaterThanOrEqual(flagCount, 1)
    }

    func testCancellationDuringLargeFileKeepsSourceAndLeavesNoPartialInDestination() async throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("Destination")
        let data = Data(repeating: 9, count: 3 * 1024 * 1024)
        let source = try temp.file("Source/video.bin", data: data)
        let gate = TransferGate()

        let task = Task {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .copy,
                callbacks: TransferCallbacks(
                    onProgress: { progress in
                        if progress.completedBytes > 0 {
                            await gate.pauseOnce()
                        }
                    },
                    onConflict: { _ in .keepBoth }
                )
            )
        }

        await gate.waitUntilPaused()
        task.cancel()
        await gate.resume()
        let summary = try await task.value
        XCTAssertTrue(summary.cancelled)
        XCTAssertTrue(summary.completed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(temp.names(in: destination).isEmpty)
    }

    func testCrossVolumeMoveReportsByteProgressAndRemovesSourceAfterPublish() async throws {
        let temp = try TemporaryDirectory()
        let data = Data(repeating: 3, count: 4 * 1024 * 1024)
        let source = try temp.file("Source/archive.bin", data: data)
        guard let crossRoot = makeCrossVolumeDirectory(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        defer { try? FileManager.default.removeItem(at: crossRoot) }
        let destination = crossRoot.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let progress = ProgressCollector()
        let summary = try await TransferService.transfer(
            sources: [source],
            destinationDirectory: destination,
            operation: .move,
            verifyContents: true,
            callbacks: callbacks(progress: progress)
        )

        XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let updates = await progress.updates
        XCTAssertGreaterThanOrEqual(updates.count, 2, "Cross-volume move must report byte progress.")
        XCTAssertTrue(updates.contains { $0.completedBytes > 0 })
        let last = try XCTUnwrap(updates.last)
        XCTAssertEqual(last.completedItems, 1)
        XCTAssertEqual(last.totalBytes, Int64(data.count))
        XCTAssertEqual(temp.names(in: destination).filter { $0.hasSuffix(".partial") }, [])
    }

    func testCrossVolumeMoveCanBeCancelledAndKeepsSource() async throws {
        let temp = try TemporaryDirectory()
        let data = Data(repeating: 5, count: 4 * 1024 * 1024)
        let source = try temp.file("Source/archive.bin", data: data)
        guard let crossRoot = makeCrossVolumeDirectory(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        defer { try? FileManager.default.removeItem(at: crossRoot) }
        let destination = crossRoot.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let gate = TransferGate()

        let task = Task {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .move,
                callbacks: TransferCallbacks(
                    onProgress: { progress in
                        if progress.completedBytes > 0 {
                            await gate.pauseOnce()
                        }
                    },
                    onConflict: { _ in .keepBoth }
                )
            )
        }

        await gate.waitUntilPaused()
        task.cancel()
        await gate.resume()
        let summary = try await task.value
        XCTAssertTrue(summary.cancelled, "Cross-volume move must honor cancellation: \(summary)")
        XCTAssertTrue(summary.completed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    func testCaseCollidingChildrenAreRejectedWithoutOverwriting() async throws {
        let temp = try TemporaryDirectory()
        guard let caseFixture = makeCaseSensitiveFixture(sameAs: temp.url) else {
            throw XCTSkip("No case-sensitive filesystem is available for a case-collision test.")
        }
        let sourceFolder = caseFixture.directory.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try Data("first".utf8).write(to: sourceFolder.appendingPathComponent("a.txt"))
        try Data("second".utf8).write(to: sourceFolder.appendingPathComponent("A.txt"))
        let destination = try temp.directory("Destination")

        let summary = try await keepingAlive(caseFixture) {
            try await TransferService.transfer(
                sources: [sourceFolder],
                destinationDirectory: destination,
                operation: .copy,
                verifyContents: true,
                callbacks: callbacks()
            )
        }

        if directoryIsCaseSensitive(destination) {
            XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
            let copied = try XCTUnwrap(summary.completed.first)
            XCTAssertEqual(try Data(contentsOf: copied.appendingPathComponent("a.txt")), Data("first".utf8))
            XCTAssertEqual(try Data(contentsOf: copied.appendingPathComponent("A.txt")), Data("second".utf8))
        } else {
            XCTAssertFalse(summary.isCompleteSuccess)
            XCTAssertEqual(summary.failures.count, 1)
            XCTAssertTrue(summary.failures.first?.message.contains("already exists") == true, "\(summary.failures)")
            XCTAssertTrue(summary.completed.isEmpty)
            XCTAssertTrue(temp.names(in: destination).isEmpty)
            XCTAssertEqual(try Data(contentsOf: sourceFolder.appendingPathComponent("a.txt")), Data("first".utf8))
            XCTAssertEqual(try Data(contentsOf: sourceFolder.appendingPathComponent("A.txt")), Data("second".utf8))
        }
    }

    func testCaseCollidingSymlinkAndRegularFileAreRejectedWithoutOverwriting() async throws {
        let temp = try TemporaryDirectory()
        guard let caseFixture = makeCaseSensitiveFixture(sameAs: temp.url) else {
            throw XCTSkip("No case-sensitive filesystem is available for a case-collision test.")
        }
        let sourceFolder = caseFixture.directory.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let outside = try temp.file("outside.txt", data: Data("outside".utf8))
        try FileManager.default.createSymbolicLink(
            atPath: sourceFolder.appendingPathComponent("alink").path,
            withDestinationPath: outside.path
        )
        try Data("regular".utf8).write(to: sourceFolder.appendingPathComponent("Alink"))
        let destination = try temp.directory("Destination")

        let summary = try await keepingAlive(caseFixture) {
            try await TransferService.transfer(
                sources: [sourceFolder],
                destinationDirectory: destination,
                operation: .copy,
                verifyContents: true,
                callbacks: callbacks()
            )
        }

        if directoryIsCaseSensitive(destination) {
            XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
            let copied = try XCTUnwrap(summary.completed.first)
            let linkType = try FileManager.default.attributesOfItem(atPath: copied.appendingPathComponent("alink").path)[.type] as? FileAttributeType
            XCTAssertEqual(linkType, .typeSymbolicLink)
            XCTAssertEqual(try Data(contentsOf: copied.appendingPathComponent("Alink")), Data("regular".utf8))
        } else {
            XCTAssertFalse(summary.isCompleteSuccess)
            XCTAssertEqual(summary.failures.count, 1)
            XCTAssertTrue(summary.completed.isEmpty)
            XCTAssertTrue(temp.names(in: destination).isEmpty)
            let linkType = try FileManager.default.attributesOfItem(atPath: sourceFolder.appendingPathComponent("alink").path)[.type] as? FileAttributeType
            XCTAssertEqual(linkType, .typeSymbolicLink)
            XCTAssertEqual(try Data(contentsOf: sourceFolder.appendingPathComponent("Alink")), Data("regular".utf8))
        }
    }

    func testCrossVolumeMoveToSymlinkedDestinationUsesStagedPath() async throws {
        let temp = try TemporaryDirectory()
        let data = Data(repeating: 4, count: 4 * 1024 * 1024)
        let source = try temp.file("Source/archive.bin", data: data)
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let externalLink = temp.url.appendingPathComponent("External")
        try FileManager.default.createSymbolicLink(atPath: externalLink.path, withDestinationPath: crossFixture.directory.path)

        let progress = ProgressCollector()
        let summary = try await keepingAlive(crossFixture) {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: externalLink,
                operation: .move,
                verifyContents: true,
                callbacks: callbacks(progress: progress)
            )
        }

        XCTAssertTrue(summary.isCompleteSuccess, "\(summary.failures)")
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(moved.lastPathComponent, "archive.bin")
        XCTAssertEqual(try Data(contentsOf: moved), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let updates = await progress.updates
        XCTAssertTrue(
            updates.contains { $0.completedBytes > 0 && $0.completedItems == 0 },
            "Cross-volume move to a symlinked destination must report byte progress: \(updates)"
        )
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: crossFixture.directory.path).filter { $0.hasSuffix(".partial") },
            []
        )
    }

    func testCrossVolumeMoveToSymlinkedDestinationHonorsCancellation() async throws {
        let temp = try TemporaryDirectory()
        let data = Data(repeating: 6, count: 4 * 1024 * 1024)
        let source = try temp.file("Source/archive.bin", data: data)
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let externalLink = temp.url.appendingPathComponent("External")
        try FileManager.default.createSymbolicLink(atPath: externalLink.path, withDestinationPath: crossFixture.directory.path)
        let gate = TransferGate()

        let summary = try await keepingAlive(crossFixture) {
            let task = Task {
                try await TransferService.transfer(
                    sources: [source],
                    destinationDirectory: externalLink,
                    operation: .move,
                    callbacks: TransferCallbacks(
                        onProgress: { progress in
                            if progress.completedBytes > 0 {
                                await gate.pauseOnce()
                            }
                        },
                        onConflict: { _ in .keepBoth }
                    )
                )
            }

            await gate.waitUntilPaused()
            task.cancel()
            await gate.resume()
            return try await task.value
        }
        XCTAssertTrue(summary.cancelled, "Cross-volume move to a symlinked destination must honor cancellation: \(summary)")
        XCTAssertTrue(summary.completed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: crossFixture.directory.path), [])
    }

    func testCrossVolumeMoveHonorsCancellationBeforeRemovingSource() async throws {
        let temp = try TemporaryDirectory()
        let source = try temp.file("Source/note.txt", data: Data("original".utf8))
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let destination = crossFixture.directory.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let gate = TransferGate()

        let task = Task {
            try await keepingAlive(crossFixture) {
                try await TransferService.transfer(
                    sources: [source],
                    destinationDirectory: destination,
                    operation: .move,
                    callbacks: TransferCallbacks(
                        onProgress: { progress in
                            if progress.completedItems == 1, progress.totalItems == 1 {
                                await gate.pauseOnce()
                            }
                        },
                        onConflict: { _ in .keepBoth }
                    )
                )
            }
        }

        await gate.waitUntilPaused()
        task.cancel()
        await gate.resume()
        let summary = try await task.value
        XCTAssertTrue(summary.cancelled, "Cancellation during post-publish verification must be honored: \(summary)")
        XCTAssertEqual(summary.completed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
    }

    func testCrossVolumeMoveKeepsSourceWhenFileEditedAfterPublish() async throws {
        let temp = try TemporaryDirectory()
        let source = try temp.file("Source/note.txt", data: Data("original".utf8))
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let destination = crossFixture.directory.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let edited = MutableFlag()

        let callbacks = TransferCallbacks(
            onProgress: { progress in
                guard progress.completedItems == 1, progress.totalItems == 1 else { return }
                let shouldEdit = await edited.set()
                if shouldEdit {
                    try? Data("modified!".utf8).write(to: source)
                }
            },
            onConflict: { _ in .keepBoth }
        )

        let summary = try await keepingAlive(crossFixture) {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .move,
                callbacks: callbacks
            )
        }

        XCTAssertFalse(summary.isCompleteSuccess)
        XCTAssertEqual(summary.completed.count, 1)
        XCTAssertEqual(summary.failures.count, 0)
        XCTAssertEqual(summary.warnings.count, 1)
        XCTAssertEqual(summary.warnings.first?.kind, .sourceChanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: source), Data("modified!".utf8))
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
        let didEdit = await edited.value
        XCTAssertTrue(didEdit)
    }

    func testCrossVolumeMoveKeepsSourceWhenSameSizeEditRestoresModificationDate() async throws {
        let temp = try TemporaryDirectory()
        let source = try temp.file("Source/note.txt", data: Data("original".utf8))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: source.path
        )
        let originalDate = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
        )
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let destination = crossFixture.directory.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let edited = MutableFlag()

        let callbacks = TransferCallbacks(
            onProgress: { progress in
                guard progress.completedItems == 1, progress.totalItems == 1 else { return }
                let shouldEdit = await edited.set()
                if shouldEdit {
                    try? Data("modified".utf8).write(to: source)
                    try? FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: source.path)
                }
            },
            onConflict: { _ in .keepBoth }
        )

        let summary = try await keepingAlive(crossFixture) {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .move,
                callbacks: callbacks
            )
        }

        XCTAssertFalse(summary.isCompleteSuccess)
        XCTAssertEqual(summary.completed.count, 1)
        XCTAssertEqual(summary.failures.count, 0)
        XCTAssertEqual(summary.warnings.count, 1)
        XCTAssertEqual(summary.warnings.first?.kind, .sourceChanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let sourceDate = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
        )
        XCTAssertEqual(sourceDate, originalDate)
        XCTAssertEqual(try Data(contentsOf: source), Data("modified".utf8))
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
        let didEdit = await edited.value
        XCTAssertTrue(didEdit)
    }

    func testCrossVolumeMoveKeepsSourceWhenFolderChildEditedDuringCopy() async throws {
        let temp = try TemporaryDirectory()
        let sourceFolder = try temp.directory("Source")
        let chunk = Data(repeating: 1, count: 2 * 1024 * 1024)
        try chunk.write(to: sourceFolder.appendingPathComponent("a.bin"))
        try chunk.write(to: sourceFolder.appendingPathComponent("b.bin"))
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let destination = crossFixture.directory.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let tracker = FolderEditTracker(children: ["a.bin", "b.bin"])

        let callbacks = TransferCallbacks(
            onProgress: { progress in
                guard let child = await tracker.childToEdit(
                    current: progress.currentItemName,
                    completedItems: progress.completedItems
                ) else { return }
                let url = sourceFolder.appendingPathComponent(child)
                try? Data(repeating: 2, count: 2 * 1024 * 1024 + 1).write(to: url)
            },
            onConflict: { _ in .keepBoth }
        )

        let summary = try await keepingAlive(crossFixture) {
            try await TransferService.transfer(
                sources: [sourceFolder],
                destinationDirectory: destination,
                operation: .move,
                callbacks: callbacks
            )
        }

        XCTAssertFalse(summary.isCompleteSuccess)
        XCTAssertEqual(summary.completed.count, 1)
        XCTAssertEqual(summary.failures.count, 0)
        XCTAssertEqual(summary.warnings.count, 1)
        XCTAssertEqual(summary.warnings.first?.kind, .sourceChanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceFolder.path))
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
        let didEdit = await tracker.didEdit
        XCTAssertTrue(didEdit)
    }

    func testCrossVolumeMoveWarnsWhenSourceCannotBeVerified() async throws {
        #if canImport(Darwin) || canImport(Glibc)
        if getuid() == 0 {
            throw XCTSkip("Permission checks do not apply when running as root.")
        }
        #endif
        let temp = try TemporaryDirectory()
        let sourceFolder = try temp.directory("Source")
        let source = try temp.file("Source/note.txt", data: Data("original".utf8))
        guard let crossFixture = makeCrossVolumeFixture(sameAs: temp.url) else {
            throw XCTSkip("No second writable filesystem is available for a cross-volume test.")
        }
        let destination = crossFixture.directory.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let locked = MutableFlag()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceFolder.path)
        }

        let callbacks = TransferCallbacks(
            onProgress: { progress in
                guard progress.completedItems == 1, progress.totalItems == 1 else { return }
                let shouldLock = await locked.set()
                if shouldLock {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sourceFolder.path)
                }
            },
            onConflict: { _ in .keepBoth }
        )

        let summary = try await keepingAlive(crossFixture) {
            try await TransferService.transfer(
                sources: [source],
                destinationDirectory: destination,
                operation: .move,
                callbacks: callbacks
            )
        }

        XCTAssertFalse(summary.isCompleteSuccess)
        XCTAssertEqual(summary.completed.count, 1)
        XCTAssertEqual(summary.failures.count, 0)
        XCTAssertEqual(summary.warnings.count, 1)
        XCTAssertEqual(summary.warnings.first?.kind, .sourceNotRemoved)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sourceFolder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        let moved = try XCTUnwrap(summary.completed.first)
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
        let didLock = await locked.value
        XCTAssertTrue(didLock)
    }
}

private func testDeviceID(at url: URL) -> UInt64? {
    #if canImport(Darwin) || canImport(Glibc)
    var info = stat()
    let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
        guard let path else { return -1 }
        return lstat(path, &info)
    }
    guard result == 0 else { return nil }
    return UInt64(info.st_dev)
    #else
    return nil
    #endif
}

/// Returns a unique folder on a different filesystem from `local` when the
/// machine has one. Tests skip themselves when no second filesystem exists.
private func makeCrossVolumeDirectory(sameAs local: URL) -> URL? {
    #if os(Linux)
    let candidates = ["/dev/shm", "/run/shm", "/tmp"]
    #else
    let candidates: [String] = []
    #endif
    guard let localDevice = testDeviceID(at: local) else { return nil }
    for candidate in candidates {
        let base = URL(fileURLWithPath: candidate, isDirectory: true)
        guard let device = testDeviceID(at: base), device != localDevice else { continue }
        let directory = base.appendingPathComponent("aster-cross-volume-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        } catch {
            continue
        }
    }
    return nil
}

private protocol ConflictResolving: Sendable {
    func resolve(_ conflict: TransferConflict) async -> ConflictResolution
}

/// Tracks the first staged child and returns it once the second child starts
/// copying, so the edit always targets an already-copied sibling.
private actor FolderEditTracker {
    private let children: Set<String>
    private var firstChild: String?
    private var edited = false

    init(children: Set<String>) {
        self.children = children
    }

    func childToEdit(current: String?, completedItems: Int) -> String? {
        guard !edited, let current, children.contains(current) else { return nil }
        if completedItems == 0 {
            if firstChild == nil { firstChild = current }
            return nil
        }
        guard completedItems == 1, let firstChild, current != firstChild else { return nil }
        edited = true
        return firstChild
    }

    var didEdit: Bool { edited }
}

/// Pauses the first progress callback so a test can cancel mid-file.
private actor TransferGate {
    private var paused = false
    private var pauseContinuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var didPause = false

    func pauseOnce() async {
        guard !didPause else { return }
        didPause = true
        paused = true
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume() }
        await withCheckedContinuation { continuation in
            pauseContinuation = continuation
        }
    }

    func waitUntilPaused() async {
        if paused { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func resume() {
        let continuation = pauseContinuation
        pauseContinuation = nil
        continuation?.resume()
    }
}
