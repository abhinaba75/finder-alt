# Aster Feature Roadmap

This roadmap is written for Aster v0.3.0. It is based on the actual source tree
(see [feature-comparison.md](feature-comparison.md)) and on the UI numbers in
[density recommendations](ui-density.md). The goal is simple: make Aster feel
like a full, capable Mac app first, then add deep file power, then add remote
and system integration.

Two other work items are already in flight: a performance pass and eject
support. This roadmap does not duplicate them. Items that depend on those
changes say so.

## How to read this page

- **Size.** Small is about one focused change under roughly 200 lines and one
  test. Medium is a few files and a small new component. Large is a new
  workflow, a system extension, or work that needs signing, network access,
  or several views.
- **Files.** Names are relative to `Sources/Aster` and `Sources/AsterCore`
  unless a path is given. `Tests/AsterCoreTests` holds core unit tests.
- **Proof.** Every item names the check that proves it works. Core logic gets
  an XCTest. UI changes extend `--ui-audit` in
  `Sources/Aster/Automation/UIAuditRunner.swift` and must keep the existing
  44 layouts, 33 drag rows and frame checks green. Anything that needs a real
  network, a real certificate or a physical device is listed as a manual
  check.

## Ordering rule

Items are ordered by impact on the "small and featureless" feeling first, and
by effort second. Phase 1 is the visual and everyday-feel pass. Phase 2 is
file power. Phase 3 is remote, automation and system integration. Phase 4 is
long-term depth.

---

## Phase 1: Stop feeling small and featureless (v0.4)

This phase touches only a small amount of core logic. Its job is to make the
first five minutes in Aster feel like a modern file manager.

### 1.1 Window chrome, toolbar and density pass — Size: Medium

- **User gets.** A larger default window (about 1440 × 900 when the screen
  allows), taller rows, readable 12–13 point labels, a full toolbar with
  grouped Back and Forward, a labelled view control, a visible New Folder
  button, Connect to Server and a search field, and a status bar that reads
  like a status bar. Exact numbers are in
  [ui-density.md](ui-density.md).
- **Why it matters.** This is the single biggest cause of "it looks very
  small". The current window opens at 1240 × 680 with a 28-point row height,
  11-point labels and 36-point pane headers. The toolbar is icon-only and
  cannot be customised.
- **Files.** `Window/WorkspaceWindowController.swift`,
  `Views/WorkspaceViewController.swift`, `Views/SidebarViewController.swift`,
  `Pane/FilePaneViewController.swift`, `Views/FileViews.swift`,
  `Views/ColumnBrowserView.swift`, `Views/GalleryView.swift`,
  `Views/PreviewPaneViewController.swift`, `Views/PathBarView.swift`,
  `AsterCore/Services/LayoutMath.swift`, `App/AppSettings.swift`,
  `Tests/AsterCoreTests/LayoutMathTests.swift`,
  `Automation/UIAuditRunner.swift`.
- **Proof.** `swift test` passes with updated `LayoutMathTests`. `--ui-audit`
  passes with 0 frame issues at every size it already checks, and the 1440 ×
  900 screenshot in list and icon view is added to the audit matrix. The
  existing `layout.minimumWindowWidth` check is updated in the same change if
  the minimum changes.

### 1.2 Visible tab strip with folder names and a plus button — Size: Medium

- **User gets.** Tabs are always visible, even with one tab. Each tab shows
  its folder icon, folder name and close button. A `+` button opens a new tab
  at the current folder. Drag reorders tabs; the tab context menu has Close
  Tab, Close Other Tabs and Move to Other Pane.
- **Why it matters.** Tabs already exist through native window tabs, but with
  one tab the app shows no tab affordance at all, so it reads as a single
  static window. A visible strip is a strong "real app" signal and the base
  for per-pane tabs later.
- **Files.** New `Window/TabStripView.swift`; `Window/WorkspaceWindowController.swift`
  (titlebar accessory, tab actions), `App/AppCoordinator.swift` (tab
  registry, close and reorder), `App/MainMenuBuilder.swift` (tab menu items),
  `Automation/UIAuditRunner.swift`.
- **Proof.** XCTest for the tab list model (add, close, reorder, title).
  `--ui-audit` adds a tab row at 900, 1280 and 1600 widths and checks no tab
  label spills. Manual check: `⌘T`, drag reorder, close last tab keeps the
  window open.

### 1.3 Per-pane header, single and dual pane toggle, move tab to other pane — Size: Medium

