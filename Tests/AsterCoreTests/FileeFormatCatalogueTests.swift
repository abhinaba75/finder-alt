import Foundation
import XCTest
@testable import AsterCore

final class FileeFormatCatalogueTests: XCTestCase {
    func testCatalogueHasNoDuplicateExtensions() {
        XCTAssertEqual(FileFormatCatalogue.duplicateExtensions, [])
        let all = FileFormatCatalogue.formats.flatMap(\.extensions)
        XCTAssertEqual(Set(all).count, all.count)
    }

    func testCatalogueIDsAreUniqueAndExtensionsAreNormalized() {
        let ids = FileFormatCatalogue.formats.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for format in FileFormatCatalogue.formats {
            XCTAssertFalse(format.extensions.isEmpty, "\(format.id) has no extensions")
            for ext in format.extensions {
                XCTAssertEqual(ext, ext.lowercased(), "\(format.id) has a non-lowercase extension: \(ext)")
                XCTAssertFalse(ext.hasPrefix("."), "\(format.id) has a leading dot: \(ext)")
                XCTAssertFalse(ext.contains(" "), "\(format.id) has a space in \(ext)")
            }
        }
    }

    func testEveryCategoryHasEntries() {
        for category in FileCategory.allCases {
            let formats = FileFormatCatalogue.format(forCategory: category)
            XCTAssertFalse(formats.isEmpty, "\(category.rawValue) has no catalogue entries")
            XCTAssertFalse(FileFormatCatalogue.extensions(for: category).isEmpty, "\(category.rawValue) has no extensions")
            for format in formats {
                XCTAssertEqual(format.category, category)
            }
        }
    }

    func testKnownCategoriesAndViewers() {
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "png")?.category, .image)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "pdf")?.category, .pdf)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "docx")?.category, .document)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "xlsx")?.category, .spreadsheet)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "pptx")?.category, .slides)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "mp4")?.category, .video)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "mp3")?.category, .audio)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "epub")?.category, .ebook)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "zip")?.category, .archive)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "ttf")?.category, .font)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "dwg")?.category, .cad)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "glb")?.category, .threeD)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "geojson")?.category, .geospatial)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "swift")?.category, .code)

        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "png")?.viewer, .quickLook)
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "epub")?.viewer)
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "zip")?.viewer)
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "dwg")?.viewer)
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "ttf")?.viewer)
        XCTAssertFalse(FileFormatCatalogue.format(forExtension: "epub")?.hasViewer ?? true)
        XCTAssertTrue(FileFormatCatalogue.format(forExtension: "pdf")?.hasViewer ?? false)
    }

    func testExtensionLookupNormalizesInput() {
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "PNG")?.id, "png")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: ".jpg")?.category, .image)
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "..JPG")?.category, .image)
        XCTAssertNil(FileFormatCatalogue.format(forExtension: ""))
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "."))
        XCTAssertNil(FileFormatCatalogue.format(forExtension: "not-a-real-ext"))
    }

    func testExtensionExtractionForNames() {
        XCTAssertEqual(FileFormatCatalogue.fileExtension(ofFileName: "photo.PNG"), "png")
        XCTAssertEqual(FileFormatCatalogue.fileExtension(ofFileName: "archive.tar.gz"), "gz")
        XCTAssertEqual(FileFormatCatalogue.fileExtension(ofFileName: "my.report.final.PDF"), "pdf")
        XCTAssertNil(FileFormatCatalogue.fileExtension(ofFileName: "README"))
        XCTAssertNil(FileFormatCatalogue.fileExtension(ofFileName: ".gitignore"))
        XCTAssertNil(FileFormatCatalogue.fileExtension(ofFileName: ".bashrc"))
        XCTAssertNil(FileFormatCatalogue.fileExtension(ofFileName: "trailing."))
        XCTAssertEqual(FileFormatCatalogue.fileExtension(ofFileName: ".env.local"), "local")
        XCTAssertNil(FileFormatCatalogue.fileExtension(ofFileName: ""))
    }
}

final class FormatDetectionTests: XCTestCase {
    private func detect(_ name: String) -> FormatDetection {
        FormatDetector.detect(fileURL: URL(fileURLWithPath: "/tmp/\(name)"))
    }

