import AppKit
import Combine
import Foundation
import AsterCore

@MainActor
final class SidebarViewController: NSViewController {
    var onOpen: ((URL) -> Void)?

    private let favorites: FavoritesStore
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let contextMenu = NSMenu()

    private var rows: [SidebarRow] = []
    private var volumes: [VolumeItem] = []
    private var cancellables = Set<AnyCancellable>()

    private enum SidebarRow {
        case section(String)
        case favorite(FavoriteItem)
        case volume(VolumeItem)
    }

    init(favorites: FavoritesStore) {
        self.favorites = favorites
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        view = effect

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        effect.addSubview(scrollView)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        column.width = 200
        column.minWidth = 120
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .sourceList
        tableView.selectionHighlightStyle = .sourceList
        tableView.backgroundColor = .clear
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.floatsGroupRows = false
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityLabel("Sidebar")
        tableView.autoresizingMask = [.width]

        scrollView.documentView = tableView
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: effect.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])

        contextMenu.delegate = self
        contextMenu.autoenablesItems = false
        tableView.menu = contextMenu
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        favorites.$favorites
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildRows() }
            .store(in: &cancellables)

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.publisher(for: NSWorkspace.didMountNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadVolumes() }
            .store(in: &cancellables)
        workspaceCenter.publisher(for: NSWorkspace.didUnmountNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadVolumes() }
            .store(in: &cancellables)

        reloadVolumes()
    }

    private func reloadVolumes() {
        // Probing mounted and network volumes can be slow. Never block the UI.
        Task { [weak self] in
            let mounted = await Task.detached(priority: .utility) {
                VolumeService.mountedVolumes()
            }.value
            guard let self else { return }
            self.volumes = mounted
            self.rebuildRows()
        }
    }

    private func rebuildRows() {
        var built: [SidebarRow] = []
        built.append(.section("Favorites"))
        built.append(contentsOf: favorites.favorites.map(SidebarRow.favorite))
        if !volumes.isEmpty {
            built.append(.section("Locations"))
            built.append(contentsOf: volumes.map(SidebarRow.volume))
        }
        rows = built
        tableView.reloadData()
    }

    private func volumeSymbol(for volume: VolumeItem) -> String {
        if !volume.isLocal { return "network" }
        if volume.isRemovable || volume.isEjectable { return "externaldrive" }
        if volume.url.path == "/" { return "internaldrive" }
        return "opticaldiscdrive"
    }

    private func volumeToolTip(_ volume: VolumeItem) -> String {
        var parts = [volume.name, volume.url.path]
        if volume.isReadOnly { parts.append("Read-only") }
        if let available = volume.availableCapacity {
            parts.append("\(DisplayFormat.bytes(available)) available")
        }
        if !volume.isLocal { parts.append("Network location") }
        return parts.joined(separator: " · ")
    }
}

extension SidebarViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        if case .section = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        if case .section = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 28 }
        if case .section = rows[row] { return 30 }
        return 28
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .section(let title):
            let cell = (tableView.makeView(withIdentifier: SidebarSectionCellView.identifier, owner: self) as? SidebarSectionCellView)
                ?? SidebarSectionCellView(frame: .zero)
            cell.title.stringValue = title.uppercased()
            return cell

        case .favorite(let favorite):
            let cell = (tableView.makeView(withIdentifier: SidebarCellView.identifier, owner: self) as? SidebarCellView)
                ?? SidebarCellView(frame: .zero)
            cell.configure(title: favorite.name, symbolName: favorite.symbolName, toolTip: favorite.url.path)
            return cell

        case .volume(let volume):
            let cell = (tableView.makeView(withIdentifier: SidebarCellView.identifier, owner: self) as? SidebarCellView)
                ?? SidebarCellView(frame: .zero)
            cell.configure(title: volume.name, symbolName: volumeSymbol(for: volume), toolTip: volumeToolTip(volume))
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let selected = tableView.selectedRow
        guard rows.indices.contains(selected), let tableView = notification.object as? NSTableView else { return }
        let url: URL?
        switch rows[selected] {
        case .favorite(let favorite): url = favorite.url
        case .volume(let volume): url = volume.url
        case .section: url = nil
        }
        tableView.deselectAll(nil)
        if let url {
            onOpen?(url)
        }
    }
}

extension SidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard rows.indices.contains(clicked) else { return }

        switch rows[clicked] {
        case .favorite(let favorite) where !favorite.isBuiltIn:
            let item = NSMenuItem(title: "Remove “\(favorite.name)” from Sidebar", action: #selector(removeFavoriteFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = favorite.id
            menu.addItem(item)

        case .volume(let volume) where volume.isEjectable || !volume.isLocal:
            let title = volume.isLocal ? "Eject “\(volume.name)”" : "Disconnect “\(volume.name)”"
            let item = NSMenuItem(title: title, action: #selector(ejectVolumeFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = volume.url
            menu.addItem(item)

        default:
            break
        }
    }

    @objc private func removeFavoriteFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        favorites.remove(id: id)
    }

    @objc private func ejectVolumeFromMenu(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Couldn’t Eject “\(DisplayFormat.folderName(for: url))”"
            alert.informativeText = "Close files or stop transfers using this volume, then try again.\n\n\(error.localizedDescription)"
            alert.addButton(withTitle: "OK")
            if let window = view.window, window.attachedSheet == nil {
                alert.beginSheetModal(for: window, completionHandler: nil)
            } else {
                alert.runModal()
            }
        }
    }
}
