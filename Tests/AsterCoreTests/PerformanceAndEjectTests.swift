import Foundation
import XCTest
@testable import AsterCore

final class ItemListDiffTests: XCTestCase {
    func testUnchangedListIsEmpty() {
        let diff = ItemListDiff.make(old: ["a", "b", "c"], new: ["a", "b", "c"])
        XCTAssertTrue(diff.isEmpty)
        XCTAssertFalse(diff.canApplyIncrementally)
        XCTAssertFalse(diff.requiresReload)
    }

    func testInsertionAndRemovalUseDescendingRemovalsAndAscendingInsertions() {
        let diff = ItemListDiff.make(
            old: ["a", "c", "e", "g"],
            new: ["a", "b", "c", "e", "f", "h"]
        )
        XCTAssertFalse(diff.requiresReload)
        XCTAssertTrue(diff.canApplyIncrementally)
        XCTAssertEqual(diff.removedOldIndexes, [3]) // "g"
        XCTAssertEqual(diff.insertedNewIndexes, [1, 4, 5]) // "b", "f", "h"
    }

    func testRemovalOnlyAndInsertionOnly() {
        let removal = ItemListDiff.make(old: ["a", "b", "c"], new: ["b"])
        XCTAssertEqual(removal.removedOldIndexes, [2, 0])
        XCTAssertTrue(removal.insertedNewIndexes.isEmpty)
        XCTAssertTrue(removal.canApplyIncrementally)

        let insertion = ItemListDiff.make(old: ["b"], new: ["a", "b", "c"])
        XCTAssertTrue(insertion.removedOldIndexes.isEmpty)
        XCTAssertEqual(insertion.insertedNewIndexes, [0, 2])
        XCTAssertTrue(insertion.canApplyIncrementally)
    }

    func testReorderRequiresReload() {
        let diff = ItemListDiff.make(old: ["a", "b", "c"], new: ["c", "b", "a"])
        XCTAssertTrue(diff.requiresReload)
        XCTAssertFalse(diff.canApplyIncrementally)
        XCTAssertEqual(diff.removedOldIndexes, [])
        XCTAssertEqual(diff.insertedNewIndexes, [])
    }

    func testDuplicateIdentifiersFallBackToReload() {
        let diff = ItemListDiff.make(old: ["a", "a"], new: ["a"])
        XCTAssertTrue(diff.requiresReload)
        XCTAssertFalse(diff.canApplyIncrementally)
    }
}

final class CostLimitedCacheTests: XCTestCase {
    func testReadTouchesEntryAndEvictsLeastRecentlyUsed() {
        let cache = CostLimitedCache<Int>(costLimit: 100, countLimit: 10)
        cache.insert(1, forKey: "a", cost: 40)
        cache.insert(2, forKey: "b", cost: 40)
        XCTAssertEqual(cache.value(forKey: "a"), 1) // "a" is newest now
        cache.insert(3, forKey: "c", cost: 40)
        XCTAssertEqual(cache.totalCost, 80)
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)
    }

    func testCountLimitEvictsOldestEntry() {
        let cache = CostLimitedCache<String>(costLimit: 1_000, countLimit: 2)
        cache.insert("one", forKey: "1", cost: 1)
        cache.insert("two", forKey: "2", cost: 1)
        cache.insert("three", forKey: "3", cost: 1)
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.value(forKey: "1"))
        XCTAssertEqual(cache.value(forKey: "2"), "two")
        XCTAssertEqual(cache.value(forKey: "3"), "three")
    }

    func testOverwriteUpdatesCostAndOversizedEntryIsRejected() {
        let cache = CostLimitedCache<Int>(costLimit: 100, countLimit: 10)
        cache.insert(1, forKey: "a", cost: 30)
        cache.insert(2, forKey: "a", cost: 50)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 50)
        XCTAssertEqual(cache.value(forKey: "a"), 2)
        cache.insert(3, forKey: "too-big", cost: 101)
        XCTAssertNil(cache.value(forKey: "too-big"))
        XCTAssertEqual(cache.totalCost, 50)
    }

    func testRemoveAllClearsCache() {
        let cache = CostLimitedCache<Int>(costLimit: 100, countLimit: 10)
        cache.insert(1, forKey: "a", cost: 10)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)
        XCTAssertNil(cache.value(forKey: "a"))
    }
}

