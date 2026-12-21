import Foundation
import XCTest
@testable import AsterCore

/// Slice 9a family tests. Every test uses fake engine states only and never
/// downloads or runs an engine.
final class OfficeMailFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9a-office-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testLibreOfficeOfficeSourcesAndTargets() {
        for (source, targets) in [
            ("letter.doc", ["pdf", "docx", "odt", "rtf", "text", "html"]),
            ("letter.rtf", ["pdf", "docx", "odt", "text", "html"]),
            ("letter.odt", ["pdf", "docx", "rtf", "text", "html"]),
            ("sheet.xls", ["pdf", "xlsx", "ods", "csv", "html"]),
            ("sheet".appending(".ods"), ["pdf", "xlsx", "csv", "html"]),
            ("deck.ppt", ["pdf", "pptx", "odp"]),
            ("deck.odp", ["pdf", "pptx", "odp"].filter { $0 != "odp" })
        ] {
            let url = file(source)
            let ids = ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).map(\.id)
            XCTAssertEqual(ids, targets, source)
            let route = ConversionSupport.route(sourceURL: url, targetFormatID: "pdf", engineAvailable: allEngines)
            XCTAssertEqual(route?.kind, .libreOffice, source)
            XCTAssertEqual(route?.engineID, ConversionEngineID.libreOffice, source)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).isEmpty, source)
            let unavailable = ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines)
            XCTAssertTrue(unavailable.contains(where: { $0.targetFormatID == "pdf" && $0.reason == "Install LibreOffice" }), source)
        }
    }

    func testEmailAndMailArchivesConvertToTextAndHTMLLocally() {
        for source in ["message.eml", "message.msg", "archive.mbox", "archive.pst"] {
            let url = file(source)
            XCTAssertEqual(
                ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id),
                ["text", "html"],
                source
            )
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "text", engineAvailable: noEngines)?.kind, .mailToText, source)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "html", engineAvailable: noEngines)?.kind, .mailToText, source)
            let availability = ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines)
            XCTAssertEqual(availability.map(\.targetFormatID), ["text", "html"], source)
            XCTAssertTrue(availability.allSatisfy { $0.reason == nil }, source)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.documents", source)
        }
    }

    func testOfficeFamilySwitchHidesSourcesAndTargets() {
        let docx = file("letter.docx")
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [docx], engineAvailable: allEngines) { $0 != "family.documents" }?.targets, [])
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [file("message.eml")], engineAvailable: noEngines) { $0 != "family.documents" }?.targets, [])
        let noPDF = ConversionMenuBuilder.plan(for: [docx], engineAvailable: allEngines) { $0 != "family.pdf" }
        XCTAssertFalse(noPDF?.targets.contains(where: { $0.formatID == "pdf" }) ?? true)
        XCTAssertTrue(noPDF?.targets.contains(where: { $0.formatID == "docx" }) == false)
        let availability = ConversionSupport.availability(forSourceAt: docx, engineAvailable: allEngines) { key in
            key != "family.documents"
        }
        XCTAssertTrue(availability.allSatisfy { $0.reason == "Family switch is off" })
    }

    func testOfficeFormatsAreInTheDonutProfiles() {
        for id in ["docx", "odt", "rtf", "xlsx", "ods", "pptx", "odp", "csv"] {
            XCTAssertTrue(DonutProfile.knownFormatIDs.contains(id), id)
        }
        XCTAssertTrue(DonutProfile.documents.allFormatIDs.contains("docx"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("odt"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("xlsx"))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class HWPFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9a-hwp-\(UUID().uuidString)/\(name)")
    }

    func testHWPRoutesUseRhwpAndUnhwpWhenPresent() {
        let hwp = file("report.hwp")
        let hwpx = file("report.hwpx")
        let noEngines: (String) -> Bool = { _ in false }
        let allEngines: (String) -> Bool = { _ in true }
        let onlyRhwp: (String) -> Bool = { $0 == ConversionEngineID.rhwp }

        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: hwp, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: hwp, engineAvailable: allEngines).map(\.id), ["text", "markdown", "html", "hwpx"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: hwp, engineAvailable: onlyRhwp).map(\.id), ["text", "markdown", "html"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwp, targetFormatID: "text", engineAvailable: allEngines)?.kind, .rhwp)
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwp, targetFormatID: "text", engineAvailable: allEngines)?.engineID, "rhwp")
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwp, targetFormatID: "hwpx", engineAvailable: allEngines)?.kind, .unhwp)
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwp, targetFormatID: "hwpx", engineAvailable: allEngines)?.engineID, "unhwp")
        XCTAssertNil(ConversionSupport.route(sourceURL: hwp, targetFormatID: "hwpx", engineAvailable: onlyRhwp))

        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: hwpx, engineAvailable: noEngines).map(\.id), ["text", "markdown", "html"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "text", engineAvailable: noEngines)?.kind, .hwpxToText)
        XCTAssertEqual(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "hwp", engineAvailable: allEngines)?.kind, .unhwp)
        XCTAssertNil(ConversionSupport.route(sourceURL: hwpx, targetFormatID: "hwp", engineAvailable: noEngines))
    }

    func testHWPDisabledReasonsAndFamilySwitch() {
        let hwp = file("report.hwp")
        let hwpx = file("report.hwpx")
        let noEngines: (String) -> Bool = { _ in false }
        let reasons = ConversionSupport.availability(forSourceAt: hwp, engineAvailable: noEngines)
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "text" })?.reason, "Install rhwp")
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "hwpx" })?.reason, "Install Unhwp")
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: hwpx, engineAvailable: noEngines).first(where: { $0.targetFormatID == "hwp" })?.reason, "Install Unhwp")

        let off = ConversionSupport.availability(forSourceAt: hwp, engineAvailable: { _ in true }) { $0 != "family.hwp" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [hwp], engineAvailable: { _ in true }) { $0 != "family.hwp" }?.targets, [])
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [hwp], engineAvailable: { _ in true }) { $0 != "family.documents" }?.targets.count, 4)
    }

    func testHWPProfilesAndCatalogueSplit() {
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "hwp")?.id, "hwp")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "hwpx")?.id, "hwpx")
        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("hwp"))
        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("hwpx"))
        XCTAssertTrue(DonutProfile.documents.allFormatIDs.contains("hwp"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("hwpx"))
        XCTAssertEqual(ConversionSupport.familyKey(forTarget: FileFormatCatalogue.format(forID: "hwpx")!), "family.hwp")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "rhwp")?.name, "rhwp")
        XCTAssertEqual(ConversionEngineManifest.descriptor(id: "unhwp")?.name, "Unhwp")
    }
}
