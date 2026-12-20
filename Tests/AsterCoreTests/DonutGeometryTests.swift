import XCTest
@testable import AsterCore

final class DonutGeometryTests: XCTestCase {
    private let geometry = DonutGeometry()
    private let center = ConversionPoint(x: 0, y: 0)

    private func point(angle: Double, radius: Double, center: ConversionPoint = .zero) -> ConversionPoint {
        let radians = angle * .pi / 180
        return ConversionPoint(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
    }

    private func imageSlots() -> [DonutSlot] {
        [
            DonutSlot(id: "group.images", title: "Images", members: [
                DonutSubSlot(id: "jpeg", title: "JPEG", formatID: "jpeg"),
                DonutSubSlot(id: "heic", title: "HEIC", formatID: "heic"),
                DonutSubSlot(id: "webp", title: "WebP", formatID: "webp"),
                DonutSubSlot(id: "tiff", title: "TIFF", formatID: "tiff"),
                DonutSubSlot(id: "bmp", title: "BMP", formatID: "bmp")
            ]),
            DonutSlot(id: "pdf", title: "PDF")
        ]
    }

    // MARK: Geometry

    func testPanelSizeReservesSubRingOnlyForGroups() {
        let plain = geometry.panelSize(hasGroups: false)
        let grouped = geometry.panelSize(hasGroups: true)
        XCTAssertEqual(plain.width, 308, accuracy: 0.001)
        XCTAssertEqual(plain.height, 308, accuracy: 0.001)
        XCTAssertEqual(grouped.width, 412, accuracy: 0.001)
        XCTAssertEqual(grouped.height, 412, accuracy: 0.001)
        XCTAssertEqual(geometry.innerRadius, 63, accuracy: 0.001)
        XCTAssertEqual(geometry.subRingOuterRadius, 202, accuracy: 0.001)
    }

    func testAngleStartsAtTopAndRunsClockwise() {
        XCTAssertEqual(geometry.angle(of: ConversionPoint(x: 0, y: 100), center: center), 0, accuracy: 0.001)
        XCTAssertEqual(geometry.angle(of: ConversionPoint(x: 100, y: 0), center: center), 90, accuracy: 0.001)
        XCTAssertEqual(geometry.angle(of: ConversionPoint(x: 0, y: -100), center: center), 180, accuracy: 0.001)
        XCTAssertEqual(geometry.angle(of: ConversionPoint(x: -100, y: 0), center: center), 270, accuracy: 0.001)
        XCTAssertEqual(geometry.angle(of: ConversionPoint(x: 1, y: 1), center: center), 45, accuracy: 0.001)
    }

    func testSliceCentersAndBoundariesForFourSlices() {
        let angles = geometry.sliceAngles(count: 4)
        XCTAssertEqual(angles.map(\.center), [0, 90, 180, 270])
        XCTAssertEqual(angles[0].start, -45, accuracy: 0.001)
        XCTAssertEqual(angles[0].end, 45, accuracy: 0.001)
        XCTAssertEqual(geometry.slotIndex(forAngle: 0, count: 4), 0)
        XCTAssertEqual(geometry.slotIndex(forAngle: 44.9, count: 4), 0)
        XCTAssertEqual(geometry.slotIndex(forAngle: 45.1, count: 4), 1)
        XCTAssertEqual(geometry.slotIndex(forAngle: 134, count: 4), 1)
        XCTAssertEqual(geometry.slotIndex(forAngle: 136, count: 4), 2)
        XCTAssertEqual(geometry.slotIndex(forAngle: 180, count: 4), 2)
        XCTAssertEqual(geometry.slotIndex(forAngle: 270, count: 4), 3)
        XCTAssertEqual(geometry.slotIndex(forAngle: 315, count: 4), 0)
        XCTAssertEqual(geometry.slotIndex(forAngle: -46, count: 4), 3)
        XCTAssertEqual(geometry.slotIndex(forAngle: 405, count: 4), 1)
        XCTAssertNil(geometry.slotIndex(forAngle: 0, count: 0))
    }

    func testSliceCountAtMostTwelve() {
        XCTAssertEqual(geometry.maxSlices, 12)
        let angles = geometry.sliceAngles(count: 12)
        XCTAssertEqual(angles.count, 12)
        XCTAssertEqual(angles[3].center, 90, accuracy: 0.001)
        XCTAssertEqual(geometry.slotIndex(forAngle: 89, count: 12), 3)
        XCTAssertEqual(geometry.slotIndex(forAngle: 91, count: 12), 3)
        XCTAssertEqual(geometry.slotIndex(forAngle: 104, count: 12), 3)
        XCTAssertEqual(geometry.slotIndex(forAngle: 106, count: 12), 4)
        XCTAssertEqual(geometry.slotIndex(forAngle: 359, count: 12), 0)
    }

    // MARK: Hit testing

    func testCentreDeadZoneReturnsHub() {
        let slots = imageSlots()
        XCTAssertEqual(geometry.hitTest(point: center, center: center, slots: slots), .hub)
        let inside = geometry.innerRadius - 1
        XCTAssertEqual(geometry.hitTest(point: point(angle: 30, radius: inside), center: center, slots: slots), .hub)
        let edge = geometry.innerRadius + 1
        let hit = geometry.hitTest(point: point(angle: 0, radius: edge), center: center, slots: slots)
        XCTAssertEqual(hit, .groupHeader(index: 0))
    }

    func testRingBandMapsAngleToSliceAndGroup() {
        let slots = imageSlots()
        // Slice 0 (group Images) is centered on the top, slice 1 (PDF) on the bottom.
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: 100), center: center, slots: slots), .groupHeader(index: 0))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 10, radius: 100), center: center, slots: slots), .groupHeader(index: 0))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 89, radius: 100), center: center, slots: slots), .groupHeader(index: 0))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 100, radius: 100), center: center, slots: slots), .slice(index: 1))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 200, radius: 100), center: center, slots: slots), .slice(index: 1))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 350, radius: 100), center: center, slots: slots), .groupHeader(index: 0))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 90, radius: geometry.outerRadius), center: center, slots: slots), .slice(index: 1))
    }

    func testOvershootOutsideRingIsOutside() {
        let slots = [DonutSlot(id: "pdf", title: "PDF"), DonutSlot(id: "text", title: "TXT")]
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: geometry.outerRadius + 0.5), center: center, slots: slots), .outside)
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: 260), center: center, slots: slots), .outside)
        // With groups in the face, the sub-ring is only active for the open group.
        let grouped = imageSlots()
        let subRingPoint = point(angle: 0, radius: geometry.outerRadius + geometry.subRingGap + 10)
        XCTAssertEqual(geometry.hitTest(point: subRingPoint, center: center, slots: grouped), .outside)
        XCTAssertEqual(geometry.hitTest(point: point(angle: 180, radius: geometry.outerRadius + geometry.subRingGap + 10), center: center, slots: grouped, openGroupIndex: 0), .outside)
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: geometry.subRingOuterRadius + 1), center: center, slots: grouped, openGroupIndex: 0), .outside)
    }

    func testSubRingGapIsOutside() {
        let grouped = imageSlots()
        let gapRadius = geometry.outerRadius + geometry.subRingGap / 2
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: gapRadius), center: center, slots: grouped, openGroupIndex: 0), .outside)
    }

    func testOpenGroupSubRingMapsMembers() {
        let grouped = imageSlots()
        let memberRadius = geometry.outerRadius + geometry.subRingGap + geometry.subRingDepth / 2
        // Two top-level slots: group 0 spans 180 degrees centered at 0. Five members
        // split that span: 36 degrees each, centered at -72, -36, 0, 36, 72.
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .subSlice(groupIndex: 0, memberIndex: 2))
        XCTAssertEqual(geometry.hitTest(point: point(angle: -70, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .subSlice(groupIndex: 0, memberIndex: 0))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 70, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .subSlice(groupIndex: 0, memberIndex: 4))
        XCTAssertEqual(geometry.hitTest(point: point(angle: -50, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .subSlice(groupIndex: 0, memberIndex: 1))
        XCTAssertEqual(geometry.hitTest(point: point(angle: -60, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .subSlice(groupIndex: 0, memberIndex: 0))
        // Outside the group's spread, the sub-ring has no member.
        XCTAssertEqual(geometry.hitTest(point: point(angle: 150, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 0), .outside)
        // Opening a non-group index still leaves the sub-ring empty.
        XCTAssertEqual(geometry.hitTest(point: point(angle: 180, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 1), .outside)
        XCTAssertEqual(geometry.hitTest(point: point(angle: 0, radius: memberRadius), center: center, slots: grouped, openGroupIndex: 5), .outside)
    }

    func testHitTestCapsAtTwelveSlices() {
        let slots = (0..<15).map { DonutSlot(id: "f\($0)", title: "F\($0)") }
        // 12 slices: 30 degrees each. Slot 11 spans 315..345; the 20 degrees after
        // that wrap to slot 0, and the geometry never reaches the unused slots.
        XCTAssertEqual(geometry.hitTest(point: point(angle: 330, radius: 100), center: center, slots: slots), .slice(index: 11))
        XCTAssertEqual(geometry.hitTest(point: point(angle: 350, radius: 100), center: center, slots: slots), .slice(index: 0))
    }

    // MARK: Placement

    func testPlacementCentersOnCursor() {
        let placement = geometry.place(
            cursor: ConversionPoint(x: 500, y: 400),
            panelSize: geometry.panelSize(hasGroups: false),
            visibleFrame: ConversionRect(x: 0, y: 0, width: 1000, height: 800)
        )
        XCTAssertNotNil(placement)
        XCTAssertEqual(placement?.scale ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(placement?.center.x ?? 0, 500, accuracy: 0.001)
        XCTAssertEqual(placement?.center.y ?? 0, 400, accuracy: 0.001)
        XCTAssertEqual(placement?.frame.width ?? 0, 308, accuracy: 0.001)
        XCTAssertEqual(placement?.frame.midX ?? 0, 500, accuracy: 0.001)
    }

    func testPlacementClampsToVisibleFrameAtEdges() {
        let visible = ConversionRect(x: 0, y: 0, width: 1000, height: 800)
        let size = geometry.panelSize(hasGroups: true)
        let bottomLeft = geometry.place(cursor: ConversionPoint(x: 5, y: 5), panelSize: size, visibleFrame: visible)
        XCTAssertNotNil(bottomLeft)
        XCTAssertEqual(bottomLeft?.frame.minX ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(bottomLeft?.frame.minY ?? -1, 0, accuracy: 0.001)
        XCTAssertTrue(visible.contains(bottomLeft?.frame ?? ConversionRect(x: 0, y: 0, width: 0, height: 0)))
        let topRight = geometry.place(cursor: ConversionPoint(x: 995, y: 795), panelSize: size, visibleFrame: visible)
        XCTAssertNotNil(topRight)
        XCTAssertEqual(topRight?.frame.maxX ?? -1, 1000, accuracy: 0.001)
        XCTAssertEqual(topRight?.frame.maxY ?? -1, 800, accuracy: 0.001)
        // Overshoot far outside the screen still clamps inside.
        let overshoot = geometry.place(cursor: ConversionPoint(x: 1400, y: 1200), panelSize: size, visibleFrame: visible)
        XCTAssertTrue(visible.contains(overshoot?.frame ?? ConversionRect(x: 0, y: 0, width: 0, height: 0)))
        // The ring center moves with the clamped frame so the cursor sits at its edge.
        XCTAssertEqual(overshoot?.center.x ?? 0, 1000 - 206, accuracy: 0.5)
    }

    func testPlacementScalesDownForSmallVisibleFrames() {
        let size = geometry.panelSize(hasGroups: true)
        let visible = ConversionRect(x: 0, y: 0, width: 1000, height: 320)
        let placement = geometry.place(cursor: ConversionPoint(x: 500, y: 160), panelSize: size, visibleFrame: visible)
        XCTAssertNotNil(placement)
        let scale = placement?.scale ?? 0
        XCTAssertLessThan(scale, 1)
        XCTAssertGreaterThanOrEqual(scale, 0.6 - 0.0001)
        XCTAssertTrue(visible.contains(placement?.frame ?? ConversionRect(x: 0, y: 0, width: 0, height: 0)))
        XCTAssertEqual((placement?.frame.height ?? 0) / 412, scale, accuracy: 0.001)
    }

    func testPlacementReturnsNilWhenFrameTooSmall() {
        let size = geometry.panelSize(hasGroups: true)
        let tiny = ConversionRect(x: 0, y: 0, width: 1000, height: 200)
        XCTAssertNil(geometry.place(cursor: ConversionPoint(x: 500, y: 100), panelSize: size, visibleFrame: tiny))
        let zero = ConversionRect(x: 0, y: 0, width: 0, height: 0)
        XCTAssertNil(geometry.place(cursor: .zero, panelSize: size, visibleFrame: zero))
    }

    func testPlacementOnNegativeOriginScreen() {
        let leftScreen = ConversionRect(x: -1920, y: 0, width: 1920, height: 1080)
        let visible = ConversionRect(x: -1920, y: 0, width: 1920, height: 1055)
        let size = geometry.panelSize(hasGroups: false)
        let placement = geometry.place(cursor: ConversionPoint(x: -1900, y: 100), panelSize: size, visibleFrame: visible)
        XCTAssertNotNil(placement)
        XCTAssertTrue(visible.contains(placement?.frame ?? ConversionRect(x: 0, y: 0, width: 0, height: 0)))
        XCTAssertEqual(placement?.frame.minX ?? 0, -1920, accuracy: 0.001)
        let middle = geometry.place(cursor: ConversionPoint(x: -960, y: 500), panelSize: size, visibleFrame: visible)
        XCTAssertEqual(middle?.center.x ?? 0, -960, accuracy: 0.001)
    }

    func testScreenIndexHandlesMultipleScreensAndNegativeOrigins() {
        let screens = [
            ConversionRect(x: 0, y: 0, width: 1440, height: 900),
            ConversionRect(x: -1920, y: 0, width: 1920, height: 1080)
        ]
        XCTAssertEqual(DonutGeometry.screenIndex(containing: ConversionPoint(x: 100, y: 100), in: screens), 0)
        XCTAssertEqual(DonutGeometry.screenIndex(containing: ConversionPoint(x: 1439, y: 899), in: screens), 0)
        XCTAssertEqual(DonutGeometry.screenIndex(containing: ConversionPoint(x: -10, y: 100), in: screens), 1)
        XCTAssertEqual(DonutGeometry.screenIndex(containing: ConversionPoint(x: -1919, y: 1079), in: screens), 1)
        XCTAssertNil(DonutGeometry.screenIndex(containing: ConversionPoint(x: -5000, y: 100), in: screens))
        XCTAssertNil(DonutGeometry.screenIndex(containing: ConversionPoint(x: 100, y: 5000), in: screens))
    }

    func testScaledGeometryKeepsBandRatios() {
        let scaled = geometry.scaled(by: 0.75)
        XCTAssertEqual(scaled.outerRadius, 112.5, accuracy: 0.001)
        XCTAssertEqual(scaled.innerRadius / scaled.outerRadius, geometry.innerRadius / geometry.outerRadius, accuracy: 0.0001)
        XCTAssertEqual(scaled.subRingOuterRadius / scaled.outerRadius, geometry.subRingOuterRadius / geometry.outerRadius, accuracy: 0.0001)
        XCTAssertEqual(scaled.scaled(by: 1), scaled)
    }

    // MARK: DonutBuilder

    func testImagePlanBuildsImagesGroupAndPDF() {
        let plan = ConversionMenuPlan(sources: [URL(fileURLWithPath: "/tmp/a.png")], targets: [
            ConversionTargetOption(formatID: "jpeg", title: "JPEG", familyKey: "image.export.jpeg"),
            ConversionTargetOption(formatID: "heic", title: "HEIC", familyKey: "image.export.heic"),
            ConversionTargetOption(formatID: "webp", title: "WebP", familyKey: "image.export.webp"),
            ConversionTargetOption(formatID: "tiff", title: "TIFF", familyKey: "image.export.tiff"),
            ConversionTargetOption(formatID: "bmp", title: "BMP", familyKey: "image.export.bmp"),
            ConversionTargetOption(formatID: "pdf", title: "PDF", familyKey: "pdf.create")
        ])
        let slots = DonutBuilder.slots(for: plan)
        XCTAssertEqual(slots.map(\.title), ["Images", "PDF"])
        XCTAssertTrue(slots[0].isGroup)
        XCTAssertFalse(slots[1].isGroup)
        XCTAssertEqual(slots[0].members.map(\.title), ["JPEG", "HEIC", "WebP", "TIFF", "BMP"])
        XCTAssertEqual(slots[0].members.map(\.formatID), ["jpeg", "heic", "webp", "tiff", "bmp"])
        XCTAssertEqual(DonutBuilder.formatID(for: DonutSelection(slotIndex: 0, memberIndex: 1), in: slots), "heic")
        XCTAssertEqual(DonutBuilder.formatID(for: DonutSelection(slotIndex: 1), in: slots), "pdf")
    }

    func testTextPlanBuildsTextGroup() {
        let plan = ConversionMenuPlan(sources: [URL(fileURLWithPath: "/tmp/a.txt")], targets: [
            ConversionTargetOption(formatID: "markdown", title: "Markdown", familyKey: "text.markdown"),
            ConversionTargetOption(formatID: "html", title: "HTML", familyKey: "text.html")
        ])
        let slots = DonutBuilder.slots(for: plan)
        XCTAssertEqual(slots.count, 1)
        XCTAssertEqual(slots[0].title, "Text")
        XCTAssertEqual(slots[0].members.map(\.title), ["Markdown", "HTML"])
        XCTAssertEqual(DonutBuilder.formatID(for: DonutSelection(slotIndex: 0, memberIndex: 0), in: slots), "markdown")
    }

    func testSelectionResolutionRejectsBadIndices() {
        let plan = ConversionMenuPlan(sources: [URL(fileURLWithPath: "/tmp/a.png")], targets: [
            ConversionTargetOption(formatID: "jpeg", title: "JPEG", familyKey: nil),
            ConversionTargetOption(formatID: "pdf", title: "PDF", familyKey: nil)
        ])
        let slots = DonutBuilder.slots(for: plan)
        XCTAssertNil(DonutBuilder.formatID(for: DonutSelection(slotIndex: 0), in: slots))
        XCTAssertNil(DonutBuilder.formatID(for: DonutSelection(slotIndex: 0, memberIndex: 4), in: slots))
        XCTAssertNil(DonutBuilder.formatID(for: DonutSelection(slotIndex: 1, memberIndex: 0), in: slots))
        XCTAssertNil(DonutBuilder.formatID(for: DonutSelection(slotIndex: 5), in: slots))
        XCTAssertNil(DonutBuilder.formatID(for: DonutSelection(slotIndex: -1), in: slots))
    }

    func testBuilderCapsAtTwelveSlotsAndSixMembers() {
        let singles = ["pdf", "docx", "xlsx", "pptx", "mp4", "mp3", "epub", "zip", "ttf", "dwg", "stl", "geojson", "exr", "ico"]
        let targets = singles.map { ConversionTargetOption(formatID: $0, title: $0, familyKey: nil) }
        let slots = DonutBuilder.slots(for: ConversionMenuPlan(sources: [], targets: targets))
        XCTAssertEqual(slots.count, 12)
        XCTAssertEqual(slots.first?.title, "PDF")
        XCTAssertFalse(slots.contains(where: \.isGroup))

        let imageIDs = ["jpeg", "heic", "webp", "tiff", "bmp", "png"]
        var big = ConversionMenuPlan(sources: [URL(fileURLWithPath: "/tmp/a.png")], targets: imageIDs.map {
            ConversionTargetOption(formatID: $0, title: $0, familyKey: nil)
        })
        XCTAssertEqual(DonutBuilder.slots(for: big).first?.members.count, 6)
        // A seventh image target would not fit the sub-ring.
        big = ConversionMenuPlan(sources: [], targets: imageIDs.map {
            ConversionTargetOption(formatID: $0, title: $0, familyKey: nil)
        } + [ConversionTargetOption(formatID: "jpeg", title: "JPEG", familyKey: nil)])
        XCTAssertEqual(DonutBuilder.slots(for: big).first?.members.count, 6)
    }

    func testBuilderUsesRealPlanFromFiles() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("donut-tests-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: png)
        let plan = ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { _ in true })
        XCTAssertNotNil(plan)
        let slots = DonutBuilder.slots(for: plan!)
        XCTAssertEqual(slots.first?.title, "Images")
        let formats = slots.first?.members.map(\.formatID) ?? []
        XCTAssertEqual(Array(formats.prefix(2)), ["jpeg", "heic"])
        XCTAssertTrue(slots.contains(where: { $0.id == "pdf" }))

        // The master switch removes the donut plan entirely.
        XCTAssertNil(ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { $0 == "enabled" ? false : true }))
        // The context menu switch does not affect the donut.
        let noMenu = ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { $0 == "entry.contextMenu" ? false : true })
        XCTAssertNotNil(noMenu)
        XCTAssertNil(ConversionMenuBuilder.plan(for: [png], isSwitchOn: { $0 == "entry.contextMenu" ? false : true }))
        // Family switches remove targets from the slots.
        let noPDF = ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { $0 != "family.pdf" })
        let slotsNoPDF = DonutBuilder.slots(for: noPDF!)
        XCTAssertFalse(slotsNoPDF.contains(where: { $0.id == "pdf" }))
        XCTAssertEqual(slotsNoPDF.first?.title, "Images")
        // With the source family off there are no targets and no slots.
        let noImages = ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { $0 != "family.images" })
        XCTAssertEqual(DonutBuilder.slots(for: noImages!).count, 0)
        let noTargets = ConversionMenuBuilder.donutPlan(for: [png], isSwitchOn: { $0 != "family.images" && $0 != "family.pdf" })
        XCTAssertEqual(DonutBuilder.slots(for: noTargets!).count, 0)
    }

    func testGroupsSwitchFlattensSubRing() {
        let plan = ConversionMenuPlan(sources: [URL(fileURLWithPath: "/tmp/a.png")], targets: [
            ConversionTargetOption(formatID: "jpeg", title: "JPEG", familyKey: nil),
            ConversionTargetOption(formatID: "heic", title: "HEIC", familyKey: nil),
            ConversionTargetOption(formatID: "pdf", title: "PDF", familyKey: nil)
        ])
        let slots = DonutBuilder.slots(for: plan, groupsEnabled: false)
        XCTAssertEqual(slots.map(\.title), ["JPEG", "HEIC", "PDF"])
        XCTAssertFalse(slots.contains(where: \.isGroup))
        XCTAssertEqual(DonutBuilder.formatID(for: DonutSelection(slotIndex: 1), in: slots), "heic")
        XCTAssertEqual(DonutBuilder.formatID(for: DonutSelection(slotIndex: 2), in: slots), "pdf")
    }

    func testShortLabels() {
        XCTAssertEqual(ConversionSupport.shortLabel(forFormatID: "jpeg"), "JPEG")
        XCTAssertEqual(ConversionSupport.shortLabel(forFormatID: "webp"), "WebP")
        XCTAssertEqual(ConversionSupport.shortLabel(forFormatID: "markdown"), "Markdown")
        XCTAssertEqual(ConversionSupport.shortLabel(forFormatID: "pdf"), "PDF")
    }
}
