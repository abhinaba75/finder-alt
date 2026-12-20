import Foundation

/// Languages for the donut and Conversions windows. The Aster shell stays
/// in English.
public enum ConversionLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case en = "en"
    case ar = "ar"
    case bn = "bn"
    case zh_Hans = "zh-Hans"
    case zh_Hant = "zh-Hant"
    case cs = "cs"
    case da = "da"
    case nl = "nl"
    case fi = "fi"
    case fr = "fr"
    case de = "de"
    case el = "el"
    case he = "he"
    case hi = "hi"
    case hu = "hu"
    case id = "id"
    case it = "it"
    case ja = "ja"
    case ko = "ko"
    case fa = "fa"
    case pl = "pl"
    case pt = "pt"
    case ru = "ru"
    case es = "es"

    public var id: String { rawValue }

    public var localeCode: String { rawValue }

    public var title: String {
        switch self {
        case .en: return "English"
        case .ar: return "العربية"
        case .bn: return "বাংলা"
        case .zh_Hans: return "简体中文"
        case .zh_Hant: return "繁體中文"
        case .cs: return "Čeština"
        case .da: return "Dansk"
        case .nl: return "Nederlands"
        case .fi: return "Suomi"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .el: return "Ελληνικά"
        case .he: return "עברית"
        case .hi: return "हिन्दी"
        case .hu: return "Magyar"
        case .id: return "Bahasa Indonesia"
        case .it: return "Italiano"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fa: return "فارسی"
        case .pl: return "Polski"
        case .pt: return "Português"
        case .ru: return "Русский"
        case .es: return "Español"
        }
    }

    /// Right-to-left conversion layouts: Arabic, Hebrew and Persian.
    public var isRightToLeft: Bool {
        switch self {
        case .ar, .he, .fa: return true
        default: return false
        }
    }
}

/// Text direction for conversion UI layout checks.
public enum ConversionTextDirection: String, Equatable, Sendable {
    case leftToRight
    case rightToLeft
}

/// Strings shown by the donut and Conversions windows. Keys match the
/// entries in `Localizable.xcstrings`.
public enum ConversionString: String, CaseIterable, Sendable {
    case convert = "convert"
    case dragToFormat = "dragToFormat"
    case convertTo = "convertTo"
    case conversionFormats = "conversionFormats"
    case reveal = "reveal"
    case noFormats = "noFormats"
    case converting = "converting"
    case conversionFinished = "conversionFinished"
    case conversionFailed = "conversionFailed"
    case conversionCancelled = "conversionCancelled"
    case cancelled = "cancelled"
    case filesReady = "filesReady"
    case doneOf = "doneOf"
    case done = "done"
    case conversionProgress = "conversionProgress"
    case convertingTo = "convertingTo"
    case noActiveConversions = "noActiveConversions"
    case activeCount = "activeCount"
    case actions = "actions"
    case cancelAll = "cancelAll"
    case clearFinished = "clearFinished"
    case revealLastOutput = "revealLastOutput"
    case openLastOutput = "openLastOutput"
    case history = "history"
    case clearHistory = "clearHistory"
    case historyEmpty = "historyEmpty"
    case waiting = "waiting"
    case cancelling = "cancelling"
    case doneStatus = "doneStatus"
    case failedStatus = "failedStatus"
    case revealInFinder = "revealInFinder"
    case open = "open"
    case cancel = "cancel"
    case mergeOrder = "mergeOrder"
    case selectFilesToConvert = "selectFilesToConvert"
    case noSupportedConversions = "noSupportedConversions"
    case convertToEllipsis = "convertToEllipsis"
    case conversionsWindow = "conversionsWindow"
    case conversionActions = "conversionActions"
    case noConversionsYet = "noConversionsYet"
    case emptyConversionsHint = "emptyConversionsHint"
    case a11yHub = "a11yHub"
    case a11yOutside = "a11yOutside"
    case a11yGroup = "a11yGroup"
    case a11ySub = "a11ySub"

