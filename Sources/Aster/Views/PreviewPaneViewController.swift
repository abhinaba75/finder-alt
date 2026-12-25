import AppKit
import Quartz
import AsterCore

/// Right-hand Quick Look preview pane. Files render with QLPreviewView;
/// folders, multiple selections and empty selections show a calm summary.
final class PreviewPaneViewController: NSViewController {
    private let headerLabel = NSTextField(labelWithString: "Preview")
    private let previewContainer = NSView()
    private let placeholderView = NSView()
    private let placeholderIcon = NSImageView()
    private let placeholderLabel = NSTextField(labelWithString: "")
    private let metadataStack = NSStackView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let kindLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let modifiedLabel = NSTextField(labelWithString: "")
    private let tagsLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    private var quickLookView: QLPreviewView?
    private var currentPreviewURL: URL?
    private var currentItems: [FileItem] = []
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = 0
    private let isAuditMode = CommandLine.arguments.contains("--ui-audit")

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root

        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        root.addSubview(headerLabel)

        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        previewContainer.layer?.masksToBounds = true
        if GlassSupport.isAvailable {
            previewContainer.layer?.cornerRadius = 12
            previewContainer.layer?.backgroundColor = NSColor.clear.cgColor
            GlassSurface.install(in: previewContainer, cornerRadius: 12)
        } else {
            previewContainer.layer?.cornerRadius = 8
            previewContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.45).cgColor
        }
        root.addSubview(previewContainer)

        placeholderView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(placeholderView)
        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false
        placeholderIcon.imageScaling = .scaleProportionallyUpOrDown
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.alignment = .center
        placeholderLabel.font = .systemFont(ofSize: 12)
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.maximumNumberOfLines = 2
        placeholderLabel.cell?.wraps = true
        placeholderLabel.cell?.truncatesLastVisibleLine = true
        placeholderLabel.preferredMaxLayoutWidth = 240
        placeholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        placeholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        placeholderView.addSubview(placeholderIcon)
        placeholderView.addSubview(placeholderLabel)

        if !isAuditMode, let qlView = makeQuickLookView() {
            qlView.isHidden = true
        }

        metadataStack.translatesAutoresizingMaskIntoConstraints = false
        metadataStack.orientation = .vertical
        metadataStack.alignment = .leading
        metadataStack.spacing = 3
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.cell?.isScrollable = false
        nameLabel.preferredMaxLayoutWidth = 240
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        for label in [kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.cell?.usesSingleLineMode = true
            label.cell?.wraps = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        }
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 2
        pathLabel.cell?.usesSingleLineMode = false
        pathLabel.cell?.wraps = true
        pathLabel.cell?.truncatesLastVisibleLine = true
        pathLabel.preferredMaxLayoutWidth = 240
        [nameLabel, kindLabel, sizeLabel, modifiedLabel, tagsLabel, pathLabel].forEach {
            metadataStack.addArrangedSubview($0)
            $0.widthAnchor.constraint(lessThanOrEqualTo: metadataStack.widthAnchor).isActive = true
        }
        root.addSubview(metadataStack)

        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            headerLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),

            previewContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            previewContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            previewContainer.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 8),
            previewContainer.bottomAnchor.constraint(equalTo: metadataStack.topAnchor, constant: -8),

            placeholderView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            placeholderView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            placeholderView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            placeholderView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            placeholderIcon.centerXAnchor.constraint(equalTo: placeholderView.centerXAnchor),
            placeholderIcon.widthAnchor.constraint(equalToConstant: 92),
            placeholderIcon.heightAnchor.constraint(equalToConstant: 92),
            placeholderLabel.topAnchor.constraint(equalTo: placeholderIcon.bottomAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: placeholderView.leadingAnchor, constant: 10),
            placeholderLabel.trailingAnchor.constraint(equalTo: placeholderView.trailingAnchor, constant: -10),
            placeholderLabel.bottomAnchor.constraint(lessThanOrEqualTo: placeholderView.bottomAnchor, constant: -6),

            metadataStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            metadataStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            metadataStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10)
        ])
        let placeholderCenterY = placeholderIcon.centerYAnchor.constraint(equalTo: placeholderView.centerYAnchor, constant: -10)
        placeholderCenterY.priority = NSLayoutConstraint.Priority(750)
        placeholderCenterY.isActive = true
        let iconTop = placeholderIcon.topAnchor.constraint(greaterThanOrEqualTo: placeholderView.topAnchor, constant: 6)
        iconTop.priority = NSLayoutConstraint.Priority(999)
        iconTop.isActive = true
        let metadataTop = metadataStack.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: 44)
        metadataTop.priority = NSLayoutConstraint.Priority(999)
        metadataTop.isActive = true
        let previewMinimum = previewContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 72)
        previewMinimum.priority = NSLayoutConstraint.Priority(750)
        previewMinimum.isActive = true

        update(selection: [], currentFolder: nil)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = max(120, view.bounds.width - 44)
        placeholderLabel.preferredMaxLayoutWidth = width
        nameLabel.preferredMaxLayoutWidth = width
        pathLabel.preferredMaxLayoutWidth = width
    }

    func update(selection: [FileItem], currentFolder: URL?) {
        let phase = PerformanceProbe.shared.beginPhase("PreviewUpdate", detail: "\(selection.count) selected")
        defer { PerformanceProbe.shared.endPhase(phase) }
        currentItems = selection
        previewGeneration += 1
        let generation = previewGeneration
        previewTask?.cancel()
        previewTask = nil
        if selection.isEmpty {
            closePreviewIfNeeded()
            placeholderView.isHidden = false
            placeholderIcon.contentTintColor = .tertiaryLabelColor
            placeholderIcon.image = SystemSymbol.image("sidebar.right", pointSize: 64, weight: .ultraLight)
            placeholderLabel.stringValue = currentFolder == nil ? "Select a file to preview it." : "Select a file to preview it with Quick Look."
            nameLabel.stringValue = ""
            kindLabel.stringValue = ""
            sizeLabel.stringValue = ""
            modifiedLabel.stringValue = ""
            tagsLabel.stringValue = ""
            pathLabel.stringValue = ""
            return
        }

        if selection.count > 1 {
            closePreviewIfNeeded()
            placeholderView.isHidden = false
            placeholderIcon.contentTintColor = .secondaryLabelColor
            placeholderIcon.image = SystemSymbol.image("square.stack.3d.up", pointSize: 64, weight: .ultraLight)
            placeholderLabel.stringValue = "\(selection.count) items selected"
            let totalSize = selection.compactMap(\.size).reduce(0, +)
            nameLabel.stringValue = "\(selection.count) Items Selected"
            kindLabel.stringValue = "\(selection.filter(\.isDirectory).count) folders, \(selection.filter { !$0.isDirectory }.count) files"
            sizeLabel.stringValue = "\(DisplayFormat.bytes(totalSize)) total"
            modifiedLabel.stringValue = ""
            tagsLabel.stringValue = ""
            pathLabel.stringValue = ""
            return
        }

        let item = selection[0]
        nameLabel.stringValue = item.name
        kindLabel.stringValue = item.kind
        sizeLabel.stringValue = item.isDirectory ? "Folder" : DisplayFormat.bytes(item.size)
        modifiedLabel.stringValue = "Modified \(DisplayFormat.date(item.modificationDate))"
        let tagNames = item.tags.map { TagPalette.cleanName($0) }
        tagsLabel.stringValue = tagNames.isEmpty ? "" : "Tags: " + tagNames.joined(separator: ", ")
        pathLabel.stringValue = item.url.path
        pathLabel.toolTip = item.url.path

        placeholderIcon.contentTintColor = nil
        placeholderIcon.image = SystemSymbol.icon(for: item, size: 112)
        placeholderLabel.stringValue = item.name

        let previewIsVisible = view.window != nil && !view.isHiddenOrHasHiddenAncestor
        if !isAuditMode, !item.isDirectory, previewIsVisible {
            // Keep the cached icon on screen for the first frame; create or
            // update QLPreviewView after the selection paint settles.
            if currentPreviewURL == item.url, quickLookView != nil {
                placeholderView.isHidden = true
                quickLookView?.isHidden = false
                return
            }
            closePreviewIfNeeded()
            placeholderView.isHidden = false
            placeholderLabel.stringValue = item.name
            previewTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard let self, !Task.isCancelled, self.previewGeneration == generation else { return }
                self.startQuickLookIfPossible(for: item, generation: generation)
            }
        } else {
            closePreviewIfNeeded()
            placeholderView.isHidden = false
            placeholderLabel.stringValue = item.isDirectory ? "Folder" : item.name
        }
    }

    private func startQuickLookIfPossible(for item: FileItem, generation: Int) {
        guard !isAuditMode, !item.isDirectory, previewGeneration == generation,
              currentItems.count == 1, currentItems.first?.url == item.url,
              view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
        closePreviewIfNeeded()
        guard let qlView = makeQuickLookView() else { return }
        placeholderView.isHidden = true
        qlView.isHidden = false
        currentPreviewURL = item.url
        qlView.previewItem = item.url as NSURL
    }

    /// Creates the Quick Look view on demand. A closed QLPreviewView can be
    /// left in a deactivated state by Quick Look; setting a new preview item on
    /// that instance trips a framework assertion. Closing therefore discards
    /// the view and the next preview starts with a fresh one.
    private func makeQuickLookView() -> QLPreviewView? {
        if let quickLookView { return quickLookView }
        guard let qlView = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 280, height: 300), style: .normal) else {
            return nil
        }
        qlView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(qlView, positioned: .below, relativeTo: placeholderView)
        NSLayoutConstraint.activate([
            qlView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            qlView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            qlView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            qlView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor)
        ])
        qlView.isHidden = true
        quickLookView = qlView
        return qlView
    }

    /// QLPreviewView only tolerates close() after it has an active preview
    /// item. Closing an untouched view trips a Quick Look assertion.
    private func closePreviewIfNeeded() {
        previewTask?.cancel()
        previewTask = nil
        if let qlView = quickLookView {
            if currentPreviewURL != nil {
                qlView.close()
            }
            qlView.removeFromSuperview()
            quickLookView = nil
        }
        currentPreviewURL = nil
    }
}
