import Foundation

public extension Notification.Name {
    static let conversionPresetsChanged = Notification.Name("aster.conversion.presetsChanged")
    static let conversionHistoryCleared = Notification.Name("aster.conversion.historyCleared")
}

/// A named conversion shortcut: source family, target format, output rule
/// and optional quality. Presets appear in the Convert to menu and the donut.
public struct ConversionPreset: Codable, Equatable, Identifiable, Sendable {
    public static let anySourceFamily = ""

    public let id: String
    public var name: String
    /// Family switch key such as "family.images" or empty for any source.
    public var sourceFamily: String
    public var targetFormatID: String
    public var outputRule: ConversionOutputRule

    public init(
        id: String = UUID().uuidString,
        name: String,
        sourceFamily: String = ConversionPreset.anySourceFamily,
        targetFormatID: String,
        outputRule: ConversionOutputRule = ConversionOutputRule()
    ) {
        self.id = id
        self.name = name
        self.sourceFamily = sourceFamily
        self.targetFormatID = targetFormatID
        self.outputRule = outputRule
    }

    public var quality: Double? {
        get { outputRule.quality }
        set { outputRule.quality = newValue }
    }

    public var maxHeight: Int? {
        get { outputRule.maxHeight }
        set { outputRule.maxHeight = newValue }
    }

    public static let knownSourceFamilies: [(key: String, title: String)] = [
        ("", "Any"),
        ("family.images", "Images"),
        ("family.pdf", "PDF"),
        ("family.text", "Text"),
        ("family.documents", "Documents"),
        ("family.hwp", "HWP and HWPX"),
        ("family.spreadsheets", "Spreadsheets"),
        ("family.presentations", "Presentations"),
        ("family.data", "Data"),
        ("family.ebooks", "Ebooks"),
        ("family.video", "Video"),
        ("family.audio", "Audio"),
        ("family.subtitles", "Subtitles"),
        ("family.archives", "Archives"),
        ("family.vector", "Vector"),
        ("family.cad", "CAD"),
        ("family.fonts", "Fonts"),
        ("family.models3D", "3D models"),
        ("family.geo", "Geospatial")
    ]

    public var sourceFamilyTitle: String {
        Self.knownSourceFamilies.first(where: { $0.key == sourceFamily })?.title ?? "Any"
    }

    public var validationErrors: [String] {
        var errors: [String] = []
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { errors.append("Give the preset a name.") }
        if trimmed.count > 80 { errors.append("Keep the preset name under 80 characters.") }
        if !sourceFamily.isEmpty,
           !Self.knownSourceFamilies.contains(where: { $0.key == sourceFamily }) {
            errors.append("Pick a known source family.")
        }
        if FileFormatCatalogue.format(forID: targetFormatID) == nil {
            errors.append("Pick a target format.")
        } else if ConversionSupport.outputExtension(forFormatID: targetFormatID) == nil {
            errors.append("That target format cannot be written yet.")
        }
        errors.append(contentsOf: outputRule.validationErrors)
        return errors
    }

    public var isValid: Bool { validationErrors.isEmpty }

    /// True when all sources fit this preset's source family and target.
    public func matches(
        sources: [URL],
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool = { _ in true }
    ) -> Bool {
        guard isValid, isSwitchOn("enabled") else { return false }
        if !sourceFamily.isEmpty {
            guard isSwitchOn(sourceFamily) else { return false }
            for source in sources {
                guard ConversionSupport.familyKey(forSourceAt: source) == sourceFamily else { return false }
            }
        }
        if let target = FileFormatCatalogue.format(forID: targetFormatID),
           let targetFamily = ConversionSupport.familyKey(forTarget: target),
           !isSwitchOn(targetFamily) {
            return false
        }
        if sources.count > 1, ConversionBatchJoin.canJoin(sources: sources, targetFormatID: targetFormatID, isSwitchOn: isSwitchOn) {
            return true
        }
        return sources.allSatisfy {
            ConversionSupport.supportedTargets(forSourceAt: $0, engineAvailable: engineAvailable)
                .contains { $0.id == targetFormatID }
        }
    }

