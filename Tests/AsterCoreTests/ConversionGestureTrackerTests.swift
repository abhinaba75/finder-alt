import XCTest
@testable import AsterCore

final class ConversionGestureTrackerTests: XCTestCase {
    private let start = ConversionPoint(x: 100, y: 200)

    private func openedTracker() -> ConversionGestureTracker {
        var tracker = ConversionGestureTracker()
        XCTAssertTrue(tracker.begin(at: start, modifierHeld: true))
        XCTAssertTrue(tracker.update(point: ConversionPoint(x: 120, y: 200), timestamp: 1.0))
        return tracker
    }

    func testBeginRequiresModifierAndIdlePhase() {
        var tracker = ConversionGestureTracker()
        XCTAssertFalse(tracker.begin(at: start, modifierHeld: false))
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertFalse(tracker.isActive)
        XCTAssertTrue(tracker.begin(at: start, modifierHeld: true))
        XCTAssertEqual(tracker.phase, .tracking)
        XCTAssertEqual(tracker.anchor, start)
        XCTAssertFalse(tracker.begin(at: ConversionPoint(x: 5, y: 5), modifierHeld: true))
        XCTAssertEqual(tracker.anchor, start)
    }

    func testDragThresholdOpensDonut() {
        var tracker = ConversionGestureTracker()
        tracker.begin(at: start, modifierHeld: true)
        // 3 pt stays in tracking.
        XCTAssertFalse(tracker.update(point: ConversionPoint(x: 103, y: 200), timestamp: 0.5))
        XCTAssertEqual(tracker.phase, .tracking)
        // 4 pt is exactly the threshold, still tracking.
        XCTAssertFalse(tracker.update(point: ConversionPoint(x: 104, y: 200), timestamp: 0.6))
        XCTAssertEqual(tracker.phase, .tracking)
        // Past 4 pt opens.
        XCTAssertTrue(tracker.update(point: ConversionPoint(x: 104.5, y: 200), timestamp: 0.7))
        XCTAssertEqual(tracker.phase, .donut)
        XCTAssertEqual(tracker.openedAt ?? -1, 0.7, accuracy: 0.0001)
        XCTAssertTrue(tracker.isDonutOpen)
        XCTAssertEqual(tracker.current, ConversionPoint(x: 104.5, y: 200))
        // Later updates do not report an open again.
        XCTAssertFalse(tracker.update(point: ConversionPoint(x: 150, y: 200), timestamp: 0.8))
    }

    func testReleaseBeforeThresholdIsClick() {
        var tracker = ConversionGestureTracker()
        tracker.begin(at: start, modifierHeld: true)
        tracker.update(point: ConversionPoint(x: 102, y: 201), timestamp: 0.2)
        let outcome = tracker.end(at: ConversionPoint(x: 102, y: 201), modifierHeld: true, selection: DonutSelection(slotIndex: 0))
        XCTAssertEqual(outcome, .click)
        XCTAssertEqual(tracker.phase, .finished(.click))
    }

    func testReleaseInDonutWithSelectionCommits() {
        var tracker = openedTracker()
        tracker.update(point: ConversionPoint(x: 100, y: 260), timestamp: 1.1)
        let selection = DonutSelection(slotIndex: 0, memberIndex: 2)
        let outcome = tracker.end(at: ConversionPoint(x: 100, y: 260), modifierHeld: true, selection: selection)
        XCTAssertEqual(outcome, .committed(selection))
        XCTAssertEqual(tracker.phase, .finished(.committed(selection)))
    }

    func testReleaseOutsideCancels() {
        var tracker = openedTracker()
        // Cursor far outside the ring: no selection is resolved.
        tracker.update(point: ConversionPoint(x: 900, y: 900), timestamp: 1.1)
        let outcome = tracker.end(at: ConversionPoint(x: 900, y: 900), modifierHeld: true, selection: nil)
        XCTAssertEqual(outcome, .cancelled(.releasedOutside))
        XCTAssertEqual(tracker.phase, .finished(.cancelled(.releasedOutside)))
    }

    func testReleaseWithModifierUpCancelsEvenOverSlot() {
        var tracker = openedTracker()
        let outcome = tracker.end(at: start, modifierHeld: false, selection: DonutSelection(slotIndex: 1))
        XCTAssertEqual(outcome, .cancelled(.modifierReleased))
    }