- **User gets.** Each pane header shows the folder name, item count and
  selection count in a 40-point header. `⌥⌘\` toggles between one wide pane
  and two panes. A toolbar or context action opens the selected folder in the
  other pane. The active pane is obvious from an accent bar and a tinted
  title.
- **Why it matters.** The current two panes are always equal and have no
  controls. Shuffle and Nimble Commander both let people collapse to one pane
  and move tabs or folders between panes. This is a core dual-pane habit.
- **Files.** `Pane/FilePaneViewController.swift` (header labels and counts),
  `Views/WorkspaceViewController.swift` (single and dual layout),
  `Window/WorkspaceWindowController.swift` (action and shortcut),
  `App/MainMenuBuilder.swift`, `AsterCore/Services/LayoutMath.swift`
  (single-pane and preview rules), `Automation/UIAuditRunner.swift`.
- **Proof.** `LayoutMathTests` for single-pane and two-pane widths at 390, 720
  and 1440 points. `--ui-audit` checks the single-pane layout and that the
  other pane stays at its old path after toggling back. Manual check of the
  shortcut.

### 1.4 Command palette (`⌘P`) — Size: Medium

- **User gets.** One keyboard shortcut opens a floating search field. It
  fuzzy-searches the current folder, and the home folder when the query starts
  with `~`, with typo tolerance and ranked results. Prefixes and commands let
  the user jump to a folder, run Go to Folder, New Folder, Rename, Toggle
  Hidden Files, Switch View, Change Sort, Show or Hide Sidebar, Show or Hide
  Preview, Connect to Server, Open Settings and other everyday actions. Arrow
  keys move, Return opens, `⌘↩` reveals in the other pane, Escape closes.
- **Why it matters.** A command palette is the clearest "powerful app"
  feature in Shuffle and File Pilot. It also gives every existing feature a
  second, discoverable entry point without adding toolbar clutter.
- **Files.** New `AsterCore/Services/FuzzyMatcher.swift`,
  `AsterCore/Services/CommandPaletteModel.swift`,
  `Sources/Aster/Window/CommandPaletteController.swift`;
  `Window/WorkspaceWindowController.swift` (present, route actions),
  `App/MainMenuBuilder.swift` (Go ▸ Command Palette), `Pane/PaneModel.swift`
  or a small folder enumerator, `Automation/UIAuditRunner.swift`.
- **Proof.** XCTest for fuzzy scoring and ranking (exact prefix, subsequence,
  typo, non-match), path-mode results and command filtering. `--ui-audit`
  opens the palette, types a fixture filename, confirms the right result is
  first, and checks the palette frame at 390 and 1280 widths.

### 1.5 In-place filter with `/` and fuzzy match — Size: Small

- **User gets.** Pressing `/` focuses the filter and narrows the current
  folder immediately. Matching is fuzzy and typo tolerant, with matched
  characters highlighted and a filter chip that shows the active query and
  result count. Escape clears the filter. `⌘F` still focuses the same field
  and the scope control still offers Folder, Subfolders and This Mac.
- **Why it matters.** Shuffle makes `/` its filter shortcut and it is one of
  the most used actions in a file manager. Today Aster's filter only does
  case-insensitive substring tokens and has no shortcut of its own.
- **Files.** `AsterCore/Services/FuzzyMatcher.swift` (shared with 1.4),
  `AsterCore/Services/LocalFileSystem.swift` (`matches`),
  `Pane/PaneModel.swift` (ranking and debounce), `Pane/FilePaneViewController.swift`
  (chip, highlight, Escape), `Window/WorkspaceWindowController.swift`
  (`/` key routing), `App/MainMenuBuilder.swift`,
  `Tests/AsterCoreTests/SortingAndHistoryTests.swift` or a new
  `FuzzyMatcherTests.swift`.
- **Proof.** XCTest that fuzzy filter returns the same set for plain
  substrings and ranks prefix matches first. `--ui-audit` sends `/`, types a
  fixture name, checks the filtered item count and clears with Escape.

### 1.6 A real preview inspector — Size: Medium

- **User gets.** The right-hand pane becomes an Inspector. One click (not
  only a selection change) updates preview, name, kind, size, dates, tags and
  path. Multi-selection shows a summary. The inspector has actions: Quick
  Look, Rename, Get Info, Copy Path, Reveal in Finder. It opens by default on
  windows wide enough for it and collapses automatically below the existing
  600-point browser threshold.
- **Why it matters.** The preview pane exists but is off by default and has
  no actions, so most people never see it. Shuffle makes preview and the side
  inspector a headline feature. A visible inspector makes the window look
  fuller and more useful.
- **Files.** `Views/PreviewPaneViewController.swift`,
  `Views/WorkspaceViewController.swift` (`preferredPreviewWidth`,
  auto-open policy), `App/AppSettings.swift` (`showPreviewPane` default and a
  `hasChosenPreview` flag), `Pane/FilePaneViewController.swift` (selection
  forwarding), `AsterCore/Services/LayoutMath.swift` (`previewWidth`),
  `Tests/AsterCoreTests/LayoutMathTests.swift`.
- **Proof.** `LayoutMathTests` for preview width and collapse thresholds.
  `--ui-audit` checks the inspector is visible at 1440 × 900 with two panes,
  hidden below 600 points of browser width, and that metadata updates for a
  single and a multiple selection.

### 1.7 Connect to Server — Size: Medium

- **User gets.** `⌘K` opens a Connect to Server sheet with server address
  (`smb://`, `afp://`, `nfs://`, `webdav://`, `https://`), optional user name
  and password, a "Remember this server" option, and a recent servers list.
  On success the share mounts and opens in the active pane and appears in the
  sidebar. Errors are shown in plain language, including wrong password,
  unreachable host and unsupported scheme.