    /// English fallback value, also used when a translation is missing.
    public var englishValue: String {
        switch self {
        case .convert: return "Convert"
        case .dragToFormat: return "Drag to a format"
        case .convertTo: return "Convert to"
        case .conversionFormats: return "Conversion formats"
        case .reveal: return "Reveal"
        case .noFormats: return "No formats"
        case .converting: return "Converting"
        case .conversionFinished: return "Conversion finished"
        case .conversionFailed: return "Conversion failed"
        case .conversionCancelled: return "Conversion cancelled"
        case .cancelled: return "Cancelled"
        case .filesReady: return "files ready"
        case .doneOf: return "of"
        case .done: return "done"
        case .conversionProgress: return "Conversion progress"
        case .convertingTo: return "Converting to"
        case .noActiveConversions: return "No active conversions"
        case .activeCount: return "active"
        case .actions: return "Actions"
        case .cancelAll: return "Cancel All"
        case .clearFinished: return "Clear Finished"
        case .revealLastOutput: return "Reveal Last Output"
        case .openLastOutput: return "Open Last Output"
        case .history: return "History"
        case .clearHistory: return "Clear History"
        case .historyEmpty: return "Finished conversions appear here for quick reference."
        case .waiting: return "Waiting"
        case .cancelling: return "Cancelling…"
        case .doneStatus: return "Done"
        case .failedStatus: return "Failed"
        case .revealInFinder: return "Reveal in Finder"
        case .open: return "Open"
        case .cancel: return "Cancel"
        case .mergeOrder: return "Merge order"
        case .selectFilesToConvert: return "Select Files to Convert"
        case .noSupportedConversions: return "No Supported Conversions"
        case .convertToEllipsis: return "Convert to…"
        case .conversionsWindow: return "Conversions"
        case .conversionActions: return "Conversion actions"
        case .noConversionsYet: return "No Conversions Yet"
        case .emptyConversionsHint: return "Right-click a file and choose Convert to… to change its format. Progress and results appear here."
        case .a11yHub: return "Conversion hub. Move onto a format to choose."
        case .a11yOutside: return "Outside formats. Release to cancel."
        case .a11yGroup: return "{title} group, {count} formats. Pause to open."
        case .a11ySub: return "{title}, {group} group"
        }
    }
}

/// The catalog file name and language metadata.
public enum ConversionLocalizationCatalog {
    public static let resourceName = "Localizable"
    public static let resourceExtension = "xcstrings"
    public static let languageCodes: [String] = [
        "en",
        "ar",
        "bn",
        "zh-Hans",
        "zh-Hant",
        "cs",
        "da",
        "nl",
        "fi",
        "fr",
        "de",
        "el",
        "he",
        "hi",
        "hu",
        "id",
        "it",
        "ja",
        "ko",
        "fa",
        "pl",
        "pt",
        "ru",
        "es"
    ]
    public static let rightToLeftCodes: Set<String> = ["ar", "he", "fa"]
}