    func testEscapeCancelsAndBlocksLaterCommit() {
        var tracker = openedTracker()
        XCTAssertEqual(tracker.cancel(.escape), .cancelled(.escape))
        XCTAssertEqual(tracker.phase, .finished(.cancelled(.escape)))
        XCTAssertNil(tracker.commit(DonutSelection(slotIndex: 0)))
        // Further pointer updates and cancel calls do nothing.
        XCTAssertFalse(tracker.update(point: ConversionPoint(x: 150, y: 200), timestamp: 2))
        XCTAssertNil(tracker.cancel(.escape))
        let end = tracker.end(at: start, modifierHeld: true, selection: DonutSelection(slotIndex: 0))
        XCTAssertEqual(end, .cancelled(.escape))
    }

    func testCancelBeforeDonutAlsoWorks() {
        var tracker = ConversionGestureTracker()
        tracker.begin(at: start, modifierHeld: true)
        XCTAssertEqual(tracker.cancel(.viewLost), .cancelled(.viewLost))
        XCTAssertFalse(tracker.isActive)
    }

    func testCommitOnlyFromOpenDonut() {
        var tracker = ConversionGestureTracker()
        tracker.begin(at: start, modifierHeld: true)
        XCTAssertNil(tracker.commit(DonutSelection(slotIndex: 0)))
        tracker.reset()
        tracker = openedTracker()
        XCTAssertEqual(tracker.commit(DonutSelection(slotIndex: 1)), .committed(DonutSelection(slotIndex: 1)))
        XCTAssertEqual(tracker.phase, .finished(.committed(DonutSelection(slotIndex: 1))))
    }

    func testDirectionChangesCountReversals() {
        var tracker = openedTracker()
        // Continue right and up: no reversal.
        tracker.update(point: ConversionPoint(x: 160, y: 200), timestamp: 1.1)
        tracker.update(point: ConversionPoint(x: 200, y: 240), timestamp: 1.2)
        tracker.update(point: ConversionPoint(x: 240, y: 280), timestamp: 1.3)
        XCTAssertEqual(tracker.directionChanges, 0)
        // Cross to the other side of the anchor: one change.
        tracker.update(point: ConversionPoint(x: 20, y: 120), timestamp: 1.4)
        XCTAssertEqual(tracker.directionChanges, 1)
        // Keep orbiting the anchor: no extra change.
        tracker.update(point: ConversionPoint(x: 60, y: 120), timestamp: 1.5)
        tracker.update(point: ConversionPoint(x: 120, y: 160), timestamp: 1.6)
        tracker.update(point: ConversionPoint(x: 200, y: 200), timestamp: 1.7)
        XCTAssertEqual(tracker.directionChanges, 1)
        // Turn back: second change.
        tracker.update(point: ConversionPoint(x: 60, y: 120), timestamp: 1.8)
        XCTAssertEqual(tracker.directionChanges, 2)
        // A 90-degree turn has dot zero and does not count as a change.
        tracker.update(point: ConversionPoint(x: 20, y: 240), timestamp: 1.9)
        XCTAssertEqual(tracker.directionChanges, 2)
        // Moving to the anchor has a zero vector and is ignored.
        tracker.update(point: start, timestamp: 2.0)
        XCTAssertEqual(tracker.directionChanges, 2)
    }

