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

final class SubtitleOCRTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-subs-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testSubtitleConversionsUseBuiltInCodec() {
        let srt = file("captions.srt")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: srt, engineAvailable: noEngines).map(\.id), ["vtt", "ass"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: srt, targetFormatID: "vtt", engineAvailable: noEngines)?.kind, .subtitleCodec)
        XCTAssertEqual(ConversionSupport.route(sourceURL: srt, targetFormatID: "ass", engineAvailable: noEngines)?.kind, .subtitleCodec)
        XCTAssertEqual(ConversionSupport.route(sourceURL: srt, targetFormatID: "vtt", engineAvailable: noEngines)?.engineID, nil)
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: srt, engineAvailable: noEngines).map(\.reason), [nil, nil])
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: srt), "family.subtitles")

        let vtt = file("captions.vtt")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: vtt, engineAvailable: noEngines).map(\.id), ["srt", "ass"])
        let ass = file("captions.ass")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: ass, engineAvailable: noEngines).map(\.id), ["srt", "vtt"])
        let legacy = file("captions.ssa")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: legacy, engineAvailable: noEngines).map(\.id), ["srt", "vtt", "ass"])
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: legacy), "family.subtitles")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "srt")?.id, "srt")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "vtt")?.id, "vtt")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "ass")?.id, "ass")
    }

    func testSubtitleSwitchAndProfiles() {
        let srt = file("captions.srt")
        let off = ConversionSupport.availability(forSourceAt: srt, engineAvailable: allEngines) { $0 != "family.subtitles" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [srt], engineAvailable: allEngines) { $0 != "family.subtitles" }?.targets, [])
        XCTAssertTrue(Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.documents.allFormatIDs))
        XCTAssertTrue(Set(["srt", "vtt", "ass"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }

    func testImageAndPDFOCRUseTesseractWithVisionFallback() {
        let png = file("scan.png")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: png, engineAvailable: noEngines).map(\.id), ["jpeg", "heic", "webp", "tiff", "bmp", "pdf", "text"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "text", engineAvailable: noEngines)?.kind, .visionOCR)
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "text", engineAvailable: allEngines)?.kind, .tesseract)
        XCTAssertEqual(ConversionSupport.route(sourceURL: png, targetFormatID: "text", engineAvailable: allEngines)?.engineID, "tesseract")
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: png, engineAvailable: noEngines).first { $0.targetFormatID == "text" }?.reason, nil)
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: png, targetFormatID: "text", engineAvailable: noEngines))
        let off = ConversionSupport.availability(forSourceAt: png, engineAvailable: noEngines) { $0 != "family.images" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        let textOff = ConversionSupport.availability(forSourceAt: png, engineAvailable: noEngines) { $0 != "family.text" }
        XCTAssertEqual(textOff.first { $0.targetFormatID == "text" }?.reason, "Family switch is off")
        XCTAssertNil(textOff.first { $0.targetFormatID == "jpeg" }?.reason)

        let pdf = file("paper.pdf")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: pdf, engineAvailable: noEngines).map(\.id), ["png", "jpeg", "tiff", "bmp", "text"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "text", engineAvailable: noEngines)?.kind, .visionOCR)
        XCTAssertEqual(ConversionSupport.route(sourceURL: pdf, targetFormatID: "text", engineAvailable: allEngines)?.kind, .visionOCR)
        XCTAssertNil(ConversionSupport.engineRequirement(sourceURL: pdf, targetFormatID: "text"))
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: pdf, engineAvailable: noEngines).first { $0.targetFormatID == "text" }?.reason, nil)
        XCTAssertNil(ConversionSupport.missingEngineMessage(sourceURL: pdf, targetFormatID: "text", engineAvailable: noEngines))
        let pdfOff = ConversionSupport.availability(forSourceAt: pdf, engineAvailable: noEngines) { $0 != "family.pdf" }
        XCTAssertTrue(pdfOff.allSatisfy { $0.reason == "Family switch is off" })

        // Tesseract cannot read HEIC, BMP or WebP, so those images use Vision
        // even when Tesseract is installed.
        for (name, targets) in [
            ("photo.heic", ["png", "jpeg", "webp", "tiff", "bmp", "pdf", "text"]),
            ("image.bmp", ["png", "jpeg", "heic", "webp", "tiff", "pdf", "text"]),
            ("picture.webp", ["png", "jpeg", "heic", "tiff", "bmp", "pdf", "text"])
        ] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).map(\.id), targets, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "text", engineAvailable: allEngines)?.kind, .visionOCR, name)
            XCTAssertNil(ConversionSupport.engineRequirement(sourceURL: url, targetFormatID: "text"), name)
            XCTAssertEqual(ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines).first { $0.targetFormatID == "text" }?.reason, nil, name)
        }
    }
}

