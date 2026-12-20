import AppKit
import AsterCore

/// Builds the Sort By menu used by the toolbar, the status-bar control, the
/// View menu and context menus so every entry stays in sync.
@MainActor
enum SortMenuBuilder {
    static func build(
        order: FileSortOrder,
        target: AnyObject,
        fieldAction: Selector,
        ascendingAction: Selector,
        descendingAction: Selector,
        foldersFirstAction: Selector,
        defaultAction: Selector?,
        viewOptionsAction: Selector?
    ) -> NSMenu {
        let menu = NSMenu(title: "Sort By")
        menu.autoenablesItems = false

        for field in SortField.allCases {
            let item = NSMenuItem(title: field.title, action: fieldAction, keyEquivalent: "")
            item.target = target
            item.representedObject = field.rawValue
            item.state = field == order.field ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let ascending = NSMenuItem(title: "Ascending", action: ascendingAction, keyEquivalent: "")
        ascending.target = target
        ascending.state = order.ascending ? .on : .off
        menu.addItem(ascending)

        let descending = NSMenuItem(title: "Descending", action: descendingAction, keyEquivalent: "")
        descending.target = target
        descending.state = order.ascending ? .off : .on
        menu.addItem(descending)

        menu.addItem(.separator())

        let folders = NSMenuItem(title: "Folders on Top", action: foldersFirstAction, keyEquivalent: "")
        folders.target = target
        folders.state = order.foldersFirst ? .on : .off
        menu.addItem(folders)

        if let defaultAction {
            menu.addItem(.separator())
            let useDefault = NSMenuItem(title: "Use “\(order.field.title)” as Default for New Folders", action: defaultAction, keyEquivalent: "")
            useDefault.target = target
            menu.addItem(useDefault)
        }

        if let viewOptionsAction {
            let options = NSMenuItem(title: "Show View Options…", action: viewOptionsAction, keyEquivalent: "j")
            options.keyEquivalentModifierMask = [.command]
            options.target = target
            menu.addItem(options)
        }

        return menu
    }
}
