import Foundation

/// The conversion path a source file takes to a target format.
public enum ConversionRouteKind: String, Codable, Sendable {
    case imageIO
    case pdfToImage
    case imageToPDF
    case textCodec
    case hwpxToText
    case libreOffice
    case ghostscript
    case pandoc
    case tesseract
    case mailToText
    case rhwp
    case unhwp
    case spreadsheet
    case officeToImage
    case dataCodec
    case paletteCodec
    case bioToText
    case fcpxmlToXML
    case ffmpeg
    case calibre
    case subtitleCodec
    case visionOCR
    case archiveCodec
    case archiveSevenZip
    case cadDrawing
    case fontPreview
    case fontCodec
    case modelPreview
    case modelConvert
    case geoCodec
}

/// A supported conversion from one source file to one target format.
public struct ConversionRoute: Equatable, Sendable {
    public let kind: ConversionRouteKind
    public let sourceFormat: FileFormat
    public let targetFormat: FileFormat

    public init(kind: ConversionRouteKind, sourceFormat: FileFormat, targetFormat: FileFormat) {
        self.kind = kind
        self.sourceFormat = sourceFormat
        self.targetFormat = targetFormat
    }

    /// Optional engine needed by this route, or nil for built-in routes.
    public var engineID: String? {
        switch kind {
        case .libreOffice: return ConversionEngineID.libreOffice
        case .ghostscript: return ConversionEngineID.ghostscript
        case .pandoc: return ConversionEngineID.pandoc
        case .tesseract: return ConversionEngineID.tesseract
        case .rhwp: return ConversionEngineID.rhwp
        case .unhwp: return ConversionEngineID.unhwp
        case .officeToImage: return ConversionEngineID.libreOffice
        case .ffmpeg: return ConversionEngineID.ffmpeg
        case .calibre: return ConversionEngineID.calibre
        case .archiveSevenZip: return ConversionEngineID.sevenZip
        default: return nil
        }
    }
}

/// Why a route is not available right now. The strings are exact and stable
/// so the chooser, menu and audit can show the same reason everywhere.
public enum ConversionAvailabilityReason {
    /// "Install LibreOffice", "Install FFmpeg" and so on.
    public static func install(engineID: String) -> String {
        let name = ConversionEngineManifest.descriptor(id: engineID)?.name ?? engineID
        return "Install \(name)"
    }

    public static let managedByAI = "Managed by AI features"
    public static let familySwitchOff = "Family switch is off"
    public static let laterUpdate = "Available in a later update"
    public static let notSupported = "Not supported"

    /// "Install a CAD tool", "Install a font tool" and so on.
    public static func install(tool: String) -> String {
        "Install \(tool)"
    }
}

/// One route for a source file, either ready now or disabled with a reason.
public struct ConversionRouteAvailability: Equatable, Sendable {
    public let targetFormatID: String
    public let targetName: String
    public let familyKey: String?
    /// Nil when the route is ready now.
    public let reason: String?

    public var isAvailable: Bool { reason == nil }

    public init(targetFormatID: String, targetName: String, familyKey: String?, reason: String?) {
        self.targetFormatID = targetFormatID
        self.targetName = targetName
        self.familyKey = familyKey
        self.reason = reason
    }
}

/// Which conversions the helper can do in this slice, and which Filee family
/// switch covers each catalogue category.
public enum ConversionSupport {
    /// Target formats the image engine can write.
    public static let imageFormatIDs = ["png", "jpeg", "heic", "webp", "tiff", "bmp"]
    /// Image targets offered for PDF input.
    public static let pdfImageFormatIDs = ["png", "jpeg", "tiff", "bmp"]
    /// Image source formats Tesseract/Leptonica can read directly. HEIC, BMP
    /// (ImageIO writes bitfields BMPs Leptonica rejects), WebP and other
    /// image formats use the built-in Vision OCR instead.
    public static let tesseractImageFormatIDs: Set<String> = ["png", "jpeg", "tiff", "gif", "jp2", "netpbm"]
    /// Text codec targets and sources.
    public static let textFormatIDs = ["text", "markdown", "html"]
    /// Source format ids that the text codec reads and writes.
    public static let textSourceFormatIDs = ["text", "markdown", "html"]
    /// Office document format ids.
    public static let officeDocumentFormatIDs = ["doc", "docx", "odt", "rtf"]
    /// Office spreadsheet format ids.
    public static let officeSpreadsheetFormatIDs = ["xls", "xlsx", "ods"]
    /// Office presentation format ids.
    public static let officeSlidesFormatIDs = ["ppt", "pptx", "odp"]
    /// Mail sources.
    public static let mailSourceFormatIDs = ["eml", "msg", "mbox", "pst"]
    /// Data family format ids.
    public static let dataFormatIDs = ["json", "yaml", "xml", "plist"]
    /// Palette format ids.
    public static let paletteFormatIDs = ["gpl", "ase", "act"]
    /// Biology text format ids.
    public static let bioFormatIDs = ["fasta", "fastq", "pdb"]
    /// Markup format ids handled by Pandoc.
    public static let markupFormatIDs = ["markdown", "html", "rst", "latex"]
    /// Source ids in the data family.
    public static let dataSourceFormatIDs = dataFormatIDs + paletteFormatIDs + bioFormatIDs + ["fcpxml", "csv"]