final class GeoSpecialFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-geo-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testGeoJSONKMLAndGPXConvertBuiltIn() {
        for (name, targets) in [
            ("places.geojson", ["kml", "gpx"]),
            ("places.kml", ["geojson", "gpx"]),
            ("track.gpx", ["geojson", "kml"])
        ] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), targets, name)
            for target in targets {
                XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: target, engineAvailable: noEngines)?.kind, .geoCodec, name)
                XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: target, engineAvailable: noEngines)?.engineID, nil, name)
            }
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.geo", name)
            XCTAssertTrue(ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines).allSatisfy { $0.reason == nil }, name)
        }
        let geojson = file("places.geojson")
        let off = ConversionSupport.availability(forSourceAt: geojson, engineAvailable: noEngines) { $0 != "family.geo" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        XCTAssertEqual(ConversionMenuBuilder.plan(for: [geojson], engineAvailable: noEngines) { $0 != "family.geo" }?.targets, [])
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: file("places.topojson")), "family.geo")
    }

    func testGeospatialAndSpecialInputsGiveExactReasons() {
        for name in ["map.shp", "map.gpkg", "map.hgt", "map.las"] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).isEmpty, name)
            let availability = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines)
            XCTAssertEqual(availability.map(\.targetFormatID), ["geojson", "kml", "gpx", "svg", "png"], name)
            XCTAssertTrue(availability.allSatisfy { $0.reason == "No geospatial conversion tool is installed" }, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.geo", name)
        }
        for (name, targets, reason) in [
            ("signed.p7m", ["text", "html"], "No P7M decoding tool is installed"),
            ("photo.livp", ["png", "jpeg"], "No Live Photo conversion tool is installed"),
            ("photo.insp", ["png", "jpeg"], "No Live Photo conversion tool is installed"),
            ("tex.dds", ["png", "jpeg"], "No texture conversion tool is installed"),
            ("tex.ktx2", ["png", "jpeg"], "No texture conversion tool is installed"),
            ("anim.ani", ["png", "jpeg"], "No animated image conversion tool is installed"),
            ("anim.mng", ["png", "jpeg"], "No animated image conversion tool is installed"),
            ("tool.exe", ["png", "jpeg"], "No icon extraction tool is installed"),
            ("tool.dll", ["png", "jpeg"], "No icon extraction tool is installed"),
            ("scan.fits", ["png", "tiff", "text"], "No scientific image conversion tool is installed"),
            ("scan.dcm", ["png", "jpeg", "text"], "No medical image conversion tool is installed"),
            ("copy.bak", ["text"], "No backup conversion tool is installed")
        ] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).isEmpty, name)
            let availability = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines)
            XCTAssertEqual(availability.map(\.targetFormatID), targets, name)
            XCTAssertTrue(availability.allSatisfy { $0.reason == reason }, "\(name): \(availability)")
        }
        let fits = file("scan.fits")
        let imageOff = ConversionSupport.availability(forSourceAt: fits, engineAvailable: allEngines) { $0 != "family.images" }
        XCTAssertTrue(imageOff.allSatisfy { $0.reason == "Family switch is off" })
        let p7m = file("signed.p7m")
        let textOff = ConversionSupport.availability(forSourceAt: p7m, engineAvailable: allEngines) { $0 != "family.text" }
        XCTAssertEqual(textOff.first { $0.targetFormatID == "text" }?.reason, "Family switch is off")
        let cal = file("drawing.cal")
        let calAvailability = ConversionSupport.availability(forSourceAt: cal, engineAvailable: allEngines)
        XCTAssertEqual(calAvailability.map(\.targetFormatID), ["pdf", "svg", "png"])
        XCTAssertTrue(calAvailability.allSatisfy { $0.reason == "No CAD conversion tool is installed" })
    }

    func testWordBackupHLSAndProfiles() {
        let wbk = file("copy.wbk")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: wbk, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: wbk, engineAvailable: allEngines).map(\.id), ["docx", "pdf", "text"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: wbk, targetFormatID: "docx", engineAvailable: allEngines)?.kind, .libreOffice)
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: wbk), "family.documents")
        XCTAssertTrue(ConversionSupport.availability(forSourceAt: wbk, engineAvailable: noEngines).allSatisfy { $0.reason == "Install LibreOffice" })

        let hls = file("stream.m3u8")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: hls, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.route(sourceURL: hls, targetFormatID: "mp4", engineAvailable: allEngines)?.kind, .ffmpeg)
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: hls, engineAvailable: noEngines).first { $0.targetFormatID == "mp4" }?.reason, "Install FFmpeg")

        XCTAssertTrue(Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.media.allFormatIDs))
        XCTAssertTrue(Set(["geojson", "kml", "gpx"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        XCTAssertTrue(Set(["p7m", "word-backup", "live-photo", "texture", "animated-image", "cal", "fits", "dicom", "hls", "executable", "system"]).isSubset(of: DonutProfile.knownFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
            XCTAssertLessThanOrEqual(profile.slots.count, DonutProfile.maxSlots)
        }
    }
}

final class Model3DFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-model-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testCommonMeshesPreviewAndConvertBuiltIn() {
        for (name, targets) in [
            ("cube.obj", ["png", "jpeg", "stl", "ply"]),
            ("cube.stl", ["png", "jpeg", "obj", "ply"]),
            ("cube.ply", ["png", "jpeg", "obj", "stl"]),
            ("cube.usdz", ["png", "jpeg", "obj", "stl", "ply"])
        ] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), targets, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "png", engineAvailable: noEngines)?.kind, .modelPreview, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: targets[2], engineAvailable: noEngines)?.kind, .modelConvert, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "png", engineAvailable: noEngines)?.engineID, nil, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.models3D", name)
        }
        let obj = file("cube.obj")
        let availability = ConversionSupport.availability(forSourceAt: obj, engineAvailable: noEngines)
        XCTAssertEqual(availability.first { $0.targetFormatID == "usd" }?.reason, "No USD writer tool is installed")
        XCTAssertEqual(availability.first { $0.targetFormatID == "gltf" }?.reason, "No 3D mesh conversion tool is installed")
        XCTAssertNil(availability.first { $0.targetFormatID == "stl" }?.reason)
        XCTAssertNil(ConversionSupport.route(sourceURL: obj, targetFormatID: "usd", engineAvailable: allEngines))
    }

    func testUnsupportedModelsGiveExactPreviewAndMeshReasons() {
        for name in ["scene.glb", "scene.gltf", "mesh.fbx", "part.3mf"] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).isEmpty, name)
            let availability = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines)
            XCTAssertEqual(availability.first { $0.targetFormatID == "png" }?.reason, "No 3D preview tool is installed", name)
            XCTAssertEqual(availability.first { $0.targetFormatID == "jpeg" }?.reason, "No 3D preview tool is installed", name)
            let meshReasons = availability.filter { ["obj", "stl", "ply", "usd"].contains($0.targetFormatID) }
            XCTAssertTrue(meshReasons.allSatisfy { $0.reason == "No 3D mesh conversion tool is installed" }, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.models3D", name)
        }
    }

    func testImageTo3DNeedsAnEngineAndSwitchesRespected() {
        let png = file("photo.png")
        let availability = ConversionSupport.availability(forSourceAt: png, engineAvailable: allEngines)
        XCTAssertEqual(availability.first { $0.targetFormatID == "gltf" }?.reason, "No image to 3D engine is installed")
        XCTAssertFalse(ConversionSupport.supportedTargets(forSourceAt: png, engineAvailable: allEngines).map(\.id).contains("gltf"))
        let modelOff = ConversionSupport.availability(forSourceAt: png, engineAvailable: allEngines) { $0 != "family.models3D" }
        XCTAssertEqual(modelOff.first { $0.targetFormatID == "gltf" }?.reason, "Family switch is off")
        XCTAssertNil(modelOff.first { $0.targetFormatID == "jpeg" }?.reason)

        let obj = file("cube.obj")
        let sourceOff = ConversionSupport.availability(forSourceAt: obj, engineAvailable: allEngines) { $0 != "family.models3D" }
        XCTAssertTrue(sourceOff.allSatisfy { $0.reason == "Family switch is off" })
        let imageOff = ConversionSupport.availability(forSourceAt: obj, engineAvailable: allEngines) { $0 != "family.images" }
        XCTAssertEqual(imageOff.first { $0.targetFormatID == "png" }?.reason, "Family switch is off")
        XCTAssertEqual(imageOff.first { $0.targetFormatID == "jpeg" }?.reason, "Family switch is off")
        XCTAssertNil(imageOff.first { $0.targetFormatID == "stl" }?.reason)
        XCTAssertTrue(Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.media.allFormatIDs))
        XCTAssertTrue(Set(["obj", "stl", "ply", "usd", "gltf"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class FontFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-font-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testFontPreviewsAndContainersAreBuiltIn() {
        for (name, targets) in [
            ("text.ttf", ["png", "jpeg", "otf", "woff"]),
            ("text.otf", ["png", "jpeg", "ttf", "woff"]),
            ("text.woff", ["png", "jpeg", "ttf", "otf"])
        ] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), targets, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "png", engineAvailable: noEngines)?.kind, .fontPreview, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: targets[2], engineAvailable: noEngines)?.kind, .fontCodec, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.fonts", name)
            let reasons = ConversionSupport.availability(forSourceAt: url, engineAvailable: noEngines)
            XCTAssertEqual(reasons.first { $0.targetFormatID == "woff2" }?.reason, "No WOFF2 conversion tool is installed", name)
            XCTAssertNil(reasons.first { $0.targetFormatID == "png" }?.reason, name)
            XCTAssertNil(ConversionSupport.route(sourceURL: url, targetFormatID: "woff2", engineAvailable: allEngines), name)
        }
        let ttc = file("family.ttc")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: ttc, engineAvailable: noEngines).map(\.id), ["png", "jpeg"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: ttc, targetFormatID: "png", engineAvailable: noEngines)?.kind, .fontPreview)
    }

    func testWOFF2AndLegacyFontsAreDisabledWithExactReasons() {
        let woff2 = file("web.woff2")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: woff2, engineAvailable: allEngines).isEmpty)
        let availability = ConversionSupport.availability(forSourceAt: woff2, engineAvailable: allEngines)
        XCTAssertEqual(availability.map(\.targetFormatID), ["png", "jpeg", "ttf", "otf", "woff"])
        XCTAssertTrue(availability.allSatisfy { $0.reason == "No WOFF2 conversion tool is installed" })
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: woff2), "family.fonts")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "woff2")?.id, "woff2")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "woff")?.id, "woff")

        for name in ["legacy.eot", "legacy.fon", "legacy.pfb"] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).isEmpty, name)
            let reasons = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines)
            XCTAssertEqual(reasons.map(\.targetFormatID), ["png", "jpeg", "ttf", "otf", "woff", "woff2"], name)
            XCTAssertTrue(reasons.allSatisfy { $0.reason == "No font conversion tool is installed" }, name)
        }
    }

    func testFontSwitchesAndProfiles() {
        let ttf = file("text.ttf")
        let fontOff = ConversionSupport.availability(forSourceAt: ttf, engineAvailable: noEngines) { $0 != "family.fonts" }
        XCTAssertTrue(fontOff.allSatisfy { $0.reason == "Family switch is off" })
        let imageOff = ConversionSupport.availability(forSourceAt: ttf, engineAvailable: noEngines) { $0 != "family.images" }
        XCTAssertEqual(imageOff.first { $0.targetFormatID == "png" }?.reason, "Family switch is off")
        XCTAssertEqual(imageOff.first { $0.targetFormatID == "jpeg" }?.reason, "Family switch is off")
        XCTAssertNil(imageOff.first { $0.targetFormatID == "otf" }?.reason)
        XCTAssertEqual(imageOff.first { $0.targetFormatID == "woff2" }?.reason, "No WOFF2 conversion tool is installed")
        let woff2 = file("web.woff2")
        let woff2Off = ConversionSupport.availability(forSourceAt: woff2, engineAvailable: allEngines) { $0 != "family.fonts" }
        XCTAssertTrue(woff2Off.allSatisfy { $0.reason == "Family switch is off" })
        XCTAssertTrue(Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.media.allFormatIDs))
        XCTAssertTrue(Set(["ttf", "otf", "woff", "woff2"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class VectorCadFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-vector-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testVectorRoutesUseLibreOfficeAndGhostscript() {
        let svg = file("logo.svg")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: svg, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: svg, engineAvailable: allEngines).map(\.id), ["pdf", "png", "jpeg"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: svg, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .libreOffice)
        XCTAssertEqual(ConversionSupport.route(sourceURL: svg, targetFormatID: "png", engineAvailable: allEngines)?.kind, .officeToImage)
        XCTAssertEqual(ConversionSupport.route(sourceURL: svg, targetFormatID: "png", engineAvailable: allEngines)?.engineID, "libreoffice")
        XCTAssertNil(ConversionSupport.route(sourceURL: svg, targetFormatID: "pdf", engineAvailable: noEngines))
        XCTAssertTrue(ConversionSupport.availability(forSourceAt: svg, engineAvailable: noEngines).allSatisfy { $0.reason == "Install LibreOffice" })
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: svg), "family.vector")

        let eps = file("drawing.eps")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: eps, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: eps, engineAvailable: allEngines).map(\.id), ["pdf", "pdfa", "png", "jpeg", "ps"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: eps, targetFormatID: "pdf", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: eps, targetFormatID: "pdfa", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: eps, targetFormatID: "png", engineAvailable: allEngines)?.kind, .ghostscript)
        XCTAssertEqual(ConversionSupport.route(sourceURL: eps, targetFormatID: "pdf", engineAvailable: allEngines)?.engineID, "ghostscript")
        XCTAssertNil(ConversionSupport.route(sourceURL: eps, targetFormatID: "pdf", engineAvailable: noEngines))
        XCTAssertTrue(ConversionSupport.availability(forSourceAt: eps, engineAvailable: noEngines).allSatisfy { $0.reason == "Install Ghostscript" })
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: eps), "family.vector")

        let ps = file("drawing.ps")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: ps, engineAvailable: allEngines).map(\.id), ["pdf", "pdfa", "png", "jpeg", "eps"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: ps, targetFormatID: "eps", engineAvailable: allEngines)?.kind, .ghostscript)
    }

    func testVectorSwitchesAndProfiles() {
        let svg = file("logo.svg")
        let vectorOff = ConversionSupport.availability(forSourceAt: svg, engineAvailable: allEngines) { $0 != "family.vector" }
        XCTAssertTrue(vectorOff.allSatisfy { $0.reason == "Family switch is off" })
        let imageOff = ConversionMenuBuilder.plan(for: [svg], engineAvailable: allEngines) { $0 != "family.images" }
        XCTAssertEqual(imageOff?.targets.map(\.formatID), ["pdf"])
        let pdfOff = ConversionMenuBuilder.plan(for: [svg], engineAvailable: allEngines) { $0 != "family.pdf" }
        XCTAssertEqual(pdfOff?.targets.map(\.formatID), ["png", "jpeg"])
        XCTAssertTrue(Set(["svg", "eps", "ps", "pdfa"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["svg", "eps", "ps", "pdfa"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }

    func testGerberAndGCodeDrawToSVGAndPDFWithoutEngines() {
        for name in ["board.gbr", "board.gtl", "part.gcode", "part.nc"] {
            let url = file(name)
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: noEngines).map(\.id), ["svg", "pdf"], name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "svg", engineAvailable: noEngines)?.kind, .cadDrawing, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "pdf", engineAvailable: noEngines)?.kind, .cadDrawing, name)
            XCTAssertEqual(ConversionSupport.route(sourceURL: url, targetFormatID: "svg", engineAvailable: noEngines)?.engineID, nil, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.cad", name)
        }
        let gcode = file("part.gcode")
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: gcode, engineAvailable: noEngines).map(\.reason), [nil, nil])
        let cadOff = ConversionSupport.availability(forSourceAt: gcode, engineAvailable: noEngines) { $0 != "family.cad" }
        XCTAssertTrue(cadOff.allSatisfy { $0.reason == "Family switch is off" })
        let vectorOff = ConversionSupport.availability(forSourceAt: gcode, engineAvailable: noEngines) { $0 != "family.vector" }
        XCTAssertEqual(vectorOff.first { $0.targetFormatID == "svg" }?.reason, "Family switch is off")
        XCTAssertNil(vectorOff.first { $0.targetFormatID == "pdf" }?.reason)
        let pdfOff = ConversionSupport.availability(forSourceAt: gcode, engineAvailable: noEngines) { $0 != "family.pdf" }
        XCTAssertEqual(pdfOff.first { $0.targetFormatID == "pdf" }?.reason, "Family switch is off")
        XCTAssertNil(pdfOff.first { $0.targetFormatID == "svg" }?.reason)
    }

    func testCADDrawingsGiveExactDisabledReason() {
        for name in ["plan.dwg", "plan.dxf", "plan.dgn"] {
            let url = file(name)
            XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: allEngines).isEmpty, name)
            let availability = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines)
            XCTAssertEqual(availability.map(\.targetFormatID), ["pdf", "svg", "png"], name)
            XCTAssertTrue(availability.allSatisfy { $0.reason == "No CAD conversion tool is installed" }, name)
            XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: url), "family.cad", name)
            let off = ConversionSupport.availability(forSourceAt: url, engineAvailable: allEngines) { $0 != "family.cad" }
            XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" }, name)
        }
    }
}

