# UI craft for natival macOS apps (research notes)

Sources read: Ghostty (https://ghostty.org/docs/about, macos/Sources/Features/Terminal/TerminalController.swift, Window Styles/*.swift), CotEditor (CotEditor/Sources/Document Window/Sidebar/SidebarViewController.swift, Settings Window/Panes/WindowSettingsView.swift), Apple Human Interface Guidelines (sidebars, toolbars, settings, panels, split views, accessibility).

## The one principle

Native = the app looks, feels and behaves the way people already expect on macOS. Ghostty splits this into three parts: native components, platform shortcuts, and platform APIs (Quick Look, force touch, secure input, window state restore). Its macOS shell is Swift with AppKit and SwiftUI over a separate core library, and it picks a window style at runtime (native, hidden, transparent, tabs) from separate NIBs, with per-OS versions (Tahoe vs Ventura tab styling).

## What the good open-source apps do

- Ghostty: `TerminalController` selects the window NIB from config; each titlebar style is a subclass (`TerminalWindow`, `TransparentTitlebarTerminalWindow`, `TitlebarTabsTahoeTerminalWindow`) with its own `NSToolbarDelegate`. SwiftUI is hosted inside AppKit windows for small pieces (title indicator, pill accessory). Tabs are native `NSWindow.tabGroup`.
- CotEditor: `SidebarViewController` is an AppKit tabbed sidebar with typed panes (file browser, find), each a real view controller. Settings panes are SwiftUI with `@AppStorage` typed keys, and use `accessibilityLabeledPair` so the label and control are read together.
- Apple HIG: sidebar on the leading side, two levels of hierarchy at most, disclosure for more; auto-collapse on narrow windows; no critical actions at the bottom. Settings live in the App menu, own window, non-customizable toolbar of panes, title shows the active pane. Toolbars can be customizable when there are many items. A panel tracks selection; an Info window does not.

## Rules for anything we build

1. System components first: NSSplitViewController, NSToolbar, outline/table sidebar style, NSVisualEffectView, NSMenu, NSSearchField, NSAlert, SF Symbols. Custom drawing only where the app differs (the donut, folder skins, path bar).
2. Plan for sizes: default, compact, and minimum window. Define which pane collapses first and what the minimum is in points. Test 390x600 and 800x600 as real audit rows.
3. States are part of the screen: loading, empty folder, error, permission denied, missing volume, offline share, huge folder. Each needs a designed state, not a blank view.
4. Keyboard and menus are UI: every command has a menu item and a standard shortcut, no duplicates, Escape cancels, Return commits, arrows move, Space previews.
5. Accessibility from the first version: labels on icon-only buttons, announcements for state change, full keyboard traversal, reduce motion and increased contrast honoured.
6. Motion only where it explains change: 150 to 250 ms, ease out, cancel on new input. No decoration bouncing.
7. Performance is UI: no file IO, metadata, image decode or sort on the main thread. First frame fast, incremental diffs over reloads, virtualize long lists.
8. Settings: one typed model, plain-language title and one-line description per setting, safe defaults, reset per group.
9. Numbers, never opinions: use the audit harness before and after. A UI change claim needs blocked time, first frame, layout issues and screenshot evidence.
10. Read source before inventing behavior. Cite the file when a non-obvious decision copies a pattern from Ghostty, CotEditor, IINA or AltTab.

## Definition of done for a UI slice

- Window chrome: title, subtitle, proxy icon, toolbar groups, sidebar toggle, full screen, state restore.
- Density: row height, spacing grid, truncation and tooltips, compact mode.
- Every state above rendered and reachable.
- Light, dark, accent changes, larger sidebar icon size, RTL.
- Every action usable by mouse, trackpad, keyboard and VoiceOver.
- Layout clean at the minimum size; panes clamp and collapse in a defined order.
- Audit passes with 0 layout issues, and the new rows are in the report.
