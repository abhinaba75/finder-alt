# Aster

A fast, native macOS file browser built with AppKit, SwiftUI and Foundation. Aster is a local-alpha Finder alternative: dual panes, native window tabs, list and icon views, favorites, mounted volumes, filename search, Quick Look, Windows-style file paths, safe local file actions and a transfer queue.

Aster is built on Apple frameworks only. There is no Electron or web view.

## Requirements

- macOS 15 or later
- Xcode 16 or later (Swift 6 toolchain)
- No third-party packages

## Build and run

```sh
./scripts/build-app.sh
open dist/Aster.app
```

For development from Xcode or a terminal:

```sh
swift run Aster
```

`swift run` launches a bare executable without the app bundle (no custom icon or usage descriptions). Use the bundled app for normal use.

To run the core tests (these also build on Linux):

```sh
swift test
```

### Production arm64 DMG

The `Build macOS DMG` GitHub Actions workflow builds a release, arm64-only DMG on an Apple Silicon `macos-15` runner. A push to `main` uploads `Aster-<version>-arm64.dmg` and its `.sha256` checksum as workflow artifacts. Pushing a version tag such as `v0.1.0` also publishes them on the Releases page, but only when the signing and notarization secrets below are configured and the tag matches `CFBundleShortVersionString`:

https://github.com/abhinaba75/finder-alt/releases

Build the DMG locally on an Apple Silicon Mac with macOS 15 or later:

```sh
./scripts/build-dmg.sh
```

The DMG contains `Aster.app` and an Applications shortcut. The build is a release build for arm64 only.

### Signing and notarization

`scripts/build-app.sh` ad-hoc signs the app by default. To sign with a Developer ID Application certificate, set `CODE_SIGN_IDENTITY`:

