import Foundation

/// Sections of Filee settings, in the order they appear in Settings.
public enum ConversionToggleGroup: String, CaseIterable, Codable, Sendable {
    case general
    case donut
    case formatsAndEditors
    case outputAndPresets
    case automation
    case engines
    case ai

    public var title: String {
        switch self {
        case .general: return "General"
        case .donut: return "Donut"
        case .formatsAndEditors: return "Formats & Editors"
        case .outputAndPresets: return "Output & Presets"
        case .automation: return "Automation"
        case .engines: return "Engines"
        case .ai: return "AI"
        }
    }
}

/// One Filee feature switch. Every switch is on by default.
public struct ConversionToggle: Equatable, Hashable, Identifiable, Sendable {
    /// Key relative to `aster.conversion.`.
    public let key: String
    public let group: ConversionToggleGroup
    public let title: String
    /// One-line description shown under the switch.
    public let summary: String

    public var id: String { key }

    /// Full key in `UserDefaults`.
    public var defaultsKey: String { ConversionSettingsKeys.defaultsKey(for: key) }

    public init(key: String, group: ConversionToggleGroup, title: String, summary: String) {
        self.key = key
        self.group = group
        self.title = title
        self.summary = summary
    }
}

/// The complete list of Filee switches, their groups and their defaults.
public enum ConversionSettingsKeys {
    public static let keyPrefix = "aster.conversion."
    /// Key of the master switch.
    public static let masterKey = "enabled"

    private static func toggle(_ key: String, _ group: ConversionToggleGroup, _ title: String, _ summary: String) -> ConversionToggle {
        ConversionToggle(key: key, group: group, title: title, summary: summary)
    }

