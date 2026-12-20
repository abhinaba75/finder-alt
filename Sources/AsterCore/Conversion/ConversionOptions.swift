import Foundation

/// Modifier keys for conversion shortcuts without AppKit types.
public struct ConversionModifierSet: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let option = ConversionModifierSet(rawValue: 1 << 0)
    public static let control = ConversionModifierSet(rawValue: 1 << 1)
    public static let shift = ConversionModifierSet(rawValue: 1 << 2)
    public static let command = ConversionModifierSet(rawValue: 1 << 3)

    public static let all: ConversionModifierSet = [.option, .control, .shift, .command]

    /// Symbols in the usual macOS menu order: ⌃ ⌥ ⇧ ⌘.
    public var symbols: String {
        var text = ""
        if contains(.control) { text += "⌃" }
        if contains(.option) { text += "⌥" }
        if contains(.shift) { text += "⇧" }
        if contains(.command) { text += "⌘" }
        return text
    }
}

/// A key chord for Convert Selection.
public struct ConversionShortcut: Equatable, Codable, Hashable, Sendable {
    public var keyCode: Int
    public var modifiers: ConversionModifierSet
    /// Character used as the menu key equivalent. " " is the space bar.
    public var keyEquivalent: String

    public init(keyCode: Int, modifiers: ConversionModifierSet, keyEquivalent: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyEquivalent = keyEquivalent
    }

    public static let spaceKeyCode = 49
    public static let controlOptionSpace = ConversionShortcut(
        keyCode: spaceKeyCode,
        modifiers: [.control, .option],
        keyEquivalent: " "
    )

    public var isValid: Bool {
        !keyEquivalent.isEmpty && !modifiers.isEmpty
    }

    /// Human-readable chord, such as ⌃⌥Space.
    public var displayString: String {
        let key: String
        if keyEquivalent == " " {
            key = "Space"
        } else if keyEquivalent.count == 1, let scalar = keyEquivalent.uppercased().unicodeScalars.first {
            key = String(Character(scalar))
        } else {
            key = keyEquivalent
        }
        return modifiers.symbols + key
    }
}

/// Checks a recorded shortcut against the menu shortcuts Aster already uses.
public enum ConversionShortcutValidator {
    public struct ReservedShortcut: Equatable, Sendable {
        public let key: String
        public let modifiers: ConversionModifierSet
        public let title: String

        public init(key: String, modifiers: ConversionModifierSet, title: String) {
            self.key = key
            self.modifiers = modifiers
            self.title = title
        }
    }

    /// Shortcuts from Aster's menu bar. A recording that matches one is refused.
    public static let reserved: [ReservedShortcut] = [
        ReservedShortcut(key: "n", modifiers: [.command], title: "New Window"),
        ReservedShortcut(key: "t", modifiers: [.command], title: "New Tab"),
        ReservedShortcut(key: "n", modifiers: [.command, .shift], title: "New Folder"),
        ReservedShortcut(key: "o", modifiers: [.command], title: "Open"),
        ReservedShortcut(key: "y", modifiers: [.command], title: "Quick Look"),
        ReservedShortcut(key: "e", modifiers: [.command], title: "Eject"),
        ReservedShortcut(key: "d", modifiers: [.command], title: "Duplicate"),
        ReservedShortcut(key: "w", modifiers: [.command], title: "Close Window"),
        ReservedShortcut(key: "z", modifiers: [.command], title: "Undo"),
        ReservedShortcut(key: "x", modifiers: [.command], title: "Cut"),
        ReservedShortcut(key: "c", modifiers: [.command], title: "Copy"),
        ReservedShortcut(key: "v", modifiers: [.command], title: "Paste"),
        ReservedShortcut(key: "a", modifiers: [.command], title: "Select All"),
        ReservedShortcut(key: "f", modifiers: [.command], title: "Find"),
        ReservedShortcut(key: "i", modifiers: [.command], title: "Get Info"),
        ReservedShortcut(key: "q", modifiers: [.command], title: "Quit Aster"),
        ReservedShortcut(key: ",", modifiers: [.command], title: "Settings"),
        ReservedShortcut(key: "h", modifiers: [.command], title: "Hide Aster"),
        ReservedShortcut(key: "s", modifiers: [.command, .option], title: "Show Sidebar"),
        ReservedShortcut(key: "p", modifiers: [.command, .option], title: "Show Preview Pane"),
        ReservedShortcut(key: "[", modifiers: [.command], title: "Back"),
        ReservedShortcut(key: "]", modifiers: [.command], title: "Forward"),
        ReservedShortcut(key: "g", modifiers: [.command, .shift], title: "Go to Folder"),
        ReservedShortcut(key: "l", modifiers: [.command], title: "Edit Path"),
        ReservedShortcut(key: "1", modifiers: [.command], title: "View as Icons"),
        ReservedShortcut(key: "2", modifiers: [.command], title: "View as List"),
        ReservedShortcut(key: "3", modifiers: [.command], title: "View as Columns"),
        ReservedShortcut(key: "4", modifiers: [.command], title: "View as Gallery"),
        ReservedShortcut(key: "m", modifiers: [.command], title: "Minimize")
    ]

