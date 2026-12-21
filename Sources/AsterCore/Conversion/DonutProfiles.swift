import Foundation

public extension Notification.Name {
    static let conversionDonutProfilesChanged = Notification.Name("aster.conversion.donutProfilesChanged")
    static let conversionDonutLookChanged = Notification.Name("aster.conversion.donutLookChanged")
    static let conversionLanguageChanged = Notification.Name("aster.conversion.languageChanged")
}

/// SF Symbols that Aster already uses. Profile icons are picked from this
/// list so the donut stays inside the app's existing icon set.
public enum DonutProfileSymbols {
    public static let allowed: [String] = [
        "arrow.triangle.2.circlepath",
        "arrow.up.arrow.down",
        "chevron.left",
        "chevron.right",
        "circle.fill",
        "clock",
        "cursorarrow.motionlines",
        "eject.fill",
        "ellipsis.circle",
        "exclamationmark.triangle",
        "folder",
        "folder.badge.plus",
        "gearshape",
        "internaldrive",
        "list.bullet",
        "lock.shield",
        "magnifyingglass",
        "menubar.rectangle",
        "pencil.line",
        "sidebar.left",
        "tag"
    ]

    public static let defaultSymbol = "circle.fill"

    /// Default icon for a format. Every symbol is already in Aster's icon set.
    public static func symbol(forFormatID id: String) -> String {
        switch id {
        case "pdf": return "tag"
        case "text", "markdown", "html": return "list.bullet"
        case "png", "jpeg", "heic", "webp", "tiff", "bmp": return "circle.fill"
        default: return defaultSymbol
        }
    }

    public static func isAllowed(_ symbol: String) -> Bool {
        allowed.contains(symbol)
    }
}

/// One format inside a donut profile group.
public struct DonutProfileMember: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var formatID: String
    /// Custom label. Empty uses the format's short label.
    public var label: String
    public var icon: String

    public var id: String { formatID }

    public init(formatID: String, label: String = "", icon: String? = nil) {
        self.formatID = formatID
        self.label = label
        self.icon = icon ?? DonutProfileSymbols.symbol(forFormatID: formatID)
    }

    public var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? ConversionSupport.shortLabel(forFormatID: formatID) : trimmed
    }
}

/// One top-level slot in a donut profile. A slot is either a single format or
/// a group of formats. Groups cannot nest.
public struct DonutProfileSlot: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    /// Custom label for the slot or group. Empty uses the default label.
    public var label: String
    public var icon: String
    /// Set for a single format slot. Nil for a group slot.
    public var formatID: String?
    public var members: [DonutProfileMember]

    public var isGroup: Bool { formatID == nil }

    public init(id: String, label: String = "", icon: String, formatID: String? = nil, members: [DonutProfileMember] = []) {
        self.id = id
        self.label = label
        self.icon = icon
        self.formatID = formatID
        self.members = members
    }

    public static func single(formatID: String, label: String = "", icon: String? = nil) -> DonutProfileSlot {
        DonutProfileSlot(
            id: "slot.\(formatID)",
            label: label,
            icon: icon ?? DonutProfileSymbols.symbol(forFormatID: formatID),
            formatID: formatID,
            members: []
        )
    }

    public static func group(id: String, label: String, icon: String = "folder", members: [DonutProfileMember]) -> DonutProfileSlot {
        DonutProfileSlot(id: id, label: label, icon: icon, formatID: nil, members: members)
    }

    public var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let formatID { return ConversionSupport.shortLabel(forFormatID: formatID) }
        return "Group"
    }

    /// Validation problems for this slot, such as an empty group, too many
    /// members or a bad icon.
    public var validationErrors: [String] {
        var errors: [String] = []
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("Every slot needs an id.")
        }
        if !DonutProfileSymbols.isAllowed(icon) {
            errors.append("Slot \(displayLabel) uses an icon that is not in the app icon set.")
        }
        if let formatID {
            if !members.isEmpty {
                errors.append("Slot \(displayLabel) cannot be both a single format and a group.")
            }
            if !DonutProfile.knownFormatIDs.contains(formatID) {
                errors.append("Slot \(displayLabel) uses an unknown format \(formatID).")
            }
        } else {
            if members.isEmpty {
                errors.append("Group \(displayLabel) needs at least one format.")
            }
            if members.count > DonutBuilder.maxGroupMembers {
                errors.append("Group \(displayLabel) has more than \(DonutBuilder.maxGroupMembers) formats.")
            }
            for member in members {
                if !DonutProfile.knownFormatIDs.contains(member.formatID) {
                    errors.append("Group \(displayLabel) uses an unknown format \(member.formatID).")
                }
                if !DonutProfileSymbols.isAllowed(member.icon) {
                    errors.append("Format \(member.displayLabel) in group \(displayLabel) uses an icon that is not in the app icon set.")
                }
            }
        }
        return errors
    }
}