    public static var defaultPresets: [ConversionPreset] {
        [
            ConversionPreset(id: "builtin.images.pdf", name: "Images to PDF", sourceFamily: "family.images", targetFormatID: "pdf"),
            ConversionPreset(
                id: "builtin.images.small-jpeg",
                name: "Small JPEG",
                sourceFamily: "family.images",
                targetFormatID: "jpeg",
                outputRule: ConversionOutputRule(quality: 0.6)
            ),
            ConversionPreset(id: "builtin.text.markdown", name: "Markdown Notes", sourceFamily: "family.text", targetFormatID: "markdown"),
            ConversionPreset(
                id: "builtin.video.mp4-720p",
                name: "Video MP4 720p",
                sourceFamily: "family.video",
                targetFormatID: "mp4",
                outputRule: ConversionOutputRule(quality: 0.6, maxHeight: 720)
            ),
            ConversionPreset(
                id: "builtin.video.mp4-1080p",
                name: "Video MP4 1080p",
                sourceFamily: "family.video",
                targetFormatID: "mp4",
                outputRule: ConversionOutputRule(quality: 0.8, maxHeight: 1080)
            ),
            ConversionPreset(
                id: "builtin.video.mp3",
                name: "Video Audio MP3",
                sourceFamily: "family.video",
                targetFormatID: "mp3",
                outputRule: ConversionOutputRule(quality: 0.6)
            ),
            ConversionPreset(
                id: "builtin.video.frame-png",
                name: "Video Frame PNG",
                sourceFamily: "family.video",
                targetFormatID: "png",
                outputRule: ConversionOutputRule(maxHeight: 1080)
            ),
            ConversionPreset(
                id: "builtin.audio.mp3",
                name: "Audio MP3 192k",
                sourceFamily: "family.audio",
                targetFormatID: "mp3",
                outputRule: ConversionOutputRule(quality: 0.6)
            )
        ]
    }
}

/// Stores named presets as JSON in UserDefaults beside the other settings.
public final class ConversionPresetStore {
    public static let defaultsKey = "aster.conversion.presets"

    private let defaults: UserDefaults
    private var storage: [ConversionPreset]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.storage = Self.load(defaults: defaults)
    }

    private static func load(defaults: UserDefaults) -> [ConversionPreset] {
        guard let data = defaults.data(forKey: defaultsKey) else {
            return ConversionPreset.defaultPresets
        }
        guard let presets = try? JSONDecoder().decode([ConversionPreset].self, from: data) else {
            return ConversionPreset.defaultPresets
        }
        return presets
    }

    private func save() {
        if let data = try? JSONEncoder().encode(storage) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    public var presets: [ConversionPreset] { storage }

    /// Reloads from UserDefaults after another store wrote presets, such as
    /// settings import.
    public func reload() {
        storage = Self.load(defaults: defaults)
    }

    /// Adds a preset after validation. Returns validation errors when refused.
    @discardableResult
    public func add(_ preset: ConversionPreset) -> [String] {
        let errors = preset.validationErrors
        guard errors.isEmpty else { return errors }
        storage.append(preset)
        save()
        return []
    }

    /// Replaces the preset with the same id, or adds it when new.
    @discardableResult
    public func save(_ preset: ConversionPreset) -> [String] {
        let errors = preset.validationErrors
        guard errors.isEmpty else { return errors }
        if let index = storage.firstIndex(where: { $0.id == preset.id }) {
            storage[index] = preset
        } else {
            storage.append(preset)
        }
        save()
        return []
    }

    public func remove(id: String) {
        storage.removeAll { $0.id == id }
        save()
    }

    public func preset(id: String) -> ConversionPreset? {
        storage.first { $0.id == id }
    }

    /// Replaces every preset, used by settings import.
    public func replaceAll(_ presets: [ConversionPreset]) {
        storage = presets
        save()
    }

    /// Restores the built-in defaults.
    public func resetToDefaults() {
        storage = ConversionPreset.defaultPresets
        save()
    }

    public func matching(
        sources: [URL],
        engineAvailable: (String) -> Bool = { _ in false },
        isSwitchOn: (String) -> Bool
    ) -> [ConversionPreset] {
        storage.filter { $0.matches(sources: sources, engineAvailable: engineAvailable, isSwitchOn: isSwitchOn) }
    }
}

// MARK: - Settings export and import

public enum ConversionSettingsArchiveError: Error, Equatable, LocalizedError {
    case unsupportedVersion(Int)
    case unknownToggle(String)
    case invalidModifier(String)
    case invalidShortcut(String)
    case invalidOutputRule(String)
    case invalidPreset(name: String, reason: String)
    case duplicatePresetID(String)
    case malformedJSON

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "This settings file uses version \(version). This Aster reads version \(ConversionSettingsArchive.currentVersion)."
        case .unknownToggle(let key):
            return "The settings file has an unknown switch “\(key)”."
        case .invalidModifier(let raw):
            return "The settings file has an unknown gesture modifier “\(raw)”."
        case .invalidShortcut(let reason):
            return "The shortcut in the settings file is not usable: \(reason)"
        case .invalidOutputRule(let reason):
            return "The output rule in the settings file is not valid: \(reason)"
        case .invalidPreset(let name, let reason):
            return "The preset “\(name)” is not valid: \(reason)"
        case .duplicatePresetID(let id):
            return "The settings file has two presets with id “\(id)”."
        case .malformedJSON:
            return "This file is not an Aster conversion settings file."
        }
    }
}