    /// All 85 switches. Every switch defaults to on.
    public static let allToggles: [ConversionToggle] = [
        // General
        toggle("enabled", .general, "Filee tools", "Master switch for every Filee tool and entry point in Aster."),
        toggle("entry.dragGesture", .general, "Drag to donut", "Hold the chosen modifier while dragging files to open the format donut."),
        toggle("entry.contextMenu", .general, "Convert to menu", "Show the Convert to submenu in file context menus."),
        toggle("entry.menuAndToolbar", .general, "File menu and toolbar", "Show Convert in the File menu and the toolbar."),
        toggle("entry.selectionShortcut", .general, "Convert shortcut", "Open Convert Selection from the keyboard shortcut."),
        toggle("entry.finderService", .general, "Finder service", "Offer Convert with Aster from Finder and Quick Actions."),
        toggle("entry.cli", .general, "Command-line tool", "Allow the aster convert, watch and presets commands."),
        toggle("settings.exportImport", .general, "Export and import settings", "Show Export and Import for Filee settings files."),
        toggle("ui.revealResult", .general, "Select finished files", "Select and reveal each output file when a conversion finishes."),
        toggle("ui.history", .general, "Keep history", "Save a list of past conversions across app launches."),
        toggle("ui.openConversionsOnFailure", .general, "Open window on failure", "Open the Conversions window when a job fails."),
        toggle("ui.onboarding", .general, "First-use guide", "Show the short Filee guide the first time a conversion is started."),
        toggle("ui.whatsNew", .general, "What's new", "Show the What's New page after a Filee update."),
        toggle("ui.requestFormat", .general, "Request a format", "Show the Request this format link for unsupported files."),

        // Donut
        toggle("ui.progressRing", .donut, "Progress ring", "Show the progress ring at the cursor while a conversion runs."),
        toggle("ui.flipFaces", .donut, "Flip donut faces", "Allow the donut to flip between its front and back sets of formats."),
        toggle("ui.groups", .donut, "Donut groups", "Group related formats in a donut sub-ring."),
        toggle("ui.customProfiles", .donut, "Custom donut profiles", "Allow editing donut profiles and their drag order."),
        toggle("ui.appearance", .donut, "Donut appearance", "Show controls for size, opacity, captions and motion of the donut."),
        toggle("ui.localization", .donut, "Donut language", "Translate Filee surfaces and show the language picker."),

        // Formats & Editors
        toggle("ui.formatFields", .formatsAndEditors, "Format field filters", "Show the field filters that hide specialist formats from pickers."),
        toggle("ui.field.cad", .formatsAndEditors, "Field: CAD", "Show CAD formats in donut, chooser and format pickers."),
        toggle("ui.field.model3D", .formatsAndEditors, "Field: 3D models", "Show 3D model formats in donut, chooser and format pickers."),
        toggle("ui.field.geo", .formatsAndEditors, "Field: Geospatial", "Show geospatial formats in donut, chooser and format pickers."),
        toggle("ui.field.font", .formatsAndEditors, "Field: Fonts", "Show font formats in donut, chooser and format pickers."),
        toggle("ui.field.game", .formatsAndEditors, "Field: Game data", "Show game data and package formats in donut, chooser and format pickers."),
        toggle("ui.field.design", .formatsAndEditors, "Field: Design", "Show design and print formats in donut, chooser and format pickers."),
        toggle("ui.field.science", .formatsAndEditors, "Field: Science", "Show science and medical formats in donut, chooser and format pickers."),
        toggle("ui.field.writing", .formatsAndEditors, "Field: Writing", "Show technical writing formats in donut, chooser and format pickers."),
        toggle("ui.field.videoPro", .formatsAndEditors, "Field: Pro video", "Show broadcast and production video formats in donut, chooser and format pickers."),
        toggle("ui.field.audioPro", .formatsAndEditors, "Field: Pro audio", "Show production audio formats in donut, chooser and format pickers."),
        toggle("ui.field.legacy", .formatsAndEditors, "Field: Legacy", "Show old and legacy formats in donut, chooser and format pickers."),
        toggle("ui.field.developer", .formatsAndEditors, "Field: Developer", "Show developer formats such as archives and YAML in pickers."),
        toggle("family.images", .formatsAndEditors, "Images", "Allow image conversions, editors and presets."),
        toggle("family.pdf", .formatsAndEditors, "PDF", "Allow PDF conversions, finishing presets and PDF editors."),
        toggle("family.documents", .formatsAndEditors, "Documents", "Allow word processing, office document and e-mail conversions."),
        toggle("family.hwp", .formatsAndEditors, "HWP and HWPX", "Allow Hangul document conversions and HWPX output."),
        toggle("family.spreadsheets", .formatsAndEditors, "Spreadsheets", "Allow spreadsheet conversions and table extraction."),
        toggle("family.presentations", .formatsAndEditors, "Presentations", "Allow presentation conversions and slide output."),
        toggle("family.text", .formatsAndEditors, "Text and markup", "Allow plain text, Markdown, HTML and markup conversions."),
        toggle("family.data", .formatsAndEditors, "Data", "Allow JSON, YAML, XML, CSV and other data conversions."),
        toggle("family.ebooks", .formatsAndEditors, "E-books", "Allow e-book and comic conversions."),
        toggle("family.video", .formatsAndEditors, "Video", "Allow video conversions, cuts, merges and frame exports."),
        toggle("family.audio", .formatsAndEditors, "Audio", "Allow audio conversions, merges and compression."),
        toggle("family.subtitles", .formatsAndEditors, "Subtitles", "Allow subtitle conversions and extraction."),
        toggle("family.archives", .formatsAndEditors, "Archives and disc images", "Allow archive extraction, creation and disc image conversions."),
        toggle("family.vector", .formatsAndEditors, "Vector", "Allow SVG, EPS, diagram and embroidery conversions."),
        toggle("family.cad", .formatsAndEditors, "CAD", "Allow DWG, DXF, Gerber and G-code conversions."),
        toggle("family.fonts", .formatsAndEditors, "Fonts", "Allow font format conversions."),
        toggle("family.models3D", .formatsAndEditors, "3D models", "Allow 3D model conversions."),
        toggle("family.geo", .formatsAndEditors, "Geospatial", "Allow shapefile, GeoJSON, KML, GPX and other map data conversions."),
        toggle("tools.crop", .formatsAndEditors, "Crop", "Allow crop slices and the crop editor for pictures and PDFs."),
        toggle("tools.imageEdit", .formatsAndEditors, "Edit pictures", "Allow the picture editor with resize and DPI controls."),
        toggle("tools.hide", .formatsAndEditors, "Hide areas", "Allow pixelate, blur and black-box hiding in pictures and video frames."),
        toggle("tools.annotate", .formatsAndEditors, "Annotate", "Allow pen, arrow, box, highlight and text marks."),
        toggle("tools.background", .formatsAndEditors, "Add background", "Allow solid, gradient and image backgrounds with padding and shadow."),
        toggle("tools.clean", .formatsAndEditors, "Clean", "Allow redaction, metadata strip and shrink-to-size tools."),
        toggle("tools.cleanPii", .formatsAndEditors, "Find private data", "Allow automatic detection of e-mail, phone, card and secret data in Clean."),
        toggle("tools.metadata", .formatsAndEditors, "Metadata", "Allow reading, editing and removing file metadata."),
        toggle("tools.rawDevelop", .formatsAndEditors, "RAW develop", "Allow the RAW Develop editor and its adjustment presets."),
        toggle("tools.trace", .formatsAndEditors, "Trace", "Allow SVG and line-art trace presets."),
        toggle("tools.pdfSign", .formatsAndEditors, "Sign PDF", "Allow the Sign PDF editor, slice and presets."),
        toggle("tools.pdfPages", .formatsAndEditors, "PDF pages", "Allow reordering, rotating, deleting and extracting PDF pages."),
        toggle("tools.pdfNup", .formatsAndEditors, "PDF N-up", "Allow N-up and pages-per-sheet layout for PDFs."),
        toggle("tools.pdfFinishing", .formatsAndEditors, "PDF finishing", "Allow watermarks, page numbers, passwords, splitting and PDF/A."),
        toggle("tools.printStudio", .formatsAndEditors, "Print Studio", "Allow the spreadsheet Print Studio editor."),
        toggle("tools.videoClip", .formatsAndEditors, "Clip video", "Allow trimming video and exporting marked frames."),
        toggle("tools.videoCrop", .formatsAndEditors, "Crop video", "Allow auto and ratio crops for video."),
        toggle("tools.mergeOrder", .formatsAndEditors, "Merge order", "Allow choosing the item order for joined outputs."),
        toggle("tools.ocr", .formatsAndEditors, "Text recognition", "Allow OCR for searchable PDFs, subtitles and scanned images."),

        // Output & Presets
        toggle("output.location", .outputAndPresets, "Output location", "Show where outputs go: same folder, converted subfolder or a custom folder."),
        toggle("output.naming", .outputAndPresets, "File naming", "Show custom name patterns and rename steps for outputs."),
        toggle("output.collision", .outputAndPresets, "Name collisions", "Allow choosing Rename, Overwrite or Skip when an output name exists."),
        toggle("output.originalHandling", .outputAndPresets, "Originals and extras", "Show options to replace, trash, move or zip originals per preset."),
        toggle("batch.enabled", .outputAndPresets, "Batch conversion", "Allow multi-file jobs such as merge, slideshow and frames to video."),
        toggle("presets.custom", .outputAndPresets, "Custom presets", "Allow creating, editing and deleting conversion presets."),
        toggle("presets.gallery", .outputAndPresets, "Preset gallery", "Allow the online preset gallery and gallery export."),

        // Automation
        toggle("watchFolders", .automation, "Watch folders", "Watch chosen folders and convert new files automatically."),
        toggle("browserDrops", .automation, "Drop links and files", "Allow dropping links and file promises onto the Conversions window."),
        toggle("phoneBridge", .automation, "Phone Bridge", "Allow sharing conversions with a phone on the local network."),

        // Engines
        toggle("engines.optional", .engines, "Optional engines", "Allow managing optional tools such as FFmpeg and LibreOffice."),

        // AI
        toggle("ai.enabled", .ai, "AI tools", "Master switch for all local AI features."),
        toggle("ai.translate", .ai, "Translate", "Allow translating documents, books and subtitles."),
        toggle("ai.captions", .ai, "Captions", "Allow transcribing audio and video into captions."),
        toggle("ai.upscale", .ai, "Upscale", "Allow enlarging pictures with local AI models."),
    ]

