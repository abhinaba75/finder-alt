import XCTest
@testable import AsterCore

final class DropValidationTests: XCTestCase {
    private var root: URL!
    private var target: URL!
    private var trash: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("AsterDropValidation-\(UUID().uuidString)", isDirectory: true)
        target = root.appendingPathComponent("Target", isDirectory: true)
        trash = root.appendingPathComponent("Trash", isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? fm.removeItem(at: root) }
    }

    private func makeFile(_ name: String, in directory: URL? = nil) throws -> URL {
        let url = (directory ?? root).appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func validate(
        _ urls: [URL],
        destination: URL? = nil,
        modifier: DropModifier = .move,
        toTrash: Bool = false,
        sameVolume: @escaping (URL, URL) -> Bool = { _, _ in true }
    ) -> DropValidation {
        let dest = destination ?? target!
        return DropValidationRules.validate(
            urls: urls,
            destination: dest,
            destinationName: dest.lastPathComponent,
            modifier: modifier,
            toTrash: toTrash,
            trashDirectory: trash!,
            sameVolume: sameVolume
        )
    }

    func testEmptyAndMissingSourcesAreRejected() throws {
        let empty = validate([])
        XCTAssertFalse(empty.isAllowed)
        XCTAssertEqual(empty.message, "Nothing to drop")
        XCTAssertEqual(empty.actionCount, 0)

        let missing = validate([root.appendingPathComponent("gone.txt")])
        XCTAssertFalse(missing.isAllowed)
        XCTAssertEqual(missing.message, "Those items are no longer available")
    }

    func testTrashDropsSkipItemsAlreadyInTrash() throws {
        let trashed = try makeFile("old.txt", in: trash)
        let normal = try makeFile("new.txt")

        let rejected = validate([trashed], toTrash: true)
        XCTAssertFalse(rejected.isAllowed)
        XCTAssertEqual(rejected.message, "Already in the Trash")

        let single = validate([normal, trashed], toTrash: true)
        XCTAssertTrue(single.isAllowed)
        XCTAssertEqual(single.moveCount, 1)
        XCTAssertEqual(single.copyCount, 0)
        XCTAssertEqual(single.message, "Move 1 item to Trash")

        let second = try makeFile("second.txt")
        let plural = validate([normal, second], toTrash: true)
        XCTAssertTrue(plural.isAllowed)
        XCTAssertEqual(plural.actionCount, 2)
        XCTAssertEqual(plural.message, "Move 2 items to Trash")
    }

    func testAppBundleDestinationsAreRejected() throws {
        let app = root.appendingPathComponent("Demo.app", isDirectory: true)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let file = try makeFile("note.txt")
        let result = validate([file], destination: app)
        XCTAssertFalse(result.isAllowed)
        XCTAssertEqual(result.message, "App bundles cannot receive drops")
    }

    func testAlreadyInDestinationOffersOptionCopyHint() throws {
        let inside = try makeFile("inside.txt", in: target)

        let move = validate([inside], modifier: .move)
        XCTAssertFalse(move.isAllowed)
        XCTAssertEqual(move.message, "Already in Target")

        let auto = validate([inside], modifier: .none)
        XCTAssertFalse(auto.isAllowed)
        XCTAssertEqual(auto.message, "Already in Target. Hold Option to copy")

        let copy = validate([inside], modifier: .copy)
        XCTAssertTrue(copy.isAllowed)
        XCTAssertEqual(copy.copyCount, 1)
        XCTAssertEqual(copy.moveCount, 0)
        XCTAssertEqual(copy.message, "Copy 1 item to Target")
    }

    func testCopyAndMoveCountsProduceClearMessages() throws {
        let local = root.appendingPathComponent("Local", isDirectory: true)
        let remote = root.appendingPathComponent("Remote", isDirectory: true)
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try fm.createDirectory(at: remote, withIntermediateDirectories: true)
        let localFile = try makeFile("local.txt", in: local)
        let remoteFile = try makeFile("remote.txt", in: remote)
        let sameVolume: (URL, URL) -> Bool = { source, _ in source.path.contains("/Local/") }

        let mixed = validate([localFile, remoteFile], modifier: .none, sameVolume: sameVolume)
        XCTAssertTrue(mixed.isAllowed)
        XCTAssertEqual(mixed.copyCount, 1)
        XCTAssertEqual(mixed.moveCount, 1)
        XCTAssertEqual(mixed.actionCount, 2)
        XCTAssertEqual(mixed.message, "Copy 1 item and move 1 item to Target")

        let moveTwo = validate([localFile], modifier: .move, sameVolume: sameVolume)
        XCTAssertTrue(moveTwo.isAllowed)
        XCTAssertEqual(moveTwo.moveCount, 1)
        XCTAssertEqual(moveTwo.message, "Move 1 item to Target")

        let copyTwo = validate([localFile, remoteFile], modifier: .copy, sameVolume: sameVolume)
        XCTAssertTrue(copyTwo.isAllowed)
        XCTAssertEqual(copyTwo.copyCount, 2)
        XCTAssertEqual(copyTwo.moveCount, 0)
        XCTAssertEqual(copyTwo.message, "Copy 2 items to Target")
    }

    func testMissingDestinationReportsPlannerError() throws {
        let file = try makeFile("note.txt")
        let missing = root.appendingPathComponent("Missing", isDirectory: true)
        let result = validate([file], destination: missing)
        XCTAssertFalse(result.isAllowed)
        XCTAssertTrue(result.message.contains("is not a folder"), result.message)
    }
}