    func testCaseDoesNotMatter() {
        let upper = detect("REPORT.PDF")
        let lower = detect("report.pdf")
        let mixed = detect("Report.PdF")
        XCTAssertEqual(upper, lower)
        XCTAssertEqual(mixed, lower)
        XCTAssertEqual(lower.category, .pdf)
        XCTAssertEqual(lower.viewer, .quickLook)
        XCTAssertEqual(lower.viewerName, "Quick Look")
        XCTAssertTrue(lower.isSupported)

        XCTAssertEqual(detect("IMAGE.JPG").category, .image)
        XCTAssertEqual(detect("video.MOV").category, .video)
        XCTAssertEqual(detect("track.MP3").category, .audio)
        XCTAssertEqual(detect("CODE.SWIFT").category, .code)
    }

    func testNoExtensionIsUnsupported() {
        let result = detect("README")
        XCTAssertEqual(result.category, .other)
        XCTAssertNil(result.format)
        XCTAssertNil(result.viewer)
        XCTAssertFalse(result.isSupported)
        XCTAssertEqual(result.viewerName, "unsupported")

        XCTAssertEqual(detect("trailing.").viewerName, "unsupported")
        XCTAssertEqual(FormatDetector.detect(fileName: "").viewerName, "unsupported")
    }

    func testDotfilesAreNotTreatedAsExtensions() {
        for name in [".gitignore", ".bashrc", ".DS_Store", ".zshrc"] {
            let result = detect(name)
            XCTAssertEqual(result.category, .other, name)
            XCTAssertNil(result.format, name)
            XCTAssertEqual(result.viewerName, "unsupported", name)
        }
    }

    func testMultiDotNamesUseLastSegment() {
        let archive = detect("backup.tar.gz")
        XCTAssertEqual(archive.category, .archive)
        XCTAssertNil(archive.viewer)

        let pdf = detect("report.final.v2.pdf")
        XCTAssertEqual(pdf.category, .pdf)
        XCTAssertEqual(pdf.viewer, .quickLook)

        let image = detect("screenshot.2026.12.20.png")
        XCTAssertEqual(image.category, .image)
        XCTAssertEqual(image.viewer, .quickLook)
    }

    func testUnsupportedKnownFormatReportsUnsupported() {
        let ebook = detect("book.epub")
        XCTAssertEqual(ebook.category, .ebook)
        XCTAssertNotNil(ebook.format)
        XCTAssertNil(ebook.viewer)
        XCTAssertFalse(ebook.isSupported)
        XCTAssertEqual(ebook.viewerName, "unsupported")

        XCTAssertEqual(detect("archive.zip").viewerName, "unsupported")
        XCTAssertEqual(detect("font.ttf").category, .font)
        XCTAssertEqual(detect("font.ttf").viewerName, "unsupported")
        XCTAssertEqual(detect("plan.dwg").category, .cad)
        XCTAssertEqual(detect("model.glb").category, .threeD)
        XCTAssertEqual(detect("track.geojson").category, .geospatial)
    }

    func testUnknownExtensionIsUnsupported() {
        let result = detect("notes.zzz")
        XCTAssertEqual(result.category, .other)
        XCTAssertNil(result.format)
        XCTAssertEqual(result.viewerName, "unsupported")
    }

    func testFolderDetection() throws {
        let directory = try TemporaryDirectory()
        let folder = try directory.directory("Projects")
        let nested = try directory.directory("Projects/Archive.tar.gz")

        let result = FormatDetector.detect(url: folder)
        XCTAssertTrue(result.isFolder)
        XCTAssertEqual(result.category, .other)
        XCTAssertNil(result.format)
        XCTAssertEqual(result.viewer, .browser)
        XCTAssertTrue(result.isSupported)
        XCTAssertEqual(result.viewerName, "Aster Browser")

        XCTAssertEqual(result, FormatDetector.detect(folderURL: folder))
        XCTAssertEqual(FormatDetector.detect(url: nested), .folder)

        let file = try directory.file("image.png")
        let fileResult = FormatDetector.detect(url: file)
        XCTAssertFalse(fileResult.isFolder)
        XCTAssertEqual(fileResult.category, .image)
        XCTAssertEqual(fileResult.viewer, .quickLook)
    }
}
