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
}
