# Aster Feature Comparison

This page compares Aster v0.3.0 (`3399ab2`) with Shuffle and other open and
commercial file managers. It is based on reading the Aster source tree,
`README.md` and `docs/ui-audit.md`, and on each product's own README, docs,
release notes or roadmap. It does not guess at behaviour that a product's
documentation does not state.

Legend:

| Mark | Meaning |
| --- | --- |
| **Yes** | The product documents the feature and it ships today. |
| **Partial** | The feature exists in a limited form, is read-only, or covers only part of the row. |
| **No** | The feature is absent, or the product documents that it is not built yet. |
| **—** | The sources reviewed do not document the feature. This is not proof that it is missing. |

For Yazi and ranger, "Yes" means the feature exists inside a terminal user
interface. GUI-only concepts such as a toolbar are marked "—" because they do
not apply.

Shuffle facts come from its README and `ROADMAP.md`. At the time of writing
the repository has 249 stars, is MIT licensed, is written in Rust with GPUI,
targets macOS 12+ and Apple Silicon, and ships notarised releases with an
in-app updater.

## Today in Aster (v0.3.0)

### What exists

- **Workspace.** One window holds a source-list sidebar and two independent
  file panes. Each pane has its own folder, history, view mode, sort order,
  search scope and selection. A right-hand preview pane can be shown with
  `⌥⌘P`. Native macOS window tabs are created with `⌘T` and hold a whole
  workspace each.
- **Sidebar.** Favorites (Home, Desktop, Documents, Downloads, Applications,
  AirDrop, Recents), iCloud Drive when present, Locations (Computer, Trash),
  mounted volumes, and seven standard Finder tags (read-only).
- **Views.** List, icons, columns and gallery. List hides low-value columns as
  the pane narrows. Icon view uses an adaptive grid layout. Gallery collapses
  metadata on narrow panes.
- **Navigation.** Back and forward with per-pane history, enclosing folder,
  clickable POSIX breadcrumbs with an overflow menu (`…`), editable path
  (`⌘L`), Go to Folder sheet (`⇧⌘G`), Home, Documents, Downloads and
  Applications shortcuts, and a Recents virtual folder.
- **Sorting.** Name, Kind, Date Modified, Date Added, Size and Tags, ascending
  or descending, folders on top, per-folder memory and a default for new
  folders.
- **Search.** The toolbar field filters the current folder by filename tokens
  (case-insensitive substring match, all tokens must match). With a query
  active, a scope control switches between Folder, Subfolders (built-in
  filename scanner) and This Mac (Spotlight). Sidebar tags use Spotlight.
- **File actions.** Inline rename, New Folder, Duplicate, Cut, Copy, Paste,
  Move Items Here, Copy Path, Compress (ZIP), Open With, Reveal in Finder,
  Move to Trash, Delete Immediately, Get Info and Quick Look (`Space`, `⌘Y`,
  and a `QLPreviewView` pane).
- **Drag and drop.** Between panes, onto folder items, into sidebar favorites
  and Trash, to and from other apps, with spring-loaded folders, hover
  highlights, an insertion line in list view, a floating label with the item
  count and operation, rejection reasons, a status-bar progress bar with
  Cancel, and Undo.
- **Transfers.** A safe transfer queue with staging, byte progress, a
  Transfers window (Stop, Retry, Clear, Show in Finder), conflict prompts with
  Keep Both, Skip and Cancel only, and an optional byte-for-byte verify
  setting.
- **Undo.** New Folder, Rename, Duplicate, Move to Trash, Compress and
  completed copy or move transfers.
- **Live refresh.** A file-system watcher reloads panes after outside changes,
  and volume notifications refresh the sidebar.
- **Settings and storage.** General toggles (hidden files, folders on top,
  verify copies, preview pane) and a thumbnail disk cache with a limit and a
  clear button.
- **UI audit mode.** `--ui-audit <dir>` drives the real app through 44 window
  layouts across ten sizes, captures offscreen screenshots, checks every
  visible frame, and runs a 33-row drag-and-drop matrix against real files.