/// Provides localized conversion strings from the String Catalog table.
public enum ConversionLocalization {
    private static let embeddedTranslations: [String: [String: String]] = [
        "convert": [
            "en": "Convert",
            "ar": "تحويل",
            "zh-Hans": "转换",
            "fr": "Convertir",
            "de": "Konvertieren",
            "he": "המר",
            "ja": "変換",
            "fa": "تبدیل",
            "es": "Convertir",
        ],
        "dragToFormat": [
            "en": "Drag to a format",
            "ar": "اسحب إلى صيغة",
            "zh-Hans": "拖到某个格式",
            "fr": "Glissez vers un format",
            "de": "Zu einem Format ziehen",
            "he": "גרור לפורמט",
            "ja": "形式へドラッグ",
            "fa": "به یک قالب بکشید",
            "es": "Arrastra a un formato",
        ],
        "convertTo": [
            "en": "Convert to",
            "ar": "تحويل إلى",
            "zh-Hans": "转换为",
            "fr": "Convertir en",
            "de": "Konvertieren in",
            "he": "המר ל",
            "ja": "変換先",
            "fa": "تبدیل به",
            "es": "Convertir a",
        ],
        "conversionFormats": [
            "en": "Conversion formats",
            "ar": "صيغ التحويل",
            "zh-Hans": "转换格式",
            "fr": "Formats de conversion",
            "de": "Konvertierungsformate",
            "he": "פורמטי המרה",
            "ja": "変換形式",
            "fa": "قالب‌های تبدیل",
            "es": "Formatos de conversión",
        ],
        "reveal": [
            "en": "Reveal",
            "ar": "إظهار",
            "zh-Hans": "显示",
            "fr": "Afficher",
            "de": "Anzeigen",
            "he": "הצג",
            "ja": "表示",
            "fa": "نمایش",
            "es": "Mostrar",
        ],
        "noFormats": [
            "en": "No formats",
            "ar": "لا توجد صيغ",
            "zh-Hans": "没有格式",
            "fr": "Aucun format",
            "de": "Keine Formate",
            "he": "אין פורמטים",
            "ja": "形式がありません",
            "fa": "هیچ قالبی نیست",
            "es": "Sin formatos",
        ],
        "converting": [
            "en": "Converting",
            "ar": "جارٍ التحويل",
            "zh-Hans": "正在转换",
            "fr": "Conversion en cours",
            "de": "Wird konvertiert",
            "he": "ממיר",
            "ja": "変換中",
            "fa": "در حال تبدیل",
            "es": "Convirtiendo",
        ],
        "conversionFinished": [
            "en": "Conversion finished",
            "ar": "اكتمل التحويل",
            "zh-Hans": "转换完成",
            "fr": "Conversion terminée",
            "de": "Konvertierung beendet",
            "he": "ההמרה הסתיימה",
            "ja": "変換完了",
            "es": "Conversión terminada",
        ],
        "conversionFailed": [
            "en": "Conversion failed",
            "ar": "فشل التحويل",
            "zh-Hans": "转换失败",
            "fr": "Échec de la conversion",
            "de": "Konvertierung fehlgeschlagen",
            "he": "ההמרה נכשלה",
            "ja": "変換に失敗しました",
            "fa": "تبدیل ناموفق بود",
            "es": "Error al convertir",
        ],
        "conversionCancelled": [
            "en": "Conversion cancelled",
            "ar": "أُلغي التحويل",
            "zh-Hans": "转换已取消",
            "fr": "Conversion annulée",
            "de": "Konvertierung abgebrochen",
            "he": "ההמרה בוטלה",
            "ja": "変換をキャンセルしました",
            "es": "Conversión cancelada",
        ],
        "cancelled": [
            "en": "Cancelled",
            "ar": "أُلغي",
            "zh-Hans": "已取消",
            "fr": "Annulé",
            "de": "Abgebrochen",
            "he": "בוטל",
            "ja": "キャンセル済み",
            "fa": "لغو شد",
            "es": "Cancelado",
        ],
        "filesReady": [
            "en": "files ready",
            "ar": "ملفات جاهزة",
            "zh-Hans": "个文件已就绪",
            "fr": "fichiers prêts",
            "de": "Dateien bereit",
            "he": "קבצים מוכנים",
            "ja": "ファイル完了",
            "es": "archivos listos",
        ],
        "doneOf": [
            "en": "of",
            "ar": "من",
            "zh-Hans": "/",
            "fr": "sur",
            "de": "von",
            "he": "מתוך",
            "ja": "/",
            "es": "de",
        ],
        "done": [
            "en": "done",
            "ar": "تم",
            "zh-Hans": "完成",
            "fr": "terminés",
            "de": "fertig",
            "he": "בוצע",
            "ja": "完了",
            "es": "hechos",
        ],
        "conversionProgress": [
            "en": "Conversion progress",
            "ar": "تقدم التحويل",
            "zh-Hans": "转换进度",
            "fr": "Progression de la conversion",
            "de": "Konvertierungsfortschritt",
            "he": "התקדמות ההמרה",
            "ja": "変換の進行状況",
            "es": "Progreso de conversión",
        ],
        "convertingTo": [
            "en": "Converting to",
            "ar": "التحويل إلى",
            "zh-Hans": "正在转换为",
            "fr": "Conversion en",
            "de": "Konvertieren in",
            "he": "ממיר ל",
            "ja": "変換先",
            "es": "Convirtiendo a",
        ],
        "noActiveConversions": [
            "en": "No active conversions",
            "ar": "لا توجد تحويلات نشطة",
            "zh-Hans": "没有进行中的转换",
            "fr": "Aucune conversion active",
            "de": "Keine aktiven Konvertierungen",
            "he": "אין המרות פעילות",
            "ja": "実行中の変換はありません",
            "es": "No hay conversiones activas",
        ],
        "activeCount": [
            "en": "active",
            "ar": "نشط",
            "zh-Hans": "进行中",
            "fr": "actives",
            "de": "aktiv",
            "he": "פעילות",
            "ja": "実行中",
            "es": "activas",
        ],
        "actions": [
            "en": "Actions",
            "ar": "إجراءات",
            "zh-Hans": "操作",
            "de": "Aktionen",
            "he": "פעולות",
            "ja": "操作",
            "fa": "اقدامات",
            "es": "Acciones",
        ],
        "cancelAll": [
            "en": "Cancel All",
            "ar": "إلغاء الكل",
            "zh-Hans": "全部取消",
            "fr": "Tout annuler",
            "de": "Alle abbrechen",
            "he": "בטל הכל",
            "ja": "すべてキャンセル",
            "es": "Cancelar todo",
        ],
        "clearFinished": [
            "en": "Clear Finished",
            "ar": "مسح المنتهية",
            "zh-Hans": "清除已完成",
            "fr": "Effacer les terminées",
            "de": "Abgeschlossene löschen",
            "he": "נקה שהושלמו",
            "ja": "完了をクリア",
            "es": "Borrar terminadas",
        ],
        "revealLastOutput": [
            "en": "Reveal Last Output",
            "ar": "إظهار آخر ناتج",
            "fr": "Afficher le dernier résultat",
            "de": "Letzte Ausgabe anzeigen",
            "es": "Mostrar último resultado",
        ],
        "openLastOutput": [
            "en": "Open Last Output",
            "ar": "فتح آخر ناتج",
            "fr": "Ouvrir le dernier résultat",
            "de": "Letzte Ausgabe öffnen",
            "es": "Abrir último resultado",
        ],
        "history": [
            "en": "History",
            "ar": "السجل",
            "zh-Hans": "历史记录",
            "fr": "Historique",
            "de": "Verlauf",
            "he": "היסטוריה",
            "ja": "履歴",
            "fa": "تاریخچه",
            "es": "Historial",
        ],
        "clearHistory": [
            "en": "Clear History",
            "ar": "مسح السجل",
            "zh-Hans": "清除历史记录",
            "fr": "Effacer l’historique",
            "de": "Verlauf löschen",
            "he": "נקה היסטוריה",
            "ja": "履歴をクリア",
            "fa": "پاک کردن تاریخچه",
            "es": "Borrar historial",
        ],
        "historyEmpty": [
            "en": "Finished conversions appear here for quick reference.",
            "ar": "تظهر التحويلات المنتهية هنا للرجوع السريع.",
            "zh-Hans": "已完成的转换会显示在这里，便于快速查看。",
            "fr": "Les conversions terminées apparaissent ici pour référence rapide.",
            "de": "Abgeschlossene Konvertierungen erscheinen hier zur schnellen Übersicht.",
            "he": "המרות שהסתיימו מופיעות כאן לעיון מהיר.",
            "ja": "完了した変換がここに表示されます。",
            "es": "Las conversiones terminadas aparecen aquí para consultarlas rápido.",
        ],
        "waiting": [
            "en": "Waiting",
            "ar": "في الانتظار",
            "zh-Hans": "等待中",
            "fr": "En attente",
            "de": "Wartet",
            "he": "ממתין",
            "ja": "待機中",
            "fa": "در انتظار",
            "es": "En espera",
        ],
        "cancelling": [
            "en": "Cancelling…",
            "ar": "جارٍ الإلغاء…",
            "zh-Hans": "正在取消…",
            "fr": "Annulation…",
            "de": "Wird abgebrochen…",
            "he": "מבטל…",
            "ja": "キャンセル中…",
            "es": "Cancelando…",
        ],
        "doneStatus": [
            "en": "Done",
            "ar": "تم",
            "zh-Hans": "完成",
            "fr": "Terminé",
            "de": "Fertig",
            "he": "בוצע",
            "ja": "完了",
            "fa": "انجام شد",
            "es": "Hecho",
        ],
        "failedStatus": [
            "en": "Failed",
            "ar": "فشل",
            "zh-Hans": "失败",
            "fr": "Échec",
            "de": "Fehlgeschlagen",
            "he": "נכשל",
            "ja": "失敗",
            "fa": "ناموفق",
            "es": "Falló",
        ],
        "revealInFinder": [
            "en": "Reveal in Finder",
            "ar": "إظهار في Finder",
            "zh-Hans": "在访达中显示",
            "fr": "Afficher dans le Finder",
            "de": "Im Finder zeigen",
            "he": "הצג ב-Finder",
            "ja": "Finder で表示",
            "es": "Mostrar en Finder",
        ],
        "open": [
            "en": "Open",
            "ar": "فتح",
            "zh-Hans": "打开",
            "fr": "Ouvrir",
            "de": "Öffnen",
            "he": "פתח",
            "ja": "開く",
            "fa": "باز کردن",
            "es": "Abrir",
        ],
        "cancel": [
            "en": "Cancel",
            "ar": "إلغاء",
            "zh-Hans": "取消",
            "fr": "Annuler",
            "de": "Abbrechen",
            "he": "ביטול",
            "ja": "キャンセル",
            "fa": "لغو",
            "es": "Cancelar",
        ],
        "mergeOrder": [
            "en": "Merge order",
            "ar": "ترتيب الدمج",
            "zh-Hans": "合并顺序",
            "fr": "Ordre de fusion",
            "de": "Zusammenführungsreihenfolge",
            "he": "סדר מיזוג",
            "ja": "結合順序",
            "es": "Orden de unión",
        ],
        "selectFilesToConvert": [
            "en": "Select Files to Convert",
            "ar": "اختر ملفات للتحويل",
            "zh-Hans": "选择要转换的文件",
            "fr": "Sélectionnez des fichiers à convertir",
            "de": "Dateien zum Konvertieren wählen",
            "he": "בחר קבצים להמרה",
            "ja": "変換するファイルを選択",
            "es": "Selecciona archivos para convertir",
        ],
        "noSupportedConversions": [
            "en": "No Supported Conversions",
            "ar": "لا توجد تحويلات مدعومة",
            "zh-Hans": "没有支持的转换",
            "fr": "Aucune conversion prise en charge",
            "de": "Keine unterstützten Konvertierungen",
            "he": "אין המרות נתמכות",
            "ja": "サポートされている変換はありません",
            "es": "No hay conversiones compatibles",
        ],
        "convertToEllipsis": [
            "en": "Convert to…",
            "ar": "تحويل إلى…",
            "zh-Hans": "转换为…",
            "fr": "Convertir en…",
            "de": "Konvertieren in…",
            "he": "המר ל…",
            "ja": "変換…",
            "fa": "تبدیل به…",
            "es": "Convertir a…",
        ],
        "conversionsWindow": [
            "en": "Conversions",
        ],
        "conversionActions": [
            "en": "Conversion actions",
        ],
        "noConversionsYet": [
            "en": "No Conversions Yet",
        ],
        "emptyConversionsHint": [
            "en": "Right-click a file and choose Convert to… to change its format. Progress and results appear here.",
        ],
        "a11yHub": [
            "en": "Conversion hub. Move onto a format to choose.",
            "ar": "مركز التحويل. مرر إلى صيغة للاختيار.",
        ],
        "a11yOutside": [
            "en": "Outside formats. Release to cancel.",
            "ar": "خارج الصيغ. أفلت للإلغاء.",
        ],
        "a11yGroup": [
            "en": "{title} group, {count} formats. Pause to open.",
            "ar": "مجموعة {title}، {count} صيغ. توقف للفتح.",
        ],
        "a11ySub": [
            "en": "{title}, {group} group",
            "ar": "{title}، مجموعة {group}",
        ],
    ]