/// A named donut profile: which groups and formats appear, in which order,
/// with their labels and icons.
public struct DonutProfile: Codable, Equatable, Hashable, Identifiable, Sendable {
    public static let maxSlots = DonutBuilder.maxSlots
    public static let maxGroupMembers = DonutBuilder.maxGroupMembers
    /// Formats available in the current build's families.
    public static let knownFormatIDs: [String] = [
        "png", "jpeg", "heic", "webp", "tiff", "bmp", "pdf",
        "text", "markdown", "html",
        "docx", "odt", "rtf", "xlsx", "ods", "pptx", "odp", "csv", "json", "rst", "latex", "hwp", "hwpx",
        "yaml", "xml", "plist", "gpl", "ase", "act", "fasta", "fastq", "pdb", "fcpxml", "wav", "epub",
        "mp4", "mov", "mkv", "webm", "avi", "gif", "mp3", "m4a", "flac", "ogg", "aac", "aiff", "wma",
        "srt", "vtt", "ass",
        "zip", "7z", "tar", "iso", "gma", "svg", "eps", "ps", "pdfa",
        "ttf", "otf", "woff", "woff2", "obj", "stl", "ply", "usd", "gltf",
        "geojson", "kml", "gpx", "p7m", "word-backup", "live-photo", "texture", "animated-image", "cal", "fits", "dicom", "hls", "executable", "system"
    ]

    public static let builtinPhotoID = "builtin.photo"
    public static let builtinDocumentsID = "builtin.documents"
    public static let builtinMediaID = "builtin.media"
    public static let builtinEverythingID = "builtin.everything"
    public static let builtInIDs: [String] = [builtinPhotoID, builtinDocumentsID, builtinMediaID, builtinEverythingID]

    public var id: String
    public var name: String
    public var isEnabled: Bool
    public var slots: [DonutProfileSlot]

    public var isBuiltIn: Bool { Self.builtInIDs.contains(id) }

