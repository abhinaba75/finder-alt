import Foundation

/// Where converted files are written.
public enum ConversionOutputLocationKind: String, Codable, CaseIterable, Sendable {
    case sameFolder
    case chosenFolder
    case runFolder

    public var title: String {
        switch self {
        case .sameFolder: return "Same Folder"
        case .chosenFolder: return "Chosen Folder"
        case .runFolder: return "Per-Run Folder"
        }
    }

    public var summary: String {
        switch self {
        case .sameFolder: return "Write each output next to its source file."
        case .chosenFolder: return "Write every output into one folder you choose."
        case .runFolder: return "Create a folder beside the source for this run."
        }
    }
}

/// What happens when the output name already exists.
public enum ConversionCollisionPolicy: String, Codable, CaseIterable, Sendable {
    case ask
    case addNumber
    case overwrite
    case skip

    public var title: String {
        switch self {
        case .ask: return "Ask"
        case .addNumber: return "Add Number"
        case .overwrite: return "Overwrite"
        case .skip: return "Skip"
        }
    }

    public var summary: String {
        switch self {
        case .ask: return "Ask what to do when a file with that name exists."
        case .addNumber: return "Add (2), (3) and so on to the name."
        case .overwrite: return "Replace an existing output file. The source is never overwritten."
        case .skip: return "Do not convert files whose output name exists."
        }
    }
}

/// What happens to the source file after a successful conversion.
public enum ConversionOriginalHandling: String, Codable, CaseIterable, Sendable {
    case keep
    case replaceOriginal
    case moveOriginalToTrash

    public var title: String {
        switch self {
        case .keep: return "Keep Original"
        case .replaceOriginal: return "Replace Original"
        case .moveOriginalToTrash: return "Move Original to Trash"
        }
    }

    public var summary: String {
        switch self {
        case .keep: return "Keep the source file where it is."
        case .replaceOriginal: return "Move the original to the Trash after the new file is written."
        case .moveOriginalToTrash: return "Move the original to the Trash after the new file is written."
        }
    }

    public var removesOriginal: Bool { self != .keep }
}

/// Order used when several files become one joined output.
public enum ConversionMergeOrder: String, Codable, CaseIterable, Sendable {
    case name
    case date
    case manual

    public var title: String {
        switch self {
        case .name: return "Name"
        case .date: return "Date"
        case .manual: return "Manual"
        }
    }
}

/// Complete output settings for a conversion run or preset.
public struct ConversionOutputRule: Codable, Equatable, Sendable {
    public var locationKind: ConversionOutputLocationKind
    public var chosenFolderPath: String
    public var runFolderName: String
    public var namePattern: String
    public var collisionPolicy: ConversionCollisionPolicy
    public var originalHandling: ConversionOriginalHandling
    public var mergeOrder: ConversionMergeOrder
    /// Optional image and media quality from 0.1 to 1.0.
    public var quality: Double?
    /// Optional maximum video height in pixels for media presets.
    public var maxHeight: Int?

    public static let defaultNamePattern = "{name}.{ext}"

    public init(
        locationKind: ConversionOutputLocationKind = .sameFolder,
        chosenFolderPath: String = "",
        runFolderName: String = "converted",
        namePattern: String = ConversionOutputRule.defaultNamePattern,
        collisionPolicy: ConversionCollisionPolicy = .addNumber,
        originalHandling: ConversionOriginalHandling = .keep,
        mergeOrder: ConversionMergeOrder = .name,
        quality: Double? = nil,
        maxHeight: Int? = nil
    ) {
        self.locationKind = locationKind
        self.chosenFolderPath = chosenFolderPath
        self.runFolderName = runFolderName
        self.namePattern = namePattern
        self.collisionPolicy = collisionPolicy
        self.originalHandling = originalHandling
        self.mergeOrder = mergeOrder
        self.quality = quality
        self.maxHeight = maxHeight
    }

    public var chosenFolderURL: URL? {
        let trimmed = chosenFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    /// Human-readable validation problems used by the editor and import.
    public var validationErrors: [String] {
        var errors: [String] = []
        if namePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("The name pattern cannot be empty.")
        }
        if locationKind == .chosenFolder && chosenFolderURL == nil {
            errors.append("Choose a folder for the Chosen Folder location.")
        }
        if locationKind == .runFolder && runFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("The per-run folder name cannot be empty.")
        }
        if let quality, quality < 0.1 || quality > 1.0 {
            errors.append("Quality must be between 0.1 and 1.0.")
        }
        if let maxHeight, maxHeight < 144 || maxHeight > 4320 {
            errors.append("Maximum height must be between 144 and 4320 pixels.")
        }
        return errors
    }
}