### What is half built

- **Favorites store.** `FavoritesStore.add(_:)` exists and is tested only by
  the audit runner. There is no UI to add a favorite, reorder favorites or
  drag a folder into the sidebar favorites. Only "Remove from Sidebar" is
  exposed for custom favorites.
- **Volume data.** `VolumeService` reads `isRemovable`, `isEjectable`,
  `isReadOnly`, total capacity and available capacity, but the sidebar shows
  only a name and a generic drive icon. Eject is being added in a separate
  task right now. Disk usage is not shown.
- **Tabs.** Tabs are native window tabs with no visible tab strip at one tab,
  no folder name on the tab, no per-pane tabs, and no restore on launch.
- **Preview pane.** It shows `QLPreviewView` and metadata, but it is off by
  default, updates only on selection from the active pane, and has no
  actions such as rename, tag or reveal.
- **Search.** Filtering is substring matching, not fuzzy. The search field and
  scope popup do the job of a filter, a subfolder search and a This Mac
  search in one control. There are no kind, size or date filters and no
  content search.
- **View Options.** The window has four toggles and sort memory. It has no
  icon size, text size, grid spacing, label position or extension setting.
- **Compress.** ZIP creation only. There is no extract and no archive
  browsing.
- **Tags.** Tags are shown as dots, in Get Info and as a sidebar collection,
  but they cannot be edited in Aster.
- **Get Info.** Permissions are shown as a read-only string. There is no
  permission or attribute editor.
- **Sidebar.** Custom favorites can be removed but not added in the UI.
  iCloud Drive appears only if its folder exists; Google Drive, Dropbox and
  OneDrive never appear unless macOS has already mounted them as volumes.

### What is missing

- Split-pane controls beyond the two fixed panes (no single-pane toggle, no
  tabs per pane, no move tab to the other pane).
- Command palette, terminal bar, fuzzy filter, content search, saved searches
  and workspaces.
- Connect to Server, SFTP/FTP/WebDAV browsing, cloud drive entries, eject
  (in progress separately) and disk usage.
- Batch rename, extract or archive browsing, tag editing, permission editing,
  symbolic links, checksums, grouping, show extensions, icon size control.
- Themes and accent choice, user-customisable toolbar, sidebar arrangement.
- Share sheet, Services provider, Finder Sync extension, menu bar extra,
  auto-update, Developer ID signed and notarised release by default.

## Comparison tables

### 1. Tabs and split panes

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Window or app tabs | Yes (native window tabs, `⌘T`) | Yes (`Cmd+T`, reorder by drag) | Yes (tabs by drag and drop) | Yes | Yes | — | Yes | Yes | — | Yes (multi-tab) | Yes (tabs) |
| Dual panes or split view | Yes (always two panes) | Yes (split canvas, drag tab to edge) | Yes (flexible panel layouts) | No | Yes | Yes | Yes (vertical split, single-pane toggle) | Yes (two-panel) | Yes (Tab switches pane) | — | No (multi-column display) |
| Tabs per pane | No (tabs hold the whole workspace) | Yes (each pane has its own tabs) | — | No | — | — | — | — | — | — | — |
| Move tab between panes | No | Yes | — | No | — | — | — | — | — | — | — |
| Restore tabs and split layout on launch | No | Yes (roadmap, shipped) | — | — | — | — | — | — | — | — | — |
| User-draggable pane divider | Yes | Yes | — | n/a (single pane) | — | — | Yes | — | — | — | — |