    /// Output extension for a target format id.
    public static func outputExtension(forFormatID id: String) -> String? {
        switch id {
        case "text": return "txt"
        case "markdown": return "md"
        case "jpeg": return "jpg"
        case "pdfa": return "pdf"
        default:
            return FileFormatCatalogue.format(forID: id)?.extensions.first
        }
    }

    /// The Filee family switch key for a catalogue category.
    public static func familyKey(for category: FileCategory) -> String? {
        switch category {
        case .image: return "family.images"
        case .pdf: return "family.pdf"
        case .document: return "family.documents"
        case .spreadsheet: return "family.spreadsheets"
        case .slides: return "family.presentations"
        case .code: return "family.text"
        case .ebook: return "family.ebooks"
        case .video: return "family.video"
        case .audio: return "family.audio"
        case .archive: return "family.archives"
        case .cad: return "family.cad"
        case .font: return "family.fonts"
        case .threeD: return "family.models3D"
        case .geospatial: return "family.geo"
        case .other: return nil
        }
    }

    /// The family switch that covers a format id. Some formats share a
    /// category with other families, such as mail archives and data files.
    public static func familyKey(forFormatID id: String) -> String? {
        if id == "hwpx" || id == "hwp" { return "family.hwp" }
        if id == "eml" || id == "mail" { return "family.documents" }
        if ["svg", "eps", "ps", "ai"].contains(id) { return "family.vector" }
        if dataFormatIDs.contains(id) || paletteFormatIDs.contains(id) || bioFormatIDs.contains(id) || id == "fcpxml" {
            return "family.data"
        }
        if id == "midi" { return "family.audio" }
        if ["subtitle", "srt", "vtt", "ass"].contains(id) { return "family.subtitles" }
        guard let format = FileFormatCatalogue.format(forID: id) else { return nil }
        return familyKey(for: format.category)
    }

    /// The family switch that covers a target format.
    public static func familyKey(forTarget format: FileFormat) -> String? {
        switch format.id {
        case "hwp", "hwpx": return "family.hwp"
        case "eml", "mail": return "family.documents"
        case "svg", "eps", "ps", "ai": return "family.vector"
        case "rst", "latex": return "family.text"
        case "midi": return "family.audio"
        case "subtitle", "srt", "vtt", "ass": return "family.subtitles"
        default:
            if dataFormatIDs.contains(format.id) || paletteFormatIDs.contains(format.id)
                || bioFormatIDs.contains(format.id) || format.id == "fcpxml" {
                return "family.data"
            }
        }
        return familyKey(for: format.category)
    }

    /// The family switch that covers a source file. HWPX files use the HWP
    /// family, even though the catalogue files them as documents.
    public static func familyKey(forSourceAt url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "hwpx" || ext == "hwp" {
            return "family.hwp"
        }
        let detection = FormatDetector.detect(fileURL: url)
        if let format = detection.format {
            switch format.id {
            case "mail":
                return "family.documents"
            case "csv":
                return "family.spreadsheets"
            case "subtitle", "srt", "vtt", "ass":
                return "family.subtitles"
            case "svg", "eps", "ps", "ai":
                return "family.vector"
            default:
                if dataFormatIDs.contains(format.id) || paletteFormatIDs.contains(format.id)
                    || bioFormatIDs.contains(format.id) || format.id == "fcpxml" {
                    return "family.data"
                }
            }
        }
        return familyKey(for: detection.category)
    }

    /// True when the source is an HWPX file, the only HWP format the helper
    /// reads without an engine.
    public static func isHWPX(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "hwpx"
    }

