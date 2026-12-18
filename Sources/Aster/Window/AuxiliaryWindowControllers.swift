import AppKit
import SwiftUI
import AsterCore

@MainActor
final class TransfersWindowController: NSWindowController {
    init(center: TransferCenter) {
        let view = TransfersView(center: center) { job in
            if !job.completedURLs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(job.completedURLs)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([job.destination])
            }
        }
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Transfers"
        panel.minSize = NSSize(width: 430, height: 260)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentViewController = hosting
        panel.center()
        super.init(window: panel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    init(settings: AppSettings, thumbnails: ThumbnailService) {
        let view = SettingsView(settings: settings, thumbnails: thumbnails)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 360),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Aster Settings"
        window.minSize = NSSize(width: 480, height: 320)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentViewController = hosting
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
struct ViewOptionsView: View {
    @ObservedObject var settings: AppSettings
    let currentOrder: FileSortOrder?
    let onSetAsDefault: () -> Void
    let onResetSortMemory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("View")
                .font(.headline)
            Toggle("Folders on Top", isOn: $settings.foldersFirst)
            Toggle("Show Hidden Files", isOn: $settings.showHiddenFiles)
            Toggle("Show Preview Pane", isOn: $settings.showPreviewPane)

            Divider()

            if let currentOrder {
                Text("Active folder sort: \(currentOrder.field.title), \(currentOrder.ascending ? "Ascending" : "Descending")")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("Select a folder to use its sort as the default.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Use Sort as Default") { onSetAsDefault() }
                    .disabled(currentOrder == nil)
                Button("Reset Folder Sort Memory") { onResetSortMemory() }
                Spacer(minLength: 0)
            }

            Text("Each folder remembers its sort field and direction. Folders on Top and hidden files are shared across windows.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(minWidth: 400, idealWidth: 410, minHeight: 270, idealHeight: 300, alignment: .topLeading)
    }
}

@MainActor
final class ViewOptionsWindowController: NSWindowController {
    init(
        settings: AppSettings,
        currentOrder: FileSortOrder?,
        onSetAsDefault: @escaping () -> Void,
        onResetSortMemory: @escaping () -> Void
    ) {
        let view = ViewOptionsView(
            settings: settings,
            currentOrder: currentOrder,
            onSetAsDefault: onSetAsDefault,
            onResetSortMemory: onResetSortMemory
        )
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 410, height: 300),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "View Options"
        panel.minSize = NSSize(width: 400, height: 270)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentViewController = hosting
        panel.center()
        super.init(window: panel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Native Get Info panel with icon, kind, total size, dates, path, tags and
/// permissions. Folder sizes are calculated off the main thread.
@MainActor
final class InfoPanelController: NSWindowController {
    private let items: [FileItem]
    private let sizeLabel = NSTextField(labelWithString: "Calculating…")
    private let freeSpaceLabel = NSTextField(labelWithString: "")
    private var sizeTask: Task<Void, Never>?

    init(items: [FileItem]) {
        self.items = items
        super.init(window: nil)
        buildPanel()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    private func buildPanel() {
        let width: CGFloat = 390
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 480),
            styleMask: [.titled, .closable, .utilityWindow, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.minSize = NSSize(width: 340, height: 320)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 480))
        panel.contentView = root
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        root.addSubview(scrollView)

        let first = items.first
        let single = items.count == 1
        panel.title = single ? "\(first?.name ?? "Item") Info" : "\(items.count) Items Info"

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        if let first {
            if single {
                icon.image = SystemSymbol.icon(for: first, size: 64)
            } else {
                icon.image = SystemSymbol.image("square.stack.3d.up", pointSize: 52, weight: .light)
                icon.contentTintColor = .secondaryLabelColor
            }
        }

        let title = NSTextField(labelWithString: single ? (first?.name ?? "") : "\(items.count) Items")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        title.maximumNumberOfLines = 2
        title.cell?.wraps = true
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let subtitle = NSTextField(labelWithString: subtitleText())
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.maximumNumberOfLines = 1
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        let headerStack = NSStackView(views: [icon, titleStack])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 14
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 9
        grid.translatesAutoresizingMaskIntoConstraints = false

        configureValueLabel(sizeLabel)
        configureValueLabel(freeSpaceLabel)

        grid.addArrangedSubview(infoRow("Kind", value: kindText()))
        grid.addArrangedSubview(infoRow("Size", valueLabel: sizeLabel))
        grid.addArrangedSubview(infoRow("Where", value: locationText()))
        if single, let first {
            grid.addArrangedSubview(infoRow("Created", value: DisplayFormat.preciseDate(first.creationDate)))
            grid.addArrangedSubview(infoRow("Modified", value: DisplayFormat.preciseDate(first.modificationDate)))
            let added = first.dateAdded.map { DisplayFormat.preciseDate($0) } ?? "—"
            grid.addArrangedSubview(infoRow("Date Added", value: added))
            let tags = first.tags.map { TagPalette.cleanName($0) }.joined(separator: ", ")
            grid.addArrangedSubview(infoRow("Tags", value: tags.isEmpty ? "None" : tags))
        } else {
            let tags = Set(items.flatMap { $0.tags.map { TagPalette.cleanName($0) } }).sorted()
            grid.addArrangedSubview(infoRow("Tags", value: tags.isEmpty ? "None" : tags.joined(separator: ", ")))
        }
        grid.addArrangedSubview(infoRow("Permissions", value: permissionsText()))
        grid.addArrangedSubview(infoRow("Volume Free Space", valueLabel: freeSpaceLabel))

        let copyPathButton = NSButton(title: "Copy Path", target: self, action: #selector(copyPathClicked))
        copyPathButton.bezelStyle = .rounded
        copyPathButton.translatesAutoresizingMaskIntoConstraints = false
        if !single { copyPathButton.title = "Copy Paths" }

        let contentStack = NSStackView(views: [headerStack, grid, copyPathButton])
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 18
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        for row in grid.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            contentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -20),
            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 20),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -20),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            headerStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            grid.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            copyPathButton.trailingAnchor.constraint(lessThanOrEqualTo: contentStack.trailingAnchor)
        ])