### 2. Navigation

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Back and forward history | Yes (per pane) | Yes (per pane history) | — | Yes | — | — | — | — | — | — | — |
| Breadcrumb or path bar | Yes (POSIX breadcrumbs, ellipsis menu, editable) | — | — | Yes (path bar) | Yes (Path Navigator) | — | Partial (path in panel header) | — | — | — | — |
| Parent or enclosing folder | Yes (`⌘↑`) | — | — | Yes | — | — | — | — | — | — | — |
| Go to Folder | Yes (`⇧⌘G`) | Yes (live path browsing in palette) | — | Yes | — | — | — | — | — | — | — |
| Recent locations or files | Yes (Recents virtual folder, 60 paths) | — | — | Yes (Recents) | — | — | — | — | — | — | — |
| Command palette with fuzzy search | No | Yes (`Cmd+P`, typo tolerance, quick commands) | — | No | — | — | — | — | — | — | — |
| Terminal bar or built-in terminal | No | Yes (optional bottom command bar, off by default) | — | No | Yes (Terminal) | — | Yes (integrated terminal, full or overlapped) | Yes (terminal emulator, PRO) | — | Terminal UI | Terminal UI |
| Keyboard-first navigation | Partial (shortcuts for views, nav and actions; no type-select) | Partial (palette, `/` filter, Tab completion) | — | Partial | — | — | Yes (keyboard preferred, full hotkey table) | — | Partial (keyboard support) | Yes (Vim-like input and select) | Yes (Vim keys) |

### 3. Viewing

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| List view | Yes | Yes (README screenshot) | — | Yes | Yes (multiple view modes) | — | Yes (List) | — | — | Terminal UI | Terminal UI |
| Icon or grid view | Yes | Yes (README screenshot) | — | Yes | Yes (multiple view modes) | — | No (Brief, List, Gallery only) | — | — | Terminal UI | Terminal UI |
| Column view | Yes | — | — | Yes | — | — | No | — | — | No | Yes (multi-column) |
| Gallery view | Yes | — | — | Yes | — | — | Yes (Gallery) | — | — | — | — |
| Quick Look or file preview | Yes (`Space`, `⌘Y`, preview pane) | Yes (single-click QuickLook, optional pane) | Yes (inspector) | Yes (Quick Look) | — | — | Yes (integrated text and hex viewer) | — | Yes (archive and file preview via QuickLook) | Yes (image protocols, scrollable previews) | Yes (selected file preview) |
| Info inspector | Yes (preview pane metadata, Get Info `⌘I`) | Yes (side inspector) | Yes (inspector) | Yes (Get Info) | Yes (Info, Attributes, Permissions modules) | — | Partial (footer and attributes dialog) | — | — | — | — |
| Sorting | Yes (Name, Kind, Date Modified, Date Added, Size, Tags) | — | — | Yes | — | — | Yes (Name, Extension, size, date and more) | — | — | — | — |
| Grouping | No | — | — | Yes (groups) | — | — | — | — | — | — | — |
| Hidden files toggle | Yes (`⇧⌘.`) | — | — | Yes (`⇧⌘.`) | Yes | — | Yes | — | — | — | — |
| Show file extensions | No | — | — | Yes | — | — | — | — | — | — | — |
| Thumbnails | Yes (Quick Look thumbnails) | — | — | Yes | — | — | — | — | — | Yes (image decoding) | — |
| Archive browsing as a folder | No | Yes (roadmap, shipped) | — | No (opens in Archive Utility) | — | — | Yes (read-only archive navigation) | — | Yes (archives open like folders) | — | — |

