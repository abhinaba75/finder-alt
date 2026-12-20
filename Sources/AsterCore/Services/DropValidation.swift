import Foundation

/// Result of validating a drop over one destination. The core layer decides
/// whether the drop is allowed, the copy/move split and the user-facing text;
/// the AppKit layer maps that to `NSDragOperation` and the floating label.
public struct DropValidation: Equatable, Sendable {
    public let isAllowed: Bool
    public let message: String
    public let copyCount: Int
    public let moveCount: Int

    public var actionCount: Int { copyCount + moveCount }
    public var hasCopy: Bool { copyCount > 0 }
    public var hasMove: Bool { moveCount > 0 }

    public static func rejected(_ message: String) -> DropValidation {
        DropValidation(isAllowed: false, message: message, copyCount: 0, moveCount: 0)
    }

    public static func accepted(copyCount: Int, moveCount: Int, message: String) -> DropValidation {
        DropValidation(isAllowed: true, message: message, copyCount: copyCount, moveCount: moveCount)
    }
}

/// Pure drop validation shared by the pane, sidebar and the UI audit.
public enum DropValidationRules {
    public static func validate(
        urls: [URL],
        destination: URL,
        destinationName: String,
        modifier: DropModifier,
        toTrash: Bool,
        trashDirectory: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        sameVolume: (URL, URL) -> Bool = DropPlanner.defaultSameVolume
    ) -> DropValidation {
        guard !urls.isEmpty else { return .rejected("Nothing to drop") }
        let existing = urls.filter(fileExists)
        guard !existing.isEmpty else { return .rejected("Those items are no longer available") }

        if toTrash {
            let trashPrefix = trashDirectory.standardizedFileURL.path + "/"
            let candidates = existing.filter { !$0.standardizedFileURL.path.hasPrefix(trashPrefix) }
            guard !candidates.isEmpty else { return .rejected("Already in the Trash") }
            let noun = candidates.count == 1 ? "item" : "items"
            return .accepted(
                copyCount: 0,
                moveCount: candidates.count,
                message: "Move \(candidates.count) \(noun) to Trash"
            )
        }

        guard destination.pathExtension.lowercased() != "app" else {
            return .rejected("App bundles cannot receive drops")
        }

        do {
            let plan = try DropPlanner.plan(
                sources: existing,
                destinationDirectory: destination,
                modifier: modifier,
                sameVolume: sameVolume
            )
            guard !plan.actions.isEmpty else {
                if modifier == .move {
                    return .rejected("Already in \(destinationName)")
                }
                return .rejected("Already in \(destinationName). Hold Option to copy")
            }
            let copies = plan.actions.filter { $0.operation == .copy }.count
            let moves = plan.actions.count - copies
            let message: String
            if copies > 0, moves > 0 {
                let copyNoun = copies == 1 ? "item" : "items"
                let moveNoun = moves == 1 ? "item" : "items"
                message = "Copy \(copies) \(copyNoun) and move \(moves) \(moveNoun) to \(destinationName)"
            } else {
                let verb = copies > 0 ? "Copy" : "Move"
                let count = plan.actions.count
                let noun = count == 1 ? "item" : "items"
                message = "\(verb) \(count) \(noun) to \(destinationName)"
            }
            return .accepted(copyCount: copies, moveCount: moves, message: message)
        } catch {
            return .rejected(error.localizedDescription)
        }
    }
}