- **Why it matters.** This is the first feature most people look for after
  tabs and a command palette, and Aster currently has no way to reach a
  server that macOS has not already mounted. Shuffle and Finder both have it.
- **Files.** New `AsterCore/Services/ServerAddress.swift` (URL parsing and
  validation, unit tested on Linux), new `Sources/Aster/Services/ServerMountService.swift`
  (NetFS mount and Keychain), new `Sources/Aster/Window/ConnectServerController.swift`;
  `App/AppCoordinator.swift` (sheet, recents), `Window/WorkspaceWindowController.swift`
  (`⌘K`), `App/MainMenuBuilder.swift` (Go ▸ Connect to Server),
  `Views/SidebarViewController.swift` (refresh on mount),
  `Packaging/Info.plist` (`NSNetworkVolumesUsageDescription` already there),
  `Automation/UIAuditRunner.swift`.
- **Proof.** XCTest for `ServerAddress` parsing, default share names,
  scheme allow-list and rejection messages. `--ui-audit` opens the sheet and
  checks its layout at compact width. Manual check on a Mac: mount a local
  SMB share, reject a bad password, reconnect from recent servers.

### 1.8 Cloud drives in the sidebar — Size: Small

- **User gets.** A "Cloud" section shows iCloud Drive and any installed
  Google Drive, Dropbox, OneDrive or other File Provider service found under
  `~/Library/CloudStorage`, plus the legacy `~/Google Drive` and `~/Dropbox`
  folders when present. Each entry has a recognisable icon and opens in the
  active pane. Accounts can be hidden with a right-click.
- **Why it matters.** Shuffle lists automatic cloud entries as a headline
  feature. Aster shows only iCloud Drive. Most Mac users keep at least one
  other cloud drive, and seeing it in the sidebar makes Aster feel complete.
- **Files.** `Services/FavoritesStore.swift` (provider discovery),
  `Views/SidebarViewController.swift` (Cloud section, hide menu),
  `AsterCore/Services/CloudDriveLocator.swift` (pure path and name mapping,
  injectable file system), new `Tests/AsterCoreTests/CloudDriveLocatorTests.swift`.
- **Proof.** XCTest with temporary directories shaped like
  `CloudStorage/GoogleDrive-user@example.com`, `Dropbox`, `OneDrive-Company`
  and a legacy `~/Google Drive`, asserting names, order and missing-folder
  behaviour. `--ui-audit` checks the sidebar Cloud section rows do not spill.

### 1.9 Themes and appearance — Size: Medium

- **User gets.** Settings ▸ Appearance with System, Light and Dark, three or
  four accent choices (System accent, Blue, Purple, Graphite) and four or five
  themes (Aster Default, Nord, Dracula, Gruvbox, Solarized). Changing a theme
  updates the window background, sidebar, path bar, pane header, selection,
  status bar, empty state, list text and the SwiftUI panels live.
- **Why it matters.** Shuffle's theme system is one of its most visible
  strengths, and themes make the app look designed rather than default. This
  is also cheap perceived value because it touches colour tokens, not layout.
- **Files.** New `Sources/Aster/Theme/AsterTheme.swift` (semantic colour
  tokens, presets); `App/AppSettings.swift` (appearance, accent, theme keys);
  `Settings/SettingsView.swift` (Appearance tab); views that use colours today
  (`Views/FileViews.swift`, `Views/PathBarView.swift`,
  `Views/SidebarViewController.swift`, `Pane/FilePaneViewController.swift`,
  `Views/PreviewPaneViewController.swift`, `Views/GalleryView.swift`,
  `Views/ColumnBrowserView.swift`, `Window/AuxiliaryWindowControllers.swift`).
- **Proof.** XCTest for theme lookup, fallback and persistence.
  `--ui-audit` renders the main window in light and dark and in two themes
  and checks frames and contrast-sensitive labels. Manual visual check of
  each preset.

### 1.10 Sidebar you can arrange — Size: Medium

- **User gets.** Drag a folder into Favorites to pin it, drag to reorder
  within Favorites, rename or remove custom favorites from the context menu,
  and see volume capacity bars with a right-click Eject and Get Info. A
  "+" on the Favorites header adds the current folder. Sidebar width defaults
  to 240 points.
- **Why it matters.** `FavoritesStore.add(_:)` already exists but nothing in
  the UI calls it, so users cannot pin folders. A sidebar you can arrange is
  basic Finder behaviour and makes the sidebar feel alive.
- **Files.** `Views/SidebarViewController.swift` (drop-to-pin, reorder,
  context menu, capacity bar), `Services/FavoritesStore.swift` (ordered
  custom list, rename, insert at index), `Pane/FilePaneViewController.swift`
  (Eject hook if the eject work lands in the pane),
  `AsterCore/Services/VolumeService.swift` (display strings),
  `App/AppSettings.swift` (default width 240), `AsterCore/Services/LayoutMath.swift`
  (sidebar minimum 200).