### 4. File operations

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Copy, move, paste | Yes (queue, drag, cut and paste, Move Items Here) | Partial (native drag and drop documented) | — | Yes | Yes (batch file operations, copy queues) | Yes (drag and drop between servers) | Yes (Copy, Move, Duplicate) | Yes (two-panel file management) | — | Yes (async file operations) | Yes (common file operations) |
| Rename | Yes (inline, one item) | — | — | Yes | Yes | — | Yes | — | — | Yes | Yes |
| Batch rename | No | No (planned under Next) | — | Yes | Yes (batch operations) | — | Yes (`Ctrl+M`, patterns) | — | — | Yes (visual mode bulk rename) | Yes |
| Duplicate | Yes (`⌘D`) | — | — | Yes | — | — | Yes | — | — | — | — |
| New folder | Yes (`⇧⌘N`, starts rename) | — | — | Yes | — | — | Yes | — | — | — | — |
| Compress to ZIP | Yes (ZIP via `ditto` and `zip`) | — | — | Yes (Compress) | — | — | Yes (ZIP, optional AES-256) | Yes (PRO) | Yes (writes ZIP) | — | — |
| Extract or unarchive | No | Yes (archive browsing, shipped) | — | Yes (Archive Utility) | — | — | Yes (opens archive formats) | Yes (PRO) | Yes (RAR, 7Z, TAR, ISO, CAB, LZH and more) | — | — |
| Delete and Trash | Yes (Trash and Delete Immediately with confirmation) | — | — | Yes | Yes (Secure Delete too) | — | Yes (Delete) | — | — | — | Yes |
| Undo | Yes (new folder, rename, duplicate, trash, compress, completed transfers) | — | — | Yes | — | — | — | — | — | — | — |
| Progress and cancel | Yes (Transfers window, Stop, Retry, status-bar Cancel) | — | — | Yes (copy progress and cancel) | Yes (copy queues) | — | — | — | — | Yes (task progress, cancellation, priority) | — |
| Conflict handling | Yes (Keep Both, Skip, Cancel; never overwrites) | — | — | Yes (Keep Both, Stop, Replace) | — | — | — | — | — | — | — |
| Checksums | No (byte-for-byte verify option only) | — | — | No UI | — | — | — | — | — | — | — |
| Drag and drop | Yes (panes, folders, sidebar, Trash, other apps, spring-loading) | Yes (native drag and drop) | — | Yes | Yes (Drop Stack) | Yes (local and between servers) | — | — | — | — | — |

### 5. Search

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| In-folder filter | Yes (toolbar field, substring tokens) | Yes (`/` in-place, typo tolerant) | Yes (fuzzy search and extension filters) | No (search field only) | — | — | Yes (Quick Search) | — | — | — | — |
| Fuzzy match | No (substring tokens only) | Yes (typo tolerance in filter and palette) | Yes (fuzzy search) | — | — | — | — | — | — | — | — |
| Content search | No | Yes (roadmap, shipped) | — | Yes (Spotlight) | — | — | Yes (attributes, content, Spotlight) | — | — | — | — |
| Kind, size or date filters | No | Yes (roadmap, shipped) | Partial (extension filters) | Yes (search attributes) | — | — | Yes (search by attributes) | — | — | — | — |
| Spotlight or This Mac search | Yes (This Mac and Tags via `NSMetadataQuery`) | — | — | Yes (Spotlight) | — | — | Yes (Spotlight) | — | — | — | — |
| Saved searches or Smart Folders | No | — | — | Yes (Smart Folders) | — | — | — | — | — | — | — |

### 6. Drives and network

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Cloud drive entries | Partial (iCloud Drive only) | Yes (iCloud, Google Drive, Dropbox, OneDrive appear automatically) | — | Yes (iCloud Drive and File Provider locations) | Yes (cloud) | Yes (Google Drive, OneDrive, Dropbox, S3, B2 and more) | — | Yes (Dropbox, Google Drive, OneDrive, S3, WebDAV; Box and B2 in PRO) | — | — | — |
| Connect to Server (SMB, AFP, NFS, WebDAV) | No | Partial (Connect to Server dialog; protocols not listed) | — | Yes (SMB/CIFS, NFS, FTP, WebDAV per Apple) | — | Yes (SMB, AFP, NFS) | Partial (FTP and SFTP; NetFS mounting in standalone build) | Yes (FTP, SFTP, FTPS, WebDAV, remote mounted as drive) | — | — | — |
| SFTP or FTP | No | Yes (first-class SFTP, roadmap shipped) | — | Yes (FTP) | — | Yes (SFTP, FTP) | Yes (FTP, SFTP) | Yes (FTP, SFTP, FTPS) | — | Partial (virtual filesystem for remotes) | — |
| Eject | No (in progress in another task; `isEjectable` is read) | — | — | Yes | — | — | — | — | — | — | — |
| Disk info or capacity | Partial (capacity read in `VolumeService`, free space in Get Info and status bar) | — | — | Yes (Get Info, status bar) | Yes (Size Browser) | — | Yes (free space in footer) | — | — | — | — |
| Favorites in sidebar | Partial (built-in list; custom favorites can be removed, not added) | — | — | Yes (pin, drag, reorder) | Yes (bookmarks) | — | Yes (Favorites and Quick Lists) | — | — | — | Yes (bookmarks) |
| Tag editing | Partial (read-only display, Tags collection, Get Info) | — | — | Yes | — | — | Partial (tag colors shown in Brief mode) | — | — | — | — |
| Saved server connections | No | Yes (saved servers, roadmap shipped) | — | Yes (Connect to Server favorites) | — | Yes (connection manager) | Yes (Connections quick list) | Yes (connection manager) | — | — | — |

