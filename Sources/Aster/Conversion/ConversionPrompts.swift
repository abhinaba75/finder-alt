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

/// Modal panel that lists the files of a joined output before the batch starts.
/// It reorders, removes items, shows a live order preview and remembers the
/// last order for the same batch.
@MainActor
final class MergeOrderPanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let panel: NSPanel
    private let table = NSTableView()
    private let previewLabel = NSTextField(labelWithString: "")
    private let sources: [URL]
    private var model: MergeOrderModel
    private let memory: MergeOrderMemory
    private var cancelled = false
    private var isRunningModal = false

    init(sources: [URL], memory: MergeOrderMemory = MergeOrderMemory()) {
        self.sources = sources
        self.memory = memory
        self.model = memory.model(for: sources)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Merge Order"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        self.panel = panel
        super.init()
        panel.delegate = self
        buildContent()
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 490, height: 360))
        let label = NSTextField(labelWithString: "Arrange files in the order they will join. Remove files you do not want in the join.")
        label.frame = NSRect(x: 16, y: 328, width: 458, height: 20)
        label.font = .systemFont(ofSize: 12)
        content.addSubview(label)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "File"
        column.width = 430
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 24
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Merge order")

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 92, width: 458, height: 220))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        content.addSubview(scroll)

        previewLabel.frame = NSRect(x: 16, y: 64, width: 458, height: 20)
        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.lineBreakMode = .byTruncatingMiddle
        previewLabel.setAccessibilityLabel("Order preview")
        content.addSubview(previewLabel)

        let up = button(title: "Move Up", action: #selector(moveUp), frame: NSRect(x: 16, y: 20, width: 84, height: 28))
        let down = button(title: "Move Down", action: #selector(moveDown), frame: NSRect(x: 106, y: 20, width: 100, height: 28))
        let remove = button(title: "Remove", action: #selector(removeSelected), frame: NSRect(x: 212, y: 20, width: 80, height: 28))
        let cancel = button(title: "Cancel", action: #selector(cancelOrder), frame: NSRect(x: 304, y: 20, width: 72, height: 28))
        cancel.keyEquivalent = "\u{1b}"
        let use = button(title: "Use Order", action: #selector(useOrder), frame: NSRect(x: 382, y: 20, width: 92, height: 28))
        use.keyEquivalent = "\r"
        content.addSubview(up)
        content.addSubview(down)
        content.addSubview(remove)
        content.addSubview(cancel)
        content.addSubview(use)
        panel.contentView = content
        reloadPreview()
        if !model.items.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    private func reloadPreview(selecting row: Int? = nil) {
        table.reloadData()
        previewLabel.stringValue = model.summary + ": " + model.previewText
        removeButtonEnabled()
        if let row, model.items.indices.contains(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else if !model.items.isEmpty {
            let current = min(max(table.selectedRow, 0), model.items.count - 1)
            table.selectRowIndexes(IndexSet(integer: current), byExtendingSelection: false)
        }
    }

    private func removeButtonEnabled() {
        for view in panel.contentView?.subviews ?? [] {
            guard let button = view as? NSButton, button.title == "Remove" else { continue }
            button.isEnabled = model.removeDisabledReason(at: max(table.selectedRow, 0)) == nil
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
        isRunningModal = true
        let response = NSApp.runModal(for: panel)
        isRunningModal = false
        let accepted = response == .OK && !cancelled
        panel.orderOut(nil)
        panel.close()
        guard accepted else { return .canceled }
        memory.remember(model, for: sources)
        return .order(model.orderedURLs)
    }

    func windowWillClose(_ notification: Notification) {
        cancelled = true
        if isRunningModal {
            NSApp.stopModal(withCode: .cancel)
        }
    }

    func auditPanelView() -> NSView? {
        panel.contentView
    }

    func auditPanelState() -> (buttons: [String], useKeyEquivalent: String, cancelKeyEquivalent: String, titlesFit: Bool, framesInside: Bool) {
        let content = panel.contentView
        let buttons = (content?.subviews ?? []).compactMap { $0 as? NSButton }
        let bounds = content?.bounds ?? .zero
        let titlesFit = buttons.allSatisfy { button in
            guard let cell = button.cell as? NSButtonCell else { return false }
            return cell.titleRect(forBounds: button.bounds).width >= button.attributedTitle.size().width
        }
        let framesInside = buttons.allSatisfy { bounds.contains($0.frame) }
        return (
            buttons: buttons.map(\.title),
            useKeyEquivalent: buttons.first(where: { $0.title == "Use Order" })?.keyEquivalent ?? "",
            cancelKeyEquivalent: buttons.first(where: { $0.title == "Cancel" })?.keyEquivalent ?? "",
            titlesFit: titlesFit,
            framesInside: framesInside
        )
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        model.items.count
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
        cell.stringValue = "\(row + 1). \(model.items[row].name)"
        return cell
    }

    @objc private func moveUp() {
        let row = table.selectedRow
        guard model.moveUp(row) else { return }
        reloadPreview(selecting: row - 1)
    }

    @objc private func moveDown() {
        let row = table.selectedRow
        guard model.moveDown(row) else { return }
        reloadPreview(selecting: row + 1)
    }

    @objc private func removeSelected() {
        let row = table.selectedRow
        guard model.remove(at: row) else { return }
        reloadPreview(selecting: min(row, model.items.count - 1))
    }

    @objc private func useOrder() {
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelOrder() {
        cancelled = true
        NSApp.stopModal(withCode: .cancel)
    }
}