    func testDwellOpensGroupAfterInterval() {
        var tracker = openedTracker()
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.0))
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.10))
        XCTAssertTrue(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.16))
        XCTAssertTrue(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.30))
        // Leaving the slot resets the timer.
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 1, timestamp: 2.4))
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.5))
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.6))
        XCTAssertTrue(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.66))
        tracker.resetDwell()
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.7))
        XCTAssertFalse(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.8))
        XCTAssertTrue(tracker.dwellOpen(forGroupAt: 0, timestamp: 2.86))
    }

    func testKeyboardOpensDonutWithoutDrag() {
        var tracker = ConversionGestureTracker()
        XCTAssertTrue(tracker.openKeyboard(at: start))
        XCTAssertEqual(tracker.phase, .donut)
        XCTAssertTrue(tracker.isDonutOpen)
        XCTAssertTrue(tracker.isActive)
        XCTAssertFalse(tracker.openKeyboard(at: start))
        // The keyboard path commits directly, without holding the pointer modifier.
        XCTAssertEqual(tracker.commit(DonutSelection(slotIndex: 0, memberIndex: 1)), .committed(DonutSelection(slotIndex: 0, memberIndex: 1)))
        XCTAssertEqual(tracker.phase, .finished(.committed(DonutSelection(slotIndex: 0, memberIndex: 1))))
    }

    func testKeyboardOpenRequiresIdle() {
        var tracker = ConversionGestureTracker()
        tracker.begin(at: start, modifierHeld: true)
        XCTAssertFalse(tracker.openKeyboard(at: start))
        XCTAssertEqual(tracker.phase, .tracking)
    }

    func testEndFromIdleIsClickAndResetClearsState() {
        var tracker = ConversionGestureTracker()
        XCTAssertEqual(tracker.end(at: start, modifierHeld: true, selection: nil), .click)
        tracker.reset()
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertNil(tracker.anchor)
        XCTAssertNil(tracker.openedAt)
        XCTAssertEqual(tracker.directionChanges, 0)
        XCTAssertEqual(tracker.current, .zero)
        // A fresh gesture works after reset.
        XCTAssertTrue(tracker.begin(at: start, modifierHeld: true))
        XCTAssertTrue(tracker.update(point: ConversionPoint(x: 150, y: 200), timestamp: 3))
        XCTAssertEqual(tracker.phase, .donut)
    }

    /// Simulates a full Option-drag path over a donut: the donut opens when
    /// the drag leaves the 4 pt threshold, the cursor angle selects a slot
    /// through the geometry, and the release commits that slot.
    func testFakeMousePathOverDonutCommitsAngledSlot() {
        let geometry = DonutGeometry()
        let panelCenter = ConversionPoint(x: 500, y: 400)
        let slots = [
            DonutSlot(id: "group.images", title: "Images", members: [
                DonutSubSlot(id: "jpeg", title: "JPEG", formatID: "jpeg"),
                DonutSubSlot(id: "heic", title: "HEIC", formatID: "heic")
            ]),
            DonutSlot(id: "pdf", title: "PDF"),
            DonutSlot(id: "text", title: "TXT")
        ]
        var tracker = ConversionGestureTracker()
        var openGroup: Int?
        var openGroupAt: Double?
        var highlighted: DonutHit = .hub
        let path: [(Double, Double)] = [
            (500, 400), // mouse-down in the centre (hub)
            (503, 400), // below threshold, still hub
            (600, 400), // opens the donut at 90 degrees: PDF slice
            (500, 500), // straight up: group slice 0, dwell starts
            (500, 510), // still on the group, dwell running
            (500, 520), // dwell elapsed: sub-ring opens for the group
            (500, 580), // sub-ring on the group center, no member
            (470, 556), // sub-ring left of center: member 0 (JPEG)
            (470, 556)
        ]
        var didOpen = false
        var dwellOpenedAt: Double?
        for (index, entry) in path.enumerated() {
            let timestamp = Double(index) * 0.1
            let point = ConversionPoint(x: entry.0, y: entry.1)
            if index == 0 {
                XCTAssertTrue(tracker.begin(at: point, modifierHeld: true))
                continue
            }
            let openedNow = tracker.update(point: point, timestamp: timestamp)
            if openedNow {
                didOpen = true
                openGroup = nil
                dwellOpenedAt = nil
            }
            if !didOpen { continue }
            if tracker.isDonutOpen {
                var hit = geometry.hitTest(point: point, center: panelCenter, slots: slots, openGroupIndex: openGroup)
                if case .groupHeader(let groupIndex) = hit {
                    if openGroup != groupIndex {
                        if tracker.dwellOpen(forGroupAt: groupIndex, timestamp: timestamp),
                           geometry.memberAngles(groupIndex: groupIndex, slotCount: slots.count, memberCount: slots[groupIndex].members.count) != nil {
                            openGroup = groupIndex
                            dwellOpenedAt = timestamp
                            hit = geometry.hitTest(point: point, center: panelCenter, slots: slots, openGroupIndex: openGroup)
                        }
                    } else if tracker.dwellOpen(forGroupAt: groupIndex, timestamp: timestamp) {
                        openGroup = groupIndex
                        dwellOpenedAt = timestamp
                        hit = geometry.hitTest(point: point, center: panelCenter, slots: slots, openGroupIndex: openGroup)
                    }
                } else if case .slice = hit, openGroup != nil {
                    openGroup = nil
                    tracker.resetDwell()
                }
                highlighted = hit
            }
        }
        XCTAssertTrue(didOpen)
        XCTAssertTrue(tracker.isDonutOpen)
        XCTAssertNotNil(dwellOpenedAt)
        XCTAssertNotNil(openGroup)
        XCTAssertEqual(openGroup, 0)
        guard case .subSlice(let groupIndex, let memberIndex) = highlighted else {
            return XCTFail("Expected a sub-slice highlight, got \(highlighted)")
        }
        XCTAssertEqual(groupIndex, 0)
        XCTAssertEqual(memberIndex, 0)
        let selection = DonutSelection(slotIndex: groupIndex, memberIndex: memberIndex)
        let outcome = tracker.end(at: tracker.current, modifierHeld: true, selection: selection)
        XCTAssertEqual(outcome, .committed(selection))
        XCTAssertEqual(DonutBuilder.formatID(for: selection, in: slots), "jpeg")
    }
}