/// One JSON file with the conversion switches, options, output rule and
/// presets. Import validates every field before changing any setting.
public struct ConversionSettingsArchive: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var toggles: [String: Bool]
    public var gestureModifier: String
    public var shortcut: ConversionShortcut?
    public var onboardingSeen: Bool
    public var outputRule: ConversionOutputRule
    public var overwriteConfirmed: Bool
    public var trashOriginalConfirmed: Bool
    public var presets: [ConversionPreset]

    public init(
        version: Int = ConversionSettingsArchive.currentVersion,
        toggles: [String: Bool],
        gestureModifier: String,
        shortcut: ConversionShortcut?,
        onboardingSeen: Bool,
        outputRule: ConversionOutputRule,
        overwriteConfirmed: Bool,
        trashOriginalConfirmed: Bool,
        presets: [ConversionPreset]
    ) {
        self.version = version
        self.toggles = toggles
        self.gestureModifier = gestureModifier
        self.shortcut = shortcut
        self.onboardingSeen = onboardingSeen
        self.outputRule = outputRule
        self.overwriteConfirmed = overwriteConfirmed
        self.trashOriginalConfirmed = trashOriginalConfirmed
        self.presets = presets
    }

    public static func capture(defaults: UserDefaults = .standard) -> ConversionSettingsArchive {
        let settings = ConversionSettingsStore(defaults: defaults)
        let options = ConversionPreferences(defaults: defaults)
        let rules = ConversionRuleStore(defaults: defaults)
        let presets = ConversionPresetStore(defaults: defaults)
        return ConversionSettingsArchive(
            toggles: settings.allValues,
            gestureModifier: options.gestureModifier.rawValue,
            shortcut: options.recordedShortcut,
            onboardingSeen: options.onboardingSeen,
            outputRule: rules.rule,
            overwriteConfirmed: rules.overwriteConfirmed,
            trashOriginalConfirmed: rules.trashOriginalConfirmed,
            presets: presets.presets
        )
    }

    public func validate() throws {
        guard version == Self.currentVersion else {
            throw ConversionSettingsArchiveError.unsupportedVersion(version)
        }
        let knownKeys = Set(ConversionSettingsKeys.allToggles.map(\.key))
        for key in toggles.keys.sorted() where !knownKeys.contains(key) {
            throw ConversionSettingsArchiveError.unknownToggle(key)
        }
        guard ConversionGestureModifier(rawValue: gestureModifier) != nil else {
            throw ConversionSettingsArchiveError.invalidModifier(gestureModifier)
        }
        if let shortcut, let conflict = ConversionShortcutValidator.validate(shortcut) {
            throw ConversionSettingsArchiveError.invalidShortcut(conflict)
        }
        if let error = outputRule.validationErrors.first {
            throw ConversionSettingsArchiveError.invalidOutputRule(error)
        }
        var seenIDs = Set<String>()
        for preset in presets {
            if !seenIDs.insert(preset.id).inserted {
                throw ConversionSettingsArchiveError.duplicatePresetID(preset.id)
            }
            if let error = preset.validationErrors.first {
                throw ConversionSettingsArchiveError.invalidPreset(name: preset.name, reason: error)
            }
        }
    }

    /// Validates and writes the archive into UserDefaults.
    public func apply(to defaults: UserDefaults = .standard) throws {
        try validate()
        let settings = ConversionSettingsStore(defaults: defaults)
        for key in ConversionSettingsKeys.allToggles.map(\.key) {
            settings.set(toggles[key] ?? true, forKey: key)
        }
        let options = ConversionPreferences(defaults: defaults)
        options.gestureModifier = ConversionGestureModifier(rawValue: gestureModifier) ?? .option
        options.recordedShortcut = shortcut
        options.onboardingSeen = onboardingSeen
        let rules = ConversionRuleStore(defaults: defaults)
        rules.rule = outputRule
        rules.overwriteConfirmed = overwriteConfirmed
        rules.trashOriginalConfirmed = trashOriginalConfirmed
        ConversionPresetStore(defaults: defaults).replaceAll(presets)
    }

    public static func exportData(defaults: UserDefaults = .standard) throws -> Data {
        let archive = capture(defaults: defaults)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    public static func importData(_ data: Data, defaults: UserDefaults = .standard) throws -> ConversionSettingsArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive: ConversionSettingsArchive
        do {
            archive = try decoder.decode(ConversionSettingsArchive.self, from: data)
        } catch {
            throw ConversionSettingsArchiveError.malformedJSON
        }
        try archive.apply(to: defaults)
        return archive
    }
}
