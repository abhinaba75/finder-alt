import Foundation
import XCTest
@testable import AsterCore

final class DropPlannerTests: XCTestCase {
    func testSameVolumeMoveAcrossVolumesCopyAndModifierOverrides() throws {
        let temp = try TemporaryDirectory()
        let sourceFolder = try temp.directory("source")
        let destination = try temp.directory("destination")
        let file = try temp.file("source/photo.jpg")
        let same = { (_: URL, _: URL) in true }
        let cross = { (_: URL, _: URL) in false }

        let movePlan = try DropPlanner.plan(sources: [file], destinationDirectory: destination, modifier: .none, sameVolume: same)
        XCTAssertEqual(movePlan.actions, [DropAction(source: file, operation: .move)])
        XCTAssertTrue(movePlan.hasMove)
        XCTAssertFalse(movePlan.hasCopy)

        let copyPlan = try DropPlanner.plan(sources: [file], destinationDirectory: destination, modifier: .none, sameVolume: cross)
        XCTAssertEqual(copyPlan.actions, [DropAction(source: file, operation: .copy)])

        let optionPlan = try DropPlanner.plan(sources: [file], destinationDirectory: destination, modifier: .copy, sameVolume: same)
        XCTAssertEqual(optionPlan.actions, [DropAction(source: file, operation: .copy)])

        let commandPlan = try DropPlanner.plan(sources: [file], destinationDirectory: destination, modifier: .move, sameVolume: cross)
        XCTAssertEqual(commandPlan.actions, [DropAction(source: file, operation: .move)])
        XCTAssertEqual(sourceFolder.lastPathComponent, "source")
    }

    func testDroppingIntoCurrentFolderMovesNothingAndCopyIsAllowed() throws {
        let temp = try TemporaryDirectory()
        let folder = try temp.directory("Folder")
        let file = try temp.file("Folder/notes.txt")
        let movePlan = try DropPlanner.plan(sources: [file], destinationDirectory: folder, modifier: .none, sameVolume: { _, _ in true })
        XCTAssertTrue(movePlan.isEmpty)
        XCTAssertEqual(movePlan.skipped, [file])

        let copyPlan = try DropPlanner.plan(sources: [file], destinationDirectory: folder, modifier: .copy, sameVolume: { _, _ in true })
        XCTAssertEqual(copyPlan.actions, [DropAction(source: file, operation: .copy)])
    }

    func testDroppingFolderIntoItselfIsRejected() throws {
        let temp = try TemporaryDirectory()
        let folder = try temp.directory("Folder")
        let child = try temp.directory("Folder/Child")
        XCTAssertThrowsError(try DropPlanner.plan(sources: [folder], destinationDirectory: child, modifier: .copy, sameVolume: { _, _ in true })) { error in
            XCTAssertEqual(error as? DropPlanError, .destinationInsideSource("Folder"))
        }
        XCTAssertThrowsError(try DropPlanner.plan(sources: [folder], destinationDirectory: folder, modifier: .copy, sameVolume: { _, _ in true })) { error in
            XCTAssertEqual(error as? DropPlanError, .destinationInsideSource("Folder"))
        }
        let file = try temp.file("not-a-folder.txt")
        XCTAssertThrowsError(try DropPlanner.plan(sources: [folder], destinationDirectory: file, modifier: .copy, sameVolume: { _, _ in true })) { error in
            XCTAssertEqual(error as? DropPlanError, .destinationNotDirectory("not-a-folder.txt"))
        }
    }

    func testMultipleSourcesChooseOperationPerItem() throws {
        let temp = try TemporaryDirectory()
        let destination = try temp.directory("destination")
        let folder = try temp.directory("folder")
        let a = try temp.file("folder/a.txt")
        let b = try temp.file("folder/b.txt")
        let plan = try DropPlanner.plan(
            sources: [a, b, a],
            destinationDirectory: destination,
            modifier: .none,
            sameVolume: { _, _ in true }
        )
        XCTAssertEqual(plan.actions.count, 2)
        XCTAssertTrue(plan.actions.allSatisfy { $0.operation == .move })
    }

    func testDefaultSameVolumeResolvesSymlinkedDestination() throws {
        let temp = try TemporaryDirectory()
        let file = try temp.file("source/photo.jpg")
        let localLink = temp.url.appendingPathComponent("LocalLink")
        try FileManager.default.createSymbolicLink(atPath: localLink.path, withDestinationPath: temp.url.path)
        XCTAssertTrue(DropPlanner.defaultSameVolume(file, temp.url))
        XCTAssertTrue(DropPlanner.defaultSameVolume(file, localLink))

        guard let other = otherDevicePath(sameAs: temp.url) else {
            throw XCTSkip("No second filesystem is available for a symlink destination test.")
        }
        let externalLink = temp.url.appendingPathComponent("External")
        try FileManager.default.createSymbolicLink(atPath: externalLink.path, withDestinationPath: other.path)
        XCTAssertFalse(DropPlanner.defaultSameVolume(file, externalLink))

        let plan = try DropPlanner.plan(sources: [file], destinationDirectory: externalLink, modifier: .none)
        XCTAssertEqual(plan.actions, [DropAction(source: file.standardizedFileURL, operation: .copy)])
    }

    func testDropValidationUsesCopyForSymlinkedCrossVolumeDestination() throws {
        let temp = try TemporaryDirectory()
        let file = try temp.file("source/photo.jpg")
        guard let other = otherDevicePath(sameAs: temp.url) else {
            throw XCTSkip("No second filesystem is available for a symlink destination test.")
        }
        let externalLink = temp.url.appendingPathComponent("External")
        try FileManager.default.createSymbolicLink(atPath: externalLink.path, withDestinationPath: other.path)
        let validation = DropValidationRules.validate(
            urls: [file],
            destination: externalLink,
            destinationName: externalLink.lastPathComponent,
            modifier: .none,
            toTrash: false,
            trashDirectory: temp.url.appendingPathComponent("Trash", isDirectory: true)
        )
        XCTAssertTrue(validation.isAllowed)
        XCTAssertEqual(validation.copyCount, 1)
        XCTAssertEqual(validation.moveCount, 0)
        XCTAssertEqual(validation.message, "Copy 1 item to External")
    }
}
