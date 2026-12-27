import AppKit
import AsterCore

/// Clean editable address bar. It shows the real Mac path as clickable
/// breadcrumb segments, never a drive letter or backslash. Long paths keep the
/// current folder visible and collapse leading folders into an ellipsis menu.
/// Clicking the bar, the Edit Path button or pressing Command-L switches to a
/// text field that accepts real paths and `~`.
final class PathBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    var onInvalidInput: ((String) -> Void)?

    private let crumbClip = NSView()
    private let crumbStack = NSStackView()
    private let addressField = NSTextField()
    private let editButton = NSButton()
    private var glassView: NSView?

    var isEditing: Bool { isEditingAddress }

    private var currentURL: URL?
    private var lastBreadcrumbs: [PathSegment] = []
    private var segmentURLs: [URL] = []
    private var isEditingAddress = false
    private var finishedEditing = false
    private var lastLayoutWidth: CGFloat = 0
    private var currentPlan: BreadcrumbPlan?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        glassView = GlassSurface.install(in: self, cornerRadius: 10, interactive: true)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        crumbStack.orientation = .horizontal
        crumbStack.alignment = .centerY
        crumbStack.spacing = 2
        crumbStack.distribution = .fill
        crumbStack.translatesAutoresizingMaskIntoConstraints = false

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
        addressField.setAccessibilityLabel("Path")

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
        editButton.setAccessibilityLabel("Edit Path")

        // The crumb strip sits in a clipping container whose width is tied to
        // the available titlebar space. Its intrinsic width never propagates
        // out to the titlebar accessory, so a long path can never stop the
        // window from resizing narrower.
        crumbClip.translatesAutoresizingMaskIntoConstraints = false
        crumbClip.wantsLayer = true
        crumbClip.layer?.masksToBounds = true
        addSubview(crumbClip)
        crumbClip.addSubview(crumbStack)
        addSubview(addressField)
        addSubview(editButton)

        NSLayoutConstraint.activate([
            crumbClip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            crumbClip.trailingAnchor.constraint(equalTo: editButton.leadingAnchor, constant: -4),
            crumbClip.topAnchor.constraint(equalTo: topAnchor),
            crumbClip.bottomAnchor.constraint(equalTo: bottomAnchor),
            crumbStack.leadingAnchor.constraint(equalTo: crumbClip.leadingAnchor),
            crumbStack.centerYAnchor.constraint(equalTo: crumbClip.centerYAnchor),
            crumbStack.heightAnchor.constraint(lessThanOrEqualTo: crumbClip.heightAnchor),

            editButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            editButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 22),
            editButton.heightAnchor.constraint(equalToConstant: 18),

            addressField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            addressField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            addressField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        if !isEditingAddress {
            beginEditing()
        }
    }

    private func updateColors() {
        if glassView != nil {
            layer?.cornerRadius = 10
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            layer?.borderColor = nil
            return
        }
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.55).cgColor
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.8).cgColor
    }

    /// Updates the shown folder and rebuilds clickable breadcrumb segments.
    func update(url: URL, breadcrumbs: [PathSegment]) {
        if currentURL == url, lastBreadcrumbs == breadcrumbs, !isEditingAddress, !crumbStack.arrangedSubviews.isEmpty {
            return
        }
        currentURL = url
        lastBreadcrumbs = breadcrumbs
        guard !isEditingAddress else { return }
        rebuildBreadcrumbs()
        editButton.isHidden = false
        crumbClip.isHidden = false
        crumbStack.isHidden = false
        addressField.isHidden = true
    }

    override func layout() {
        super.layout()
        guard !isEditingAddress else { return }
        if abs(bounds.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = bounds.width
            rebuildBreadcrumbs()
        }
    }

    private func makeSegmentButton(title: String, index: Int) -> NSButton {
        let isCurrent = index == lastBreadcrumbs.count - 1
        let button = NSButton(title: title, target: self, action: #selector(segmentClicked(_:)))
        button.isBordered = false
        button.bezelStyle = .inline
        button.font = .systemFont(ofSize: 13, weight: isCurrent ? .semibold : .regular)
        button.contentTintColor = isCurrent ? .labelColor : .secondaryLabelColor
        button.tag = index
        button.toolTip = index < lastBreadcrumbs.count ? lastBreadcrumbs[index].url.path : title
        button.setButtonType(.momentaryChange)
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.wraps = false
        button.cell?.isScrollable = false
        button.cell?.truncatesLastVisibleLine = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        button.sizeToFit()
        return button
    }

    private func rebuildBreadcrumbs() {
        for view in crumbStack.arrangedSubviews {
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        segmentURLs = lastBreadcrumbs.map(\.url)
        guard !lastBreadcrumbs.isEmpty else {
            currentPlan = nil
            return
        }

        let available = max(40, bounds.width - 40)
        let buttons = lastBreadcrumbs.enumerated().map { index, segment in
            makeSegmentButton(title: segment.title, index: index)
        }
        let naturalWidths = buttons.map { Double(ceil($0.fittingSize.width)) }
        let plan = LayoutMath.breadcrumbPlan(segmentWidths: naturalWidths, availableWidth: Double(available))
        currentPlan = plan
        let ellipsisWidth: CGFloat = 26
        let chevronWidth: CGFloat = 8

        let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))

        func addSeparator() {
            let separator = NSImageView()
            separator.image = chevron
            separator.contentTintColor = .tertiaryLabelColor
            separator.translatesAutoresizingMaskIntoConstraints = false
            separator.widthAnchor.constraint(equalToConstant: chevronWidth).isActive = true
            separator.heightAnchor.constraint(equalToConstant: 14).isActive = true
            crumbStack.addArrangedSubview(separator)
        }

        if plan.showsEllipsis {
            if !crumbStack.arrangedSubviews.isEmpty {
                addSeparator()
            }
            let hiddenCount = plan.visibleStartIndex
            let ellipsis = NSButton(title: "…", target: self, action: #selector(ellipsisClicked(_:)))
            ellipsis.isBordered = false
            ellipsis.bezelStyle = .inline
            ellipsis.font = .systemFont(ofSize: 13, weight: .semibold)
            ellipsis.contentTintColor = .secondaryLabelColor
            ellipsis.setButtonType(.momentaryChange)
            ellipsis.toolTip = hiddenCount == 1 ? "Show 1 hidden folder" : "Show \(hiddenCount) hidden folders"
            ellipsis.setAccessibilityLabel(ellipsis.toolTip ?? "Hidden path folders")
            ellipsis.translatesAutoresizingMaskIntoConstraints = false
            ellipsis.widthAnchor.constraint(equalToConstant: ellipsisWidth).isActive = true
            crumbStack.addArrangedSubview(ellipsis)
        }

        for index in plan.visibleStartIndex..<lastBreadcrumbs.count {
            if !crumbStack.arrangedSubviews.isEmpty {
                addSeparator()
            }
            let button = buttons[index]
            let isLast = index == lastBreadcrumbs.count - 1
            let width = isLast ? plan.lastWidth : naturalWidths[index]
            button.widthAnchor.constraint(equalToConstant: CGFloat(max(24, width))).isActive = true
            crumbStack.addArrangedSubview(button)
        }
    }

    @objc private func ellipsisClicked(_ sender: NSButton) {
        guard let plan = currentPlan, plan.visibleStartIndex > 0 else { return }
        let menu = NSMenu(title: "Hidden Folders")
        menu.autoenablesItems = false
        for index in 0..<plan.visibleStartIndex where index < lastBreadcrumbs.count {
            let item = NSMenuItem(
                title: lastBreadcrumbs[index].title,
                action: #selector(hiddenSegmentChosen(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = index
            item.toolTip = lastBreadcrumbs[index].url.path
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func hiddenSegmentChosen(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int,
              index >= 0, index < segmentURLs.count else { return }
        onNavigate?(segmentURLs[index])
    }

    @objc private func segmentClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < segmentURLs.count else { return }
        onNavigate?(segmentURLs[sender.tag])
    }

    var auditCurrentPath: String? { currentURL?.path }
    var auditIsEditing: Bool { isEditingAddress }
    var auditBreadcrumbCount: Int { segmentURLs.count }
    var auditBreadcrumbPaths: [String] { segmentURLs.map(\.path) }

    @discardableResult
    func auditJump(toBreadcrumbIndex index: Int) -> Bool {
        guard index >= 0, index < segmentURLs.count else { return false }
        onNavigate?(segmentURLs[index])
        return true
    }

    @discardableResult
    func auditSubmitPath(_ path: String) -> Bool {
        guard !isEditingAddress, currentURL != nil else { return false }
        beginEditing()
        addressField.stringValue = path
        commitEditing()
        return true
    }

    func auditCancelEditing() {
        if isEditingAddress { endEditing() }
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
        crumbClip.isHidden = true
        crumbStack.isHidden = true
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
            crumbClip.isHidden = false
            crumbStack.isHidden = false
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
        crumbClip.isHidden = false
        crumbStack.isHidden = false
        editButton.isHidden = false
        if window?.firstResponder === addressField.currentEditor() || window?.firstResponder === addressField {
            window?.makeFirstResponder(nil)
        }
        lastLayoutWidth = bounds.width
        rebuildBreadcrumbs()
    }

    private static let volumeNameLock = NSLock()
    private static var volumeNameCache: [String: String] = [:]

    static func volumeName(for url: URL) -> String {
        let key = url.standardizedFileURL.path
        volumeNameLock.lock()
        if let cached = volumeNameCache[key] {
            volumeNameLock.unlock()
            return cached
        }
        volumeNameLock.unlock()
        let resolved: String
        if let values = try? url.resourceValues(forKeys: [.volumeNameKey]), let name = values.volumeName, !name.isEmpty {
            resolved = name
        } else {
            resolved = "Macintosh HD"
        }
        volumeNameLock.lock()
        if volumeNameCache.count > 64 { volumeNameCache.removeAll(keepingCapacity: true) }
        volumeNameCache[key] = resolved
        volumeNameLock.unlock()
        return resolved
    }
}