    /// Short label for a donut slice, such as "JPEG" or "Markdown".
    public static func shortLabel(forFormatID id: String) -> String {
        switch id {
        case "png": return "PNG"
        case "jpeg": return "JPEG"
        case "heic": return "HEIC"
        case "webp": return "WebP"
        case "tiff": return "TIFF"
        case "bmp": return "BMP"
        case "pdf": return "PDF"
        case "pdfa": return "PDF/A"
        case "docx": return "DOCX"
        case "odt": return "ODT"
        case "rtf": return "RTF"
        case "xlsx": return "XLSX"
        case "ods": return "ODS"
        case "pptx": return "PPTX"
        case "odp": return "ODP"
        case "csv": return "CSV"
        case "json": return "JSON"
        case "yaml": return "YAML"
        case "xml": return "XML"
        case "plist": return "PLIST"
        case "markdown": return "Markdown"
        case "rst": return "reST"
        case "latex": return "LaTeX"
        case "eps": return "EPS"
        case "ps": return "PS"
        case "svg": return "SVG"
        case "text": return "TXT"
        case "html": return "HTML"
        case "hwp": return "HWP"
        case "hwpx": return "HWPX"
        case "midi": return "MIDI"
        case "wav": return "WAV"
        default:
            return FileFormatCatalogue.format(forID: id)?.extensions.first?.uppercased() ?? id.uppercased()
        }
    }

    // MARK: - Route planning

    /// One planned target and the engine it needs, when any.
    private struct PlannedTarget {
        let formatID: String
        let kind: ConversionRouteKind
        let engineID: String?
        let disabledReason: String?

        init(formatID: String, kind: ConversionRouteKind, engineID: String? = nil, disabledReason: String? = nil) {
            self.formatID = formatID
            self.kind = kind
            self.engineID = engineID
            self.disabledReason = disabledReason
        }
    }

    private struct FutureTarget {
        let formatID: String
        let reason: String
    }

    private static func isOfficeDocument(_ id: String, _ ext: String) -> Bool {
        officeDocumentFormatIDs.contains(id) || ["doc", "docx", "docm", "dotx", "dotm", "odt", "ott", "rtf"].contains(ext)
    }

    private static func isOfficeSpreadsheet(_ id: String, _ ext: String) -> Bool {
        officeSpreadsheetFormatIDs.contains(id) || ["xls", "xlsx", "xlsm", "xltx", "xltm", "xlsb", "ods", "ots"].contains(ext)
    }

    private static func isOfficeSlides(_ id: String, _ ext: String) -> Bool {
        officeSlidesFormatIDs.contains(id) || ["ppt", "pptx", "pptm", "potx", "potm", "ppsx", "ppsm", "odp", "otp", "fodp"].contains(ext)
    }

    private static func isMail(_ id: String, _ ext: String) -> Bool {
        mailSourceFormatIDs.contains(ext) || id == "eml" || id == "mail"
    }

