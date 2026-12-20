import AppKit
import AsterCore

/// Clean editable address bar. It shows the real Mac path as clickable
/// breadcrumb segments, never a drive letter or backslash. Clicking the bar,
/// the Edit Path button or pressing Command-L switches to a text field that
/// accepts real paths and `~`.
final class PathBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    var onInvalidInput: ((String) -> Void)?

    private let scrollView = PathBreadcrumbScrollView()
    private let stackView = PathBreadcrumbStackView()
    private let addressField = NSTextField()
    private let editButton = NSButton()

    var isEditing: Bool { isEditingAddress }

    private var currentURL: URL?
    private var lastBreadcrumbs: [PathSegment] = []
    private var segmentURLs: [URL] = []
    private var isEditingAddress = false
    private var finishedEditing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 2
        stackView.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stackView.onBackgroundClick = { [weak self] in self?.beginEditing() }
        stackView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        let documentView = PathBreadcrumbDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.onBackgroundClick = { [weak self] in self?.beginEditing() }
        documentView.addSubview(stackView)
        scrollView.documentView = documentView
        scrollView.onBackgroundClick = { [weak self] in self?.beginEditing() }

        addressField.translatesAutoresizingMaskIntoConstraints = false
        addressField.isBordered = false
        addressField.isBezeled = false
        addressField.drawsBackground = false
        addressField.focusRingType = .none
        addressField.font = .systemFont(ofSize: 13)
        addressField.textColor = .labelColor
        addressField.placeholderString = "/Users/you/Documents"
        addressField.delegate = self
        addressField.isHidden = true
        addressField.cell?.usesSingleLineMode = true
        addressField.cell?.isScrollable = true
        addressField.cell?.wraps = false

        editButton.translatesAutoresizingMaskIntoConstraints = false
        editButton.isBordered = false
        editButton.bezelStyle = .inline
        editButton.image = NSImage(systemSymbolName: "pencil.line", accessibilityDescription: "Edit path")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        editButton.contentTintColor = .secondaryLabelColor
        editButton.toolTip = "Edit Path (⌘L)"
        editButton.target = self
        editButton.action = #selector(editButtonClicked)
        editButton.setButtonType(.momentaryChange)

        addSubview(scrollView)
        addSubview(addressField)
        addSubview(editButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            scrollView.trailingAnchor.constraint(equalTo: editButton.leadingAnchor, constant: -2),

            editButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            editButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 22),
            editButton.heightAnchor.constraint(equalToConstant: 22),

            addressField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            addressField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            addressField.centerYAnchor.constraint(equalTo: centerYAnchor),

            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stackView.centerYAnchor.constraint(equalTo: documentView.centerYAnchor),
            stackView.heightAnchor.constraint(equalToConstant: 26)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 30)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.55).cgColor
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.8).cgColor
    }

    /// Updates the shown folder and rebuilds clickable breadcrumb segments.
    func update(url: URL, breadcrumbs: [PathSegment]) {
        currentURL = url
        lastBreadcrumbs = breadcrumbs
        guard !isEditingAddress else { return }
        rebuildBreadcrumbs(breadcrumbs)
        editButton.isHidden = false
        scrollView.isHidden = false
        addressField.isHidden = true
        scrollToEnd()
    }

    private func rebuildBreadcrumbs(_ segments: [PathSegment]) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        segmentURLs = segments.map(\.url)

        let chevronConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevronConfiguration)

        for (index, segment) in segments.enumerated() {
            if index > 0 {
                let separator = NSImageView()
                separator.image = chevron
                separator.contentTintColor = .tertiaryLabelColor
                separator.translatesAutoresizingMaskIntoConstraints = false
                separator.widthAnchor.constraint(equalToConstant: 10).isActive = true
                separator.heightAnchor.constraint(equalToConstant: 14).isActive = true
                stackView.addArrangedSubview(separator)
            }
            let button = NSButton(title: segment.title, target: self, action: #selector(segmentClicked(_:)))
            button.isBordered = false
            button.bezelStyle = .inline
            button.font = .systemFont(ofSize: 13, weight: index == segments.count - 1 ? .semibold : .regular)
            button.contentTintColor = index == segments.count - 1 ? .labelColor : .secondaryLabelColor
            button.tag = index
            button.toolTip = segment.url.path
            button.setButtonType(.momentaryChange)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            stackView.addArrangedSubview(button)
        }
        stackView.layoutSubtreeIfNeeded()
        scrollView.layoutSubtreeIfNeeded()
        scrollToEnd()
    }

    private func scrollToEnd() {
        guard let documentView = scrollView.documentView else { return }
        stackView.layoutSubtreeIfNeeded()
        documentView.layoutSubtreeIfNeeded()
        let documentWidth = max(documentView.frame.width, stackView.fittingSize.width)
        let clipWidth = scrollView.contentView.bounds.width
        let maxX = max(0, documentWidth - clipWidth)
        scrollView.contentView.scroll(to: NSPoint(x: maxX, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    override func layout() {
        super.layout()
        if !isEditingAddress {
            scrollToEnd()
        }
    }

    @objc private func segmentClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < segmentURLs.count else { return }
        onNavigate?(segmentURLs[sender.tag])
    }

    @objc private func editButtonClicked() {
        beginEditing()
    }

    /// Switches the bar to text editing with the real Mac path selected.
    @objc func beginEditing() {
        guard let currentURL, !isEditingAddress else { return }
        isEditingAddress = true
        finishedEditing = false
        addressField.stringValue = currentURL.path
        scrollView.isHidden = true
        editButton.isHidden = true
        addressField.isHidden = false
        window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard isEditingAddress, !finishedEditing else { return }
        // Focus moved elsewhere without Return: keep the current folder and
        // restore breadcrumbs.
        endEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitEditing()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endEditing()
            return true
        }
        return false
    }

    private func commitEditing() {
        guard let baseURL = currentURL else {
            endEditing()
            return
        }
        let input = addressField.stringValue
        let result = PathInputResolver.resolve(
            input,
            relativeTo: baseURL,
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        )
        switch result {
        case .success(let url):
            finishedEditing = true
            addressField.isHidden = true
            isEditingAddress = false
            scrollView.isHidden = false
            editButton.isHidden = false
            window?.makeFirstResponder(nil)
            onNavigate?(url)
        case .failure(let error):
            NSSound.beep()
            let message = error.errorDescription ?? "That path cannot be opened."
            onInvalidInput?(message)
            window?.makeFirstResponder(addressField)
            addressField.currentEditor()?.selectAll(nil)
        }
    }

    private func endEditing() {
        isEditingAddress = false
        addressField.isHidden = true
        scrollView.isHidden = false
        editButton.isHidden = false
        if window?.firstResponder === addressField.currentEditor() || window?.firstResponder === addressField {
            window?.makeFirstResponder(nil)
        }
        if !lastBreadcrumbs.isEmpty {
            rebuildBreadcrumbs(lastBreadcrumbs)
        } else if let currentURL {
            rebuildBreadcrumbs(PathBreadcrumb.segments(for: currentURL) { root in
                Self.volumeName(for: root)
            })
        }
    }

    static func volumeName(for url: URL) -> String {
        if let values = try? url.resourceValues(forKeys: [.volumeNameKey]), let name = values.volumeName, !name.isEmpty {
            return name
        }
        return "Macintosh HD"
    }
}

private final class PathBreadcrumbScrollView: NSScrollView {
    var onBackgroundClick: (() -> Void)?

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}

private final class PathBreadcrumbStackView: NSStackView {
    var onBackgroundClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}

private final class PathBreadcrumbDocumentView: NSView {
    var onBackgroundClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}