    public init(id: String, name: String, isEnabled: Bool = true, slots: [DonutProfileSlot]) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.slots = slots
    }

    /// All validation problems for the profile.
    public var validationErrors: [String] {
        var errors: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("The profile name cannot be empty.")
        }
        if slots.isEmpty {
            errors.append("A profile needs at least one slot.")
        }
        if slots.count > Self.maxSlots {
            errors.append("A profile can have at most \(Self.maxSlots) slots.")
        }
        var slotIDs: Set<String> = []
        var formatIDs: Set<String> = []
        for slot in slots {
            if !slotIDs.insert(slot.id).inserted {
                errors.append("Duplicate slot id \(slot.id).")
            }
            let formats: [String]
            if let formatID = slot.formatID {
                formats = [formatID]
            } else {
                formats = slot.members.map(\.formatID)
            }
            for formatID in formats {
                if !formatIDs.insert(formatID).inserted {
                    errors.append("Duplicate format slot \(formatID).")
                }
            }
            errors.append(contentsOf: slot.validationErrors)
        }
        return errors
    }

    public var isValid: Bool { validationErrors.isEmpty }

    public var allFormatIDs: [String] {
        slots.flatMap { slot -> [String] in
            if let formatID = slot.formatID { return [formatID] }
            return slot.members.map(\.formatID)
        }
    }

    public static let photo = DonutProfile(
        id: builtinPhotoID,
        name: "Photo",
        slots: [
            .group(
                id: "group.images",
                label: "Images",
                icon: "circle.fill",
                members: [
                    DonutProfileMember(formatID: "jpeg"),
                    DonutProfileMember(formatID: "heic"),
                    DonutProfileMember(formatID: "webp"),
                    DonutProfileMember(formatID: "tiff"),
                    DonutProfileMember(formatID: "bmp"),
                    DonutProfileMember(formatID: "png")
                ]
            ),
            .single(formatID: "pdf")
        ]
    )

    public static let documents = DonutProfile(
        id: builtinDocumentsID,
        name: "Documents",
        slots: [
            .single(formatID: "pdf"),
            .group(
                id: "group.text",
                label: "Text",
                icon: "list.bullet",
                members: [
                    DonutProfileMember(formatID: "markdown"),
                    DonutProfileMember(formatID: "text"),
                    DonutProfileMember(formatID: "html"),
                    DonutProfileMember(formatID: "rst"),
                    DonutProfileMember(formatID: "latex")
                ]
            ),
            .group(
                id: "group.office",
                label: "Office",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "docx"),
                    DonutProfileMember(formatID: "odt"),
                    DonutProfileMember(formatID: "rtf"),
                    DonutProfileMember(formatID: "pptx"),
                    DonutProfileMember(formatID: "odp")
                ]
            ),
            .group(
                id: "group.sheets",
                label: "Spreadsheets",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "xlsx"),
                    DonutProfileMember(formatID: "ods"),
                    DonutProfileMember(formatID: "csv"),
                    DonutProfileMember(formatID: "json")
                ]
            ),
            .group(
                id: "group.hangul",
                label: "Hangul",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "hwp"),
                    DonutProfileMember(formatID: "hwpx")
                ]
            ),
            .group(
                id: "group.data",
                label: "Data",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "yaml"),
                    DonutProfileMember(formatID: "xml"),
                    DonutProfileMember(formatID: "plist")
                ]
            ),
            .single(formatID: "epub"),
            .group(
                id: "group.subtitles",
                label: "Subtitles",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "srt"),
                    DonutProfileMember(formatID: "vtt"),
                    DonutProfileMember(formatID: "ass")
                ]
            )
        ]
    )

    public static let media = DonutProfile(
        id: builtinMediaID,
        name: "Media",
        slots: [
            .group(
                id: "group.images",
                label: "Images",
                icon: "clock",
                members: [
                    DonutProfileMember(formatID: "heic"),
                    DonutProfileMember(formatID: "webp"),
                    DonutProfileMember(formatID: "jpeg"),
                    DonutProfileMember(formatID: "tiff"),
                    DonutProfileMember(formatID: "bmp"),
                    DonutProfileMember(formatID: "png")
                ]
            ),
            .group(
                id: "group.video",
                label: "Video",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "mp4"),
                    DonutProfileMember(formatID: "mov"),
                    DonutProfileMember(formatID: "mkv"),
                    DonutProfileMember(formatID: "webm"),
                    DonutProfileMember(formatID: "avi"),
                    DonutProfileMember(formatID: "gif")
                ]
            ),
            .group(
                id: "group.audio",
                label: "Audio",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "mp3"),
                    DonutProfileMember(formatID: "m4a"),
                    DonutProfileMember(formatID: "wav"),
                    DonutProfileMember(formatID: "flac"),
                    DonutProfileMember(formatID: "ogg"),
                    DonutProfileMember(formatID: "aac")
                ]
            ),
            .group(
                id: "group.archives",
                label: "Archives",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "zip"),
                    DonutProfileMember(formatID: "7z"),
                    DonutProfileMember(formatID: "tar"),
                    DonutProfileMember(formatID: "iso"),
                    DonutProfileMember(formatID: "gma")
                ]
            ),
            .group(
                id: "group.fonts",
                label: "Fonts",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "ttf"),
                    DonutProfileMember(formatID: "otf"),
                    DonutProfileMember(formatID: "woff"),
                    DonutProfileMember(formatID: "woff2")
                ]
            ),
            .group(
                id: "group.models",
                label: "3D models",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "obj"),
                    DonutProfileMember(formatID: "stl"),
                    DonutProfileMember(formatID: "ply"),
                    DonutProfileMember(formatID: "usd"),
                    DonutProfileMember(formatID: "gltf")
                ]
            ),
            .group(
                id: "group.geo",
                label: "Geospatial",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "geojson"),
                    DonutProfileMember(formatID: "kml"),
                    DonutProfileMember(formatID: "gpx")
                ]
            )
        ]
    )

    public static let everything = DonutProfile(
        id: builtinEverythingID,
        name: "Everything",
        slots: [
            .group(
                id: "group.images",
                label: "Images",
                icon: "circle.fill",
                members: [
                    DonutProfileMember(formatID: "jpeg"),
                    DonutProfileMember(formatID: "heic"),
                    DonutProfileMember(formatID: "webp"),
                    DonutProfileMember(formatID: "tiff"),
                    DonutProfileMember(formatID: "bmp"),
                    DonutProfileMember(formatID: "png")
                ]
            ),
            .single(formatID: "pdf"),
            .group(
                id: "group.text",
                label: "Text",
                icon: "list.bullet",
                members: [
                    DonutProfileMember(formatID: "markdown"),
                    DonutProfileMember(formatID: "text"),
                    DonutProfileMember(formatID: "html"),
                    DonutProfileMember(formatID: "rst"),
                    DonutProfileMember(formatID: "latex")
                ]
            ),
            .group(
                id: "group.office",
                label: "Office",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "docx"),
                    DonutProfileMember(formatID: "odt"),
                    DonutProfileMember(formatID: "rtf"),
                    DonutProfileMember(formatID: "pptx"),
                    DonutProfileMember(formatID: "hwp"),
                    DonutProfileMember(formatID: "hwpx")
                ]
            ),
            .group(
                id: "group.sheets",
                label: "Spreadsheets",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "xlsx"),
                    DonutProfileMember(formatID: "ods"),
                    DonutProfileMember(formatID: "csv"),
                    DonutProfileMember(formatID: "json")
                ]
            ),
            .group(
                id: "group.data",
                label: "Data and books",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "yaml"),
                    DonutProfileMember(formatID: "fasta"),
                    DonutProfileMember(formatID: "epub"),
                    DonutProfileMember(formatID: "wav"),
                    DonutProfileMember(formatID: "woff"),
                    DonutProfileMember(formatID: "woff2")
                ]
            ),
            .group(
                id: "group.media",
                label: "Video and audio",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "mp4"),
                    DonutProfileMember(formatID: "mov"),
                    DonutProfileMember(formatID: "mkv"),
                    DonutProfileMember(formatID: "webm"),
                    DonutProfileMember(formatID: "mp3"),
                    DonutProfileMember(formatID: "m4a")
                ]
            ),
            .group(
                id: "group.subtitles",
                label: "Subtitles",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "srt"),
                    DonutProfileMember(formatID: "vtt"),
                    DonutProfileMember(formatID: "ass")
                ]
            ),
            .group(
                id: "group.archives",
                label: "Archives",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "zip"),
                    DonutProfileMember(formatID: "7z"),
                    DonutProfileMember(formatID: "tar"),
                    DonutProfileMember(formatID: "iso"),
                    DonutProfileMember(formatID: "gma")
                ]
            ),
            .group(
                id: "group.vector",
                label: "Vector and fonts",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "svg"),
                    DonutProfileMember(formatID: "eps"),
                    DonutProfileMember(formatID: "ps"),
                    DonutProfileMember(formatID: "pdfa"),
                    DonutProfileMember(formatID: "ttf"),
                    DonutProfileMember(formatID: "otf")
                ]
            ),
            .group(
                id: "group.models",
                label: "3D models",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "obj"),
                    DonutProfileMember(formatID: "stl"),
                    DonutProfileMember(formatID: "ply"),
                    DonutProfileMember(formatID: "usd"),
                    DonutProfileMember(formatID: "gltf")
                ]
            ),
            .group(
                id: "group.geo",
                label: "Geospatial",
                icon: "folder",
                members: [
                    DonutProfileMember(formatID: "geojson"),
                    DonutProfileMember(formatID: "kml"),
                    DonutProfileMember(formatID: "gpx")
                ]
            )
        ]
    )

    /// Built-in profiles in the order shown by the editor.
    public static let builtIns: [DonutProfile] = [.photo, .documents, .media, .everything]
}