### 7. Customisation

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Themes | No (follows system light and dark) | Yes (Catppuccin, Dracula, Nord, Gruvbox, Solarized, Tokyo Night, single-hue, per-color) | — | No | — | — | — | Yes (PRO) | Yes (theme support) | — | — |
| Accent color choice | Partial (uses the system accent color, no in-app picker) | Yes (per-color customization) | — | Yes (System Settings accent) | — | — | — | — | — | — | — |
| Icon size and view options | No (fixed sizes; View Options has four toggles) | — | — | Yes (icon size, grid spacing, text size, label position) | — | — | — | — | — | — | — |
| Sidebar arrangement | Partial (resize 190–320, collapse; no add, reorder or pin) | — | — | Yes | — | — | Yes (Favorites and Quick Lists) | — | — | — | — |
| Toolbar customization | No (fixed items, `allowsUserCustomization = false`) | — | — | Yes | — | — | — | — | — | — | — |
| Settings or config | Partial (General and Storage tabs, View Options) | Yes (Settings, optional Terminal, Preview, Information) | — | Yes (System Settings extensions) | — | — | Yes | — | Yes (DSL configuration and themes) | Yes (Lua plugins) | Yes (rifle, config files) |

### 8. Power features

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Workspaces or saved layouts | No | Partial (tabs and split layout restored on launch) | — | — | Partial (Tab Presets and bookmarks) | — | — | — | — | — | — |
| Saved searches | No | — | — | Yes (Smart Folders) | — | — | — | — | — | — | — |
| Multi-select batch operations | Yes (all views except column view selects only the last column) | — | — | Yes | Yes (batch file operations) | — | Yes | Yes | — | Yes | Yes |
| Checksums | No | — | — | No UI | — | — | — | — | — | — | — |
| Permissions editing | Partial (shown in Get Info, read-only) | — | — | Partial (Get Info permissions) | Yes (Attributes and Permissions modules) | — | Yes (Change Attributes; admin mode) | — | — | — | — |
| Symbolic links | No (links are not followed by the folder search) | — | — | — | — | — | Yes (Manage Links) | — | — | — | — |
| Script actions | No | Yes (roadmap, shipped: run your own shell scripts from the context menu) | — | Partial (Services, Automator Quick Actions) | Yes (shortcuts, automation) | — | Yes (external editors and tools) | — | Yes (plugins) | Yes (Lua plugins) | Yes (rifle and `scope.sh`) |
| Folder comparison or sync | No | — | — | No | Yes (FolderSync, Folder Merging, file comparison) | Yes (sync and compare are core transfer features) | — | — | — | — | — |
| Built-in tools | No | Partial (script actions) | — | Partial (Services) | Yes (hex editor, Git integration, Terminal, Size Browser) | — | Yes (viewer, terminal, admin mode) | Yes (PRO: process manager, MTP mounting, terminal) | Partial (archives) | Yes (plugins, previewers) | Partial (rifle) |

### 9. System integration