- **Proof.** XCTest for favorite ordering, dedupe, rename and persistence,
  and for capacity formatting. `--ui-audit` adds sidebar rows and checks
  custom favorite drag-to-pin with the existing sidebar drop handlers.
  Manual check of Eject once the eject work is merged.

### 1.11 View options that change what you see — Size: Medium

- **User gets.** View Options (`⌘J`) gains icon size (Small 96, Medium 112,
  Large 128, Extra Large 144), text size (11, 12, 13), grid spacing
  (Compact, Comfortable, Roomy), icon label lines (1 or 2), Show all filename
  extensions, and Group By (Kind, Date Modified, Date Added, Size, Tags).
  List view gets row spacing (Compact 28, Comfortable 32, Roomy 36). Per-folder
  overrides remain as they are today.
- **Why it matters.** The current View Options panel has four toggles and no
  visual options at all. Finder users expect icon size and text size to be
  adjustable, and large icon sizes alone make the app look more generous.
- **Files.** `App/AppSettings.swift` (view option keys),
  `AsterCore/Services/LayoutMath.swift` (size-driven icon metrics and list
  row height), `Views/FileViews.swift`, `Pane/FilePaneViewController.swift`
  (apply metrics, grouping sections), `Views/GalleryView.swift` (label size),
  `Window/AuxiliaryWindowControllers.swift` (ViewOptionsView),
  `Tests/AsterCoreTests/LayoutMathTests.swift`.
- **Proof.** `LayoutMathTests` for each icon size at narrow and wide panes,
  and for row height clamping. `--ui-audit` renders icon view at Small and
  Extra Large at 900 and 1440 widths with 0 frame issues. Manual check that
  grouping headers sort and select correctly.

### 1.12 Status bar and empty state upgrade — Size: Small

- **User gets.** A 32-point status bar with item count, selection count, free
  space, and a roomier transfer progress bar (64 × 6) with Cancel. Empty
  folders show a 48-point folder symbol, a clear title, one sentence of
  guidance, and one primary action ("New Folder" in an empty folder, "Clear
  Search" when a filter has no matches, "Show Home Folder" for an empty
  Recents). Narrow panes drop to the icon, title and button only.
- **Why it matters.** Empty states are the first thing a new user sees in an
  empty folder, and today they are small and timid. The status bar is the
  quiet place where a full-featured file manager shows counts and transfer
  progress.
- **Files.** `Pane/FilePaneViewController.swift` (status bar, empty state
  view, `updateStatus`, `PaneEmptyStateView`), `Views/FileViews.swift` if
  styles move there, `AsterCore/Services/LayoutMath.swift` for any new
  threshold, `Automation/UIAuditRunner.swift`.
- **Proof.** `--ui-audit` checks the status bar text does not truncate at
  390, 900 and 1440 widths with a selection and an active transfer, and
  checks the empty-state layout in an empty fixture folder at narrow and wide
  sizes. Manual check of each empty-state action button.

---

## Phase 2: File power for everyday work (v0.5)

Phase 2 closes the gaps that make people keep Finder open next to Aster.

### 2.1 Batch rename — Size: Medium

- **User gets.** Select one or many items and open Batch Rename (`⌃⌘R` or
  context menu). It offers Find and Replace (with case options), prefix and
  suffix, a name pattern with `{name}`, `{n}` counter, `{date}` and `{ext}`
  tokens, a start number and padding, and a live preview table of old and new
  names with collisions highlighted in red. Rename applies atomically where
  possible and registers a single Undo.
- **Why it matters.** Batch rename is on Shuffle's next-up list, and Nimble
  Commander, Path Finder, ranger, Yazi and Finder all have it. It is the most
  requested everyday power feature after the palette.
- **Files.** New `AsterCore/Services/BatchRename.swift` (pattern expansion,
  collision detection, sanitising); new
  `Sources/Aster/Window/BatchRenameWindowController.swift`;
  `Pane/FilePaneViewController.swift` (selection, apply, undo),
  `Services/UndoService.swift`, `App/MainMenuBuilder.swift`,
  `Automation/UIAuditRunner.swift`.
- **Proof.** XCTest for tokens, numbering, padding, case modes, empty names,
  invalid characters, duplicates and a 100-item fixture. `--ui-audit` opens
  the dialog, checks the preview table layout at compact width and applies a
  rename to real fixture files. Undo restores every name.

### 2.2 Extract and archive browsing — Size: Large

- **User gets.** Extract Here and Extract To… for ZIP archives, Extract All
  for archives with a single root folder, and Enter to browse a ZIP like a
  folder (read-only) with Quick Look and copy-out. Compress gains "Compress to
  opposite pane" (a Nimble Commander and ForkLift habit) and a format choice
  for ZIP only at first.
- **Why it matters.** Aster can make ZIP files but cannot open them, which is
  a visible hole next to Finder's Archive Utility and Nimble Commander's
  archive navigation. It also rounds out the transfer story.
- **Files.** New `AsterCore/Services/ArchiveService.swift` (list, extract,
  path traversal protection, progress and cancel); `Pane/PaneModel.swift`
  (archive virtual folder), `Pane/FilePaneViewController.swift` (menu actions),
  `App/MainMenuBuilder.swift`, `Tests/AsterCoreTests/ArchiveServiceTests.swift`,
  `Automation/UIAuditRunner.swift`.
