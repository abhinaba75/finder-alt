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

final class MarkupFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9a-markup-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testMarkdownHTMLRSTAndLaTeXUsePandocWhenPresent() {
        let md = file("notes.md")
        let html = file("page.html")
        let rst = file("doc.rst")
        let latex = file("paper.tex")

        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: md, engineAvailable: noEngines).map(\.id), ["text", "html"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: md, engineAvailable: allEngines).map(\.id), ["text", "html", "docx", "odt", "rst", "latex"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "html", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "html", engineAvailable: noEngines)?.kind, .textCodec)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "docx", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "rst", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: md, targetFormatID: "latex", engineAvailable: allEngines)?.kind, .pandoc)

        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: html, engineAvailable: noEngines).map(\.id), ["text", "markdown"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: html, engineAvailable: allEngines).map(\.id), ["text", "markdown", "docx", "odt", "rst", "latex"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: html, targetFormatID: "rst", engineAvailable: allEngines)?.kind, .pandoc)

        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: rst, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: rst, engineAvailable: allEngines).map(\.id), ["html", "markdown", "text", "docx", "odt", "latex"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: rst, targetFormatID: "markdown", engineAvailable: allEngines)?.kind, .pandoc)
        XCTAssertEqual(ConversionSupport.route(sourceURL: rst, targetFormatID: "markdown", engineAvailable: allEngines)?.engineID, "pandoc")

        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: latex, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: latex, engineAvailable: allEngines).map(\.id), ["html", "markdown", "text", "docx", "odt", "rst"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: latex, targetFormatID: "html", engineAvailable: allEngines)?.kind, .pandoc)
    }

    func testMarkupReasonsAndFamilySwitch() {
        let rst = file("doc.rst")
        let latex = file("paper.tex")
        for url in [rst, latex] {
            let reasons = ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines)
            XCTAssertFalse(reasons.isEmpty)
            XCTAssertTrue(reasons.allSatisfy { $0.reason == "Install Pandoc" }, "\(url.lastPathComponent): \(reasons)")
        }
        let mdReasons = ConversionSupport.availability(forSourceAt: file("notes.md"), engineAvailable: noEngines)
        XCTAssertNil(mdReasons.first(where: { $0.targetFormatID == "html" })?.reason)
        XCTAssertEqual(mdReasons.first(where: { $0.targetFormatID == "docx" })?.reason, "Install Pandoc")
        let off = ConversionSupport.availability(forSourceAt: rst, engineAvailable: allEngines) { $0 != "family.text" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [rst], engineAvailable: allEngines) { $0 != "family.text" }?.targets, [])
        let noDocx = ConversionMenuBuilder.plan(for: [file("notes.md")], engineAvailable: allEngines) { $0 != "family.documents" }
        XCTAssertFalse(noDocx?.targets.contains(where: { $0.formatID == "docx" }) ?? true)
    }

    func testMarkupCatalogueSplitAndProfiles() {
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "rst")?.id, "rst")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "tex")?.id, "latex")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "adoc")?.id, "markup")
        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("rst"))
        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("latex"))
        XCTAssertTrue(DonutProfile.documents.allFormatIDs.contains("rst"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("latex"))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class DataPaletteBioMediaFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9a-data-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testJSONYAMLXMLAndPlistConvertLocally() {
        let expected: [String: [String]] = [
            "data.json": ["yaml", "xml", "plist"],
            "data.yaml": ["json", "xml", "plist"],
            "data.yml": ["json", "xml", "plist"],
            "data.xml": ["json", "yaml", "plist"],
            "data.plist": ["json", "yaml", "xml"]
        ]
        for (name, targets) in expected {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), targets, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: targets[0], engineAvailable: noEngines)?.kind, .dataCodec, name)
            XCTAssertEqual(ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines).map(\.reason), [String?](repeating: nil, count: targets.count), name)
        }
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: file("data.json")), "family.data")
        XCTAssertEqual(ConversionSupport.familyKey(forTarget: FileFormatCatalogue.format(forID: "yaml")!), "family.data")
    }

    func testPalettesConvertBetweenGPLASEAndACT() {
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: file("colors.gpl"), engineAvailable: noEngines).map(\.id), ["ase", "act"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: file("colors.ase"), engineAvailable: noEngines).map(\.id), ["gpl", "act"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: file("colors.act"), engineAvailable: noEngines).map(\.id), ["gpl", "ase"])
        for (name, target) in [("colors.gpl", "ase"), ("colors.ase", "gpl"), ("colors.act", "gpl")] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: target, engineAvailable: noEngines)?.kind, .paletteCodec, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.data", name)
        }
    }

    func testBioFilesConvertToText() {
        for name in ["seq.fasta", "seq.fa", "seq.fastq", "seq.fq", "protein.pdb"] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), ["text"], name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "text", engineAvailable: noEngines)?.kind, .bioToText, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.data", name)
        }
    }

    func testMIDIToWAVNeedsFFmpegAndAIReasonsAreExact() {
        let midi = file("song.mid")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: midi, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: midi, engineAvailable: allEngines).map(\.id), ["wav"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: midi, targetFormatID: "wav", engineAvailable: allEngines)?.kind, .ffmpeg)
        XCTAssertEqual(ConversionSupport.route(sourceURL: midi, targetFormatID: "wav", engineAvailable: allEngines)?.engineID, "ffmpeg")
        XCTAssertNil(ConversionSupport.route(sourceURL: midi, targetFormatID: "wav", engineAvailable: noEngines))
        let reasons = ConversionSupport.availability(forSourceAt: midi, engineAvailable: noEngines)
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "wav" })?.reason, "Install FFmpeg")
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "text" })?.reason, "Managed by AI features")
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "subtitle" })?.reason, "Managed by AI features")
        XCTAssertNil(ConversionSupport.availability(forSourceAt: midi, engineAvailable: allEngines).first(where: { $0.targetFormatID == "wav" })?.reason)
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: midi), "family.audio")
        let off = ConversionSupport.availability(forSourceAt: midi, engineAvailable: allEngines) { $0 != "family.audio" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
    }

    func testFCPXMLConvertsToXMLAndRespectsDataSwitch() {
        let fcpxml = file("project.fcpxml")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: fcpxml, engineAvailable: noEngines).map(\.id), ["xml"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: fcpxml, targetFormatID: "xml", engineAvailable: noEngines)?.kind, .fcpxmlToXML)
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: fcpxml), "family.data")
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [fcpxml], engineAvailable: noEngines) { $0 != "family.data" }?.targets, [])
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [file("data.json")], engineAvailable: noEngines) { $0 != "family.data" }?.targets, [])
        let midi = file("song.mid")
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [midi], engineAvailable: allEngines) { $0 != "family.audio" }?.targets, [])
    }

    func testDataFamilyProfilesAndCatalogueSplit() {
        for id in ["yaml", "xml", "plist", "gpl", "ase", "act", "fasta", "fastq", "pdb", "fcpxml", "wav"] {
            XCTAssertTrue(DonutProfile.knownFormatIDs.contains(id), id)
        }
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "plist")?.id, "plist")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "pdb")?.id, "pdb")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "tex")?.id, "latex")
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("yaml"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("fasta"))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class SpreadsheetPresentationFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9a-sheet-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testCSVTSVAndXLSXConvertToCSVJSONAndHTMLWithoutEngines() {
        let csv = file("table.csv")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: csv, engineAvailable: noEngines).map(\.id), ["json", "html"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: csv, targetFormatID: "json", engineAvailable: noEngines)?.kind, .spreadsheet)
        XCTAssertEqual(ConversionSupport.route(sourceURL: csv, targetFormatID: "html", engineAvailable: noEngines)?.kind, .spreadsheet)

        let tsv = file("table.tsv")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: tsv, engineAvailable: noEngines).map(\.id), ["csv", "json", "html"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: tsv, targetFormatID: "csv", engineAvailable: noEngines)?.kind, .spreadsheet)

        let xlsx = file("book.xlsx")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: xlsx, engineAvailable: noEngines).map(\.id), ["csv", "json", "html"])
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: xlsx, engineAvailable: allEngines).map(\.id), ["csv", "json", "html", "pdf", "ods"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: xlsx, targetFormatID: "csv", engineAvailable: noEngines)?.kind, .spreadsheet)
        XCTAssertEqual(ConversionSupport.route(sourceURL: xlsx, targetFormatID: "json", engineAvailable: noEngines)?.kind, .spreadsheet)
        XCTAssertEqual(ConversionSupport.route(sourceURL: xlsx, targetFormatID: "html", engineAvailable: noEngines)?.kind, .spreadsheet)
        XCTAssertEqual(ConversionSupport.route(sourceURL: xlsx, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .libreOffice)
        XCTAssertNil(ConversionSupport.route(sourceURL: xlsx, targetFormatID: "pdf", engineAvailable: noEngines))
    }

    func testPPTXToPDFAndImagesThroughLibreOffice() {
        let pptx = file("deck.pptx")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: pptx, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: pptx, engineAvailable: allEngines).map(\.id), ["pdf", "odp", "png", "jpeg"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: pptx, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .libreOffice)
        let png = ConversionSupport.route(sourceURL: pptx, targetFormatID: "png", engineAvailable: allEngines)
        XCTAssertEqual(png?.kind, .officeToImage)
        XCTAssertEqual(png?.engineID, ConversionEngineID.libreOffice)
        let jpeg = ConversionSupport.route(sourceURL: pptx, targetFormatID: "jpeg", engineAvailable: allEngines)
        XCTAssertEqual(jpeg?.kind, .officeToImage)
        XCTAssertNil(ConversionSupport.route(sourceURL: pptx, targetFormatID: "png", engineAvailable: noEngines))
        let reasons = ConversionSupport.availability(forSourceAt: pptx, engineAvailable: noEngines)
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "pdf" })?.reason, "Install LibreOffice")
        XCTAssertEqual(reasons.first(where: { $0.targetFormatID == "png" })?.reason, "Install LibreOffice")
    }

    func testSpreadsheetAndPresentationFamilySwitches() {
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [file("table.csv")], engineAvailable: noEngines) { $0 != "family.spreadsheets" }?.targets, [])
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [file("book.xlsx")], engineAvailable: allEngines) { $0 != "family.spreadsheets" }?.targets, [])
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [file("deck.pptx")], engineAvailable: allEngines) { $0 != "family.presentations" }?.targets, [])
        let noData = ConversionMenuBuilder.plan(for: [file("table.csv")], engineAvailable: noEngines) { $0 != "family.data" }
        XCTAssertFalse(noData?.targets.contains(where: { $0.formatID == "json" }) ?? true)
        XCTAssertTrue(noData?.targets.contains(where: { $0.formatID == "html" }) ?? false)
    }

    func testSpreadsheetPresentationFormatsInProfiles() {
        XCTAssertTrue(DonutProfile.knownFormatIDs.contains("json"))
        XCTAssertTrue(DonutProfile.documents.allFormatIDs.contains("json"))
        XCTAssertTrue(DonutProfile.everything.allFormatIDs.contains("csv"))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}