    /// Localized text for a key. Missing translations fall back to English.
    public static func text(_ key: ConversionString, language: ConversionLanguage) -> String {
        if let value = embeddedTranslations[key.rawValue]?[language.rawValue], !value.isEmpty {
            return value
        }
        return key.englishValue
    }

    /// Returns a template with `{name}` placeholders replaced.
    public static func text(_ key: ConversionString, language: ConversionLanguage, values: [String: String]) -> String {
        var result = text(key, language: language)
        for (name, value) in values {
            result = result.replacingOccurrences(of: "{" + name + "}", with: value)
        }
        return result
    }

    /// Text direction for a language.
    public static func direction(for language: ConversionLanguage) -> ConversionTextDirection {
        language.isRightToLeft ? .rightToLeft : .leftToRight
    }

    /// Finds the String Catalog data in the app, test bundle or source tree.
    public static func catalogData() -> Data? {
        let name = ConversionLocalizationCatalog.resourceName
        let ext = ConversionLocalizationCatalog.resourceExtension
        var candidates: [URL] = []
        let bundle = Bundle.main
        if let url = bundle.url(forResource: name, withExtension: ext) { candidates.append(url) }
        if let resource = bundle.resourceURL {
            candidates.append(resource.appendingPathComponent("\(name).\(ext)"))
            candidates.append(resource.appendingPathComponent("Aster_AsterCore.bundle/\(name).\(ext)"))
        }
        let bundleURL = bundle.bundleURL
        candidates.append(bundleURL.appendingPathComponent("\(name).\(ext)"))
        candidates.append(bundleURL.appendingPathComponent("Aster_AsterCore.bundle/\(name).\(ext)"))
        candidates.append(bundleURL.appendingPathComponent("Contents/Resources/\(name).\(ext)"))
        candidates.append(bundleURL.appendingPathComponent("Contents/Resources/Aster_AsterCore.bundle/\(name).\(ext)"))
        if let executable = bundle.executableURL {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent("Aster_AsterCore.bundle/\(name).\(ext)"))
        }
        // Source tree fallback for tests and local runs.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/\(name).\(ext)")
        candidates.append(source)
        for url in candidates {
            if let data = try? Data(contentsOf: url) { return data }
        }
        return nil
    }
}