| Feature | Aster | Shuffle | File Pilot | Finder | Path Finder | ForkLift | Nimble Commander | Commander One | Marta | Yazi | ranger |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Quick Look | Yes (`Space`, `⌘Y`, preview pane) | Yes (QuickLook) | — | Yes | — | — | Partial (integrated viewer) | — | Yes | — | — |
| Services menu | Partial (menu exists; Aster provides no services) | — | — | Yes (Services) | — | — | — | — | — | — | — |
| Share sheet | No | — | — | Yes | Yes (macOS Share) | — | — | — | — | — | — |
| Drag items to the Dock | No | — | — | Yes | — | — | — | — | — | — | — |
| Finder Sync extension | No | — | — | n/a (host) | — | — | — | — | — | — | — |
| Menu bar extra | No | — | — | No | — | — | — | — | — | — | — |
| Default folder handler | Partial (declared as Alternate folder viewer; no default handler UI) | — | — | n/a (the default) | — | — | — | — | — | — | — |
| Auto-update | No | Yes (in-app self-updater) | — | via Software Update | — | — | — | — | — | — | — |
| Signed and notarised release | Partial (workflow signs and notarises when secrets are set; tagged builds are ad-hoc signed by default) | Yes (notarised by Apple) | — | n/a (system app) | — | — | — | — | — | — | — |

## What the comparison says

1. **Aster is already strong at the hard parts.** Safe transfers, conflict
   handling, undo, drag-and-drop feedback, adaptive layout and an automated UI
   audit are ahead of several paid apps. The gap is not file safety. It is
   visible surface area.
2. **Shuffle wins on the "feels like a product" list**: per-pane tabs, a
   command palette, `/` fuzzy filter, a terminal bar, cloud drives, a Connect
   to Server dialog, themes, notarised releases and an in-app updater. Aster
   has none of these today. These are the items the owner's "small and
   featureless" comment points at.
3. **Paid apps win on deep power tools**: batch rename, archive formats,
   permissions and attributes, folder sync, remote protocols, hex viewing,
   Git and terminal integration. Most of these are additive and can come
   after the surface is fixed.
4. **Aster's open-source peers** (Shuffle, Nimble Commander) show that a
   single native Swift or Rust codebase can be both fast and feature-rich.
   Nimble Commander proves deep features (batch rename, terminal, archives,
   FTP/SFTP, attributes) fit an open-source Mac app.
5. **Finder's advantages are system-level**: Finder Sync, share sheet,
   Services, default folder handling, Smart Folders, tags and iCloud/File
   Provider integration. These need system extensions and signing, so they
   belong in a later phase.

## Sources

- Aster: this repository at `3399ab2` (v0.3.0), `README.md`,
  `docs/ui-audit.md`, `Sources/Aster`, `Sources/AsterCore`, `Tests/AsterCoreTests`.
- Shuffle: <https://github.com/WizenPainter/shuffle> (`README.md`,
  `ROADMAP.md`, 249 stars at the time of writing).
- File Pilot: <https://filepilot.tech/> and <https://filepilot.tech/pricing>.
- Path Finder: <https://cocoatech.io/features>, <https://cocoatech.io/pricing>,
  Cocoatech support articles on Path Finder features and system requirements.
- ForkLift: <https://binarynights.com/>, <https://www.binarynights.com/manual>,
  <https://binarynights.com/store>.
- Nimble Commander: <https://magnumbytes.com/>,
  <https://github.com/mikekazakov/nimble-commander/blob/main/Docs/Help.md>.
- Commander One: <https://mac.eltima.com/file-manager.html> and
  <https://mac.eltima.com/pro-file-manager.html>.
- Marta: <https://marta.sh/> and <https://marta.sh/docs/>.
- Yazi: <https://github.com/sxyazi/yazi> and <https://yazi-rs.github.io/features>.
- ranger: <https://github.com/ranger/ranger>.
- Finder: Apple Support, "Organize your files in the Finder" and "Connect to
  servers and shared computers", plus the standard Finder feature set in
  macOS 15.