/// Expected validation and edit failures from profile editing.
public enum DonutProfileEditing {
    /// Adds a single format slot. Returns errors when the format is unknown,
    /// already present or the profile is already at the slot limit.
    @discardableResult
    public static func addFormat(_ formatID: String, to profile: inout DonutProfile) -> [String] {
        guard DonutProfile.knownFormatIDs.contains(formatID) else {
            return ["Unknown format \(formatID)."]
        }
        if profile.allFormatIDs.contains(formatID) {
            return ["Format \(ConversionSupport.shortLabel(forFormatID: formatID)) is already in this profile."]
        }
        if profile.slots.count >= DonutProfile.maxSlots {
            return ["A profile can have at most \(DonutProfile.maxSlots) slots."]
        }
        profile.slots.append(.single(formatID: formatID))
        return []
    }

    /// Adds a format to an existing group.
    @discardableResult
    public static func addMember(_ formatID: String, toGroupWithID slotID: String, in profile: inout DonutProfile) -> [String] {
        guard let index = profile.slots.firstIndex(where: { $0.id == slotID && $0.isGroup }) else {
            return ["Group not found."]
        }
        guard DonutProfile.knownFormatIDs.contains(formatID) else {
            return ["Unknown format \(formatID)."]
        }
        if profile.allFormatIDs.contains(formatID) {
            return ["Format \(ConversionSupport.shortLabel(forFormatID: formatID)) is already in this profile."]
        }
        if profile.slots[index].members.count >= DonutProfile.maxGroupMembers {
            return ["A group can have at most \(DonutProfile.maxGroupMembers) formats."]
        }
        profile.slots[index].members.append(DonutProfileMember(formatID: formatID))
        return []
    }