/// Persists the output rule and its first-use confirmations in UserDefaults.
public final class ConversionRuleStore {
    public static let outputRuleKey = "aster.conversion.outputRule"
    public static let overwriteConfirmedKey = "aster.conversion.outputRule.overwriteConfirmed"
    public static let trashOriginalConfirmedKey = "aster.conversion.outputRule.trashOriginalConfirmed"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var rule: ConversionOutputRule {
        get {
            guard let data = defaults.data(forKey: Self.outputRuleKey),
                  let rule = try? JSONDecoder().decode(ConversionOutputRule.self, from: data) else {
                return ConversionOutputRule()
            }
            return rule
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.outputRuleKey)
            }
        }
    }

    public var overwriteConfirmed: Bool {
        get { defaults.bool(forKey: Self.overwriteConfirmedKey) }
        set { defaults.set(newValue, forKey: Self.overwriteConfirmedKey) }
    }

    public var trashOriginalConfirmed: Bool {
        get { defaults.bool(forKey: Self.trashOriginalConfirmedKey) }
        set { defaults.set(newValue, forKey: Self.trashOriginalConfirmedKey) }
    }

    public func confirmOverwrite() {
        overwriteConfirmed = true
    }

    public func confirmTrashOriginal() {
        trashOriginalConfirmed = true
    }

    public func resetToDefaults() {
        defaults.removeObject(forKey: Self.outputRuleKey)
        defaults.removeObject(forKey: Self.overwriteConfirmedKey)
        defaults.removeObject(forKey: Self.trashOriginalConfirmedKey)
    }
}

// MARK: - Naming

public struct ConversionNameContext: Equatable, Sendable {
    public let name: String
    public let ext: String
    public let format: String
    public let date: Date
    public let counter: Int
    public let presetName: String?

    public init(name: String, ext: String, format: String, date: Date = Date(), counter: Int = 1, presetName: String? = nil) {
        self.name = name
        self.ext = ext
        self.format = format
        self.date = date
        self.counter = counter
        self.presetName = presetName
    }
}

public enum ConversionNaming {
    public static let maxUTF8Bytes = 255
    public static let tokens = ["{name}", "{ext}", "{format}", "{date}", "{time}", "{counter}", "{index}", "{preset}"]

    public static func expand(
        pattern: String,
        context: ConversionNameContext,
        calendar: Calendar = .current
    ) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: context.date)
        let date = String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        var result = pattern
        let replacements: [(String, String)] = [
            ("{name}", context.name),
            ("{ext}", context.ext),
            ("{format}", context.format),
            ("{date}", date),
            ("{time}", time),
            ("{counter}", String(context.counter)),
            ("{index}", String(context.counter)),
            ("{preset}", context.presetName ?? "")
        ]
        for (token, value) in replacements {
            result = result.replacingOccurrences(of: token, with: value, options: .caseInsensitive)
        }
        // An unknown token is left as typed but unsafe path characters go.
        return sanitizeFileName(result)
    }

    /// Replaces path separators and control characters and caps the name at
    /// 255 UTF-8 bytes while keeping a file extension when there is one.
    public static func sanitizeFileName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "Converted" }
        let bad = CharacterSet(charactersIn: "/\\:\0\n\r\t")
        name = name.components(separatedBy: bad).joined(separator: "-")
        name = name.replacingOccurrences(of: "..", with: "-")
        while name.hasPrefix(".") && name.count > 1 && !name.hasPrefix("..") {
            name.removeFirst()
            break
        }
        if name.utf8.count <= maxUTF8Bytes { return name }

        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var base = (name as NSString).deletingPathExtension
        let budget = max(1, maxUTF8Bytes - suffix.utf8.count)
        while base.utf8.count > budget && !base.isEmpty {
            base.removeLast()
        }
        return base + suffix
    }

    /// Renders the default or custom pattern into a file name for a source.
    public static func fileName(
        rule: ConversionOutputRule,
        source: URL,
        targetFormatID: String,
        targetExtension: String,
        counter: Int = 1,
        date: Date = Date(),
        presetName: String? = nil
    ) -> String {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = targetExtension.lowercased()
        let context = ConversionNameContext(
            name: base,
            ext: ext,
            format: ConversionSupport.shortLabel(forFormatID: targetFormatID),
            date: date,
            counter: counter,
            presetName: presetName
        )
        var expanded = expand(pattern: rule.namePattern, context: context)
        if (expanded as NSString).pathExtension.isEmpty && !ext.isEmpty {
            expanded += ".\(ext)"
        }
        return sanitizeFileName(expanded)
    }

    /// Numbered candidate used by the Add Number collision policy.
    public static func numberedFileName(_ fileName: String, number: Int) -> String {
        let ns = fileName as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        if ext.isEmpty { return "\(base) (\(number))" }
        return "\(base) (\(number)).\(ext)"
    }
}