    /// Returns nil when the shortcut is usable, or the reason it is refused.
    public static func validate(_ shortcut: ConversionShortcut) -> String? {
        guard shortcut.isValid else {
            return "Press a key with Control, Option, Command or Shift."
        }
        guard shortcut.keyEquivalent.count <= 1 else {
            return "Use one key with Control, Option, Command or Shift."
        }
        let modifiers = shortcut.modifiers.intersection(.all)
        guard !modifiers.isEmpty else {
            return "Add Control, Option, Command or Shift to the shortcut."
        }
        // A bare letter, number or Space without a strong modifier would take
        // over typing in the file views.
        let strong: ConversionModifierSet = [.control, .option, .command]
        if modifiers.intersection(strong).isEmpty {
            return "Add Control, Option or Command to the shortcut."
        }
        let key = shortcut.keyEquivalent.lowercased()
        for reserved in reserved where reserved.key == key && reserved.modifiers == modifiers {
            return "This shortcut is used by “\(reserved.title)”."
        }
        return nil
    }
}

/// Non-toggle conversion options stored beside the switches in UserDefaults:
/// the drag gesture modifier, the recorded Convert Selection shortcut and the
/// first-use onboarding flag.
public final class ConversionPreferences {
    public enum Keys {
        public static let prefix = "aster.conversion.option."
        public static let gestureModifier = prefix + "gestureModifier"
        public static let shortcut = prefix + "shortcut"
        public static let onboardingSeen = prefix + "onboardingSeen"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var gestureModifier: ConversionGestureModifier {
        get {
            guard let raw = defaults.string(forKey: Keys.gestureModifier),
                  let modifier = ConversionGestureModifier(rawValue: raw) else {
                return .option
            }
            return modifier
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.gestureModifier)
        }
    }

    /// The shortcut the user recorded, or nil when the default is used.
    public var recordedShortcut: ConversionShortcut? {
        get {
            guard let data = defaults.data(forKey: Keys.shortcut),
                  let shortcut = try? JSONDecoder().decode(ConversionShortcut.self, from: data) else {
                return nil
            }
            return shortcut
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.shortcut)
            } else {
                defaults.removeObject(forKey: Keys.shortcut)
            }
        }
    }

    /// The active shortcut: the recorded one, or Control + gesture modifier +
    /// Space so the shortcut follows the modifier picker until one is recorded.
    public var resolvedShortcut: ConversionShortcut {
        if let recorded = recordedShortcut { return recorded }
        return ConversionShortcut(
            keyCode: ConversionShortcut.spaceKeyCode,
            modifiers: [.control, gestureModifier.modifierSet],
            keyEquivalent: " "
        )
    }

    @discardableResult
    public func setShortcut(_ shortcut: ConversionShortcut) -> String? {
        if let conflict = ConversionShortcutValidator.validate(shortcut) {
            return conflict
        }
        recordedShortcut = shortcut
        return nil
    }

    public func clearShortcut() {
        recordedShortcut = nil
    }

    public var onboardingSeen: Bool {
        get { defaults.bool(forKey: Keys.onboardingSeen) }
        set { defaults.set(newValue, forKey: Keys.onboardingSeen) }
    }

    /// Restores the gesture modifier, the shortcut and the onboarding flag.
    public func resetToDefaults() {
        defaults.removeObject(forKey: Keys.gestureModifier)
        defaults.removeObject(forKey: Keys.shortcut)
        defaults.removeObject(forKey: Keys.onboardingSeen)
    }
}