    /// Adds an empty group. The editor shows the validation error until a
    /// format is added.
    @discardableResult
    public static func addGroup(to profile: inout DonutProfile) -> [String] {
        if profile.slots.count >= DonutProfile.maxSlots {
            return ["A profile can have at most \(DonutProfile.maxSlots) slots."]
        }
        var index = 1
        var id = "group.custom.\(index)"
        while profile.slots.contains(where: { $0.id == id }) {
            index += 1
            id = "group.custom.\(index)"
        }
        profile.slots.append(.group(id: id, label: "New Group", icon: "folder", members: []))
        return []
    }

    @discardableResult
    public static func removeSlot(id: String, from profile: inout DonutProfile) -> [String] {
        guard let index = profile.slots.firstIndex(where: { $0.id == id }) else {
            return ["Slot not found."]
        }
        profile.slots.remove(at: index)
        return []
    }

    @discardableResult
    public static func removeMember(formatID: String, fromGroupWithID slotID: String, in profile: inout DonutProfile) -> [String] {
        guard let index = profile.slots.firstIndex(where: { $0.id == slotID && $0.isGroup }) else {
            return ["Group not found."]
        }
        guard let memberIndex = profile.slots[index].members.firstIndex(where: { $0.formatID == formatID }) else {
            return ["Format not found in group."]
        }
        profile.slots[index].members.remove(at: memberIndex)
        return []
    }

    /// Moves a top-level slot to a new index.
    @discardableResult
    public static func moveSlot(id: String, toIndex target: Int, in profile: inout DonutProfile) -> [String] {
        guard let index = profile.slots.firstIndex(where: { $0.id == id }) else {
            return ["Slot not found."]
        }
        guard target >= 0, target < profile.slots.count else {
            return ["Slot position is out of range."]
        }
        let slot = profile.slots.remove(at: index)
        profile.slots.insert(slot, at: target)
        return []
    }

    /// Moves a group member to a new index.
    @discardableResult
    public static func moveMember(formatID: String, inGroupWithID slotID: String, toIndex target: Int, in profile: inout DonutProfile) -> [String] {
        guard let index = profile.slots.firstIndex(where: { $0.id == slotID && $0.isGroup }) else {
            return ["Group not found."]
        }
        guard let memberIndex = profile.slots[index].members.firstIndex(where: { $0.formatID == formatID }) else {
            return ["Format not found in group."]
        }
        guard target >= 0, target < profile.slots[index].members.count else {
            return ["Group member position is out of range."]
        }
        let member = profile.slots[index].members.remove(at: memberIndex)
        profile.slots[index].members.insert(member, at: target)
        return []
    }
}

/// Persists custom and built-in donut profiles plus the active profile id.
public final class DonutProfileStore {
    public static let defaultsKey = "aster.conversion.donutProfiles"
    public static let activeKey = "aster.conversion.donutProfileActive"

