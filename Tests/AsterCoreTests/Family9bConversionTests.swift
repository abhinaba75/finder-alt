import Foundation
import XCTest
@testable import AsterCore

/// Slice 9b family tests. Every test uses fake engine states only and never
/// downloads or runs an engine.
final class EbookFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-ebook-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testEbooksUseCalibreWhenPresent() {
        for (name, targets) in [
            ("book.epub", ["pdf", "text"]),
            ("book.mobi", ["epub", "pdf", "text"]),
            ("book.azw3", ["epub", "pdf", "text"]),
            ("book.fb2", ["epub", "pdf", "text"])
        ] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).isEmpty, name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).map(\.id), targets, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .calibre, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "pdf", engineAvailable: allEngines)?.engineID, "calibre", name)
            XCTAssertNil(ConversionSupport.route(sourceURL: url, targetFormatID: "pdf", engineAvailable: noEngines), name)
            let reasons = ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines)
            XCTAssertTrue(reasons.allSatisfy { $0.reason == "Install calibre" }, "\(name): \(reasons)")
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.ebooks", name)
        }
    }

    func testEbookFamilySwitchAndProfiles() {
        let mobi = file("book.mobi")
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [mobi], engineAvailable: allEngines) { $0 != "family.ebooks" }?.targets, [])
        let off = ConversionSupport.availability(forSourceAt: mobi, engineAvailable: allEngines) { $0 != "family.ebooks" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        let noPDF = ConversionMenuBuilder.plan(for: [mobi], engineAvailable: allEngines) { $0 != "family.pdf" }
        XCTAssertFalse(noPDF?.targets.contains(where: { $0.formatID == "pdf" }) ?? true)
        XCTAssertTrue(noPDF?.targets.contains(where: { $0.formatID == "epub" }) ?? false)

        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("epub"))
        XCTAssertTrue(DonutProfile.documents.allFormatIDs.contains("epub"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("epub"))
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "mobi")?.id, "mobi")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "azw3")?.id, "azw3")
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}
