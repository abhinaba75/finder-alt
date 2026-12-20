# Aster

A native macOS file browser built with AppKit and Foundation. Aster is a Finder alternative with two independent panes, a source-list sidebar, real Mac paths, drag and drop, sorting, four view modes, Quick Look previews, tags, Get Info, Compress and safe transfers.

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

The `Build macOS DMG` GitHub Actions workflow runs on `macos-15` (Apple Silicon), runs the tests, builds the arm64 app and DMG, mounts the DMG and verifies `Aster.app`, the `Applications` shortcut, the arm64 architecture and the code signature. It uploads `Aster-<version>-arm64.dmg` and its `.sha256` checksum as artifacts. A version tag such as `v0.2.0` also publishes a GitHub release when it matches `CFBundleShortVersionString`:

https://github.com/abhinaba75/finder-alt/releases

The workflow also launches the built app on the runner and captures a screenshot artifact (`Aster-ci-screenshot`). This is a startup smoke check and does not exercise interactive UI.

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
- **Drag and drop.** Drag files and folders between panes, into sidebar folders, and into the Trash; drag items out to Finder, Mail, Terminal and other apps; drag files from other apps into a pane. Same-volume drags move, cross-volume drags copy, Option copies and Command moves. Multi-item drags, spring-loaded folders (hover about a second), drop highlight feedback, progress in the status bar and toolbar, and Undo are supported. Transfers use the safe transfer queue with conflict prompts (Keep Both, Skip or Cancel); nothing is silently overwritten.
- **Sorting and view options.** Sort By is in the toolbar, in each pane's status bar, in View ▸ Sort By and in context menus. Sort fields are Name, Kind, Date Modified, Date Added, Size and Tags, ascending or descending, with Folders on Top. Each folder remembers its sort field and direction. You can save the active sort as the default for new folders and reset folder sort memory in Show View Options (`⌘J`).
- **Four views.** List (`⌘2`) with Name, Date Modified, Size and Kind columns (Kind hides on narrow panes) and tag dots beside names; Icons (`⌘1`) with Quick Look thumbnails; Columns (`⌘3`) with ancestor columns and the current folder; Gallery (`⌘4`) with a large preview, metadata and a draggable filmstrip.
- **Search and filters.** The toolbar search field (`⌘F`) filters the current folder. While a query is active, a scope control in the pane header switches between Folder, Subfolders and This Mac. Subfolders uses the core filename search; This Mac and sidebar Tags use Spotlight (`NSMetadataQuery`). Hidden files toggle with `⇧⌘.` or View menu.
- **Native previews and info.** Quick Look with `Space` or `⌘Y`; a right-hand preview pane using `QLPreviewView` with file metadata (`⌥⌘P`); Get Info (`⌘I`) with icon, kind, total size including asynchronous folder size, dates, path, tags, permissions and free space.
- **File actions.** Inline rename in list, icon, column and gallery views; New Folder (auto-selects the new folder and starts rename); Duplicate; Move to Trash via `FileManager.trashItem`; Delete Immediately with confirmation; Copy, Cut, Paste and Move Items Here; Copy Path; Compress (`zip`/`ditto`); Open With (apps from `NSWorkspace` and an `NSOpenPanel` chooser); Reveal in Finder; Select All.
- **Undo.** Edit ▸ Undo reverses New Folder, Rename, Duplicate, Move to Trash, Compress and completed transfers. Undo for a copy moves the new copies to the Trash; undo for a move moves the items back.
- **Live refresh.** Each pane watches its folder with a `DispatchSource` file-system object and reloads after changes from other apps, with a short debounce. Volumes and sidebar mount state also update on mount and unmount notifications.
- **Transfers.** Copy and move run through a queue with byte progress, a Transfers window (Window ▸ Transfers), Stop, Retry, Clear and Show in Finder. Copies are staged and published only after a complete write. Optional byte-for-byte verification is in Settings.
- **Cache controls.** Settings → Storage shows disk cache usage, offers a disk cache limit (Off, 128, 256, 512 or 1024 MiB) and clears cached thumbnails. Clearing or turning off the cache never touches user files, transfers, favorites or settings.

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
- `Tests/AsterCoreTests` – XCTest coverage for the core.
- `Packaging/Info.plist` and `Packaging/AppIcon.icns` – app bundle metadata and icon.
- `scripts/build-app.sh` – release app bundle builder.
- `scripts/build-dmg.sh` – release arm64 DMG builder with optional signing and notarization.
- `.github/workflows/build-macos-dmg.yml` – tests, builds the arm64 DMG, verifies the mounted DMG, attempts a CI screenshot, uploads artifacts and publishes tagged releases.
- `scripts/make-icon.py` – regenerates the icon with the Python standard library.

## Status

The core has 44 unit tests covering file listing and sorting, path resolution (including rejection of Windows drive paths), breadcrumbs, drop planning, per-folder sort memory, history, transfers, cache and search. The macOS workflow runs the tests (the two cross-volume transfer tests skip on a single-volume runner) and builds the app and DMG. The UI compiles in CI, and the workflow launches the built app and uploads a startup screenshot artifact. Live interactions such as drag and drop, Quick Look, the preview pane, search scopes, menus and keyboard shortcuts have not been hand-tested on a Mac yet.