- **Proof.** XCTest on generated ZIP fixtures: extract a nested archive,
  reject `../` entries, list entries in stable order, cancel a large extract
  leaves no partial files, browse a ZIP as a virtual folder. `--ui-audit`
  checks the archive virtual location renders and copies one entry out.
  Manual check with Finder-created ZIPs that contain resource forks.

### 2.3 Tag editing — Size: Medium

- **User gets.** Add, remove and create Finder tags from the context menu, a
  Tags field in the inspector and the Get Info panel, and a colour submenu.
  Tags write through the URL resource value, so they show up in Finder and
  Spotlight immediately. Custom tags appear in the sidebar automatically.
- **Why it matters.** Aster already reads, displays and filters by tags but
  cannot set them, which makes the whole Tags section read-only. Editing tags
  is core Finder behaviour.
- **Files.** `AsterCore/Models/FileItem.swift` (tag write helper),
  `AsterCore/Services/LocalFileSystem.swift`, `Pane/FilePaneViewController.swift`
  (context menu), `Views/PreviewPaneViewController.swift` (inspector field),
  `Window/AuxiliaryWindowControllers.swift` (Get Info),
  `Views/SidebarViewController.swift` (custom tags, reload),
  `Window/WorkspaceWindowController.swift`, `Tests/AsterCoreTests/LocalFileSystemTests.swift`.
- **Proof.** macOS-only XCTest that writes and clears tags on a temporary file
  and reads them back, plus a pure test for tag list parsing, dedupe and
  ordering. `--ui-audit` applies a tag to a fixture file and checks the dot,
  the Get Info value and the sidebar tag count. Manual check that Finder sees
  the tag.

### 2.4 Permissions and attribute editor — Size: Medium

- **User gets.** Get Info shows editable owner, group and POSIX mode (check
  boxes or octal field) with an Apply button, plus extended attributes and
  "locked" and "hidden" flags. Changes can be applied to all selected items
  with one confirmation.
- **Why it matters.** Permissions are displayed today but cannot be changed,
  and Nimble Commander, Path Finder and Finder all allow some editing. This
  is a clear power-user gap.
- **Files.** `Window/AuxiliaryWindowControllers.swift` (InfoPanel fields and
  apply), `AsterCore/Services/LocalFileSystem.swift` (read and write
  attributes, `chmod`-equivalent through `FileManager`), new
  `Tests/AsterCoreTests/FileAttributesTests.swift`.
- **Proof.** XCTest on temporary files for mode change, owner read, failure
  reporting for a non-permitted change, and batch apply. `--ui-audit`
  checks the Get Info grid layout with the new fields at minimum width.
  Manual check on a file in a folder with normal user permissions.

### 2.5 Symbolic links and aliases — Size: Small

- **User gets.** Make Symbolic Link and Make Alias in the context menu, a
  "Target" row in Get Info for links and aliases, and a broken-link badge in
  all views.
- **Why it matters.** File managers for power users rely on links. Nimble
  Commander documents link management, and Aster's search already treats
  links specially, so showing them is consistent.
- **Files.** `Pane/FilePaneViewController.swift` (actions),
  `AsterCore/Services/LocalFileSystem.swift` (create link, resolve target),
  `AsterCore/Models/FileItem.swift` (link target),
  `Window/AuxiliaryWindowControllers.swift`,
  `Tests/AsterCoreTests/LocalFileSystemTests.swift`.
- **Proof.** XCTest that creates a symbolic link, reads its target, detects a
  broken link, and refuses collisions. `--ui-audit` shows a link row and Info
  row. Manual check of aliases created from Finder.

### 2.6 Advanced search, filters and saved searches — Size: Large

- **User gets.** A search builder with kind, size, date, tag and text-content
  conditions on top of the current Spotlight path, plus "Save Search" that
  adds a smart folder in the sidebar. Smart folders update live and survive
  relaunch. Content search runs through Spotlight attributes only, not a
  private index.
- **Why it matters.** Shuffle already shipped content search and property
  filters, and Finder has Smart Folders. This is the gap that pushes Aster
  past a simple browser.
- **Files.** New `AsterCore/Services/SearchQuery.swift` (conditions,
  serialisation, predicate building); `Services/SpotlightService.swift`
  (predicate and scope), `AsterCore/Services/SearchService.swift`
  (filename conditions), `App/AppSettings.swift` (saved searches),
  `Views/SidebarViewController.swift` (Smart Folders section),
  `Pane/PaneModel.swift`, `Pane/FilePaneViewController.swift` (builder UI),
  `Tests/AsterCoreTests/CacheAndSearchTests.swift`.
- **Proof.** XCTest for condition encoding, predicate formatting and
  persistence, and for results on a temporary folder tree. `--ui-audit`
  saves a search, reopens it, and checks the sidebar row and result count.
  Manual check of content results against Spotlight on a small folder.

### 2.7 Restore windows, tabs and split layout — Size: Medium

