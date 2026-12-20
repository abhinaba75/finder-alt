# Aster

A native macOS file browser built with AppKit and Foundation. Aster is a Finder alternative with two independent panes, a source-list sidebar, real Mac paths, drag and drop, sorting, four view modes, Quick Look previews, tags, Get Info, Compress, safe transfers and volume eject.

Aster uses Apple frameworks only. There is no Electron or web view.

## Requirements

- macOS 15 or later
- Xcode 16 or later (Swift 6 toolchain)
- Apple Silicon for the release DMG (the app target is built arm64-only in CI)
- No third-party packages

## Build and run

```sh
./scripts/build-app.sh
open dist/Aster.app
```

For a quick run from a terminal:

```sh
swift run Aster
```

`swift run` launches a bare executable without the app bundle icon or Info.plist. Use the bundled app for normal use.

Run the core tests (they also run on Linux):

```sh
swift test
```

### arm64 DMG and releases

The `Build macOS DMG` GitHub Actions workflow runs on `macos-15` (Apple Silicon), runs the tests, builds the arm64 app and DMG, mounts the DMG and verifies `Aster.app`, the `Applications` shortcut, the arm64 architecture and the code signature. It uploads `Aster-<version>-arm64.dmg` and its `.sha256` checksum as artifacts. A version tag such as `v0.4.0` also publishes a GitHub release when it matches `CFBundleShortVersionString`:

https://github.com/abhinaba75/finder-alt/releases/tag/v0.4.0

After building, the workflow launches the built app with its built-in `--ui-audit <directory>` automation mode. The running app resizes its real window, renders the window frame and its view hierarchy offscreen into PNG screenshots (the hosted runner does not grant screen capture permission, and offscreen rendering also covers 1280 and 1600 point windows on its 1024 point display), checks every visible frame against its superview and the window, drives the pane, sidebar, workspace and transfer code through a drag/drop matrix on real files, measures scripted UI interactions and their main-thread block times with signposts, and mounts a real DMG to test eject. The step fails on any frame or label overflow, failed matrix row, missing screenshot, failed performance check, failed eject check, Auto Layout constraint conflict or collection layout warning logged by the app. Screenshots, logs, `performance-report.json` and `ui-audit-report.json` are uploaded as the `Aster-ui-audit` artifact.

To run the same audit from a terminal on a Mac:

```sh
./scripts/build-app.sh
open -n --stdout /tmp/aster-ui-audit.stdout --stderr /tmp/aster-ui-audit.stderr \
  dist/Aster.app --args --ui-audit "$PWD/dist/ui-audit"
cat dist/ui-audit/ui-audit-report.json
```

Build the DMG locally on an Apple Silicon Mac:

```sh
./scripts/build-dmg.sh
```

The DMG contains `Aster.app` and an Applications shortcut.

### Signing and notarization

`scripts/build-app.sh` ad-hoc signs the app by default. To sign with a Developer ID Application certificate, set `CODE_SIGN_IDENTITY`. The release workflow signs and notarizes when these repository secrets are set:

- `MACOS_CERTIFICATE` – base64-encoded Developer ID Application certificate (`.p12`)
- `MACOS_CERTIFICATE_PASSWORD` – password for the certificate
- `MACOS_KEYCHAIN_PASSWORD` – optional temporary keychain password
- `NOTARY_APPLE_ID`, `NOTARY_PASSWORD`, `NOTARY_TEAM_ID` – notarization credentials

Without these secrets the workflow builds an ad-hoc signed DMG. The release title and notes say that the build is ad-hoc signed. On macOS 15, open an ad-hoc signed app once, then go to System Settings → Privacy & Security and click Open Anyway. The app is not sandboxed.

## What is in Aster

