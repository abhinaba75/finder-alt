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
        default: return nil
        }
    }
}

/// Which conversions the helper can do in this slice, and which Filee family
/// switch covers each catalogue category.
public enum ConversionSupport {
    /// Target formats the image engine can write.
    public static let imageFormatIDs = ["png", "jpeg", "heic", "webp", "tiff", "bmp"]
    /// Image targets offered for PDF input.
    public static let pdfImageFormatIDs = ["png", "jpeg", "tiff", "bmp"]
    /// Text codec targets and sources.
    public static let textFormatIDs = ["text", "markdown", "html"]
    /// Source format ids that the text codec reads and writes.
    public static let textSourceFormatIDs = ["text", "markdown", "html"]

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

    /// The family switch that covers a target format.
    public static func familyKey(forTarget format: FileFormat) -> String? {
        familyKey(for: format.category)
    }

    /// The family switch that covers a source file. HWPX files use the HWP
    /// family, even though the catalogue files them as documents.
    public static func familyKey(forSourceAt url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "hwpx" || ext == "hwp" {
            return "family.hwp"
        }
        let detection = FormatDetector.detect(fileURL: url)
        return familyKey(for: detection.category)
    }

    /// True when the source is an HWPX file, the only HWP format the helper
    /// reads in this slice.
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
        case "eps": return "EPS"
        case "ps": return "PS"
        case "text": return "TXT"
        case "markdown": return "Markdown"
        case "html": return "HTML"
        default:
            return FileFormatCatalogue.format(forID: id)?.extensions.first?.uppercased() ?? id.uppercased()
        }
    }

    /// Engine id needed for a named engine-backed route, even when the engine
    /// is missing. Used to show "what to install" instead of failing.
    public static func engineRequirement(sourceURL: URL, targetFormatID: String) -> String? {
        let detection = FormatDetector.detect(fileURL: sourceURL)
        guard !detection.isFolder, let source = detection.format else { return nil }
        let ext = sourceURL.pathExtension.lowercased()
        switch (source.id, targetFormatID) {
        case ("pdf", "docx"):
            return ConversionEngineID.libreOffice
        case ("docx", "pdf"), ("docx", "odt"):
            return ConversionEngineID.libreOffice
        case ("pdf", "pdfa"), ("pdf", "eps"), ("pdf", "ps"):
            return ConversionEngineID.ghostscript
        case ("markdown", "docx"):
            return ConversionEngineID.pandoc
        case ("markdown", "html"):
            return ConversionEngineID.pandoc
        default:
            break
        }
        if source.category == .image, targetFormatID == "text" {
            return ConversionEngineID.tesseract
        }
        if ext == "md" || ext == "markdown", targetFormatID == "docx" {
            return ConversionEngineID.pandoc
        }
        return nil
    }

    /// Message telling the user what to install when a required engine is
    /// missing. Nil when the route does not need an engine or the engine works.
    public static func missingEngineMessage(
        sourceURL: URL,
        targetFormatID: String,
        engineAvailable: (String) -> Bool
    ) -> String? {
        guard let engineID = engineRequirement(sourceURL: sourceURL, targetFormatID: targetFormatID),
              !engineAvailable(engineID) else { return nil }
        // Built-in Markdown to HTML still works without Pandoc.
        if engineID == ConversionEngineID.pandoc, targetFormatID == "html" {
            let ext = sourceURL.pathExtension.lowercased()
            if ext == "md" || ext == "markdown" || ext == "mdx" || ext == "rmd" { return nil }
        }
        return ConversionEngineGuidance.missingMessage(engineID: engineID)
    }

    /// Target formats the helper can produce from the file at `url`.
    /// Engine-backed targets appear only when their engine is available and
    /// its family is already live. FFmpeg, calibre and subtitle routes stay
    /// hidden until their slices.
    public static func supportedTargets(
        forSourceAt url: URL,
        engineAvailable: (String) -> Bool = { _ in false }
    ) -> [FileFormat] {
        let detection = FormatDetector.detect(fileURL: url)
        guard !detection.isFolder, let source = detection.format else { return [] }
        let sourceExt = url.pathExtension.lowercased()
        var ids: [String] = []

        if source.category == .image {
            ids = imageFormatIDs + ["pdf"]
            if engineAvailable(ConversionEngineID.tesseract) {
                ids.append("text")
            }
        } else if source.category == .pdf {
            ids = pdfImageFormatIDs
            if engineAvailable(ConversionEngineID.libreOffice) {
                ids.append("docx")
            }
            if engineAvailable(ConversionEngineID.ghostscript) {
                ids.append(contentsOf: ["pdfa", "eps", "ps"])
            }
        } else if source.category == .code, textSourceFormatIDs.contains(source.id) {
            ids = textFormatIDs
            if source.id == "markdown", engineAvailable(ConversionEngineID.pandoc) {
                ids.append("docx")
            }
        } else if source.category == .document, isHWPX(url) {
            ids = textFormatIDs
        } else if source.category == .document, source.id == "docx" {
            if engineAvailable(ConversionEngineID.libreOffice) {
                ids = ["pdf", "odt"]
            }
        }

        return ids.compactMap { id in
            guard let target = FileFormatCatalogue.format(forID: id) else { return nil }
            // Converting to the same format adds nothing.
            if id == source.id || target.extensions.contains(sourceExt) { return nil }
            return target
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
        guard supportedTargets(forSourceAt: sourceURL, engineAvailable: engineAvailable).contains(target) else { return nil }

        if source.category == .image, target.category == .image {
            return ConversionRoute(kind: .imageIO, sourceFormat: source, targetFormat: target)
        }
        if source.category == .image, target.category == .pdf {
            return ConversionRoute(kind: .imageToPDF, sourceFormat: source, targetFormat: target)
        }
        if source.category == .image, target.id == "text" {
            return ConversionRoute(kind: .tesseract, sourceFormat: source, targetFormat: target)
        }
        if source.category == .pdf, target.category == .image {
            return ConversionRoute(kind: .pdfToImage, sourceFormat: source, targetFormat: target)
        }
        if source.category == .pdf, target.id == "docx" {
            return ConversionRoute(kind: .libreOffice, sourceFormat: source, targetFormat: target)
        }
        if source.category == .pdf, ["pdfa", "eps", "ps"].contains(target.id) {
            return ConversionRoute(kind: .ghostscript, sourceFormat: source, targetFormat: target)
        }
        if source.category == .document, source.id == "docx", ["pdf", "odt"].contains(target.id) {
            return ConversionRoute(kind: .libreOffice, sourceFormat: source, targetFormat: target)
        }
        if source.category == .code, target.category == .code {
            if source.id == "markdown", target.id == "html", engineAvailable(ConversionEngineID.pandoc) {
                return ConversionRoute(kind: .pandoc, sourceFormat: source, targetFormat: target)
            }
            return ConversionRoute(kind: .textCodec, sourceFormat: source, targetFormat: target)
        }
        if source.id == "markdown", target.id == "docx" {
            return ConversionRoute(kind: .pandoc, sourceFormat: source, targetFormat: target)
        }
        if source.category == .document, isHWPX(sourceURL), target.category == .code {
            return ConversionRoute(kind: .hwpxToText, sourceFormat: source, targetFormat: target)
        }
        return nil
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
                && preset.matches(sources: files, isSwitchOn: isSwitchOn) {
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
