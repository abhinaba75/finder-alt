import AppKit
import AsterCore

/// Builds the standard macOS menu bar. Most commands use the responder chain,
/// so they reach the focused pane or the owning workspace window.
@MainActor
enum MainMenuBuilder {
    static func build(appDelegate: AppDelegate) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(makeAppMenu(appDelegate: appDelegate))
        mainMenu.addItem(makeFileMenu(appDelegate: appDelegate))
        mainMenu.addItem(makeEditMenu())
        mainMenu.addItem(makeViewMenu())
        mainMenu.addItem(makeGoMenu())
        mainMenu.addItem(makeWindowMenu(appDelegate: appDelegate))
        return mainMenu
    }

    private static func item(_ title: String, _ action: Selector?, key: String = "", modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = modifiers
        return menuItem
    }

    private static func makeAppMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let appItem = NSMenuItem()
        let menu = NSMenu(title: "Aster")

        menu.addItem(item("About Aster", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), key: ""))
        menu.addItem(.separator())

        let settings = item("Settings…", #selector(AppDelegate.showSettings(_:)), key: ",")
        settings.target = appDelegate
        menu.addItem(settings)
        menu.addItem(.separator())

        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(servicesItem)
        menu.addItem(.separator())

        menu.addItem(item("Hide Aster", #selector(NSApplication.hide(_:)), key: "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), key: ""))
        menu.addItem(.separator())
        menu.addItem(item("Quit Aster", #selector(NSApplication.terminate(_:)), key: "q"))

        appItem.submenu = menu
        return appItem
    }

    private static func makeFileMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let fileItem = NSMenuItem()
        let menu = NSMenu(title: "File")

        let newWindow = item("New Window", #selector(AppDelegate.newWindow(_:)), key: "n")
        newWindow.target = appDelegate
        menu.addItem(newWindow)
        let newTab = item("New Tab", #selector(AppDelegate.newTab(_:)), key: "t")
        newTab.target = appDelegate
        menu.addItem(newTab)
        menu.addItem(item("New Folder", #selector(WorkspaceWindowController.newFolder(_:)), key: "n", modifiers: [.command, .shift]))
        menu.addItem(.separator())

        menu.addItem(item("Open", #selector(WorkspaceWindowController.openSelection(_:)), key: "o"))
        menu.addItem(item("Quick Look", #selector(WorkspaceWindowController.quickLookSelection(_:)), key: "y"))
        menu.addItem(item("Convert Selection…", #selector(WorkspaceWindowController.convertSelection(_:)), key: ""))
        let toolsItem = NSMenuItem(title: "Tools", action: nil, keyEquivalent: "")
        let toolsMenu = NSMenu(title: "Tools")
        let mergeOrderItem = item("Edit Merge Order…", #selector(WorkspaceWindowController.editMergeOrder(_:)), key: "")
        mergeOrderItem.representedObject = EditorToolID.mergeOrder.toggleKey
        toolsMenu.addItem(mergeOrderItem)
        toolsMenu.addItem(.separator())
        let clipVideoItem = item("Clip Video…", #selector(WorkspaceWindowController.clipVideo(_:)), key: "")
        clipVideoItem.representedObject = EditorToolID.videoClip.toggleKey
        toolsMenu.addItem(clipVideoItem)
        let cropVideoItem = item("Crop Video…", #selector(WorkspaceWindowController.cropVideo(_:)), key: "")
        cropVideoItem.representedObject = EditorToolID.videoCrop.toggleKey
        toolsMenu.addItem(cropVideoItem)
        toolsMenu.addItem(.separator())
        let signPDFItem = item("Sign PDF…", #selector(WorkspaceWindowController.signPDF(_:)), key: "")
        signPDFItem.representedObject = EditorToolID.pdfSign.toggleKey
        toolsMenu.addItem(signPDFItem)
        let pageEditorItem = item("Edit PDF Pages…", #selector(WorkspaceWindowController.editPDFPages(_:)), key: "")
        pageEditorItem.representedObject = EditorToolID.pdfPages.toggleKey
        toolsMenu.addItem(pageEditorItem)
        let nupItem = item("PDF N-up and Print Studio…", #selector(WorkspaceWindowController.pdfNUp(_:)), key: "")
        nupItem.representedObject = EditorToolID.pdfNup.toggleKey
        toolsMenu.addItem(nupItem)
        let finishPDFItem = item("Finish PDF…", #selector(WorkspaceWindowController.finishPDF(_:)), key: "")
        finishPDFItem.representedObject = EditorToolID.pdfFinishing.toggleKey
        toolsMenu.addItem(finishPDFItem)
        toolsMenu.addItem(.separator())
        let printStudioItem = item("Spreadsheet Print Studio…", #selector(WorkspaceWindowController.openPrintStudio(_:)), key: "")
        printStudioItem.representedObject = EditorToolID.printStudio.toggleKey
        toolsMenu.addItem(printStudioItem)
        toolsMenu.addItem(.separator())
        let ocrItem = item("Recognize Text…", #selector(WorkspaceWindowController.recognizeText(_:)), key: "")
        ocrItem.representedObject = EditorToolID.ocr.toggleKey
        toolsMenu.addItem(ocrItem)
        toolsItem.submenu = toolsMenu
        menu.addItem(toolsItem)
        menu.addItem(item("Eject", #selector(WorkspaceWindowController.ejectVolume(_:)), key: "e"))
        menu.addItem(.separator())

        menu.addItem(item("Rename", #selector(WorkspaceWindowController.renameSelection(_:)), key: ""))
        menu.addItem(item("Duplicate", #selector(WorkspaceWindowController.duplicateSelection(_:)), key: "d"))
        menu.addItem(item("Compress", #selector(WorkspaceWindowController.compressSelection(_:)), key: ""))
        menu.addItem(.separator())

        menu.addItem(item("Move to Trash", #selector(WorkspaceWindowController.moveSelectionToTrash(_:)), key: "\u{8}"))
        menu.addItem(item("Delete Immediately…", #selector(WorkspaceWindowController.deleteSelectionImmediately(_:)), key: "\u{8}", modifiers: [.command, .option]))
        menu.addItem(.separator())

        menu.addItem(item("Get Info", #selector(WorkspaceWindowController.getInfoSelection(_:)), key: "i"))
        menu.addItem(item("Reveal in Finder", #selector(WorkspaceWindowController.revealSelectionInFinder(_:)), key: "r", modifiers: [.command, .shift]))
        menu.addItem(item("Copy Path", #selector(WorkspaceWindowController.copySelectionPath(_:)), key: "c", modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), key: "w"))

        fileItem.submenu = menu
        return fileItem
    }

    private static func makeEditMenu() -> NSMenuItem {
        let editItem = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(item("Undo", #selector(WorkspaceWindowController.undoAction(_:)), key: "z"))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(WorkspaceWindowController.cut(_:)), key: "x"))
        menu.addItem(item("Copy", #selector(WorkspaceWindowController.copy(_:)), key: "c"))
        menu.addItem(item("Paste", #selector(WorkspaceWindowController.paste(_:)), key: "v"))
        menu.addItem(item("Move Items Here", #selector(WorkspaceWindowController.pasteMoveSelection(_:)), key: "v", modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), key: "a"))
        menu.addItem(.separator())
        menu.addItem(item("Find", #selector(WorkspaceWindowController.focusSearch(_:)), key: "f"))

        editItem.submenu = menu
        return editItem
    }

    private static func makeViewMenu() -> NSMenuItem {
        let viewItem = NSMenuItem()
        let menu = NSMenu(title: "View")

        menu.addItem(item("as Icons", #selector(WorkspaceWindowController.viewAsIcons(_:)), key: "1"))
        menu.addItem(item("as List", #selector(WorkspaceWindowController.viewAsList(_:)), key: "2"))
        menu.addItem(item("as Columns", #selector(WorkspaceWindowController.viewAsColumns(_:)), key: "3"))
        menu.addItem(item("as Gallery", #selector(WorkspaceWindowController.viewAsGallery(_:)), key: "4"))
        menu.addItem(.separator())

        let sortItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        let sortMenu = NSMenu(title: "Sort By")
        for field in SortField.allCases {
            let fieldItem = NSMenuItem(title: field.title, action: #selector(WorkspaceWindowController.sortFieldChosen(_:)), keyEquivalent: "")
            fieldItem.representedObject = field.rawValue
            sortMenu.addItem(fieldItem)
        }
        sortMenu.addItem(.separator())
        sortMenu.addItem(item("Ascending", #selector(WorkspaceWindowController.sortAscendingChosen(_:)), key: ""))
        sortMenu.addItem(item("Descending", #selector(WorkspaceWindowController.sortDescendingChosen(_:)), key: ""))
        sortMenu.addItem(.separator())
        sortMenu.addItem(item("Folders on Top", #selector(WorkspaceWindowController.sortFoldersFirstToggled(_:)), key: ""))
        sortMenu.addItem(.separator())
        sortMenu.addItem(item("Use Sort as Default for New Folders", #selector(WorkspaceWindowController.sortUseAsDefaultChosen(_:)), key: ""))
        sortItem.submenu = sortMenu
        menu.addItem(sortItem)

        menu.addItem(item("Show View Options…", #selector(WorkspaceWindowController.showViewOptions(_:)), key: "j"))
        menu.addItem(.separator())

        menu.addItem(item("Show Sidebar", #selector(WorkspaceWindowController.toggleSidebar(_:)), key: "s", modifiers: [.command, .option]))
        menu.addItem(item("Show Preview Pane", #selector(WorkspaceWindowController.togglePreviewPane(_:)), key: "p", modifiers: [.command, .option]))
        menu.addItem(item("Show Hidden Files", #selector(WorkspaceWindowController.toggleHiddenFiles(_:)), key: ".", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), key: "f", modifiers: [.command, .control]))

        viewItem.submenu = menu
        return viewItem
    }

    private static func makeGoMenu() -> NSMenuItem {
        let goItem = NSMenuItem()
        let menu = NSMenu(title: "Go")

        menu.addItem(item("Back", #selector(WorkspaceWindowController.goBack(_:)), key: "["))
        menu.addItem(item("Forward", #selector(WorkspaceWindowController.goForward(_:)), key: "]"))
        menu.addItem(item("Enclosing Folder", #selector(WorkspaceWindowController.goEnclosingFolder(_:)), key: "\u{F700}"))
        menu.addItem(.separator())
        menu.addItem(item("Go to Folder…", #selector(WorkspaceWindowController.goToFolder(_:)), key: "g", modifiers: [.command, .shift]))
        menu.addItem(item("Edit Path", #selector(WorkspaceWindowController.focusPathBar(_:)), key: "l"))
        menu.addItem(.separator())
        menu.addItem(item("Home", #selector(WorkspaceWindowController.goHomeFolder(_:)), key: "h", modifiers: [.command, .shift]))
        menu.addItem(item("Documents", #selector(WorkspaceWindowController.goDocumentsFolder(_:)), key: "o", modifiers: [.command, .shift]))
        menu.addItem(item("Downloads", #selector(WorkspaceWindowController.goDownloadsFolder(_:)), key: "l", modifiers: [.command, .option]))
        menu.addItem(item("Applications", #selector(WorkspaceWindowController.goApplicationsFolder(_:)), key: "a", modifiers: [.command, .shift]))

        goItem.submenu = menu
        return goItem
    }

    private static func makeWindowMenu(appDelegate: AppDelegate) -> NSMenuItem {
        let windowItem = NSMenuItem()
        let menu = NSMenu(title: "Window")

        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:)), key: ""))
        menu.addItem(.separator())
        menu.addItem(item("Transfers", #selector(WorkspaceWindowController.showTransfers(_:)), key: ""))
        menu.addItem(.separator())

        let conversions = item("Conversions", #selector(AppDelegate.showConversions(_:)), key: "")
        conversions.target = appDelegate
        menu.addItem(conversions)
        let cancelAll = item("Cancel All Conversions", #selector(AppDelegate.conversionCancelAll(_:)), key: "")
        cancelAll.target = appDelegate
        menu.addItem(cancelAll)
        let clearFinished = item("Clear Finished Conversions", #selector(AppDelegate.conversionClearFinished(_:)), key: "")
        clearFinished.target = appDelegate
        menu.addItem(clearFinished)
        let revealOutput = item("Reveal Last Conversion Output", #selector(AppDelegate.conversionRevealOutput(_:)), key: "")
        revealOutput.target = appDelegate
        menu.addItem(revealOutput)
        let openOutput = item("Open Last Conversion Output", #selector(AppDelegate.conversionOpenOutput(_:)), key: "")
        openOutput.target = appDelegate
        menu.addItem(openOutput)

        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), key: ""))

        windowItem.submenu = menu
        NSApp.windowsMenu = menu
        return windowItem
    }

    /// Applies the recorded Convert Selection shortcut to the File menu item.
    /// When `entry.selectionShortcut` is off the menu item keeps working without
    /// a key equivalent.
    static func applyConversionShortcut(defaults: UserDefaults = .standard, menu: NSMenu? = NSApp.mainMenu) {
        guard let menu,
              let item = findMenuItem(in: menu, action: #selector(WorkspaceWindowController.convertSelection(_:))) else { return }
        let settings = ConversionSettingsStore(defaults: defaults)
        let options = ConversionPreferences(defaults: defaults)
        if settings.isOn(key: "enabled"), settings.isOn(key: "entry.selectionShortcut") {
            let shortcut = options.resolvedShortcut
            item.keyEquivalent = shortcut.keyEquivalent
            item.keyEquivalentModifierMask = shortcut.modifiers.eventFlags
        } else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
        }
        applyToolVisibility(settings: settings, menu: menu)
    }

    /// Hides tool menu entries whose switch is off, matching the 85 Filee
    /// switches. The item is still validated in the workspace controller so a
    /// stale menu cannot run a disabled tool.
    static func applyToolVisibility(settings: ConversionSettingsStore, menu: NSMenu) {
        for item in allItems(in: menu) {
            guard let key = item.representedObject as? String, key.hasPrefix("tools.") else { continue }
            item.isHidden = !settings.isMasterEnabled || !settings.isOn(key: key)
        }
    }

    private static func allItems(in menu: NSMenu) -> [NSMenuItem] {
        menu.items + menu.items.flatMap { $0.submenu.map { allItems(in: $0) } ?? [] }
    }

    static func findMenuItem(in menu: NSMenu, action: Selector) -> NSMenuItem? {
        for item in menu.items {
            if item.action == action { return item }
            if let submenu = item.submenu, let found = findMenuItem(in: submenu, action: action) {
                return found
            }
        }
        return nil
    }
}

extension ConversionModifierSet {
    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.option) { flags.insert(.option) }
        if contains(.control) { flags.insert(.control) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}