// MARK: - Merge order

public enum ConversionMergeOrdering {
    /// Orders sources for a joined output. Manual keeps the given order.
    public static func ordered(
        _ sources: [URL],
        order: ConversionMergeOrder,
        modificationDate: (URL) -> Date? = { url in
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        }
    ) -> [URL] {
        switch order {
        case .manual:
            return sources
        case .name:
            return sources.sorted {
                let result = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                if result == .orderedSame { return $0.path < $1.path }
                return result == .orderedAscending
            }
        case .date:
            return sources.sorted { lhs, rhs in
                let left = modificationDate(lhs) ?? .distantPast
                let right = modificationDate(rhs) ?? .distantPast
                if left == right {
                    return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
                }
                return left < right
            }
        }
    }

    public static func moving(_ sources: [URL], from: Int, to: Int) -> [URL] {
        guard sources.indices.contains(from), to >= 0, to <= sources.count else { return sources }
        var copy = sources
        let item = copy.remove(at: from)
        let destination = max(0, min(to > from ? to - 1 : to, copy.count))
        copy.insert(item, at: destination)
        return copy
    }
}

// MARK: - Batch joins

public enum ConversionBatchJoin {
    public static let joinTargetIDs = ["pdf", "tiff", "text", "markdown", "html"]

    /// True when the sources can become one joined file for the target.
    public static func canJoin(
        sources: [URL],
        targetFormatID: String,
        isSwitchOn: (String) -> Bool = { _ in true }
    ) -> Bool {
        guard sources.count >= 2, isSwitchOn("enabled"), isSwitchOn("batch.enabled") else { return false }
        guard let target = FileFormatCatalogue.format(forID: targetFormatID),
              let targetFamily = ConversionSupport.familyKey(forTarget: target),
              isSwitchOn(targetFamily) else { return false }

        let allImages = sources.allSatisfy { url in
            let detection = FormatDetector.detect(fileURL: url)
            guard !detection.isFolder, detection.category == .image,
                  let family = ConversionSupport.familyKey(for: detection.category), isSwitchOn(family) else { return false }
            return true
        }
        if allImages, ["pdf", "tiff"].contains(targetFormatID) { return true }

        let allText = sources.allSatisfy { url in
            let detection = FormatDetector.detect(fileURL: url)
            guard !detection.isFolder, detection.category == .code,
                  let format = detection.format, ConversionSupport.textSourceFormatIDs.contains(format.id),
                  let family = ConversionSupport.familyKey(for: detection.category), isSwitchOn(family) else { return false }
            return true
        }
        if allText, ["text", "markdown", "html"].contains(targetFormatID) { return true }
        return false
    }

    /// Target options that can join this selection, for the Convert menu.
    public static func joinTargets(for sources: [URL], isSwitchOn: (String) -> Bool) -> [ConversionTargetOption] {
        guard sources.count >= 2 else { return [] }
        return joinTargetIDs.compactMap { formatID in
            guard canJoin(sources: sources, targetFormatID: formatID, isSwitchOn: isSwitchOn),
                  let format = FileFormatCatalogue.format(forID: formatID) else { return nil }
            let family = ConversionSupport.familyKey(forTarget: format)
            return ConversionTargetOption(
                formatID: formatID,
                title: "Join as One \(ConversionSupport.shortLabel(forFormatID: formatID))",
                familyKey: family
            )
        }
    }

    public static func title(sources: [URL], targetFormatID: String) -> String {
        "\(sources.count) files → \(ConversionSupport.shortLabel(forFormatID: targetFormatID))"
    }
}

// MARK: - Output planning

public enum ConversionConflictDecision: Equatable, Sendable {
    case overwrite
    case addNumber
    case skip
    case ask
}

public struct ConversionPlannedJob: Equatable, Sendable {
    public let sources: [URL]
    public let outputURL: URL?
    /// Existing file that needs an answer before the job can run.
    public let conflict: ConversionConflictDecision?
    public let conflictURL: URL?
    public let skippedReason: String?
    public let isJoin: Bool

