import XCTest
@testable import AsterCore

final class LayoutMathTests: XCTestCase {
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

    func testHeaderDropsTitleAndScopeOnCompactPanes() {
        XCTAssertFalse(LayoutMath.showsHeaderTitle(paneWidth: 209))
        XCTAssertTrue(LayoutMath.showsHeaderTitle(paneWidth: 230))
        XCTAssertFalse(LayoutMath.showsSearchScope(paneWidth: 289))
        XCTAssertTrue(LayoutMath.showsSearchScope(paneWidth: 300))
    }
}