/// Persists the conversion language picker. Nil means System default.
public final class ConversionLanguageStore {
    public static let defaultsKey = "aster.conversion.language"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var selected: ConversionLanguage? {
        get {
            guard let raw = defaults.string(forKey: Self.defaultsKey), let language = ConversionLanguage(rawValue: raw) else { return nil }
            return language
        }
        set {
            if let newValue = newValue {
                defaults.set(newValue.rawValue, forKey: Self.defaultsKey)
            } else {
                defaults.removeObject(forKey: Self.defaultsKey)
            }
        }
    }

    /// Resolves System default from the user's preferred languages. Unknown languages fall back to English.
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ConversionLanguage {
        if let selected = selected { return selected }
        return Self.match(preferredLanguages: preferredLanguages)
    }

    public static func match(preferredLanguages: [String]) -> ConversionLanguage {
        for preferred in preferredLanguages {
            let normalized = preferred.replacingOccurrences(of: "_", with: "-")
            if normalized.hasPrefix("zh") {
                if normalized.contains("Hant") || normalized.contains("TW") || normalized.contains("HK") || normalized.contains("MO") { return .zh_Hant }
                return .zh_Hans
            }
            let base = normalized.split(separator: "-").first.map(String.init) ?? normalized
            if let exact = ConversionLanguage.allCases.first(where: { $0.rawValue.lowercased() == normalized.lowercased() }) { return exact }
            if let baseMatch = ConversionLanguage.allCases.first(where: { $0.rawValue.lowercased() == base.lowercased() }) { return baseMatch }
        }
        return .en
    }

    public func resetToDefaults() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }
}

/// Language helpers for settings and the donut.
public extension ConversionLanguage {
    /// English is the base language and the fallback for missing translations.
    static let english = ConversionLanguage.en
    var direction: ConversionTextDirection { isRightToLeft ? .rightToLeft : .leftToRight }
}

/// Short name used by the app layer for localized conversion strings.
public typealias ConversionLocalizer = ConversionLocalization