    public init(
        sources: [URL],
        outputURL: URL?,
        conflict: ConversionConflictDecision? = nil,
        conflictURL: URL? = nil,
        skippedReason: String? = nil,
        isJoin: Bool = false
    ) {
        self.sources = sources
        self.outputURL = outputURL
        self.conflict = conflict
        self.conflictURL = conflictURL
        self.skippedReason = skippedReason
        self.isJoin = isJoin
    }

    public var isRunnable: Bool { outputURL != nil && conflict == nil && skippedReason == nil }
}

/// Plans output paths for a conversion run using the active rule.
public enum ConversionOutputPlanner {
    public static func destinationDirectory(
        for source: URL,
        rule: ConversionOutputRule,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        createDirectory: (URL) throws -> Void = { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    ) -> URL {
        switch rule.locationKind {
        case .sameFolder:
            return source.deletingLastPathComponent()
        case .chosenFolder:
            return rule.chosenFolderURL ?? source.deletingLastPathComponent()
        case .runFolder:
            let name = ConversionNaming.sanitizeFileName(rule.runFolderName)
            return source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        }
    }

    /// Builds one planned job per output. A join produces one job with all
    /// sources in merge order. `manualOrder` overrides ordering for manual.
    /// `isJoin` overrides the batch-join check when the caller has already decided.
    public static func plan(
        sources: [URL],
        targetFormatID: String,
        rule: ConversionOutputRule,
        manualOrder: [URL]? = nil,
        presetName: String? = nil,
        isJoin: Bool? = nil,
        reserved: Set<String> = [],
        date: Date = Date(),
        modificationDate: @escaping (URL) -> Date? = { url in
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        },
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        fileIsDirectory: (String) -> Bool = { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    ) -> [ConversionPlannedJob] {
        guard let ext = ConversionSupport.outputExtension(forFormatID: targetFormatID) else { return [] }
        let join = isJoin ?? ConversionBatchJoin.canJoin(sources: sources, targetFormatID: targetFormatID)
        var used = Set(reserved.map { ConversionPathIdentity.key(for: URL(fileURLWithPath: $0)) })

        func isTaken(_ url: URL) -> Bool {
            let path = url.standardizedFileURL.path
            return used.contains(ConversionPathIdentity.key(for: url)) || fileExists(path) || fileIsDirectory(path)
        }

        func addNumberCandidate(for candidate: URL, avoiding sourceKeys: Set<String>) -> URL {
            var number = 2
            var next = candidate.deletingLastPathComponent()
                .appendingPathComponent(ConversionNaming.numberedFileName(candidate.lastPathComponent, number: number))
            while isTaken(next)
                || sourceKeys.contains(ConversionPathIdentity.key(for: next))
                || ConversionPathIdentity.key(for: next) == ConversionPathIdentity.key(for: candidate) {
                number += 1
                next = candidate.deletingLastPathComponent()
                    .appendingPathComponent(ConversionNaming.numberedFileName(candidate.lastPathComponent, number: number))
            }
            return next
        }

        func makeJob(sources ordered: [URL], counter: Int, join: Bool) -> ConversionPlannedJob {
            let baseSource = ordered[0]
            let directory = destinationDirectory(for: baseSource, rule: rule)
            let fileName = ConversionNaming.fileName(
                rule: rule,
                source: baseSource,
                targetFormatID: targetFormatID,
                targetExtension: ext,
                counter: counter,
                date: date,
                presetName: presetName
            )
            var candidate = directory.appendingPathComponent(fileName)
            let sourceKeys = Set(sources.map { ConversionPathIdentity.key(for: $0) })

            // The source file is never overwritten, whatever the policy.
            if sourceKeys.contains(ConversionPathIdentity.key(for: candidate)) {
                candidate = addNumberCandidate(for: candidate, avoiding: sourceKeys)
                used.insert(ConversionPathIdentity.key(for: candidate))
                return ConversionPlannedJob(sources: ordered, outputURL: candidate, isJoin: join)
            }

            if !isTaken(candidate) {
                used.insert(ConversionPathIdentity.key(for: candidate))
                return ConversionPlannedJob(sources: ordered, outputURL: candidate, isJoin: join)
            }

            // An existing folder is never replaced, whatever the policy.
            if fileIsDirectory(candidate.standardizedFileURL.path) {
                if rule.collisionPolicy == .skip {
                    return ConversionPlannedJob(
                        sources: ordered,
                        outputURL: nil,
                        conflictURL: candidate,
                        skippedReason: "“\(candidate.lastPathComponent)” already exists.",
                        isJoin: join
                    )
                }
                let next = addNumberCandidate(for: candidate, avoiding: sourceKeys)
                used.insert(ConversionPathIdentity.key(for: next))
                return ConversionPlannedJob(sources: ordered, outputURL: next, isJoin: join)
            }

            switch rule.collisionPolicy {
            case .addNumber:
                let next = addNumberCandidate(for: candidate, avoiding: sourceKeys)
                used.insert(ConversionPathIdentity.key(for: next))
                return ConversionPlannedJob(sources: ordered, outputURL: next, isJoin: join)
            case .overwrite:
                used.insert(ConversionPathIdentity.key(for: candidate))
                return ConversionPlannedJob(
                    sources: ordered,
                    outputURL: candidate,
                    conflict: .overwrite,
                    conflictURL: candidate,
                    isJoin: join
                )
            case .ask:
                used.insert(ConversionPathIdentity.key(for: candidate))
                return ConversionPlannedJob(
                    sources: ordered,
                    outputURL: candidate,
                    conflict: .ask,
                    conflictURL: candidate,
                    isJoin: join
                )
            case .skip:
                return ConversionPlannedJob(
                    sources: ordered,
                    outputURL: nil,
                    conflictURL: candidate,
                    skippedReason: "“\(candidate.lastPathComponent)” already exists.",
                    isJoin: join
                )
            }
        }

        if join {
            let ordered: [URL]
            if let manualOrder, !manualOrder.isEmpty {
                let sourceByKey = Dictionary(
                    sources.map { (ConversionPathIdentity.key(for: $0), $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                var seen = Set<String>()
                var manual: [URL] = []
                for url in manualOrder {
                    let key = ConversionPathIdentity.key(for: url)
                    guard let source = sourceByKey[key], seen.insert(key).inserted else { continue }
                    manual.append(source)
                }
                for source in sources where seen.insert(ConversionPathIdentity.key(for: source)).inserted {
                    manual.append(source)
                }
                ordered = manual
            } else {
                ordered = ConversionMergeOrdering.ordered(sources, order: rule.mergeOrder, modificationDate: modificationDate)
            }
            return [makeJob(sources: ordered, counter: 1, join: true)]
        }

        return sources.enumerated().map { index, source in
            makeJob(sources: [source], counter: index + 1, join: false)
        }
    }

    /// Applies a prompt decision to one planned conflict.
    public static func resolve(
        _ job: ConversionPlannedJob,
        decision: ConversionConflictDecision,
        reserved: Set<String> = [],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        fileIsDirectory: (String) -> Bool = { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    ) -> ConversionPlannedJob {
        guard let conflictURL = job.conflictURL, job.conflict != nil else { return job }
        let reservedKeys = Set(reserved.map { ConversionPathIdentity.key(for: URL(fileURLWithPath: $0)) })
        let sourceKeys = Set(job.sources.map { ConversionPathIdentity.key(for: $0) })

        func numbered() -> ConversionPlannedJob {
            var number = 2
            var candidate = conflictURL.deletingLastPathComponent().appendingPathComponent(
                ConversionNaming.numberedFileName(conflictURL.lastPathComponent, number: number)
            )
            while reservedKeys.contains(ConversionPathIdentity.key(for: candidate))
                || sourceKeys.contains(ConversionPathIdentity.key(for: candidate))
                || fileExists(candidate.path)
                || fileIsDirectory(candidate.path) {
                number += 1
                candidate = conflictURL.deletingLastPathComponent().appendingPathComponent(
                    ConversionNaming.numberedFileName(conflictURL.lastPathComponent, number: number)
                )
            }
            return ConversionPlannedJob(sources: job.sources, outputURL: candidate, conflict: nil, isJoin: job.isJoin)
        }

        switch decision {
        case .ask:
            return job
        case .overwrite:
            if fileIsDirectory(conflictURL.path) || sourceKeys.contains(ConversionPathIdentity.key(for: conflictURL)) {
                return numbered()
            }
            return ConversionPlannedJob(sources: job.sources, outputURL: conflictURL, conflict: nil, isJoin: job.isJoin)
        case .skip:
            return ConversionPlannedJob(
                sources: job.sources,
                outputURL: nil,
                conflictURL: conflictURL,
                skippedReason: "“\(conflictURL.lastPathComponent)” already exists.",
                isJoin: job.isJoin
            )
        case .addNumber:
            return numbered()
        }
    }
}