    /// All targets for a source under a given engine state. Engine-backed
    /// targets appear in the plan even when the engine is missing; callers
    /// filter them for the menu and keep them for availability reasons.
    private static func planTargets(
        sourceURL: URL,
        source: FileFormat,
        engineAvailable: (String) -> Bool
    ) -> [PlannedTarget] {
        let ext = sourceURL.pathExtension.lowercased()
        let id = source.id
        var planned: [PlannedTarget] = []

        if id == "svg" || ["svg", "svgz"].contains(ext) {
            planned.append(PlannedTarget(formatID: "pdf", kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .officeToImage, engineID: ConversionEngineID.libreOffice))
            }
        } else if id == "eps" || id == "ps" || ["eps", "ps", "epsf", "epsi"].contains(ext) {
            for target in ["pdf", "pdfa", "png", "jpeg", "eps", "ps"] {
                planned.append(PlannedTarget(formatID: target, kind: .ghostscript, engineID: ConversionEngineID.ghostscript))
            }
        } else if source.category == .cad, id == "dwg" || id == "cal" || ["dwg", "dxf", "dgn", "cal"].contains(ext) {
            for target in ["pdf", "svg", "png"] {
                planned.append(PlannedTarget(formatID: target, kind: .cadDrawing, disabledReason: "No CAD conversion tool is installed"))
            }
        } else if source.category == .cad, id == "gerber" || id == "gcode" || ["gbr", "ger", "gtl", "gbl", "gts", "gto", "gko", "drl", "gcode", "gco", "nc", "ngc"].contains(ext) {
            for target in ["svg", "pdf"] {
                planned.append(PlannedTarget(formatID: target, kind: .cadDrawing, engineID: nil))
            }
        } else if source.category == .font {
            let isWOFF2 = id == "woff2" || ext == "woff2"
            let isSFNT = id == "ttf" || id == "otf" || id == "woff" || ["ttf", "otf", "woff"].contains(ext)
            let isPreviewable = isSFNT || id == "ttc" || ext == "ttc" || id == "dfont" || ext == "dfont"
            if isWOFF2 {
                for target in ["png", "jpeg", "ttf", "otf", "woff"] {
                    planned.append(PlannedTarget(formatID: target, kind: .fontCodec, disabledReason: "No WOFF2 conversion tool is installed"))
                }
            } else if isSFNT {
                for target in ["png", "jpeg"] {
                    planned.append(PlannedTarget(formatID: target, kind: .fontPreview, engineID: nil))
                }
                for target in ["ttf", "otf", "woff"] {
                    planned.append(PlannedTarget(formatID: target, kind: .fontCodec, engineID: nil))
                }
                planned.append(PlannedTarget(formatID: "woff2", kind: .fontCodec, disabledReason: "No WOFF2 conversion tool is installed"))
            } else if isPreviewable {
                for target in ["png", "jpeg"] {
                    planned.append(PlannedTarget(formatID: target, kind: .fontPreview, engineID: nil))
                }
            } else {
                for target in ["png", "jpeg", "ttf", "otf", "woff", "woff2"] {
                    planned.append(PlannedTarget(formatID: target, kind: .fontCodec, disabledReason: "No font conversion tool is installed"))
                }
            }
        } else if id == "fits" || ext == "fits" {
            for target in ["png", "tiff", "text"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No scientific image conversion tool is installed"))
            }
        } else if id == "dicom" || ext == "dcm" || ext == "dicom" {
            for target in ["png", "jpeg", "text"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No medical image conversion tool is installed"))
            }
        } else if id == "geojson" || id == "kml" || id == "gpx" || ["geojson", "topojson", "kml", "kmz", "gpx", "fit", "rtz"].contains(ext) {
            for target in ["geojson", "kml", "gpx"] {
                planned.append(PlannedTarget(formatID: target, kind: .geoCodec, engineID: nil))
            }
        } else if source.category == .geospatial {
            for target in ["geojson", "kml", "gpx", "svg", "png"] {
                planned.append(PlannedTarget(formatID: target, kind: .geoCodec, disabledReason: "No geospatial conversion tool is installed"))
            }
        } else if id == "p7m" || ext == "p7m" {
            for target in ["text", "html"] {
                planned.append(PlannedTarget(formatID: target, kind: .geoCodec, disabledReason: "No P7M decoding tool is installed"))
            }
        } else if id == "live-photo" || ["livp", "insp"].contains(ext) {
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No Live Photo conversion tool is installed"))
            }
        } else if id == "texture" || ["dds", "ktx", "ktx2", "pvr", "astc"].contains(ext) {
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No texture conversion tool is installed"))
            }
        } else if id == "animated-image" || ["ani", "mng"].contains(ext) {
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No animated image conversion tool is installed"))
            }
        } else if id == "executable" || ["exe", "dll"].contains(ext) {
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No icon extraction tool is installed"))
            }
        } else if id == "word-backup" || ext == "wbk" {
            for target in ["docx", "pdf", "text"] {
                planned.append(PlannedTarget(formatID: target, kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
            }
        } else if ext == "bak" {
            planned.append(PlannedTarget(formatID: "text", kind: .geoCodec, disabledReason: "No backup conversion tool is installed"))
        } else if source.category == .image {
            planned = imageFormatIDs.map { PlannedTarget(formatID: $0, kind: .imageIO, engineID: nil) }
            planned.append(PlannedTarget(formatID: "pdf", kind: .imageToPDF, engineID: nil))
            if tesseractImageFormatIDs.contains(id) {
                planned.append(PlannedTarget(formatID: "text", kind: .tesseract, engineID: ConversionEngineID.tesseract))
            }
            planned.append(PlannedTarget(formatID: "text", kind: .visionOCR, engineID: nil))
            planned.append(PlannedTarget(formatID: "gltf", kind: .modelConvert, disabledReason: "No image to 3D engine is installed"))
        } else if source.category == .threeD {
            let previewable = id == "obj" || id == "stl" || id == "ply" || id == "usd"
                || ["obj", "stl", "ply", "usd", "usda", "usdc", "usdz"].contains(ext)
            if previewable {
                for target in ["png", "jpeg"] {
                    planned.append(PlannedTarget(formatID: target, kind: .modelPreview, engineID: nil))
                }
                for target in ["obj", "stl", "ply"] {
                    planned.append(PlannedTarget(formatID: target, kind: .modelConvert, engineID: nil))
                }
                planned.append(PlannedTarget(formatID: "usd", kind: .modelConvert, disabledReason: "No USD writer tool is installed"))
                planned.append(PlannedTarget(formatID: "gltf", kind: .modelConvert, disabledReason: "No 3D mesh conversion tool is installed"))
            } else {
                for target in ["png", "jpeg"] {
                    planned.append(PlannedTarget(formatID: target, kind: .modelPreview, disabledReason: "No 3D preview tool is installed"))
                }
                for target in ["obj", "stl", "ply", "usd", "gltf"] {
                    planned.append(PlannedTarget(formatID: target, kind: .modelConvert, disabledReason: "No 3D mesh conversion tool is installed"))
                }
            }
        } else if source.category == .pdf {
            planned = pdfImageFormatIDs.map { PlannedTarget(formatID: $0, kind: .pdfToImage, engineID: nil) }
            planned.append(PlannedTarget(formatID: "docx", kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
            planned.append(PlannedTarget(formatID: "text", kind: .visionOCR, engineID: nil))
            for target in ["pdfa", "eps", "ps"] {
                planned.append(PlannedTarget(formatID: target, kind: .ghostscript, engineID: ConversionEngineID.ghostscript))
            }
        } else if id == "srt" || id == "vtt" || id == "ass" || id == "subtitle" || ["srt", "vtt", "ass", "ssa", "lrc", "ttml", "sub"].contains(ext) {
            for target in ["srt", "vtt", "ass"] {
                planned.append(PlannedTarget(formatID: target, kind: .subtitleCodec, engineID: nil))
            }
        } else if source.category == .archive, ["zip", "7z", "tar", "gzip", "bzip2", "xz"].contains(id) || ["zip", "zipx", "7z", "tar", "gz", "tgz", "bz", "bz2", "tbz2", "xz", "txz", "cbr", "cbz"].contains(ext) {
            let needsSevenZip = id == "7z" || ext == "7z"
            for target in ["zip", "tar", "7z", "iso", "gma", "text"] {
                if target == "7z" || needsSevenZip {
                    planned.append(PlannedTarget(formatID: target, kind: .archiveSevenZip, engineID: ConversionEngineID.sevenZip))
                } else {
                    planned.append(PlannedTarget(formatID: target, kind: .archiveCodec, engineID: nil))
                }
            }
        } else if source.category == .ebook, ["epub", "mobi", "azw3", "fb2", "kindle"].contains(id) || ["epub", "kepub", "mobi", "azw", "azw3", "azw4", "prc", "fb2"].contains(ext) {
            for target in ["epub", "pdf", "text"] {
                planned.append(PlannedTarget(formatID: target, kind: .calibre, engineID: ConversionEngineID.calibre))
            }
        } else if isMail(id, ext) {
            for target in ["text", "html"] {
                planned.append(PlannedTarget(formatID: target, kind: .mailToText, engineID: nil))
            }
        } else if isOfficeDocument(id, ext) {
            for target in ["pdf", "docx", "odt", "rtf", "text", "html"] {
                planned.append(PlannedTarget(formatID: target, kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
            }
        } else if id == "csv" || ext == "csv" || ext == "tsv" {
            for target in ["csv", "json", "html"] {
                planned.append(PlannedTarget(formatID: target, kind: .spreadsheet, engineID: nil))
            }
        } else if isOfficeSpreadsheet(id, ext) {
            let isExcelWorkbook = id == "xlsx" || ["xlsx", "xlsm", "xltx", "xltm", "xlsb"].contains(ext)
            if isExcelWorkbook {
                for target in ["csv", "json", "html"] {
                    planned.append(PlannedTarget(formatID: target, kind: .spreadsheet, engineID: nil))
                }
                for target in ["pdf", "xlsx", "ods"] {
                    planned.append(PlannedTarget(formatID: target, kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
                }
            } else {
                for target in ["pdf", "xlsx", "ods", "csv", "html"] {
                    planned.append(PlannedTarget(formatID: target, kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
                }
            }
        } else if isOfficeSlides(id, ext) {
            for target in ["pdf", "pptx", "odp"] {
                planned.append(PlannedTarget(formatID: target, kind: .libreOffice, engineID: ConversionEngineID.libreOffice))
            }
            if id == "pptx" || ["pptx", "pptm", "potx", "potm", "ppsx", "ppsm"].contains(ext) {
                for target in ["png", "jpeg"] {
                    planned.append(PlannedTarget(formatID: target, kind: .officeToImage, engineID: ConversionEngineID.libreOffice))
                }
            }
        } else if textSourceFormatIDs.contains(id) && (source.category == .code || source.category == .document) {
            for target in textFormatIDs where target != id {
                if id == "markdown", target == "html", engineAvailable(ConversionEngineID.pandoc) {
                    planned.append(PlannedTarget(formatID: target, kind: .pandoc, engineID: ConversionEngineID.pandoc))
                } else {
                    planned.append(PlannedTarget(formatID: target, kind: .textCodec, engineID: nil))
                }
            }
            for target in ["docx", "odt", "rst", "latex"] {
                planned.append(PlannedTarget(formatID: target, kind: .pandoc, engineID: ConversionEngineID.pandoc))
            }
        } else if markupFormatIDs.contains(id), source.category == .code {
            for target in ["html", "markdown", "text", "docx", "odt", "rst", "latex"] where target != id {
                planned.append(PlannedTarget(formatID: target, kind: .pandoc, engineID: ConversionEngineID.pandoc))
            }
        } else if dataFormatIDs.contains(id) || ["json", "jsonl", "jsonc", "yaml", "yml", "xml", "xsl", "xslt", "xsd", "plist"].contains(ext) {
            for target in ["json", "yaml", "xml", "plist"] {
                planned.append(PlannedTarget(formatID: target, kind: .dataCodec, engineID: nil))
            }
        } else if paletteFormatIDs.contains(id) || paletteFormatIDs.contains(ext) {
            for target in ["gpl", "ase", "act"] {
                planned.append(PlannedTarget(formatID: target, kind: .paletteCodec, engineID: nil))
            }
        } else if bioFormatIDs.contains(id) || ["fa", "fasta", "fna", "faa", "ffn", "frn", "fq", "fastq", "pdb", "ent"].contains(ext) {
            planned.append(PlannedTarget(formatID: "text", kind: .bioToText, engineID: nil))
        } else if id == "fcpxml" || ext == "fcpxml" || ext == "fcpxmld" {
            planned.append(PlannedTarget(formatID: "xml", kind: .fcpxmlToXML, engineID: nil))
        } else if id == "midi" || ext == "mid" || ext == "midi" {
            planned.append(PlannedTarget(formatID: "wav", kind: .ffmpeg, engineID: ConversionEngineID.ffmpeg))
        } else if source.category == .video {
            for target in ["mp4", "mov", "mkv", "webm", "avi", "gif"] {
                planned.append(PlannedTarget(formatID: target, kind: .ffmpeg, engineID: ConversionEngineID.ffmpeg))
            }
            for target in ["mp3", "m4a", "wav", "flac", "aac", "ogg"] {
                planned.append(PlannedTarget(formatID: target, kind: .ffmpeg, engineID: ConversionEngineID.ffmpeg))
            }
            for target in ["png", "jpeg"] {
                planned.append(PlannedTarget(formatID: target, kind: .ffmpeg, engineID: ConversionEngineID.ffmpeg))
            }
        } else if source.category == .audio {
            for target in ["mp3", "m4a", "aac", "wav", "flac", "ogg", "aiff", "wma"] {
                planned.append(PlannedTarget(formatID: target, kind: .ffmpeg, engineID: ConversionEngineID.ffmpeg))
            }
        } else if ext == "hwp" || id == "hwp" {
            for target in ["text", "markdown", "html"] {
                planned.append(PlannedTarget(formatID: target, kind: .rhwp, engineID: ConversionEngineID.rhwp))
            }
            planned.append(PlannedTarget(formatID: "hwpx", kind: .unhwp, engineID: ConversionEngineID.unhwp))
        } else if ext == "hwpx" || id == "hwpx" {
            for target in textFormatIDs {
                planned.append(PlannedTarget(formatID: target, kind: .hwpxToText, engineID: nil))
            }
            planned.append(PlannedTarget(formatID: "hwp", kind: .unhwp, engineID: ConversionEngineID.unhwp))
        } else if isHWPX(sourceURL), source.category == .document {
            for target in textFormatIDs {
                planned.append(PlannedTarget(formatID: target, kind: .hwpxToText, engineID: nil))
            }
        }

        // Remove targets that match the source format itself.
        return planned.filter { target in
            guard let format = FileFormatCatalogue.format(forID: target.formatID) else { return false }
            if target.formatID == "csv", ext == "tsv" { return true }
            if target.formatID == id || format.extensions.contains(ext) { return false }
            return true
        }
    }

    /// Targets that are not enabled in this slice and carry a fixed reason,
    /// such as AI routes or later families.
    private static func futureTargets(forSourceAt url: URL) -> [FutureTarget] {
        let ext = url.pathExtension.lowercased()
        let detection = FormatDetector.detect(fileURL: url)
        guard let format = detection.format else { return [] }
        switch format.category {
        case .video, .audio:
            return [
                FutureTarget(formatID: "text", reason: ConversionAvailabilityReason.managedByAI),
                FutureTarget(formatID: "subtitle", reason: ConversionAvailabilityReason.managedByAI)
            ]
        default:
            _ = ext
            return []
        }
    }

    /// Engine id needed for a named engine-backed route, even when the engine
    /// is missing. Used to show "what to install" instead of failing.
    public static func engineRequirement(sourceURL: URL, targetFormatID: String) -> String? {
        let detection = FormatDetector.detect(fileURL: sourceURL)
        guard !detection.isFolder, let source = detection.format else { return nil }
        let planned = planTargets(sourceURL: sourceURL, source: source, engineAvailable: { _ in true })
        return planned.first(where: { $0.formatID == targetFormatID })?.engineID
    }

    /// Message telling the user what to install when a required engine is
    /// missing. Nil when the route does not need an engine or the engine works.
    public static func missingEngineMessage(
        sourceURL: URL,
        targetFormatID: String,
        engineAvailable: (String) -> Bool
    ) -> String? {
        if targetFormatID == "text" {
            let category = FormatDetector.detect(fileURL: sourceURL).category
            if category == .image || category == .pdf { return nil }
        }
        guard let engineID = engineRequirement(sourceURL: sourceURL, targetFormatID: targetFormatID),
              !engineAvailable(engineID) else { return nil }
        // Built-in Markdown to HTML still works without Pandoc.
        if engineID == ConversionEngineID.pandoc, targetFormatID == "html" {
            let ext = sourceURL.pathExtension.lowercased()
            if ext == "md" || ext == "markdown" || ext == "mdx" || ext == "rmd" { return nil }
        }
        return ConversionEngineGuidance.missingMessage(engineID: engineID)
    }

    /// Target formats the helper can produce from the file at `url` right now.
    /// Engine-backed targets appear only when their engine is available.
    public static func supportedTargets(
        forSourceAt url: URL,
        engineAvailable: (String) -> Bool = { _ in false }
    ) -> [FileFormat] {
        let detection = FormatDetector.detect(fileURL: url)
        guard !detection.isFolder, let source = detection.format else { return [] }
        let planned = planTargets(sourceURL: url, source: source, engineAvailable: engineAvailable)
            .filter { target in
                guard target.disabledReason == nil else { return false }
                guard let engineID = target.engineID else { return true }
                return engineAvailable(engineID)
            }
        var seen: Set<String> = []
        return planned.compactMap { target in
            guard seen.insert(target.formatID).inserted else { return nil }
            return FileFormatCatalogue.format(forID: target.formatID)
        }
    }

    /// The route for one conversion, or `nil` when this slice cannot do it.
    public static func route(
        sourceURL: URL,
        targetFormatID: String,
        engineAvailable: (String) -> Bool = { _ in false }
    ) -> ConversionRoute? {
        let detection = FormatDetector.detect(fileURL: sourceURL)
        guard !detection.isFolder, let source = detection.format else { return nil }
        guard let target = FileFormatCatalogue.format(forID: targetFormatID) else { return nil }
        let planned = planTargets(sourceURL: sourceURL, source: source, engineAvailable: engineAvailable)
        guard let match = planned.first(where: { plannedTarget in
            guard plannedTarget.formatID == targetFormatID, plannedTarget.disabledReason == nil else { return false }
            if let engineID = plannedTarget.engineID { return engineAvailable(engineID) }
            return true
        }) else { return nil }
        return ConversionRoute(kind: match.kind, sourceFormat: source, targetFormat: target)
    }

    /// Every route for a source, ready or disabled, with an exact reason for
    /// each disabled route. Respects the family switches.
    public static func availability(
        forSourceAt url: URL,
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool = { _ in true }
    ) -> [ConversionRouteAvailability] {
        let detection = FormatDetector.detect(fileURL: url)
        guard !detection.isFolder, let source = detection.format else { return [] }
        let sourceFamily = familyKey(forSourceAt: url)
        let sourceSwitchOff = sourceFamily.map { !isSwitchOn($0) } ?? false
        let allEngines = planTargets(sourceURL: url, source: source, engineAvailable: { _ in true })
        var orderedTargets: [PlannedTarget] = []
        var seenTargetIDs = Set<String>()
        for target in allEngines where seenTargetIDs.insert(target.formatID).inserted {
            orderedTargets.append(target)
        }
        var result: [ConversionRouteAvailability] = []
        var seen: Set<String> = []
        func append(formatID: String, engineID: String?, disabledReason: String?, futureReason: String?) {
            guard seen.insert(formatID).inserted else { return }
            guard let format = FileFormatCatalogue.format(forID: formatID) else { return }
            let targetFamily = familyKey(forTarget: format)
            let reason: String?
            if sourceSwitchOff || (targetFamily.map { !isSwitchOn($0) } ?? false) {
                reason = ConversionAvailabilityReason.familySwitchOff
            } else if let futureReason {
                reason = futureReason
            } else if let disabledReason {
                reason = disabledReason
            } else if route(sourceURL: url, targetFormatID: formatID, engineAvailable: engineAvailable) != nil {
                reason = nil
            } else if let engineID, !engineAvailable(engineID) {
                reason = ConversionAvailabilityReason.install(engineID: engineID)
            } else {
                reason = ConversionAvailabilityReason.notSupported
            }
            result.append(ConversionRouteAvailability(
                targetFormatID: formatID,
                targetName: format.name,
                familyKey: targetFamily,
                reason: reason
            ))
        }
        for target in orderedTargets {
            append(formatID: target.formatID, engineID: target.engineID, disabledReason: target.disabledReason, futureReason: nil)
        }
        for future in futureTargets(forSourceAt: url) {
            append(formatID: future.formatID, engineID: nil, disabledReason: nil, futureReason: future.reason)
        }
        return result
    }
}

/// One selectable Convert to target in the context menu.
public struct ConversionTargetOption: Equatable, Hashable, Sendable {
    public let formatID: String
    public let title: String
    /// Family switch that must be on for this target.
    public let familyKey: String?
    /// Set when this target comes from a named preset.
    public let presetID: String?

    public init(formatID: String, title: String, familyKey: String?, presetID: String? = nil) {
        self.formatID = formatID
        self.title = title
        self.familyKey = familyKey
        self.presetID = presetID
    }
}

/// Result of building the Convert to submenu for a selection.
public struct ConversionMenuPlan: Equatable, Sendable {
    public let sources: [URL]
    public let targets: [ConversionTargetOption]

    public init(sources: [URL], targets: [ConversionTargetOption]) {
        self.sources = sources
        self.targets = targets
    }

    /// True when there is a selection and at least one common target.
    public var isEnabled: Bool { !sources.isEmpty && !targets.isEmpty }
}

/// Maps selected files and the Filee switches to the Convert to submenu.
public enum ConversionMenuBuilder {
    /// Returns `nil` when the master switch or the context menu switch is off,
    /// so the entry point disappears. Returns a plan with no targets when
    /// nothing is selected or no target fits the selection.
    public static func plan(
        for sources: [URL],
        presets: [ConversionPreset] = [],
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool
    ) -> ConversionMenuPlan? {
        guard isSwitchOn("enabled"), isSwitchOn("entry.contextMenu") else { return nil }
        return makePlan(for: sources, presets: presets, engineAvailable: engineAvailable, isSwitchOn: isSwitchOn)
    }

    /// Plan for the Option-drag donut. It depends on the master switch and
    /// the family switches, not on the context menu switch.
    public static func donutPlan(
        for sources: [URL],
        presets: [ConversionPreset] = [],
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool
    ) -> ConversionMenuPlan? {
        guard isSwitchOn("enabled") else { return nil }
        return makePlan(for: sources, presets: presets, engineAvailable: engineAvailable, isSwitchOn: isSwitchOn)
    }

    private static func makePlan(
        for sources: [URL],
        presets: [ConversionPreset],
        engineAvailable: (String) -> Bool,
        isSwitchOn: (String) -> Bool
    ) -> ConversionMenuPlan {
        let files = sources.filter { url in
            if url.hasDirectoryPath { return false }
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return false
            }
            return true
        }
        guard !files.isEmpty else {
            return ConversionMenuPlan(sources: sources, targets: [])
        }

        var perSource: [[ConversionTargetOption]] = []
        for url in files {
            guard let sourceFamily = ConversionSupport.familyKey(forSourceAt: url),
                  isSwitchOn(sourceFamily) else {
                perSource.append([])
                continue
            }
            let options = ConversionSupport.supportedTargets(forSourceAt: url, engineAvailable: engineAvailable).compactMap { format -> ConversionTargetOption? in
                let targetFamily = ConversionSupport.familyKey(forTarget: format)
                if let targetFamily, !isSwitchOn(targetFamily) { return nil }
                return ConversionTargetOption(formatID: format.id, title: format.name, familyKey: targetFamily)
            }
            perSource.append(options)
        }

        guard var common = perSource.first else {
            return ConversionMenuPlan(sources: files, targets: [])
        }
        for options in perSource.dropFirst() {
            let allowed = Set(options.map(\.formatID))
            common = common.filter { allowed.contains($0.formatID) }
        }

        // Batch joins: rename an existing target or add a Join target so the
        // menu and donut show that the selection becomes one file.
        if files.count > 1 {
            for join in ConversionBatchJoin.joinTargets(for: files, isSwitchOn: isSwitchOn) {
                if let index = common.firstIndex(where: { $0.presetID == nil && $0.formatID == join.formatID }) {
                    let existing = common[index]
                    common[index] = ConversionTargetOption(
                        formatID: existing.formatID,
                        title: join.title,
                        familyKey: existing.familyKey
                    )
                } else if !common.contains(where: { $0.title == join.title }) {
                    common.append(join)
                }
            }
        }

        // Named presets for the selection, when custom presets are on.
        if isSwitchOn("presets.custom") {
            let existingPresets = Set(common.compactMap(\.presetID))
            for preset in presets where preset.isValid && !existingPresets.contains(preset.id)
                && preset.matches(sources: files, engineAvailable: engineAvailable, isSwitchOn: isSwitchOn) {
                common.append(ConversionTargetOption(
                    formatID: preset.targetFormatID,
                    title: preset.name,
                    familyKey: FileFormatCatalogue.format(forID: preset.targetFormatID).flatMap { ConversionSupport.familyKey(forTarget: $0) },
                    presetID: preset.id
                ))
            }
        }
        return ConversionMenuPlan(sources: files, targets: common)
    }
}