- **User gets.** On launch Aster reopens the windows, tabs, pane folders,
  split widths, preview state and sort order from the last quit. Crash
  recovery uses the same snapshot. "Reopen Last Session" is available in the
  Window menu.
- **Why it matters.** Shuffle lists restore tabs and split layout as shipped.
  Aster sets `isRestorable = false` and starts fresh every time, which makes
  the tab feature feel temporary.
- **Files.** New `AsterCore/Services/SessionSnapshot.swift` (versioned,
  pure encode and decode); `App/AppCoordinator.swift` (save on terminate,
  restore on launch), `Window/WorkspaceWindowController.swift` (capture and
  apply state), `App/AppSettings.swift`, `App/AppDelegate.swift`,
  `Tests/AsterCoreTests/SessionSnapshotTests.swift`.
- **Proof.** XCTest for snapshot round trip, forward compatibility with an
  unknown field and corrupt data fallback. `--ui-audit` captures a snapshot,
  applies it and checks pane folders, tab count and sidebar width. Manual
  check: quit and relaunch with three tabs and a custom split.

---

## Phase 3: Remote, automation and system integration (v0.6)

### 3.1 SFTP and FTP connections — Size: Large

- **User gets.** Saved SFTP and FTP servers in the sidebar, connection
  manager with key or password auth (passwords in Keychain), remote browsing
  in any view, remote Quick Look preview and thumbnails, copy between local
  and remote through the existing transfer queue with progress and cancel.
- **Why it matters.** Shuffle shipped first-class SFTP, ForkLift, Commander
  One, Nimble Commander and Path Finder all support remote protocols. This is
  the largest remaining "real file manager" gap.
- **Files.** New `Sources/Aster/Services/RemoteConnection.swift`,
  `RemoteFileSystem.swift`, `SFTPClient.swift` (Apple frameworks do not
  include SFTP, so this is the one place where a small third-party library or
  a shell-out to `/usr/bin/sftp` and `curl` must be chosen deliberately; see
  non-goals for the rule); `AsterCore/Services/LocalFileSystem.swift` protocol
  abstraction for read and list; `Pane/PaneModel.swift`; `Services/TransferCenter.swift`;
  `Views/SidebarViewController.swift`; `Window/AuxiliaryWindowControllers.swift`
  (connection manager); `App/AppSettings.swift`.
- **Proof.** Core tests with a local in-process SFTP fixture or mocked
  transport for listing, path joining, error mapping and transfer progress.
  Manual check against a local SFTP server for browse, preview, copy up, copy
  down, cancel and reconnect.

### 3.2 Script actions — Size: Medium

- **User gets.** A Scripts section in Settings and a Scripts submenu in the
  context menu. Users add shell scripts that receive selected paths as
  arguments and `ASTER_CURRENT_DIR`. A script can ask for confirmation, runs
  off the main thread, shows output in a small panel and reports exit status.
- **Why it matters.** Shuffle lists script actions as shipped. It is a small
  feature with high perceived power, and it replaces a full plugin runtime.
- **Files.** New `Sources/Aster/Services/ScriptRunner.swift` (sandbox-free
  process launch, environment, timeout, output capture);
  `App/AppSettings.swift` (script list), `Settings/SettingsView.swift`,
  `Pane/FilePaneViewController.swift` (context menu),
  `Window/AuxiliaryWindowControllers.swift` (output panel),
  new `Sources/AsterCore/Services/ScriptDefinition.swift`,
  `Tests/AsterCoreTests/ScriptDefinitionTests.swift`.
- **Proof.** XCTest for script validation (path exists, executable, no empty
  name), argument construction and timeout handling. Manual check runs a
  harmless script on a fixture folder and shows its output.

### 3.3 Terminal bar and Open in Terminal — Size: Medium

- **User gets.** "Open in Terminal" opens Terminal at the current folder.
  A collapsible command bar at the bottom (`⌃\``) accepts `cd`, `ls`, `open`
  and passes them to the current folder, with Tab completion for paths, and
  stays in sync with the active pane.
- **Why it matters.** Shuffle's optional terminal bar and Nimble Commander's
  integrated terminal are popular power features. Starting with a command bar
  and path-completion keeps the surface small and safe.
- **Files.** New `Sources/Aster/Window/TerminalBarView.swift` (input,
  completion popup, history); `AsterCore/Services/CommandInterpreter.swift`
  (pure parsing of `cd`, path expansion), `Views/WorkspaceViewController.swift`
  (layout above status bar), `Pane/PaneModel.swift` (navigation),
  `Window/WorkspaceWindowController.swift` (toggle), `App/MainMenuBuilder.swift`,
  `Tests/AsterCoreTests/PathInputTests.swift`.
- **Proof.** XCTest for command parsing, tilde and relative paths, quoting
  and completion candidates. `--ui-audit` opens the bar, checks it collapses
  correctly at 480-point height and navigates with `cd`. Manual check with
  the real Terminal app.

### 3.4 Share sheet and Services — Size: Small

