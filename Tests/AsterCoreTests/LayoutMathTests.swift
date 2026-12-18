import XCTest
@testable import AsterCore

final class LayoutMathTests: XCTestCase {
    func testSidebarCollapsesInCompactWindowsAndRestoresPreference() {
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 390, preferred: 320), 180)
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 600, preferred: 320), 180)
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 900, preferred: 320), 320)
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 1600, preferred: 320), 320)
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 390, preferred: 200), 180)
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 390, preferred: 150), 150)
        // The browser always keeps its minimum width.
        XCTAssertEqual(LayoutMath.sidebarWidth(windowWidth: 390, preferred: 320, minimum: 140, maximum: 320, browserMinimum: 200), 180)
        XCTAssertLessThanOrEqual(
            LayoutMath.sidebarWidth(windowWidth: 390, preferred: 320) + 1 + 200,
            390
        )
    }

    func testPreviewPaneOnlyAppearsWhenBothPanesStillFit() {
        XCTAssertNil(LayoutMath.previewWidth(browserWidth: 579, preferred: 300))
        XCTAssertNil(LayoutMath.previewWidth(browserWidth: 599, preferred: 300))
        XCTAssertEqual(LayoutMath.previewWidth(browserWidth: 600, preferred: 300), 300)
        XCTAssertEqual(LayoutMath.previewWidth(browserWidth: 959, preferred: 300), 300)
        XCTAssertEqual(LayoutMath.previewWidth(browserWidth: 620, preferred: 500), 400)
        XCTAssertEqual(LayoutMath.previewWidth(browserWidth: 600, preferred: 120), 200)
        if let width = LayoutMath.previewWidth(browserWidth: 620, preferred: 300) {
            let remaining = 620 - width - 2
            XCTAssertGreaterThanOrEqual(remaining / 2, 80)
        }
    }

    func testListColumnsHideLowValueColumnsOnNarrowPanes() {
        let tiny = LayoutMath.listColumns(availableWidth: 103)
        XCTAssertFalse(tiny.showsDate)
        XCTAssertFalse(tiny.showsSize)
        XCTAssertFalse(tiny.showsKind)

        let narrow = LayoutMath.listColumns(availableWidth: 209)
        XCTAssertFalse(narrow.showsDate)
        XCTAssertFalse(narrow.showsSize)
        XCTAssertFalse(narrow.showsKind)

        let compact = LayoutMath.listColumns(availableWidth: 340)
        XCTAssertFalse(compact.showsDate)
        XCTAssertTrue(compact.showsSize)
        XCTAssertFalse(compact.showsKind)

        let medium = LayoutMath.listColumns(availableWidth: 390)
        XCTAssertTrue(medium.showsDate)
        XCTAssertTrue(medium.showsSize)
        XCTAssertFalse(medium.showsKind)

        XCTAssertFalse(LayoutMath.listColumns(availableWidth: 379).showsDate)
        XCTAssertTrue(LayoutMath.listColumns(availableWidth: 380).showsDate)

        let wide = LayoutMath.listColumns(availableWidth: 500)
        XCTAssertTrue(wide.showsDate)
        XCTAssertTrue(wide.showsSize)
        XCTAssertTrue(wide.showsKind)
    }

    func testIconItemsAlwaysFitInsideNarrowPane() {
        for width in [80.0, 103.0, 140.0, 209.0, 289.0, 500.0] {
            let layout = LayoutMath.iconItemLayout(availableWidth: width, availableHeight: 400)
            XCTAssertLessThanOrEqual(layout.width + 2 * layout.horizontalInset, max(width, 80), "width \(width)")
            XCTAssertGreaterThanOrEqual(layout.width, 64)
            XCTAssertLessThanOrEqual(layout.width, 112)
            XCTAssertLessThanOrEqual(layout.spacing * 2 + layout.width, 112 + 20)
        }
        for width in [24.0, 48.0, 64.0] {
            let tiny = LayoutMath.iconItemLayout(availableWidth: width, availableHeight: 400)
            XCTAssertLessThan(tiny.width + 2 * tiny.horizontalInset, width, "width \(width)")
            XCTAssertGreaterThan(tiny.width, 0)
        }
        let standard = LayoutMath.iconItemLayout(availableWidth: 289, availableHeight: 400)
        XCTAssertEqual(standard.width, 112)
        XCTAssertEqual(standard.height, 114)
    }

    func testGalleryCollapsesMetadataAndBoundsFilmstrip() {
        let narrow = LayoutMath.galleryLayout(width: 200, height: 335)
        XCTAssertFalse(narrow.showsMetadata)
        XCTAssertEqual(narrow.filmstripHeight, 106)

        let medium = LayoutMath.galleryLayout(width: 289, height: 455)
        XCTAssertTrue(medium.showsMetadata)
        XCTAssertEqual(medium.metadataWidth, 109.82, accuracy: 0.01)
        XCTAssertEqual(medium.filmstripHeight, 120)

        let wide = LayoutMath.galleryLayout(width: 650, height: 900)
        XCTAssertTrue(wide.showsMetadata)
        XCTAssertEqual(wide.metadataWidth, 190)
        XCTAssertEqual(wide.filmstripHeight, 120)

        let shortHeight = LayoutMath.galleryLayout(width: 400, height: 330)
        XCTAssertEqual(shortHeight.filmstripHeight, 106)
    }

    func testHeaderDropsTitleAndScopeOnCompactPanes() {
        XCTAssertFalse(LayoutMath.showsHeaderTitle(paneWidth: 209))
        XCTAssertTrue(LayoutMath.showsHeaderTitle(paneWidth: 230))
        XCTAssertFalse(LayoutMath.showsSearchScope(paneWidth: 289))
        XCTAssertTrue(LayoutMath.showsSearchScope(paneWidth: 300))
    }

    func testBreadcrumbsFitAndCollapseIntoEllipsis() {
        let segments = [40.0, 60.0, 80.0, 100.0]
        let plan = LayoutMath.breadcrumbPlan(segmentWidths: segments, availableWidth: 1000)
        XCTAssertEqual(plan.visibleStartIndex, 0)
        XCTAssertFalse(plan.showsEllipsis)
        XCTAssertEqual(plan.lastWidth, 100)

        let constrained = LayoutMath.breadcrumbPlan(segmentWidths: segments, availableWidth: 200)
        XCTAssertTrue(constrained.showsEllipsis)
        XCTAssertGreaterThan(constrained.visibleStartIndex, 0)
        XCTAssertLessThanOrEqual(constrained.lastWidth, 100)

        let tiny = LayoutMath.breadcrumbPlan(segmentWidths: [240.0, 320.0], availableWidth: 90)
        XCTAssertTrue(tiny.showsEllipsis)
        XCTAssertEqual(tiny.visibleStartIndex, 1)
        let fixed = 26.0 + 8.0 + 2 * 2.0
        XCTAssertEqual(tiny.lastWidth, 90 - fixed, accuracy: 0.001)

        let single = LayoutMath.breadcrumbPlan(segmentWidths: [400.0], availableWidth: 120)
        XCTAssertFalse(single.showsEllipsis)
        XCTAssertEqual(single.lastWidth, 120)
    }
}