```sh
CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

The release workflow signs and notarizes when these repository secrets are set:

- `MACOS_CERTIFICATE` – base64-encoded Developer ID Application certificate (`.p12`)
- `MACOS_CERTIFICATE_PASSWORD` – password for the certificate
- `MACOS_KEYCHAIN_PASSWORD` – optional temporary keychain password
- `NOTARY_APPLE_ID`, `NOTARY_PASSWORD`, `NOTARY_TEAM_ID` – notarization credentials

Without these secrets, pushes to `main` and local builds contain an ad-hoc signed app. Tagged releases fail the signing check until the secrets are configured. The `v0.1.0` release was built before this check and is ad-hoc signed. macOS 15 blocks ad-hoc signed apps downloaded from the internet: try to open Aster once, then go to System Settings → Privacy & Security and click Open Anyway. The app is not sandboxed in this build.

## What is in this alpha

- **One window, two panes.** Toggle the second pane with `⌘\` and switch the active pane with `⇧⌘\`. The active pane has an accent outline. Opening the split mirrors the left folder into the right pane.
- **Native tabs and windows.** `⌘T` or the tab-bar plus button opens a tab in the current window. `⌘N` opens a separate window. The Window menu has Show Previous Tab, Show Next Tab, Move Tab to New Window and Merge All Windows. Closing the last browser window keeps Aster running, like Finder; clicking the Dock icon opens a browser window again.
- **Browse.** List and icon views (`⌘1`, `⌘2`), column sorting by name, date, size or kind, folder-first ordering, name filtering, and a recursive filename search. Press Return in the search field to search subfolders. Search skips symbolic links and hidden items unless hidden files are shown. Date, size and kind columns are shown in list view.
- **Navigation and paths.** Back and forward history (`⌘[`, `⌘]`), enclosing folder (`⌘↑`), Go menu locations, Go to Folder (`⇧⌘G`), and double-click or `⌘O` to open. Folders open in Aster; documents and application bundles open in their default app. The path bar uses Windows-style paths by default, with an editable path field. The `C:\` button in the path bar, View → Windows-Style Paths (`⌥⌘P`) or Settings → General → Path style switches between Windows-style paths and the Mac breadcrumb bar.
- **Windows-style paths.** `C:` is the startup volume (`/`). The non-hidden folders in `/Volumes`, sorted by name, become `D:`, `E:` and so on up to `Z:`, and backslashes separate components: `C:\Users\alex\Documents`, `D:\Photos\2026`. The mapping is a display and typing convenience only; it never renames or moves files. Aster accepts typed Windows-style paths in the path field and in Go to Folder: `C:\Users\alex`, `c:/Users/alex`, `C:`, `D:\`, `C:Users\alex`, `\Users\alex`, `Users\alex`, quoted paths, `\\VolumeName\folder`, `\\?\C:\...` and `..`. Mac paths (`/Users/...`), `~` and relative paths also work in both places. `Copy Path` copies in the current path style; `Copy Windows Path` (File and context menus) always copies Windows-style paths. Drive letters follow the volumes present when the path is shown, so a copied path can change if volumes are mounted or removed later.
- **Sidebar.** Built-in favorites (Home, Desktop, Documents, Downloads, Applications, iCloud Drive when present), custom favorites added with Add to Sidebar, and mounted local, removable and network volumes. Eject or disconnect removable and network volumes from the sidebar context menu.
- **Quick Look.** `Space` or `⌘Y` previews the selection; arrow through multiple selected items inside Quick Look.
- **File actions.** New Folder, Rename (inline in list view, dialog in icon view), Duplicate, Move to Trash, Get Info, Copy Path, Copy Windows Path, Show Enclosing Folder, Reveal in Finder, Copy, Paste, Move Items Here and Copy/Move to Other Pane.
- **Transfers.** Copy and move within Aster run through a queue with byte progress, a Transfers window (`⌘0`), Stop, Retry, Clear and Show in Finder. Existing destinations prompt Keep Both, Skip or Cancel Transfer; nothing is silently overwritten. Copies are staged in a temporary file and published only after a complete write, then the source is removed for moves. Optional byte-for-byte verification is in Settings. Source changes, cancellation and failures keep the original and remove unfinished staged files. Quitting with active transfers asks before stopping them and waits for cleanup.
- **Cache controls.** Settings → Storage shows disk cache usage, offers a disk cache limit (Off, 128, 256, 512 or 1024 MiB) and clears cached thumbnails and icons. Clearing or turning off the cache never touches user files, transfers, favorites or settings. The memory cache is capped at 32 MiB.
- **Settings.** Hidden files, folders-first sorting, copy verification, Windows or Mac path style and the disk cache limit. Settings persist in `UserDefaults`.
- **Accessibility.** Controls carry accessibility labels and tooltips, standard AppKit tables and outlines expose rows and selection to VoiceOver, and standard menu commands work from the keyboard. Full keyboard navigation and VoiceOver rotor enhancements have not been tested yet.

## What is not built yet

- WebDAV, SFTP or other remote/internet connections. Mounted network volumes appear in the sidebar, but Aster has no built-in remote client or credential storage yet.
- Column and Gallery views, Spotlight (content) search, batch rename, undo/redo for file operations, drag and drop between panes/Finder, file tags editing, Compress/Get Info size calculation for folders.
- Background refresh of open folders when another app changes them (use `⌘R`), and restoring open windows across launches.
- App sandbox, automatic updates, localizations other than English.
- A Developer ID signed and notarized release. The workflow supports and requires it for new tags, but the `v0.1.0` release is ad-hoc signed.
- Physical drive hot-plug, permissions, power loss and sleep/wake have not been tested on hardware.

## Safety rules in the code

- Existing destinations are never replaced. The conflict prompt only offers Keep Both, Skip or Cancel.
- Failed or blocked Trash operations report an error; they never fall back to deleting permanently.
- Copies write to a staging file in the destination folder and are renamed into place only when complete. A failed or cancelled copy removes its staging file and leaves the source in place.
- Moves rename directly only when the source and destination share a device. Cross-volume moves always use the staged copy path (progress, cancellation, source-change checks and optional verification apply), publish the staged item, then remove the source. The source is removed only after the destination is complete.
- The disk cache only removes its own `.cache` files inside its private folder.

## Layout

- `Sources/AsterCore` – file model, local file system service, pane history, volume listing, disk cache, filename search, transfer engine and Windows-style path mapping/parsing. Platform-neutral and unit tested.
- `Sources/Aster` – macOS app: AppKit windows, panes, sidebar, menus, settings and transfers UI.
- `Tests/AsterCoreTests` – XCTest coverage for the core.
- `Packaging/Info.plist` and `Packaging/AppIcon.icns` – app bundle metadata and icon.
- `scripts/build-app.sh` – release app bundle builder.
- `scripts/build-dmg.sh` – release arm64 DMG builder with optional signing and notarization.
- `.github/workflows/build-macos-dmg.yml` – GitHub Actions workflow that tests, builds the arm64 DMG, uploads it as an artifact and publishes tagged releases.
- `scripts/make-icon.py` – regenerates the icon with only the Python standard library (`python3 scripts/make-icon.py`).

## Status

This is the first local-alpha slice. The core logic passes its 37 unit tests on Linux; in the macOS GitHub Actions workflow 35 tests pass and 2 cross-volume tests skip because the runner has no second volume. That workflow compiles the AppKit/SwiftUI app in release mode on an Apple Silicon runner, builds the arm64 DMG and publishes tagged releases. The app has not been opened and tested by hand yet, including the Windows-style path bar UI; treat the UI as alpha and expect rough edges.