- **User gets.** Share in the toolbar and context menu opens
  `NSSharingServicePicker` for the selected items. Aster also provides
  Services ("Open in Aster", "Copy Path in Aster") and can send selections
  to other apps through the Services menu.
- **Why it matters.** Path Finder and Finder both document the share sheet
  and Services. These are small, native integration wins.
- **Files.** `Pane/FilePaneViewController.swift` (share action),
  `App/MainMenuBuilder.swift`, `Window/WorkspaceWindowController.swift`,
  new `Sources/Aster/Services/ServicesProvider.swift`,
  `Packaging/Info.plist` (`NSServices` entries).
- **Proof.** `--ui-audit` opens the share picker and checks the anchor frame
  does not spill; plist check in `scripts/build-app.sh` verifies the
  `NSServices` keys exist. Manual check in Finder and TextEdit Services menus.

### 3.5 Signed and notarised releases — Size: Small

- **User gets.** Every tagged release is Developer ID signed, hardened
  runtime enabled and notarised, so it opens without the "Open Anyway" step.
- **Why it matters.** Shuffle advertises Apple notarisation, and the current
  README states that tagged releases are ad-hoc signed because the signing
  secrets are not configured. The workflow already supports it.
- **Files.** `.github/workflows/build-macos-dmg.yml`, `scripts/build-dmg.sh`,
  `README.md`. No app source change.
- **Proof.** The workflow log shows notarisation accepted and stapling; the
  release notes update themselves to remove the ad-hoc sentence. Manual
  check: download the DMG on a clean Mac and open it with no warning.

### 3.6 In-app auto-update — Size: Medium

- **User gets.** Aster checks GitHub Releases on launch (at most once a day),
  shows a non-blocking notice when a newer signed version exists, and offers
  Download and Install. The downloaded DMG is verified against its published
  SHA-256 and the app's code signature before it replaces the old bundle.
- **Why it matters.** Shuffle updates itself in-app. Direct-download apps are
  expected to do this, and it only becomes safe after 3.5.
- **Files.** New `Sources/Aster/Services/UpdateController.swift` (version
  compare, release lookup, download, verify, install helper),
  `AsterCore/Services/VersionNumber.swift` (pure compare),
  `App/AppDelegate.swift`, `App/AppSettings.swift`, `Settings/SettingsView.swift`
  (Check for Updates, automatic checks toggle),
  `tests/AsterCoreTests/VersionNumberTests.swift`.
- **Proof.** XCTest for version comparison (including pre-release and
  build numbers), checksum verification and rejection of a mismatched
  download. Manual check: point the updater at a test release, download,
  verify and relaunch. No third-party dependency is required.

### 3.7 Quick actions and Open With defaults — Size: Medium

- **User gets.** A Settings ▸ Defaults section for folder open behaviour
  (Open in Aster / Open in Finder / Ask) and quick actions per file kind
  (for example Open in Editor, Reveal, Copy Path, Compress). Keyboard
  Shortcuts settings page to view and remap every menu shortcut.
- **Why it matters.** Power users tune their file manager. Finder has System
  Settings extensions for this. It also gives a home to the growing shortcut
  list without adding more toolbar buttons.
- **Files.** `App/AppSettings.swift`, `Settings/SettingsView.swift`,
  `App/MainMenuBuilder.swift`, `Pane/FilePaneViewController.swift`,
  `Packaging/Info.plist` (document types).
- **Proof.** XCTest for shortcut conflict detection and preference
  persistence. `--ui-audit` opens the Shortcuts page and checks the window
  fits at minimum size. Manual check that remapped shortcuts dispatch.

---

## Phase 4: Depth and polish (v0.7 and later)

These items are real but should wait until Phases 1 to 3 have settled the
surface and the update path.

| Item | What the user gets | Size | Files | Proof |
| --- | --- | --- | --- | --- |
| 4.1 Folder compare and sync | Compare two folders by name, size and date; copy missing or newer files in either direction with a preview list. | Large | New `AsterCore/Services/FolderCompare.swift`; new compare window; `Pane/FilePaneViewController.swift`; `App/MainMenuBuilder.swift` | XCTest on fixture trees for equal, left-only, right-only, newer and type-conflict cases; audit dialog layout |
| 4.2 Checksums | Show and copy MD5, SHA-1 and SHA-256 for selected files; verify a file against a pasted hash; compare two files. | Small | New `AsterCore/Services/FileHasher.swift` (streamed, cancellable); `Window/AuxiliaryWindowControllers.swift`; `Pane/FilePaneViewController.swift` | XCTest against known vectors and a 50 MB temp file; manual copy and paste |
| 4.3 Quick actions editor | Users add their own context-menu actions from a small JSON list (Open With app, shell script, copy path variants). | Medium | `App/AppSettings.swift`; `Services/ScriptRunner.swift`; `Settings/SettingsView.swift` | XCTest for action parsing and validation; manual run |
| 4.4 Finder Sync extension and badges | Context menu and sync-status badges for cloud folders, using a Finder Sync app extension. Needs signing and a new target. | Large | New extension target; `Packaging/Info.plist`; `.github/workflows/build-macos-dmg.yml` | Extension loads in System Settings; manual check in Finder; signing check in CI |
| 4.5 Per-pane tabs | Each pane owns its own tabs, matching Shuffle's split canvas. | Large | New tab model in `AsterCore`; `Window/TabStripView.swift`; `Views/WorkspaceViewController.swift`; `App/AppCoordinator.swift` | XCTest for per-pane tab state; audit with tabs on both panes |
| 4.6 Localization | German, Spanish, French and Japanese UI strings. | Medium | String catalog or `.strings` resources; all view titles | String key coverage test; manual language pass |
| 4.7 Menu bar extra | A status item with mount, transfer and recent-folder shortcuts. | Small | New `MenuBarController.swift`; `App/AppCoordinator.swift` | Manual check of menu actions; audit does not cover status items |