- **Real Mac paths.** The path bar shows the real Mac path with forward slashes, for example `/Users/you/Downloads`, as clickable breadcrumb segments. Click the bar, click the pencil, or press `⌘L` to edit the full path. Typed paths accept `/Users/...`, `~/Documents`, quoted paths and paths relative to the current folder. Windows drive paths such as `C:\Users\you` are never mapped to fake drives: Aster shows a clear message that Windows drive paths do not exist on this Mac. `Copy Path` copies the real POSIX path. There is no `C:\` toggle or path-style setting.
- **Native sidebar.** An `NSOutlineView` inside an `NSVisualEffectView` source list with Favorites (Home, Desktop, Documents, Downloads, Applications, AirDrop when present, and Recents), iCloud (when iCloud Drive exists), Locations (Computer, Trash), mounted Volumes and standard Finder Tags with colours. Clicking an item navigates the active pane. The sidebar is collapsible (`⌥⌘S`, toolbar button, or View menu) and remembers its width.
- **Two independent panes.** Each pane has its own folder, history, view mode, sort order, search scope and selection. The active pane has an accent bar and accent-coloured title. The panes share the remaining space evenly unless you drag the divider.
- **Drag and drop.** Drag files and folders between panes, onto folder items, into sidebar favorites, and into the Trash; drag items out to Finder, Mail, Terminal and other apps; drag files from other apps into a pane. Same-volume drags move, cross-volume drags copy, Option copies and Command moves. While dragging, the destination pane gets an accent border and tint, the hovered folder row or cell is highlighted, list view draws an insertion line between rows, a floating label shows the count and operation (for example “Move 3 items to Documents” or “Copy 2 items”), and rejected drops show a short reason. Icon/grid drag sessions start from the collection item with the selected file URLs. Multi-item drags, spring-loaded folders (hover about a second), opening a hovered folder, progress with Cancel in the pane status bar, and Undo are supported. Transfers use the safe transfer queue with conflict prompts (Keep Both, Skip or Cancel); nothing is silently overwritten.
- **Sorting and view options.** Sort By is in the toolbar, in View ▸ Sort By and in context menus. Sort fields are Name, Kind, Date Modified, Date Added, Size and Tags, ascending or descending, with Folders on Top. Each folder remembers its sort field and direction. You can save the active sort as the default for new folders and reset folder sort memory in Show View Options (`⌘J`).
- **Four views.** List (`⌘2`) with Name, Date Modified, Size and Kind columns (columns hide as the pane narrows) and tag dots beside names; Icons (`⌘1`) with Quick Look thumbnails; Columns (`⌘3`) with ancestor columns and the current folder; Gallery (`⌘4`) with a large preview, metadata and a draggable filmstrip. Gallery metadata collapses on narrow panes.
- **Search and filters.** The toolbar search field (`⌘F`) filters the current folder. While a query is active, a scope control in the pane header switches between Folder, Subfolders and This Mac. Subfolders uses the core filename search; This Mac and sidebar Tags use Spotlight (`NSMetadataQuery`). Hidden files toggle with `⇧⌘.` or View menu.
- **Native previews and info.** Quick Look with `Space` or `⌘Y`; a right-hand preview pane using `QLPreviewView` with file metadata (`⌥⌘P`); Get Info (`⌘I`) with icon, kind, total size including asynchronous folder size, dates, path, tags, permissions and free space.
- **File actions.** Inline rename in list, icon, column and gallery views; New Folder (auto-selects the new folder and starts rename); Duplicate; Move to Trash via `FileManager.trashItem`; Delete Immediately with confirmation; Copy, Cut, Paste and Move Items Here; Copy Path; Compress (`zip`/`ditto`); Open With (apps from `NSWorkspace` and an `NSOpenPanel` chooser); Reveal in Finder; Select All.
- **Undo.** Edit ▸ Undo reverses New Folder, Rename, Duplicate, Move to Trash, Compress and completed transfers. Undo for a copy moves the new copies to the Trash; undo for a move moves the items back.
- **Smooth navigation and large folders.** Folder reads, metadata gathering and sorting run off the main thread; the current folder stays visible while the next one loads; list and icon updates apply incremental insert/remove diffs; icons and thumbnails use memory and disk caches; the icon view is built lazily; column view reuses ancestor columns; gallery uses a virtualised filmstrip; selection updates use index maps instead of rescanning every item. The built app records first-frame, main-thread block and frame times with `OSSignposter` and ships the numbers in [`docs/performance-audit.md`](docs/performance-audit.md).
- **Eject volumes.** Mounted DMGs, ejectable drives and removable volumes have an eject button in the sidebar row (on hover and selection), an eject button in the pane header when a pane is inside the volume, an Eject item in the sidebar and pane context menus, a File menu command and `⌘E`. The unmount runs off the main thread, shows a spinner, keeps the row until the system confirms the unmount, refreshes the sidebar and moves panes out of the volume. Failures show a clear message and keep the volume listed.
- **Live refresh.** Each pane watches its folder with a `DispatchSource` file-system object and reloads after changes from other apps, with a short debounce. Volumes and sidebar mount state also update on mount and unmount notifications.
- **Transfers.** Copy and move run through a queue with byte progress, a Transfers window (Window ▸ Transfers), Stop, Retry, Clear and Show in Finder. Copies are staged and published only after a complete write. Optional byte-for-byte verification is in Settings.
- **Cache controls.** Settings → Storage shows disk cache usage, offers a disk cache limit (Off, 128, 256, 512 or 1024 MiB) and clears cached thumbnails. Clearing or turning off the cache never touches user files, transfers, favorites or settings.

## Layout, performance and drag/drop audit

The v0.4.0 smoothness, interaction and eject audit is in [`docs/performance-audit.md`](docs/performance-audit.md). It has before and after numbers for every measured interaction from the real macOS 15 runner, the cause and fix for each stall, the UI bugs found, the eject test result and the 49-row interaction matrix (drag, sidebar, transfer, navigation, split-pane, tab and eject rows). The v0.3.0 layout audit is in [`docs/ui-audit.md`](docs/ui-audit.md).

Layout fixes:

- Pure layout decisions live in `AsterCore/Services/LayoutMath.swift` and are unit tested: adaptive sidebar width, equal pane balancing, automatic preview collapse below 600 pt of browser width, list column visibility, grid item sizing with inset slack, gallery metadata/filmstrip sizing, compact header visibility and breadcrumb fitting.
- Toolbar View and Sort are menu toolbar items that collapse into the toolbar overflow menu. The pane status bar no longer duplicates sorting.
- The path bar uses non-scrolling breadcrumb buttons with ellipsis and a hidden-folder menu; long paths never push the titlebar or toolbar wider. The window minimum size is 390 × 480 points and is checked by the audit.
- The pane header, scope popup, status bar, sidebar rows, list cells, preview pane, grid cells and gallery metadata use Auto Layout with compression resistance and truncation or wrapping. The audit checks 390, 600, 900, 1280 and 1600 point widths at 480–800 point heights.
- List rows use the plain table style, list columns only appear when the pane leaves Name enough room (Size from 220 pt, Date Modified from 380 pt, Kind from 480 pt), and Name takes the remaining width.
- The icon view uses a custom `AdaptiveIconFlowLayout` that computes centered item frames from `LayoutMath` instead of `NSCollectionViewFlowLayout`, so item widths never trip flow-layout validation during transient pane sizes.
- The gallery filmstrip reserves room for the legacy horizontal scroller and its metadata column collapses on narrow panes. Sidebar width requests are clamped against the browser minimum before they reach the split view, so compact windows do not enter a layout loop.
- Settings, View Options and Get Info are resizable; Get Info scrolls and wraps long paths.

Drag/drop matrix proved by `--ui-audit` on the macOS 15 runner (real files in a temporary fixture, screenshots before/during/after):

| Source → destination | List | Icons/grid | Columns | Gallery |
| --- | --- | --- | --- | --- |
| Source URLs for selected items | Yes | Yes (collection item drag helper) | Yes | Yes |
| Move single/multiple onto folder item | Yes | Yes | Yes | Yes |
| Option copy onto folder item | Yes | Yes | Yes | Yes |
| Reject folder dropped into itself | Yes (no-drop reason) | Yes | Yes | Yes |
| Spring-load hover into folder | Yes | Yes | Yes | Yes |
| Drop into open pane / insertion line | Yes (insertion line) | — | — | — |
| Sidebar favorite, Trash, sidebar source row | Yes | Yes | Yes | Yes |
| External `.fileURL` and `NSFilenamesPboardType` pasteboards | Yes | Yes | Yes | Yes |
| Progress status with Cancel | Yes | Yes | Yes | Yes |

Screenshots rendered by the runner cover 900, 1280 and 1600 point widths at 660 points high in list and grid views with long paths, long file names and the sidebar at 320 points, a compact 390 × 480 window, and before/during/after drag in list and grid views. The 14 PNG files from the passing v0.4.0 audit run are in [`docs/screenshots/v0.4.0`](docs/screenshots/v0.4.0). They are offscreen renders of the window frame view cache, not screen captures.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| New Window / New Tab | `⌘N` / `⌘T` |
| New Folder | `⇧⌘N` |
| Open | `⌘O` |
| Rename | `Return` (in a file view) |
| Quick Look | `Space` or `⌘Y` |
| Copy / Cut / Paste | `⌘C` / `⌘X` / `⌘V` |
| Move Items Here | `⌥⌘V` |
| Copy Path | `⌥⌘C` |
| Select All | `⌘A` |
| Find | `⌘F` |
| Move to Trash | `⌘⌫` or `Delete` |
| Delete Immediately | `⌥⌘⌫` |
| Get Info | `⌘I` |
| Duplicate | `⌘D` |
| Undo | `⌘Z` |
| Icons / List / Columns / Gallery | `⌘1` / `⌘2` / `⌘3` / `⌘4` |
| Show View Options | `⌘J` |
| Show/Hide Hidden Files | `⇧⌘.` |
| Back / Forward | `⌘[` / `⌘]` |
| Enclosing Folder | `⌘↑` |
| Go to Folder | `⇧⌘G` |
| Edit Path | `⌘L` |
| Show/Hide Sidebar | `⌥⌘S` |
| Show/Hide Preview Pane | `⌥⌘P` |
| Home / Documents / Downloads / Applications | `⇧⌘H` / `⇧⌘O` / `⌥⌘L` / `⇧⌘A` |
| Eject Volume | `⌘E` |

## Safety rules in the code

- Existing destinations are never replaced during copy or move. The conflict prompt only offers Keep Both, Skip or Cancel.
- A failed or blocked Trash operation reports an error; it never falls back to permanent deletion.
- Copies write to a staging file in the destination folder and are renamed into place only when complete. A failed or cancelled copy removes its staging file and leaves the source in place.
- Moves rename directly only when the source and destination share a device. Cross-volume moves always use the staged copy path, publish the staged item, and remove the source only after the destination is complete.
- Delete Immediately asks for confirmation and is not undoable.
- Folder reads use `NSFileCoordinator` on macOS. File metadata comes from URL resource keys, and Finder tags are read from the tag resource key.
- The disk cache only removes its own files inside its private folder.

## Known limits

- No WebDAV, SFTP or other remote connections. Mounted network volumes appear in the sidebar.
- No batch rename, tag editing inside Aster (assign tags in Finder; they appear here and in the sidebar Tags collection), or restoring open windows and tabs across launches.
- The column view supports multi-selection in the current column; list, icon and gallery views support multi-selection everywhere.
- AirDrop opens the system AirDrop app from the sidebar.
- Folder sizes in Get Info are calculated in the background and may take a moment for large folders.
- No Developer ID signed or notarized build yet; tagged releases are ad-hoc signed unless the signing secrets are configured.
- Physical hot-plug drives, permissions edge cases and sleep/wake have not been tested on hardware.

## Layout

- `Sources/AsterCore` – platform-neutral core: file model and sorting, local file system, path input resolver and breadcrumbs, per-folder sort memory, navigation history, drop planner, volume listing, filename search, coordinated file reads, transfer engine and disk cache. Unit tested.
- `Sources/Aster` – macOS app: AppKit window, toolbar and path bar, sidebar, panes, list/icon/column/gallery views, preview pane, menus, settings, Get Info, View Options and transfers UI.
- `Sources/Aster/Automation/UIAuditRunner.swift` – in-app `--ui-audit` runner used by CI for window layout checks, screenshots, drag/drop matrix, performance interactions and the mounted DMG eject test.
- `Sources/Aster/Support/PerformanceProbe.swift` – `OSSignposter` phase timing, run-loop stall measurements and frame-time series used by the audit.
- `Tests/AsterCoreTests` – XCTest coverage for the core, including layout maths, drop validation, incremental list diff, cost-limited cache and volume eject state machine tests.
- `docs/ui-audit.md` – v0.3.0 system design and UI audit: inventory, layout risks and drag/drop gaps before the fixes, plus the post-fix verification results.
- `docs/performance-audit.md` – v0.4.0 smoothness audit: before/after performance numbers, stall causes and fixes, UI bugs, eject test and the interaction matrix.
- `docs/screenshots/v0.4.0` – the 14 audit screenshots rendered by the passing macOS 15 workflow run.
- `docs/screenshots/v0.3.0` – the 14 screenshots from the v0.3.0 layout audit.
- `Packaging/Info.plist` and `Packaging/AppIcon.icns` – app bundle metadata and icon.
- `scripts/build-app.sh` – release app bundle builder.
- `scripts/build-dmg.sh` – release arm64 DMG builder with optional signing and notarization.
- `.github/workflows/build-macos-dmg.yml` – tests, builds the arm64 DMG, verifies the mounted DMG, runs the real UI audit with screenshots, fails on layout constraint conflicts or collection layout warnings, uploads artifacts and publishes tagged releases.
- `scripts/make-icon.py` – regenerates the icon with the Python standard library.

## Status

The core has 76 unit tests covering file listing and sorting, path resolution (including rejection of Windows drive paths), breadcrumbs, drop planning and drop validation messages, per-folder sort memory, history, transfers, cache, search, layout maths, incremental list diffs, cost-limited caches, the volume eject state machine and the volume list filter. The macOS workflow runs the tests (the two cross-volume transfer tests skip on a single-volume runner), builds and verifies the arm64 DMG, and runs the in-app UI audit on the real built app. The passing v0.4.0 audit run recorded 0 layout or drag issues, 0 Auto Layout constraint conflicts, 0 collection layout warnings, all 49 matrix rows (drag, sidebar, transfer, navigation, split-pane, tab and eject), all 25 checks, all 14 screenshots, a minimum window width of 390 points, and passing first-frame, main-thread block, scroll and resize checks; the mounted DMG test ejected the volume and removed its sidebar row. A synthetic audit cannot replace a physical mouse, so dragging out to other applications, real spring-loaded mouse timing, permission edge cases, physical hot-plug drives, failing eject, sleep/wake, slow network shares and physical tab creation/closing and dragging still need hand testing on a Mac. Quick Look, menus and keyboard shortcuts still need a hand pass.