    private let defaults: UserDefaults
    private var storage: [DonutProfile]
    private var activeID: String

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.storage = Self.loadProfiles(defaults: defaults)
        self.activeID = defaults.string(forKey: Self.activeKey) ?? DonutProfile.builtinEverythingID
    }

    private static func loadProfiles(defaults: UserDefaults) -> [DonutProfile] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([DonutProfile].self, from: data),
              !decoded.isEmpty else {
            return DonutProfile.builtIns
        }
        // Keep every built-in profile present even when an older file or a
        // custom set lacked it.
        var profiles = decoded
        for builtIn in DonutProfile.builtIns where !profiles.contains(where: { $0.id == builtIn.id }) {
            profiles.append(builtIn)
        }
        return profiles
    }

    private func save() {
        if let data = try? JSONEncoder().encode(storage) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        defaults.set(activeID, forKey: Self.activeKey)
    }

    public func reload() {
        storage = Self.loadProfiles(defaults: defaults)
        activeID = defaults.string(forKey: Self.activeKey) ?? DonutProfile.builtinEverythingID
    }

    public var profiles: [DonutProfile] { storage }
    public var activeProfileID: String { activeID }

    public func profile(id: String) -> DonutProfile? {
        storage.first { $0.id == id }
    }

    /// Adds a custom profile after validation. Built-in ids cannot be added.
    @discardableResult
    public func add(_ profile: DonutProfile) -> [String] {
        if profile.isBuiltIn {
            return ["Use Edit to change a built-in profile."]
        }
        if storage.contains(where: { $0.id == profile.id }) {
            return ["A profile with this id already exists."]
        }
        let errors = profile.validationErrors
        guard errors.isEmpty else { return errors }
        storage.append(profile)
        save()
        return []
    }

    /// Replaces the profile with the same id, or adds it when new.
    @discardableResult
    public func save(_ profile: DonutProfile) -> [String] {
        let errors = profile.validationErrors
        guard errors.isEmpty else { return errors }
        if let index = storage.firstIndex(where: { $0.id == profile.id }) {
            storage[index] = profile
        } else {
            storage.append(profile)
        }
        save()
        return []
    }

    /// Deletes a custom profile. Built-in profiles cannot be removed.
    @discardableResult
    public func remove(id: String) -> [String] {
        guard let profile = profile(id: id) else { return ["Profile not found."] }
        if profile.isBuiltIn {
            return ["Built-in profiles cannot be removed."]
        }
        storage.removeAll { $0.id == id }
        if activeID == id {
            activeID = fallbackActiveID(customProfilesEnabled: true)
        }
        save()
        return []
    }

    /// Switches a profile on or off. Switching the active profile off selects
    /// the next enabled profile, or falls back to the default donut.
    @discardableResult
    public func setEnabled(_ isEnabled: Bool, forProfileID id: String) -> [String] {
        guard let index = storage.firstIndex(where: { $0.id == id }) else {
            return ["Profile not found."]
        }
        storage[index].isEnabled = isEnabled
        if activeID == id && !isEnabled {
            activeID = fallbackActiveID(customProfilesEnabled: true)
        }
        save()
        return []
    }

    /// Sets the active profile. A disabled profile cannot become active.
    @discardableResult
    public func setActive(_ id: String) -> [String] {
        guard let profile = profile(id: id) else { return ["Profile not found."] }
        guard profile.isEnabled else { return ["Turn the profile on before you use it."] }
        let errors = profile.validationErrors
        guard errors.isEmpty else { return errors }
        activeID = id
        save()
        return []
    }

    /// Restores the built-in profiles and removes custom profiles.
    public func resetToDefaults() {
        storage = DonutProfile.builtIns
        activeID = DonutProfile.builtinEverythingID
        save()
    }

    /// Restores built-in edits while keeping custom profiles.
    public func resetBuiltIns() {
        let custom = storage.filter { !$0.isBuiltIn }
        storage = DonutProfile.builtIns + custom
        if !storage.contains(where: { $0.id == activeID && $0.isEnabled && $0.isValid }) {
            activeID = DonutProfile.builtinEverythingID
        }
        save()
    }

    /// Profiles shown by the editor. With custom profiles off, built-in
    /// definitions are shown read-only and custom profiles stay on disk.
    public func effectiveProfiles(customProfilesEnabled: Bool) -> [DonutProfile] {
        customProfilesEnabled ? storage : DonutProfile.builtIns
    }

    public func effectiveActiveProfileID(customProfilesEnabled: Bool) -> String {
        customProfilesEnabled ? activeID : DonutProfile.builtinEverythingID
    }

    /// The active profile, or nil when every profile is off or invalid. Nil
    /// lets the donut use its default builder.
    public func activeProfile(customProfilesEnabled: Bool) -> DonutProfile? {
        if !customProfilesEnabled {
            return DonutProfile.everything
        }
        let usable = storage.filter { $0.isEnabled && $0.isValid }
        guard !usable.isEmpty else { return nil }
        if let active = usable.first(where: { $0.id == activeID }) {
            return active
        }
        if let everything = usable.first(where: { $0.id == DonutProfile.builtinEverythingID }) {
            return everything
        }
        return usable.first
    }

    private func fallbackActiveID(customProfilesEnabled: Bool) -> String {
        guard customProfilesEnabled else { return DonutProfile.builtinEverythingID }
        let usable = storage.filter { $0.isEnabled && $0.isValid }
        if let everything = usable.first(where: { $0.id == DonutProfile.builtinEverythingID }) {
            return everything.id
        }
        return usable.first?.id ?? DonutProfile.builtinEverythingID
    }
}

