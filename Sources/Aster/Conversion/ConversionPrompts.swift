import AppKit
import Foundation
import AsterCore

/// A choice the conversion UI needs at run time.
enum ConversionPromptRequest: Equatable {
    case chooseFolder
    case confirmOverwrite([String])
    case collision(fileName: String)
    case mergeOrder([URL])
    case confirmTrashOriginals([String])
    case engineUnavailable(String)
}

/// The user's answer to a prompt request.
enum ConversionPromptResponse: Equatable {
    case folder(URL)
    case confirm(Bool)
    case collision(ConversionConflictDecision)
    case order([URL])
    case canceled
}

/// Shows the folder picker, overwrite and Trash confirmations, collision sheet
/// and merge order panel. Audit can answer requests through `responseProvider`
/// without opening a modal sheet, using the same call path as the UI.
@MainActor
final class ConversionPromptController {
    var responseProvider: ((ConversionPromptRequest) -> ConversionPromptResponse?)?
    private(set) var requests: [ConversionPromptRequest] = []

    var lastRequest: ConversionPromptRequest? { requests.last }

    func request(_ request: ConversionPromptRequest) -> ConversionPromptResponse? {
        requests.append(request)
        if let provider = responseProvider {
            return provider(request)
        }
        return present(request)
    }

    func resetRequests() {
        requests = []
    }

    private func present(_ request: ConversionPromptRequest) -> ConversionPromptResponse? {
        switch request {
        case .chooseFolder:
            guard let folder = chooseFolderInPanel() else { return .canceled }
            return .folder(folder)

        case .confirmOverwrite(let names):
            let detail = names.isEmpty
                ? "The output may replace an existing file. The source file is never overwritten."
                : "These files already exist and will be replaced:\n" + names.prefix(6).joined(separator: "\n")
            let confirmed = confirmPanel(
                title: names.count > 1 ? "Overwrite Existing Files?" : "Overwrite Existing File?",
                informative: detail,
                confirmTitle: "Overwrite"
            )
            return .confirm(confirmed)

        case .collision(let fileName):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "“\(fileName)” Already Exists"
            alert.informativeText = "Choose what to do with this output name. The source file is never overwritten."
            alert.addButton(withTitle: "Add Number")
            alert.addButton(withTitle: "Overwrite")
            alert.addButton(withTitle: "Skip")
            switch alert.runModal() {
            case .alertFirstButtonReturn: return .collision(.addNumber)
            case .alertSecondButtonReturn: return .collision(.overwrite)
            default: return .collision(.skip)
            }

        case .mergeOrder(let sources):
            let panel = MergeOrderPanelController(sources: sources)
            return panel.run()

        case .confirmTrashOriginals(let names):
            let detail = names.isEmpty
                ? "The original file will move to the Trash after the new file is written. Aster never deletes files permanently."
                : "These originals will move to the Trash after the new file is written:\n" + names.prefix(6).joined(separator: "\n")
            let confirmed = confirmPanel(
                title: "Move Originals to Trash?",
                informative: detail,
                confirmTitle: "Move to Trash"
            )
            return .confirm(confirmed)

        case .engineUnavailable(let message):
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Optional Engine Needed"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            _ = alert.runModal()
            return .canceled
        }
    }

    func chooseFolderInPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where converted files will be written."
        return panel.runModal() == .OK ? panel.url : nil
    }

    func confirmPanel(title: String, informative: String, confirmTitle: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = informative
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Small modal panel that lists the files of a joined output and lets the
/// user move rows up or down before the batch starts.
@MainActor
private final class MergeOrderPanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let panel: NSPanel
    private let table = NSTableView()
    private var sources: [URL]
    private var cancelled = false

    init(sources: [URL]) {
        self.sources = sources
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 310),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Merge Order"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        self.panel = panel
        super.init()
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 310))
        let label = NSTextField(labelWithString: "Arrange files in the order they will join.")
        label.frame = NSRect(x: 16, y: 274, width: 398, height: 20)
        label.font = .systemFont(ofSize: 13)
        content.addSubview(label)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "File"
        column.width = 370
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 24
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Merge order")

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 56, width: 398, height: 206))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        content.addSubview(scroll)

        let up = button(title: "Move Up", action: #selector(moveUp), frame: NSRect(x: 16, y: 16, width: 88, height: 28))
        let down = button(title: "Move Down", action: #selector(moveDown), frame: NSRect(x: 112, y: 16, width: 96, height: 28))
        _ = button(title: "Cancel", action: #selector(cancelOrder), frame: NSRect(x: 238, y: 16, width: 80, height: 28))
        let use = button(title: "Use Order", action: #selector(useOrder), frame: NSRect(x: 326, y: 16, width: 88, height: 28))
        use.keyEquivalent = "\r"
        _ = up
        _ = down
        content.addSubview(up)
        content.addSubview(down)
        panel.contentView = content
        if !sources.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    private func button(title: String, action: Selector, frame: NSRect) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.frame = frame
        button.bezelStyle = .rounded
        button.setAccessibilityLabel(title)
        return button
    }

    func run() -> ConversionPromptResponse? {
        panel.center()
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        panel.close()
        if cancelled || response == .cancel {
            return .canceled
        }
        return .order(sources)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        sources.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("mergeCell")
        let cell: NSTextField
        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTextField {
            cell = reused
        } else {
            cell = NSTextField(labelWithString: "")
            cell.identifier = identifier
            cell.lineBreakMode = .byTruncatingMiddle
        }
        cell.stringValue = sources[row].lastPathComponent
        return cell
    }

    @objc private func moveUp() {
        let row = table.selectedRow
        guard row > 0, row < sources.count else { return }
        sources = ConversionMergeOrdering.moving(sources, from: row, to: row - 1)
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: row - 1), byExtendingSelection: false)
    }

    @objc private func moveDown() {
        let row = table.selectedRow
        guard row >= 0, row < sources.count - 1 else { return }
        sources = ConversionMergeOrdering.moving(sources, from: row, to: row + 2)
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
    }

    @objc private func useOrder() {
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelOrder() {
        cancelled = true
        NSApp.stopModal(withCode: .cancel)
    }
}
