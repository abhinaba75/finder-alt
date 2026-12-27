import XCTest
@testable import AsterCore

final class PDFPageGeometryTests: XCTestCase {
    func testDisplaySizeSwapsWidthAndHeightForQuarterTurns() {
        let mediaBox = EditorPoint(x: 500, y: 300)
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 0), EditorPoint(x: 500, y: 300))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 90), EditorPoint(x: 300, y: 500))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 180), EditorPoint(x: 500, y: 300))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 270), EditorPoint(x: 300, y: 500))
    }

    func testDisplaySizeNormalizesRotation() {
        let mediaBox = EditorPoint(x: 612, y: 792)
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 360), EditorPoint(x: 612, y: 792))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 450), EditorPoint(x: 792, y: 612))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: 540), EditorPoint(x: 612, y: 792))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: -90), EditorPoint(x: 792, y: 612))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: -270), EditorPoint(x: 792, y: 612))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: -450), EditorPoint(x: 792, y: 612))
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: mediaBox, rotation: -540), EditorPoint(x: 612, y: 792))
    }

    func testDisplaySizeKeepsPortraitAndLandscapeDimensionsForHalfTurns() {
        let portrait = EditorPoint(x: 612, y: 792)
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: portrait, rotation: 180), portrait)
        let landscape = EditorPoint(x: 792, y: 612)
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: landscape, rotation: 180), landscape)
        XCTAssertEqual(PDFPageGeometry.displaySize(mediaBox: landscape, rotation: 90), EditorPoint(x: 612, y: 792))
    }
}