final class VolumeEjectStateMachineTests: XCTestCase {
    func testBeginPreventsDuplicateRequestsAndFinishClearsState() {
        var machine = VolumeEjectStateMachine()
        XCTAssertTrue(machine.begin("/Volumes/Disk"))
        XCTAssertFalse(machine.begin("/Volumes/Disk"))
        XCTAssertTrue(machine.isEjecting("/Volumes/Disk"))
        machine.finish("/Volumes/Disk")
        XCTAssertFalse(machine.isEjecting("/Volumes/Disk"))
        XCTAssertNil(machine.failureMessage(for: "/Volumes/Disk"))
        XCTAssertTrue(machine.begin("/Volumes/Disk"))
    }

    func testBusyErrorMapsToInUseMessage() {
        var machine = VolumeEjectStateMachine()
        XCTAssertTrue(machine.begin("/Volumes/Disk"))
        let busy = NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY), userInfo: [
            NSLocalizedDescriptionKey: "Resource busy"
        ])
        let message = machine.fail("/Volumes/Disk", error: busy)
        XCTAssertEqual(message, "Could not eject: the disk is in use.")
        XCTAssertEqual(machine.failureMessage(for: "/Volumes/Disk"), "Could not eject: the disk is in use.")
        XCTAssertFalse(machine.isEjecting("/Volumes/Disk"))
    }

    func testBusyTextInUnderlyingErrorMapsToInUseMessage() {
        let underlying = NSError(domain: NSCocoaErrorDomain, code: 491, userInfo: [
            NSLocalizedDescriptionKey: "The volume is busy."
        ])
        let error = NSError(domain: NSCocoaErrorDomain, code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not unmount.",
            NSUnderlyingErrorKey: underlying
        ])
        XCTAssertEqual(VolumeEjectStateMachine.message(for: error), "Could not eject: the disk is in use.")
    }

    func testPermissionErrorMapsToPermissionMessage() {
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM), userInfo: [
            NSLocalizedDescriptionKey: "Operation not permitted"
        ])
        XCTAssertEqual(VolumeEjectStateMachine.message(for: error), "Could not eject: you do not have permission.")
    }

    func testOtherErrorKeepsLocalizedDescription() {
        let error = NSError(domain: "test", code: 7, userInfo: [
            NSLocalizedDescriptionKey: "The disk disappeared."
        ])
        XCTAssertEqual(VolumeEjectStateMachine.message(for: error), "Could not eject: The disk disappeared.")
    }
}

final class VolumeServiceFilterTests: XCTestCase {
    func testRootDiskIsIncluded() {
        XCTAssertTrue(VolumeService.includes(volumePath: "/", isEjectable: false, isRemovable: false, isLocal: true))
    }

    func testEjectableVolumeOutsideVolumesIsIncluded() {
        XCTAssertTrue(VolumeService.includes(
            volumePath: "/Users/runner/Desktop/AsterImage",
            isEjectable: true,
            isRemovable: false,
            isLocal: true
        ))
        XCTAssertTrue(VolumeService.includes(
            volumePath: "/Volumes/AsterEject",
            isEjectable: true,
            isRemovable: false,
            isLocal: true
        ))
    }

    func testRemovableAndRemoteVolumesAreIncluded() {
        XCTAssertTrue(VolumeService.includes(volumePath: "/Volumes/USB", isEjectable: false, isRemovable: true, isLocal: true))
        XCTAssertTrue(VolumeService.includes(volumePath: "/Volumes/Share", isEjectable: false, isRemovable: false, isLocal: false))
    }

    func testInternalSystemMountsAreExcluded() {
        XCTAssertFalse(VolumeService.includes(
            volumePath: "/System/Volumes/Data",
            isEjectable: true,
            isRemovable: false,
            isLocal: true
        ))
        XCTAssertFalse(VolumeService.includes(
            volumePath: "/System/Cryptexes/OS",
            isEjectable: false,
            isRemovable: false,
            isLocal: false
        ))
    }

    func testOrdinaryLocalFolderIsNotAVolumeRow() {
        XCTAssertFalse(VolumeService.includes(
            volumePath: "/Users/runner/Documents",
            isEjectable: false,
            isRemovable: false,
            isLocal: true
        ))
    }
}