/// Dark and light handling for the donut. System follows the Mac appearance.
public enum DonutThemeMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Look controls for the donut. Every value is clamped to a safe range.
public struct DonutLookSettings: Codable, Equatable, Sendable {
    public static let ringThicknessRange = 40.0...110.0
    public static let slotGapRange = 0.0...6.0
    public static let labelSizeRange = 9.0...18.0
    public static let centreSizeRange = 10.0...22.0

    public var ringThickness: Double
    public var slotGap: Double
    public var labelSize: Double
    public var centreSize: Double
    public var showsLabels: Bool
    public var theme: DonutThemeMode

    public static let defaultValue = DonutLookSettings(
        ringThickness: 87,
        slotGap: 1.5,
        labelSize: 12,
        centreSize: 15,
        showsLabels: true,
        theme: .system
    )

    public init(
        ringThickness: Double = 87,
        slotGap: Double = 1.5,
        labelSize: Double = 12,
        centreSize: Double = 15,
        showsLabels: Bool = true,
        theme: DonutThemeMode = .system
    ) {
        self.ringThickness = ringThickness
        self.slotGap = slotGap
        self.labelSize = labelSize
        self.centreSize = centreSize
        self.showsLabels = showsLabels
        self.theme = theme
    }

    /// Returns a copy with every number clamped to its safe range. A missing
    /// or non-finite value falls back to the default.
    public func clamped() -> DonutLookSettings {
        func safe(_ value: Double, range: ClosedRange<Double>, fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        return DonutLookSettings(
            ringThickness: safe(ringThickness, range: Self.ringThicknessRange, fallback: Self.defaultValue.ringThickness),
            slotGap: safe(slotGap, range: Self.slotGapRange, fallback: Self.defaultValue.slotGap),
            labelSize: safe(labelSize, range: Self.labelSizeRange, fallback: Self.defaultValue.labelSize),
            centreSize: safe(centreSize, range: Self.centreSizeRange, fallback: Self.defaultValue.centreSize),
            showsLabels: showsLabels,
            theme: theme
        )
    }

    public var isClamped: Bool { self == clamped() }

    /// Geometry for the look. The outer radius stays at 150 pt; ring thickness
    /// sets the inner radius and the hole ratio.
    public func geometry(outerRadius: Double = 150, maxSlices: Int = DonutBuilder.maxSlots, maxGroupMembers: Int = DonutBuilder.maxGroupMembers) -> DonutGeometry {
        let look = clamped()
        let inner = max(10, outerRadius - look.ringThickness)
        return DonutGeometry(
            outerRadius: outerRadius,
            holeRatio: inner / outerRadius,
            maxSlices: maxSlices,
            subRingDepth: 46,
            subRingGap: 6,
            strokePadding: 4,
            maxGroupMembers: maxGroupMembers,
            groupSpread: 1.0
        )
    }
}

/// Persists donut look controls in UserDefaults.
public final class DonutLookStore {
    public static let defaultsKey = "aster.conversion.donutLook"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Current look, clamped on read.
    public var look: DonutLookSettings {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(DonutLookSettings.self, from: data) else {
            return .defaultValue
        }
        return decoded.clamped()
    }

    /// Saves a clamped look and returns the value that was stored.
    @discardableResult
    public func save(_ look: DonutLookSettings) -> DonutLookSettings {
        let clamped = look.clamped()
        if let data = try? JSONEncoder().encode(clamped) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
        return clamped
    }

    public func resetToDefaults() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    public func effectiveLook(appearanceEnabled: Bool) -> DonutLookSettings {
        appearanceEnabled ? look.clamped() : .defaultValue
    }
}