        window = panel
        panel.center()
        loadSizeAndSpace()
    }

    private func configureValueLabel(_ label: NSTextField) {
        label.font = .systemFont(ofSize: 12)
        label.isSelectable = true
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 6
        label.cell?.wraps = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func infoRow(_ title: String, value: String) -> NSView {
        let valueLabel = NSTextField(labelWithString: value)
        configureValueLabel(valueLabel)
        valueLabel.textColor = .labelColor
        return infoRow(title, valueLabel: valueLabel)
    }

    private func infoRow(_ title: String, valueLabel: NSTextField) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 12)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.alignment = .right
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.widthAnchor.constraint(equalToConstant: 108).isActive = true

        let stack = NSStackView(views: [titleLabel, valueLabel])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 10
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        return stack
    }

    private func subtitleText() -> String {
        if items.count == 1 {
            let first = items[0]
            return first.isDirectory ? "Folder" : first.kind
        }
        let folders = items.filter(\.isDirectory).count
        let files = items.count - folders
        return "\(folders) folders, \(files) files"
    }

    private func kindText() -> String {
        if items.count == 1 {
            return items[0].kind
        }
        return "Multiple items"
    }

    private func locationText() -> String {
        if items.count == 1 {
            return items[0].url.path
        }
        let parents = Set(items.map { $0.parentURL.path })
        if parents.count == 1, let only = parents.first {
            return "\(only) (\(items.count) items)"
        }
        let firstPath = items[0].url.path
        return "\(firstPath)\nand \(items.count - 1) more"
    }

    private func permissionsText() -> String {
        if items.count == 1 {
            let first = items[0]
            if first.isReadable && first.isWritable { return "Read & Write" }
            if first.isReadable { return "Read only" }
            if first.isWritable { return "Write only" }
            return "No access"
        }
        return "Varies by item"
    }

    private func loadSizeAndSpace() {
        let urls = items.map(\.url)
        let folderForSpace = items.first?.isDirectory == true ? urls[0] : (items.first?.parentURL ?? urls[0])
        let free = LocalFileSystem.freeSpace(at: folderForSpace)
        freeSpaceLabel.stringValue = free.map { DisplayFormat.bytes($0) } ?? "—"

        sizeTask = Task { [weak self] in
            let total = await Task.detached(priority: .userInitiated) {
                Self.totalSize(of: urls)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.sizeLabel.stringValue = DisplayFormat.bytes(total)
        }
    }

    nonisolated private static func totalSize(of urls: [URL]) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        var total: Int64 = 0
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if !isDirectory.boolValue {
                if let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
                    total += Int64(values.fileSize ?? 0)
                }
                continue
            }
            if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: []) {
                for case let child as URL in enumerator {
                    guard let values = try? child.resourceValues(forKeys: Set(keys)) else { continue }
                    if values.isRegularFile == true {
                        total += Int64(values.fileSize ?? 0)
                    }
                }
            }
        }
        return total
    }

    @objc private func copyPathClicked() {
        let paths = items.map { $0.url.path }.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths, forType: .string)
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}