final class ArchiveFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-archive-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testArchiveSafetyRejectsTraversalAndAbsolutePaths() {
        XCTAssertNil(ArchiveSafety.safeEntryPath(""))
        XCTAssertNil(ArchiveSafety.safeEntryPath("/etc/passwd"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("../evil.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("a/../../evil.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("a/../b.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("a\\..\\evil.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("C:\\Windows\\evil.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("~/Library/evil.txt"))
        XCTAssertNil(ArchiveSafety.safeEntryPath("."))
        XCTAssertNil(ArchiveSafety.safeEntryPath("./"))
        XCTAssertEqual(ArchiveSafety.safeEntryPath("folder/file.txt"), "folder/file.txt")
        XCTAssertEqual(ArchiveSafety.safeEntryPath("./folder//file.txt"), "folder/file.txt")
        XCTAssertEqual(ArchiveSafety.safeEntryPath("a\\b.txt"), "a/b.txt")
        XCTAssertTrue(ArchiveSafety.isSafeEntryPath("readme.txt"))
        XCTAssertFalse(ArchiveSafety.isSafeEntryPath("../readme.txt"))
        let root = URL(fileURLWithPath: "/tmp/aster-archive-root")
        XCTAssertNotNil(ArchiveSafety.destinationURL(forEntry: "dir/file.txt", in: root))
        XCTAssertNil(ArchiveSafety.destinationURL(forEntry: "../outside.txt", in: root))
        XCTAssertNil(ArchiveSafety.destinationURL(forEntry: "/tmp/outside.txt", in: root))
        XCTAssertTrue(ArchiveSafety.isWithin(root.appendingPathComponent("dir/file.txt"), root: root))
        XCTAssertFalse(ArchiveSafety.isWithin(root, root: root))
        XCTAssertFalse(ArchiveSafety.isWithin(URL(fileURLWithPath: "/tmp/aster-archive-root2/file.txt"), root: root))
        XCTAssertFalse(ArchiveSafety.allEntriesSafe(["ok.txt", "../bad.txt"]))
        XCTAssertTrue(ArchiveSafety.allEntriesSafe(["ok.txt", "dir/also-ok.txt"]))
    }

    func testArchiveRoutesAndSevenZipReason() {
        let zip = file("pack.zip")
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: zip, engineAvailable: noEngines).map(\.id), ["tar", "iso", "gma", "text"])
        let all = ConversionSupport.supportedTargets(forSourceAt: zip, engineAvailable: allEngines).map(\.id)
        XCTAssertEqual(all, ["tar", "7z", "iso", "gma", "text"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: zip, targetFormatID: "tar", engineAvailable: noEngines)?.kind, .archiveCodec)
        XCTAssertEqual(ConversionSupport.route(sourceURL: zip, targetFormatID: "7z", engineAvailable: allEngines)?.kind, .archiveSevenZip)
        XCTAssertEqual(ConversionSupport.route(sourceURL: zip, targetFormatID: "7z", engineAvailable: allEngines)?.engineID, "sevenzip")
        XCTAssertNil(ConversionSupport.route(sourceURL: zip, targetFormatID: "7z", engineAvailable: noEngines))
        let zipReasons = ConversionSupport.availability(forSourceAt: zip, engineAvailable: noEngines)
        XCTAssertEqual(zipReasons.first { $0.targetFormatID == "7z" }?.reason, "Install 7-Zip")
        XCTAssertNil(zipReasons.first { $0.targetFormatID == "tar" }?.reason)
        XCTAssertEqual(zipReasons.first { $0.targetFormatID == "gma" }?.reason, nil)
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: zip), "family.archives")

        let seven = file("pack.7z")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: seven, engineAvailable: noEngines).isEmpty)
        XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: seven, engineAvailable: allEngines).map(\.id), ["zip", "tar", "iso", "gma", "text"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: seven, targetFormatID: "zip", engineAvailable: allEngines)?.kind, .archiveSevenZip)
        XCTAssertEqual(ConversionSupport.availability(forSourceAt: seven, engineAvailable: noEngines).allSatisfy { $0.reason == "Install 7-Zip" }, true)

        for (name, targets) in [
            ("pack.tar", ["zip", "iso", "gma", "text"]),
            ("pack.gz", ["zip", "tar", "iso", "gma", "text"]),
            ("pack.bz2", ["zip", "tar", "iso", "gma", "text"]),
            ("pack.xz", ["zip", "tar", "iso", "gma", "text"])
        ] {
            XCTAssertEqual(ConversionSupport.supportedTargets(forSourceAt: file(name), engineAvailable: noEngines).map(\.id), targets, name)
        }
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "iso")?.id, "iso")
        XCTAssertEqual(FileFormatCatalogue.format(forExtension: "gma")?.id, "gma")
    }

    func testArchiveSwitchesAndProfiles() {
        let zip = file("pack.zip")
        let off = ConversionSupport.availability(forSourceAt: zip, engineAvailable: allEngines) { $0 != "family.archives" }
        XCTAssertTrue(off.allSatisfy { $0.reason == "Family switch is off" })
        let tar = ConversionSupport.availability(forSourceAt: zip, engineAvailable: allEngines) { $0 != "family.archives" }
        XCTAssertTrue(tar.allSatisfy { $0.reason == "Family switch is off" })
        let textOff = ConversionSupport.availability(forSourceAt: zip, engineAvailable: noEngines) { $0 != "family.text" }
        XCTAssertEqual(textOff.first { $0.targetFormatID == "text" }?.reason, "Family switch is off")
        XCTAssertNil(textOff.first { $0.targetFormatID == "tar" }?.reason)
        XCTAssertTrue(Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.media.allFormatIDs))
        XCTAssertTrue(Set(["zip", "7z", "tar", "iso", "gma"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }
}

final class MediaFamilyTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/aster-9b-media-\(UUID().uuidString)/\(name)")
    }

    private let allEngines: (String) -> Bool = { _ in true }
    private let noEngines: (String) -> Bool = { _ in false }

    func testVideoTargetsAndReasons() {
        let mp4 = file("clip.mp4")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: mp4, engineAvailable: noEngines).isEmpty)
        let targets = ConversionSupport.supportedTargets(forSourceAt: mp4, engineAvailable: allEngines).map(\.id)
        XCTAssertEqual(targets, ["mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "wav", "flac", "aac", "ogg", "png", "jpeg"])
        for target in ["mov", "mp3", "wav", "ogg", "png", "jpeg"] {
            let route = ConversionSupport.route(sourceURL: mp4, targetFormatID: target, engineAvailable: allEngines)
            XCTAssertEqual(route?.kind, .ffmpeg, target)
            XCTAssertEqual(route?.engineID, "ffmpeg", target)
            XCTAssertNil(ConversionSupport.route(sourceURL: mp4, targetFormatID: target, engineAvailable: noEngines), target)
        }
        let unavailable = ConversionSupport.availability(forSourceAt: mp4, engineAvailable: noEngines)
        XCTAssertTrue(unavailable.filter { $0.targetFormatID != "text" && $0.targetFormatID != "subtitle" }.allSatisfy { $0.reason == "Install FFmpeg" })
        XCTAssertEqual(unavailable.first { $0.targetFormatID == "text" }?.reason, "Managed by AI features")
        XCTAssertEqual(unavailable.first { $0.targetFormatID == "subtitle" }?.reason, "Managed by AI features")
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: mp4), "family.video")
    }

    func testAudioTargetsAndReasons() {
        let mp3 = file("song.mp3")
        XCTAssertTrue(ConversionSupport.supportedTargets(forSourceAt: mp3, engineAvailable: noEngines).isEmpty)
        let targets = ConversionSupport.supportedTargets(forSourceAt: mp3, engineAvailable: allEngines).map(\.id)
        XCTAssertEqual(targets, ["m4a", "aac", "wav", "flac", "ogg", "aiff", "wma"])
        XCTAssertEqual(ConversionSupport.route(sourceURL: mp3, targetFormatID: "flac", engineAvailable: allEngines)?.kind, .ffmpeg)
        XCTAssertNil(ConversionSupport.route(sourceURL: mp3, targetFormatID: "flac", engineAvailable: noEngines))
        let unavailable = ConversionSupport.availability(forSourceAt: mp3, engineAvailable: noEngines)
        XCTAssertTrue(unavailable.filter { $0.targetFormatID != "text" && $0.targetFormatID != "subtitle" }.allSatisfy { $0.reason == "Install FFmpeg" })
        XCTAssertEqual(ConversionSupport.familyKey(forSourceAt: mp3), "family.audio")
    }

    func testMediaSwitchesPresetsAndProfiles() {
        let mp4 = file("clip.mp4")
        let allOn: (String) -> Bool = { _ in true }
        let videoOff = ConversionSupport.availability(forSourceAt: mp4, engineAvailable: allEngines) { $0 != "family.video" }
        XCTAssertTrue(videoOff.allSatisfy { $0.reason == "Family switch is off" })
        let audioOff = ConversionMenuBuilder.plan(for: [mp4], engineAvailable: allEngines) { $0 != "family.audio" }
        XCTAssertFalse(audioOff?.targets.contains(where: { $0.formatID == "mp3" }) ?? true)
        XCTAssertTrue(audioOff?.targets.contains(where: { $0.formatID == "mov" }) ?? false)
        let imageOff = ConversionMenuBuilder.plan(for: [mp4], engineAvailable: allEngines) { $0 != "family.images" }
        XCTAssertFalse(imageOff?.targets.contains(where: { $0.formatID == "png" }) ?? true)
        XCTAssertTrue(imageOff?.targets.contains(where: { $0.formatID == "mp3" }) ?? false)
        let allOff = ConversionSupport.availability(forSourceAt: mp4, engineAvailable: allEngines) { _ in false }
        XCTAssertTrue(allOff.allSatisfy { $0.reason == "Family switch is off" })
        _ = allOn

        let presets = ConversionPreset.defaultPresets
        let hd = presets.first { $0.id == "builtin.video.mp4-720p" }
        XCTAssertEqual(hd?.targetFormatID, "mp4")
        XCTAssertEqual(hd?.maxHeight, 720)
        XCTAssertEqual(hd?.quality, 0.6)
        XCTAssertEqual(presets.first { $0.id == "builtin.video.mp4-1080p" }?.maxHeight, 1080)
        XCTAssertEqual(presets.first { $0.id == "builtin.video.mp3" }?.targetFormatID, "mp3")
        XCTAssertEqual(presets.first { $0.id == "builtin.video.frame-png" }?.targetFormatID, "png")
        XCTAssertEqual(presets.first { $0.id == "builtin.audio.mp3" }?.sourceFamily, "family.audio")
        XCTAssertTrue(presets.allSatisfy(\.isValid))
        let badRule = ConversionOutputRule(quality: 0.5, maxHeight: 100)
        XCTAssertFalse(badRule.validationErrors.isEmpty)

        XCTAssertTrue(Set(["mp4", "mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "flac", "ogg", "aac", "aiff", "wma"]).isSubset(of: DonutProfile.knownFormatIDs))
        XCTAssertTrue(Set(["mp4", "mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "wav", "flac", "ogg", "aac"]).isSubset(of: DonutProfile.media.allFormatIDs))
        XCTAssertTrue(Set(["mp4", "mov", "mkv", "webm", "mp3", "m4a"]).isSubset(of: DonutProfile.everything.allFormatIDs))
        for profile in DonutProfile.builtIns {
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
        }
    }

    func testPresetMaxHeightRoundTrip() throws {
        let preset = ConversionPreset(id: "x", name: "HD", sourceFamily: "family.video", targetFormatID: "mp4", outputRule: ConversionOutputRule(quality: 0.7, maxHeight: 720))
        let data = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(ConversionPreset.self, from: data)
        XCTAssertEqual(decoded.maxHeight, 720)
        XCTAssertEqual(decoded.quality, 0.7)
        var rule = decoded.outputRule
        rule.maxHeight = 480
        rule.quality = 0.5
        let ruleDecoded = try JSONDecoder().decode(ConversionOutputRule.self, from: try JSONEncoder().encode(rule))
        XCTAssertEqual(ruleDecoded.maxHeight, 480)
        XCTAssertEqual(ruleDecoded.quality, 0.5)
    }
}
