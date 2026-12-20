import AppKit

@MainActor
enum MainMenuBuilder {
    static func build(appDelegate: AppDelegate) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.autoenablesItems = true

        mainMenu.addItem(makeApplicationMenu(appDelegate: appDelegate))
        mainMenu.addItem(makeFileMenu(appDelegate: appDelegate))
        mainMenu.addItem(makeEditMenu())
        mainMenu.addItem(makeViewMenu())
        mainMenu.addItem(makeGoMenu())
        mainMenu.addItem(makeWindowMenu())
        return mainMenu
    }

    private static func item(
        _ title: String,
        _ action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = target
        return item
    }

    private static func makeApplicationMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Aster")

        menu.addItem(item("About Aster", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), key: ",", target: appDelegate))

        let servicesRoot = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesRoot.submenu = servicesMenu
        menu.addItem(servicesRoot)
        NSApp.servicesMenu = servicesMenu

        menu.addItem(.separator())
        menu.addItem(item("Hide Aster", #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option], target: NSApp))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item("Quit Aster", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        root.submenu = menu
        return root
    }

    private static func makeFileMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "File")

        menu.addItem(item("New Window", #selector(AppDelegate.newWindow(_:)), key: "n", target: appDelegate))
        menu.addItem(item("New Tab", #selector(AppDelegate.newTab(_:)), key: "t", target: appDelegate))
        menu.addItem(.separator())

        menu.addItem(item("Open", #selector(WorkspaceWindowController.openSelection(_:)), key: "o"))
        menu.addItem(item("Quick Look", #selector(WorkspaceWindowController.quickLookSelection(_:)), key: "y"))
        menu.addItem(.separator())

        menu.addItem(item("New Folder", #selector(WorkspaceWindowController.newFolder(_:)), key: "n", modifiers: [.command, .shift]))
        menu.addItem(item("Rename…", #selector(WorkspaceWindowController.renameSelection(_:))))
        menu.addItem(item("Duplicate", #selector(WorkspaceWindowController.duplicateSelection(_:)), key: "d"))
        menu.addItem(item("Get Info", #selector(WorkspaceWindowController.getInfo(_:)), key: "i"))
        menu.addItem(item("Copy Path", #selector(WorkspaceWindowController.copySelectedPaths(_:))))
        menu.addItem(item("Copy Windows Path", #selector(WorkspaceWindowController.copyWindowsPath(_:))))
        menu.addItem(.separator())

        menu.addItem(item("Move to Trash", #selector(WorkspaceWindowController.moveSelectionToTrash(_:)), key: "\u{8}", modifiers: [.command]))
        menu.addItem(.separator())

        menu.addItem(item("Copy to Other Pane", #selector(WorkspaceWindowController.copyToOtherPane(_:)), key: "c", modifiers: [.control, .option]))
        menu.addItem(item("Move to Other Pane", #selector(WorkspaceWindowController.moveToOtherPane(_:)), key: "m", modifiers: [.control, .option]))
        menu.addItem(.separator())

        menu.addItem(item("Add to Sidebar", #selector(WorkspaceWindowController.addCurrentFolderToSidebar(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), key: "w"))

        root.submenu = menu
        return root
    }

    private static func makeEditMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(item("Undo", Selector(("undo:")), key: "z"))
        menu.addItem(item("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", Selector(("cut:")), key: "x"))
        menu.addItem(item("Copy", #selector(WorkspaceWindowController.copy(_:)), key: "c"))
        menu.addItem(item("Paste", #selector(WorkspaceWindowController.paste(_:)), key: "v"))
        menu.addItem(item("Move Items Here", #selector(WorkspaceWindowController.moveItemsHere(_:)), key: "v", modifiers: [.command, .option]))
        menu.addItem(item("Select All", #selector(WorkspaceWindowController.selectAll(_:)), key: "a"))
        menu.addItem(.separator())
        menu.addItem(item("Find…", #selector(WorkspaceWindowController.focusSearch(_:)), key: "f"))

        root.submenu = menu
        return root
    }

    private static func makeViewMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "View")

        menu.addItem(item("as Icons", #selector(WorkspaceWindowController.showAsIcons(_:)), key: "1"))
        menu.addItem(item("as List", #selector(WorkspaceWindowController.showAsList(_:)), key: "2"))
        menu.addItem(.separator())
        menu.addItem(item("Toggle Split", #selector(WorkspaceWindowController.toggleSplit(_:)), key: "\\"))
        menu.addItem(item("Switch Active Pane", #selector(WorkspaceWindowController.switchPane(_:)), key: "\\", modifiers: [.command, .shift]))
        menu.addItem(item("Hide Sidebar", #selector(WorkspaceWindowController.toggleSidebar(_:)), key: "s", modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Refresh", #selector(WorkspaceWindowController.refresh(_:)), key: "r"))
        menu.addItem(item("Show Hidden Files", #selector(WorkspaceWindowController.toggleHiddenFiles(_:))))
        menu.addItem(item("Windows-Style Paths", #selector(WorkspaceWindowController.togglePathStyle(_:)), key: "p", modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Transfers", #selector(WorkspaceWindowController.showTransfers(_:)), key: "0"))

        root.submenu = menu
        return root
    }

    private static func makeGoMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Go")

        menu.addItem(item("Back", #selector(WorkspaceWindowController.goBack(_:)), key: "["))
        menu.addItem(item("Forward", #selector(WorkspaceWindowController.goForward(_:)), key: "]"))
        menu.addItem(item("Enclosing Folder", #selector(WorkspaceWindowController.goUp(_:)), key: "\u{F700}"))
        menu.addItem(.separator())
        menu.addItem(item("Home", #selector(WorkspaceWindowController.goHome(_:)), key: "h", modifiers: [.command, .shift]))
        menu.addItem(item("Desktop", #selector(WorkspaceWindowController.goDesktop(_:)), key: "d", modifiers: [.command, .shift]))
        menu.addItem(item("Documents", #selector(WorkspaceWindowController.goDocuments(_:)), key: "o", modifiers: [.command, .shift]))
        menu.addItem(item("Downloads", #selector(WorkspaceWindowController.goDownloads(_:)), key: "l", modifiers: [.command, .option]))
        menu.addItem(item("Applications", #selector(WorkspaceWindowController.goApplications(_:)), key: "a", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Go to Folder…", #selector(WorkspaceWindowController.goToFolder(_:)), key: "g", modifiers: [.command, .shift]))

        root.submenu = menu
        return root
    }

    private static func makeWindowMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Window")

        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Show Previous Tab", #selector(NSWindow.selectPreviousTab(_:)), key: "[", modifiers: [.command, .shift]))
        menu.addItem(item("Show Next Tab", #selector(NSWindow.selectNextTab(_:)), key: "]", modifiers: [.command, .shift]))
        menu.addItem(item("Move Tab to New Window", #selector(NSWindow.moveTabToNewWindow(_:))))
        menu.addItem(item("Merge All Windows", #selector(NSWindow.mergeAllWindows(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), target: NSApp))
        NSApp.windowsMenu = menu

        root.submenu = menu
        return root
    }
}