    /// The full `UserDefaults` key for a toggle key.
    public static func defaultsKey(for key: String) -> String {
        keyPrefix + key
    }

    /// The switches in one group, in catalogue order.
    public static func toggles(in group: ConversionToggleGroup) -> [ConversionToggle] {
        allToggles.filter { $0.group == group }
    }
}

/// Reads and writes the Filee switches in the same `UserDefaults` as the rest
/// of Aster's settings. An absent key reads as on.
public final class ConversionSettingsStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// True when the switch is on. An absent value counts as on.
    public func isOn(key: String) -> Bool {
        defaults.object(forKey: ConversionSettingsKeys.defaultsKey(for: key)) as? Bool ?? true
    }

    public func isOn(_ toggle: ConversionToggle) -> Bool {
        isOn(key: toggle.key)
    }

    public var isMasterEnabled: Bool {
        isOn(key: ConversionSettingsKeys.masterKey)
    }

    public func set(_ isOn: Bool, forKey key: String) {
        defaults.set(isOn, forKey: ConversionSettingsKeys.defaultsKey(for: key))
    }

    public func set(_ isOn: Bool, for toggle: ConversionToggle) {
        set(isOn, forKey: toggle.key)
    }

    /// Current values for every declared switch.
    public var allValues: [String: Bool] {
        Dictionary(uniqueKeysWithValues: ConversionSettingsKeys.allToggles.map { ($0.key, isOn($0)) })
    }

    /// Returns every switch to its default of on.
    public func resetToDefaults() {
        for toggle in ConversionSettingsKeys.allToggles {
            defaults.removeObject(forKey: ConversionSettingsKeys.defaultsKey(for: toggle.key))
        }
    }

    /// Turns off the master switch and every child switch.
    public func turnOffAll() {
        for toggle in ConversionSettingsKeys.allToggles {
            set(false, for: toggle)
        }
    }

    /// Turns off only the master switch and keeps child choices.
    public func turnOffMasterOnly() {
        set(false, forKey: ConversionSettingsKeys.masterKey)
    }
}