---

## Top ten features in order

1. **Window chrome, toolbar and density pass** (1.1). The fastest way to stop
the app looking small. Everything else sits on top of it.
2. **Visible tab strip with folder names** (1.2). Turns existing tabs into a
visible, everyday feature.
3. **Per-pane header, single and dual pane toggle** (1.3). Makes the two panes
feel deliberate and controllable.
4. **Command palette `⌘P`** (1.4). The strongest "powerful app" signal and a
home for existing actions.
5. **In-place fuzzy filter `/`** (1.5). Small work, large everyday gain.
6. **Preview inspector** (1.6). Makes the window fuller and preview useful.
7. **Connect to Server** (1.7). The feature people look for right after the
palette.
8. **Cloud drives in the sidebar** (1.8). Small work, high visible value.
9. **Themes and appearance** (1.9). Makes the app look designed.
10. **Batch rename** (2.1). The first file-power feature people miss from
Finder.

If only one thing ships this week, build number 1.

---

## What we will not build

These are deliberate exclusions, so time goes to the items above.

- **Paid-licence features or a paid tier.** No licence keys, no Pro pack, no
  subscription. Aster stays free and open. Features that competitors sell
  (Path Finder modules, Commander One PRO, ForkLift transfers) are either
  rebuilt with Apple frameworks or left out.
- **A different language or runtime.** No Rust, GPUI, Electron, web view,
  Python, Node or Lua runtime inside the app. Swift, AppKit and the existing
  SwiftUI panels only.
- **A GPU or Metal renderer rewrite.** The performance task owns speed. View
  virtualisation, if needed later, stays inside AppKit.
- **A plugin runtime.** No Lua or WASM plugins and no custom DSL. Script
  actions (3.2) cover user automation with a small, auditable surface.
- **Other platforms or architectures.** No Windows, Linux or Intel builds.
  The app stays arm64, macOS 15+.
- **Mac App Store sandboxing.** Mounting servers, terminal features, admin
  actions and script actions conflict with the sandbox. The app stays a
  direct download outside the sandbox, as today.
- **A privileged helper or root admin mode.** No `SMJobBless` helper, no
  password prompt inside Aster. Permission errors are reported, not escalated.
- **Secure delete.** Overwriting files is unreliable on modern SSDs and APFS.
  The Trash and Delete Immediately with a clear warning stay as they are.
- **A built-in hex editor, Git client, process manager, PDF or image
  conversion tools.** These belong in dedicated apps (Path Finder and
  Commander One include them; Aster does not).
- **Becoming the system default file manager.** macOS has no supported API for
  a default file browser. Aster offers "Open With" as an alternate folder
  handler only, and does not promise to replace Finder.
- **Its own cloud sync engine or search index.** Use macOS File Provider
  locations for cloud drives and Spotlight for content search.
- **A "Replace" conflict button or silent overwrite.** Keep the current safety
  rule: existing files are never replaced by a copy or move, and the prompt
  offers Keep Both, Skip or Cancel only.
- **Localization in the v0.4 to v0.6 phases.** English only until the surface
  stops changing.
- **A menu bar extra and Finder Sync extension before signing is configured.**
  They are listed in Phase 4 for a reason: they need a signed, notarised
  release first.

---

## Dependencies and risks

- **Performance and eject work in flight.** 1.1 and 1.10 touch some of the
  same files (`WorkspaceWindowController`, `FilePaneViewController`,
  `SidebarViewController`). Rebase the docs and branch on the latest `main`
  before starting, and leave the eject action owned by that task.
- **UI audit as the gate.** Every phase must keep the existing `--ui-audit`
  matrix green. Any new window or accessory needs a layout row at 390 and at
  1440 points.
- **NetFS and Keychain.** Server connections (1.7) need a real Mac for manual
  testing. Unit-testable address parsing is split out so CI on Linux still
  covers the logic.
- **Signing secrets.** 3.5 and 3.6 need the Developer ID certificate and
  notarisation secrets in the repository. Until they exist, keep the release
  notes accurate about ad-hoc signing.
- **Third-party code.** The project currently has no third-party packages.
  The only place a dependency may be justified is SFTP in 3.1. Prefer a
  small, maintained, MIT or BSD licensed library pinned exactly, or use the
  system `sftp` and `curl` tools if that proves reliable enough.

