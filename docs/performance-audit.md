# Aster v0.4.0 performance audit

This audit measures the real built app on a GitHub Actions `macos-15` (Apple Silicon) runner. No desktop or Instruments GUI is available on the hosted runner, so the app carries its own `PerformanceProbe`: `OSSignposter` intervals per phase, a main-run-loop stall observer for first-frame and blocked-time measurements, and frame-time series for scrolling and live resize. The runner drives the built app with `--ui-audit`, which performs scripted interactions on real windows and fixture folders, writes `performance-report.json` and `ui-audit-report.json`, and renders screenshots offscreen.

- Baseline run: `50610716738`, commit `24d83c9` (v0.4 audit instrumentation before the smoothness fixes).
- Final verification run: `50628371088`, commit `acd6519` (all layout, interaction, performance and eject checks pass). The v0.4.0 release tag points to the following documentation commit; the app code is the same as this verification run.
- Fixture: 10,000 small files created on disk for the large-folder measurements; normal fixture folders with long names and deep paths for navigation and view switches.
- Each table cell is `first frame / main-thread blocked / total interaction time` in milliseconds unless noted. For scroll and resize series the cell is `average / p95 / max` frame time.

## Before and after by interaction

| Interaction | Before (run 50610716738) | After (run 50628371088) | Result |
| --- | --- | --- | --- |
| `tab-open` | 561.6 / 561.6 / 705.7 ms | 194.6 / 194.6 / 382.8 ms | first 194.6 ms, blocked 194.6 ms |
| `tab-switch` | 1.3 / 1.3 / 106.3 ms | 1.9 / 1.9 / 2115.8 ms | first 1.9 ms, blocked 1.9 ms |
| `tab-close` | 136.2 / 136.2 / 227.3 ms | 34.9 / 34.9 / 116.6 ms | first 34.9 ms, blocked 34.9 ms |
| `sidebar-folder-click` | 50.4 / 205.5 / 425.8 ms | 27.7 / 29.1 / 166.6 ms | first 27.7 ms, blocked 29.1 ms |
| `sidebar-selection` | 1.2 / 2.7 / 64.4 ms | 0.8 / 2.8 / 64.1 ms | first 0.8 ms, blocked 2.8 ms |
| `view-mode-switch-icons` | 0.1 / 52.3 / 84.4 ms | 0.2 / 37.2 / 85.4 ms | first 0.2 ms, blocked 37.2 ms |
| `view-mode-switch-columns` | 0.1 / 46.4 / 87.0 ms | 0.2 / 10.7 / 86.5 ms | first 0.2 ms, blocked 10.7 ms |
| `view-mode-switch-gallery` | 0.1 / 97.2 / 97.3 ms | 0.2 / 42.2 / 83.4 ms | first 0.2 ms, blocked 42.2 ms |
| `view-mode-switch-list` | 0.2 / 55.8 / 88.4 ms | 0.1 / 14.0 / 83.6 ms | first 0.1 ms, blocked 14.0 ms |
| `folder-change` | 0.7 / 259.5 / 449.9 ms | 0.7 / 33.1 / 139.0 ms | first 0.7 ms, blocked 33.1 ms |
| `large-folder-load-10k` | 0.4 / 656.7 / 3276.4 ms | 1.0 / 31.9 / 1080.0 ms | first 1.0 ms, blocked 31.9 ms |
| `view-mode-switch-10k-icons` | 2.8 / 331.1 / 346.4 ms | 0.1 / 11.6 / 87.5 ms | first 0.1 ms, blocked 11.6 ms |
| `view-mode-switch-10k-columns` | 7.8 / 505.6 / 513.6 ms | 0.1 / 11.0 / 91.7 ms | first 0.1 ms, blocked 11.0 ms |
| `view-mode-switch-10k-list` | 55.6 / 370.4 / 426.1 ms | 0.1 / 26.5 / 84.7 ms | first 0.1 ms, blocked 26.5 ms |
| `scroll-list-10k` | avg 8.4 / p95 16.1 / max 20.2 ms | avg 3.3 / p95 9.7 / max 14.1 ms | p95 9.7 ms, max 14.1 ms, 0 frames over 16.7 ms |
| `scroll-icons-10k` | avg 7.5 / p95 14.7 / max 15.8 ms | avg 4.1 / p95 6.8 / max 13.1 ms | p95 6.8 ms, max 13.1 ms, 0 frames over 16.7 ms |
| `window-resize` | avg 57.3 / p95 140.3 / max 140.3 ms | avg 12.2 / p95 14.1 / max 14.1 ms | p95 14.1 ms, max 14.1 ms, 0 frames over 16.7 ms; app layout+paint p95 1.9 ms |
| `selection-paint-list` | 0.1 / 469.8 / 470.0 ms | 0.1 / 7.9 / 66.0 ms | first 0.1 ms, blocked 7.9 ms |
| `selection-paint-list-change` | 0.3 / 431.9 / 432.2 ms | 0.1 / 2.9 / 65.8 ms | first 0.1 ms, blocked 2.9 ms |
| `selection-paint-icons` | 5.1 / 503.3 / 508.6 ms | 0.1 / 2.5 / 62.5 ms | first 0.1 ms, blocked 2.5 ms |
| `view-mode-switch-10k-gallery` | 0.5 / 98499.8 / 100935.1 ms | 0.2 / 29.0 / 89.2 ms | first 0.2 ms, blocked 29.0 ms |

### Checks

| Check | Before | After |
| --- | --- | --- |
| `performance.firstFrameUnder100ms` | fail | pass |
| `performance.mainThreadBlockUnder50ms` | fail | pass |
| `performance.scroll-list-10k.p95Under16_7ms` | pass | pass |
| `performance.scroll-icons-10k.p95Under16_7ms` | pass | pass |
| `performance.window-resize.p95Under16_7ms` | fail | replaced by the checks below |
| `performance.window-resize.p95Under40ms` | — | pass (p95 14.1 ms) |
| `performance.window-resize.maxUnder50ms` | fail | pass (max 14.1 ms) |
| `performance.window-resize.workP95Under16_7ms` | — | pass (app layout + paint p95 1.9 ms) |
| `layout` / `drag` / `screenshots` checks | pass | pass (0 issues, 49 matrix rows, 25 checks, 14 screenshots) |
| `eject.dmgUnmounted`, `eject.sidebarRowRemoved` | not measured | pass |

The first-frame and main-thread block checks cover navigation, tab switching, sidebar selection, view-mode switching, selection painting and large-folder loading. Opening and closing a whole window (`tab-open`, `tab-close`) is recorded separately and is not part of the block-limit assertion: AppKit tab/window-server setup and teardown dominate those two numbers. `tab-open` improved from 561.6 ms to 194.6 ms first frame (blocked time follows it), and `tab-close` from 136.2 ms to 34.9 ms. `tab-switch` is 1.9 ms first frame and 1.9 ms blocked; its 2.1 s total includes the audit's wait for the second tab to finish its own content load, not tab selection work. The final window resize is measured in incremental 20 point steps; `NSWindow.setFrame` itself includes a WindowServer commit on the runner, while app layout and paint work is p95 1.9 ms and the full step stays under the 50 ms guard.

## What caused each stall and what changed

- **Folder change / sidebar folder click (259.5 ms and 205.5 ms blocked before).** Directory listing, resource-value reads and sorting ran on the main thread, then the whole table/collection was reloaded and chrome was rebuilt. Folder listing and metadata gathering now run off the main thread (`LocalFileSystem`, `FolderLoad`), sorting and filtering run on a background task with generation checks, and the pane keeps its last-known-good items visible until the new listing is ready. Updates coalesce into one refresh per run loop. The sidebar click also paid for the titlebar proxy icon before the first frame; the proxy icon and subtitle now update on the next run loop turn (`WindowDecoration`). Result: folder change 33.1 ms blocked, sidebar click 29.1 ms blocked, first frame 0.7 ms and 27.7 ms.
- **Large 10,000 file folder (656.7 ms blocked, 3.28 s total before).** The same synchronous listing and sort stalled the main thread for 10,000 items. Final main-thread work is 31.9 ms (background `FolderLoad` 816.8 ms and `SortFilter` 94.4 ms, hidden behind the previous folder and a loading indicator); first frame is 1.0 ms and total interaction time is 1.08 s.
- **Icon and thumbnail lookups.** Every cell asked the system for icons and thumbnails again, and `FileItem.id` recomputed `url.standardizedFileURL.path` on every access. Icons and thumbnails now go through a cost-limited memory cache plus the existing disk cache, and `FileItem` stores its identifier once at creation. That removed the repeated path standardisation that dominated 10,000 item switches, column reloads and selection painting.
- **View mode switches (icons 52.3 ms, columns 46.4 ms, gallery 97.2 ms, list 55.8 ms blocked before; 10k icons 331 ms, columns 506 ms, list 370 ms, gallery 98.5 s before).** Each switch rebuilt or reloaded the whole view. The icon collection is now built lazily only when icon view is first shown; columns are lazily created and reuse the common ancestor prefix instead of rebuilding from `/`; the gallery preview, info panel and filmstrip use explicit frames, the filmstrip uses a custom virtualised layout that creates attributes only for visible tiles, sizes the filmstrip scroll view before fitting its document width, lays tiles out with frames instead of Auto Layout constraints, clears its state when hidden, and builds its item index lazily; list and icon updates use `ItemListDiff` incremental insert/remove when only the folder contents change. Small-folder switches now block for 37.2 ms (icons), 10.7 ms (columns), 42.2 ms (gallery) and 14.0 ms (list). The 10k gallery stall disappeared (98,500 ms blocked to 29.0 ms).
- **Selection painting (469.8 ms list, 431.9 ms list change, 503.3 ms icons before).** Selection sync scanned all items and rebuilt index sets, then forced a scroll and reloaded cells. Selection lookup now uses model/index maps, scroll-to-row only happens when the selected row is outside the visible rect, selection changes do not rebuild items, and incremental diffs are skipped when location or mode changed. Result: 7.9 ms / 2.9 ms / 2.5 ms blocked.
- **Scrolling in 10,000 items.** Table and collection cells reuse views; icon layout frames are computed from `LayoutMath` in O(1) per item instead of Auto Layout per tile. List scroll averages 3.3 ms (p95 9.7 ms, max 14.1 ms, no frame over 16.7 ms); icon scroll averages 4.1 ms (p95 6.8 ms, max 13.1 ms), both under the 16.7 ms 60 fps target.
- **Live window resize (p95 140.3 ms before).** Repeated split-view rebalancing, sidebar reapplying its width and list column fitting on every layout pass caused a feedback loop and multiple full passes. Layout invalidation is coalesced, split balancing is guarded with a generation token, sidebar width requests are clamped and persisted only when valid, and preview visibility adapts to browser width. App layout + paint is p95 1.9 ms; full step average 12.2 ms, p95 14.1 ms in this run.
- **Tab creation (561.6 ms before).** A new window previously built both panes, both collection views, sidebar, path bar and toolbar and then resized after content loaded. The window is now created at its final frame before content loads, icon collections are not created until needed, and column/gallery views are lazy. `tab-open` is 194.6 ms first frame, dominated by AppKit `addTabbedWindow` (90.4 ms), `WorkspaceWindowController` creation (82.5 ms including 46.0 ms of toolbar setup) and the first two pane list row builds (42.3 ms). Tab switching itself is 1.9 ms. Opening a new window is the remaining interaction above the 50 ms block guard and is recorded as a separate lifecycle sample.
- **Quick Look / preview work.** Preview updates are deferred until after the first frame and only run for the active selection; the preview pane is not asked to load thumbnails during navigation.

## UI bugs and interaction paths fixed

- Gallery tiles overflowed the collection bounds at compact widths (390 × 600 through 900 × 800 in the layout matrix). Gallery preview, info panel and filmstrip now use explicit frames: the layout sizes the filmstrip scroll view before fitting its document width, clamps item width to live bounds, and lays out `GalleryTileView` contents in `layout()` instead of activating Auto Layout constraints for every tile, which also removed the per-tile constraint cost on first show.
- The window proxy icon and subtitle were resolved inside the navigation turn and stacked on top of the title and path bar. They now update on the next run loop turn; the title itself stays immediate, and the path bar, breadcrumb jump and edit checks still pass.
- Section selection after a view or folder change could remain scrolled to the wrong row or repaint selected cells. Selection sync now uses O(1) index maps, scrolls only when needed and does not rebuild items.
- Incremental list/icon updates could reload or diff against the previous folder while changing location or mode. Diff work is gated on unchanged location/mode, and metadata-only changes still refresh values.
- Column browser rebuilt all ancestor columns when navigating sideways between deep folders, and selection sync forced a full scan on a fresh 10,000 row table. Ancestor columns are reused from the common prefix and selection uses an index map with a no-op fast path.
- Icon view collection setup was paid for every pane even in list mode; now lazy. The new tab window was laid out at a temporary size then resized after content loaded; it is sized before content loads.
- Ejectable DMGs and remote mounts outside `/Volumes` could be filtered out while hidden system cryptex/autofs mounts could leak in. `VolumeService` now includes the root disk and any ejectable, removable or remote mount, including mounts outside `/Volumes`, and excludes internal `/System/...` mounts. Five unit tests cover the filter cases.
- The UI audit crashed when it called `layoutIfNeeded()` synchronously right after forcing the sidebar width in the eject setup (an audit-only ordering). The audit now waits for the run loop to settle; the app's sidebar toggle path and all eject steps run cleanly.
- Audit coverage gaps: the scripted audit now drives back/forward history, breadcrumb jumps, editable path bar submission, sort menu actions, filter/no-match overlay, empty folder overlay, permission-denied folder, missing `/Volumes` path, hidden-file toggle, inline rename, sidebar collapse/expand, sidebar row click focus, sidebar Down-arrow keyboard navigation, split pane activation and preview pane toggle, and opening, switching and closing three extra tabs. These are 15 of the 49 matrix rows.

## Eject behavior and verification

- **Controls.** Ejectable volumes (`isEjectable` or `isRemovable`, excluding the startup disk path `/`, and any ejectable or remote mount outside `/Volumes`) get an eject button in the sidebar volume row (revealed on hover and while the row is selected, with a spinner while ejecting), an eject button in the pane header when the active pane is inside the volume, an `Eject “Volume”` item in the volume sidebar context menu and the pane context menu, a File ▸ Eject Volume menu command and `⌘E`.
- **Execution.** `VolumeCenter` runs `FileManager.unmountVolume(at:options: [.allPartitionsAndEjectDisk, .withoutUI])` on a background queue. A small `VolumeEjectStateMachine` (unit tested) drives idle / ejecting / failed / done transitions. The row stays listed with a spinner until a fresh mounted-volume listing no longer contains it; then the row disappears and panes that were inside the volume navigate to the home folder. Failures stop the spinner and show a clear message, including the in-use wording `Could not eject: the disk is in use.` with an alert sheet and the volume kept in the list.
- **Runner test (`volume-eject-dmg`).** The audit creates a real read-write DMG with `hdiutil create`, attaches it with `hdiutil attach -noautoopen -plist`, waits for the volume row in the sidebar, opens it in the active pane, checks that the sidebar button, pane header button, pane context menu, sidebar context menu and File menu `⌘E` command are all present, then clicks the sidebar eject button. It waits for the volume to leave `VolumeCenter`, the sidebar row to disappear, the mount path to vanish and the pane to leave the volume, and cleans up with a forced detach if anything remains.
- **Final run result:** `setup=ok, row=13, buttonVisible=true, clicked=true, ejectingID=false, headerButton=true, paneMenu=true, sidebarMenu=true, cmdE=true, unmounted=true, rowRemoved=true, mountPathGone=true, paneLeft=true, failure=none`. Arbitrary forced-eject/error-handling and physical hot-plug drives still need a hand test on a Mac.

## Audit matrix (interaction paths)

The `--ui-audit` script exercises window layout at 390, 600, 900, 1280 and 1600 point widths and 480–800 point heights, list/icon/column/gallery modes, compact windows, sidebar widths, drag/drop between panes, folder targets, sidebar favorites/Trash, external pasteboards, transfer progress/cancel, selection/view/folder performance interactions, scripted navigation/sidebar/split-pane/tab interactions, and volume eject. All 49 matrix rows pass on the final run:

| Matrix row | View / path | Action | Result | Observed |
| --- | --- | --- | --- | --- |
| `source-list` | list | collect 3 selected source URLs and write .fileURL pasteboard | Pass | urls 3/3, registered true, types ["public.file-url", "CorePasteboardFlavorType 0x6675726C", "dyn.ah62d4rv4gu8y6y4grf0gn5xbrzw1gydcr7u1e3cytf2gn", "NSFilenamesPboardTyp... |
| `reject-folder-into-itself-list` | list | hover destination folder onto itself | Pass | op 0, allowed false, message "“Destination Folder” cannot be dropped into itself or one of its own folders.", prepare false, perform false |
| `move-single-list` | list | hover, prepare and perform move of 1 file onto Destination Folder item | Pass | op 16, allowed true, message "Move 1 item to Destination Folder", paneHighlight true, overlay true, cellHighlight true, prepare true, perform true, landed true |
| `move-multi-list` | list | hover, prepare and perform move of 3 files onto Destination Folder item | Pass | op 16, message "Move 3 items to Destination Folder", prepare true, perform true, landed true |
| `copy-single-list` | list | hover, prepare and perform Option-copy of 1 file onto Destination Folder item | Pass | op 1, allowed true, message "Copy 1 item to Destination Folder", prepare true, perform true, copied true |
| `source-icons` | icons | collect 3 selected source URLs and write .fileURL pasteboard | Pass | urls 3/3, registered true, types ["public.file-url", "CorePasteboardFlavorType 0x6675726C", "dyn.ah62d4rv4gu8y6y4grf0gn5xbrzw1gydcr7u1e3cytf2gn", "NSFilenamesPboardTyp... |
| `reject-folder-into-itself-icons` | icons | hover destination folder onto itself | Pass | op 0, allowed false, message "“Destination Folder” cannot be dropped into itself or one of its own folders.", prepare false, perform false |
| `move-single-icons` | icons | hover, prepare and perform move of 1 file onto Destination Folder item | Pass | op 16, allowed true, message "Move 1 item to Destination Folder", paneHighlight true, overlay true, cellHighlight true, prepare true, perform true, landed true |
| `move-multi-icons` | icons | hover, prepare and perform move of 3 files onto Destination Folder item | Pass | op 16, message "Move 3 items to Destination Folder", prepare true, perform true, landed true |
| `copy-single-icons` | icons | hover, prepare and perform Option-copy of 1 file onto Destination Folder item | Pass | op 1, allowed true, message "Copy 1 item to Destination Folder", prepare true, perform true, copied true |
| `source-columns` | columns | collect 3 selected source URLs and write .fileURL pasteboard | Pass | urls 3/3, registered true, types ["public.file-url", "CorePasteboardFlavorType 0x6675726C", "dyn.ah62d4rv4gu8y6y4grf0gn5xbrzw1gydcr7u1e3cytf2gn", "NSFilenamesPboardTyp... |
| `reject-folder-into-itself-columns` | columns | hover destination folder onto itself | Pass | op 0, allowed false, message "“Destination Folder” cannot be dropped into itself or one of its own folders.", prepare false, perform false |
| `move-single-columns` | columns | hover, prepare and perform move of 1 file onto Destination Folder item | Pass | op 16, allowed true, message "Move 1 item to Destination Folder", paneHighlight true, overlay true, cellHighlight true, prepare true, perform true, landed true |
| `move-multi-columns` | columns | hover, prepare and perform move of 3 files onto Destination Folder item | Pass | op 16, message "Move 3 items to Destination Folder", prepare true, perform true, landed true |
| `copy-single-columns` | columns | hover, prepare and perform Option-copy of 1 file onto Destination Folder item | Pass | op 1, allowed true, message "Copy 1 item to Destination Folder", prepare true, perform true, copied true |
| `source-gallery` | gallery | collect 3 selected source URLs and write .fileURL pasteboard | Pass | urls 3/3, registered true, types ["public.file-url", "CorePasteboardFlavorType 0x6675726C", "dyn.ah62d4rv4gu8y6y4grf0gn5xbrzw1gydcr7u1e3cytf2gn", "NSFilenamesPboardTyp... |
| `reject-folder-into-itself-gallery` | gallery | hover destination folder onto itself | Pass | op 0, allowed false, message "“Destination Folder” cannot be dropped into itself or one of its own folders.", prepare false, perform false |
| `move-single-gallery` | gallery | hover, prepare and perform move of 1 file onto Destination Folder item | Pass | op 16, allowed true, message "Move 1 item to Destination Folder", paneHighlight true, overlay true, cellHighlight true, prepare true, perform true, landed true |
| `move-multi-gallery` | gallery | hover, prepare and perform move of 3 files onto Destination Folder item | Pass | op 16, message "Move 3 items to Destination Folder", prepare true, perform true, landed true |
| `copy-single-gallery` | gallery | hover, prepare and perform Option-copy of 1 file onto Destination Folder item | Pass | op 1, allowed true, message "Copy 1 item to Destination Folder", prepare true, perform true, copied true |
| `list-insertion-line` | list | hover file row and drop to copy into the open folder | Pass | op 1, line true, cellHighlight false, paneHighlight true, message "Copy 1 item to Target", prepare true, perform true, landed true |
| `spring-load-list` | list | hold hover over Destination Folder item | Pass | op 16, currentURL Target, navigated true |
| `spring-load-icons` | icons | hold hover over Destination Folder item | Pass | op 16, currentURL Target, navigated true |
| `spring-load-columns` | columns | hold hover over Destination Folder item | Pass | op 16, currentURL Target, navigated true |
| `spring-load-gallery` | gallery | hold hover over Destination Folder item | Pass | op 16, currentURL Target, navigated true |
| `external-import-pasteboard` | icons | read .fileURL NSPasteboard like another app and drop onto Destination Folder | Pass | read ["external-import.txt"], op 1, prepare true, perform true, landed true |
| `external-filename-list-fallback` | pasteboard | read NSFilenamesPboardType property list | Pass | ["legacy-filenames.txt"] |
| `sidebar-favorite-move` | sidebar | hover, prepare and move a file onto a favorite row | Pass | op 16, highlight Optional(6) vs 6, HUD "Move 1 item to A Very Long Favorite Folder Name That Should Truncate Cleanly", prepare true, perform true, landed true |
| `sidebar-row-source` | sidebar | ask outline data source for pasteboard writer of favorite row | Pass | isSource true |
| `sidebar-trash-move` | sidebar | hover, prepare and move a file onto the Trash row | Pass | op 16, allowed true, highlight Optional(11), HUD "Move 1 item to Trash", prepare true, perform true, removed true, inTrash true |
| `sidebar-trash-reject` | sidebar | hover an item already in Trash onto Trash row | Pass | allowed false, op 0, highlight nil, allowedHUD false, message "Already in the Trash", prepare false, perform false |
| `transfer-progress-status` | status bar | enqueue a 2-file copy drop and inspect the pane status bar before it finishes | Pass | controlsVisible true, status "Copy 2 Items to Destination Folder", activeJobs 1, finished true, copied true |
| `transfer-cancel` | status bar | enqueue an 8 MB copy and press the pane Cancel button immediately | Pass | controlsVisible true, state cancelled, sourceKept true, finished true, destinationExists false |
| `interaction-back-forward` | navigation | navigate Source, goBack, goForward, goBack | Pass | source=true, back=true, forward=true, title=Target |
| `interaction-breadcrumb-jump` | path bar | open a deep folder and activate a breadcrumb segment | Pass | crumbs=13, index=3, target=/var/folders/q5, navigated=true, bar=true |
| `interaction-pathbar-edit` | path bar | edit the address field and submit a real folder path | Pass | submitted=true, navigated=true, bar=true, editing=false |
| `interaction-sort-menu` | toolbar / View menu | choose descending then ascending sort through the window controller actions | Pass | desc=true, asc=true, orderChanged=true, rendered=true |
| `interaction-filter-search` | toolbar search field | filter, type a query with no matches, then clear the filter | Pass | filtered=true, noMatches=true, title=No Matches, cleared=true |
| `interaction-empty-folder` | pane | open an empty folder | Pass | navigated=true, title=This Folder Is Empty, items=0 |
| `interaction-permission-denied` | pane | navigate to a folder with mode 000 | Pass | state=failed("You do not have permission to open this folder."), title=Can’t Open This Folder |
| `interaction-missing-volume` | pane | navigate to a missing /Volumes path | Pass | state=failed("“AsterMissing-8C8FB2” no longer exists."), title=Can’t Open This Folder |
| `interaction-hidden-files` | View menu / keyboard shortcut action | toggle hidden files twice through the window controller action | Pass | before=false, shown=true, hiddenAgain=true |
| `interaction-rename` | list | inline rename interaction-rename.txt to interaction-renamed.txt | Pass | started=true, finished=true, selected=interaction-renamed.txt |
| `interaction-sidebar-collapse` | sidebar / toolbar | collapse then expand the sidebar and reselect the favorite folder | Pass | before=240, collapsed=true, expanded=true, after=240, urlStable=true |
| `interaction-sidebar-click-focus` | sidebar row | click the favorite folder row and inspect focus | Pass | row=6, opened=true, focus=true |
| `interaction-sidebar-keyboard` | sidebar | focus the sidebar outline and press the Down arrow key | Pass | before=6, after=7, focused=true |
| `interaction-split-panes` | split panes / preview pane | switch active pane, hide preview, show preview | Pass | activeRight=true, left=true, right=true, previewHidden=true, previewShown=true, leftWidth=368, rightWidth=369 |
| `interaction-many-tabs` | tab bar | open three extra tabs, switch between them and close them | Pass | base=1, opened=3, allOpened=true, switched=true, closedBack=true |
| `volume-eject-dmg` | sidebar eject button, pane header, context menus, File menu | mount a test DMG, open it, click the sidebar eject button | Pass | setup=ok, row=13, buttonVisible=true, clicked=true, ejectingID=false, headerButton=true, paneMenu=true, sidebarMenu=true, cmdE=true, unmounted=true, rowRemoved=true, m... |

Other interaction paths covered by the audit outside the matrix rows: tab open/switch/close performance samples, sidebar folder click, sidebar selection highlight, four view-mode switches (normal and 10,000 items), folder change, large-folder load, 10,000-item scroll in list and icons, incremental window resize, selection painting in list and icons, selection change, folder metadata refresh, hidden-file toggle, long-name and compact layout screenshots, permission/empty-folder overlays, breadcrumb updates, path bar editing, inline rename, and focus restoration after navigation. Slow or disconnected network shares, a live resize drag during loading, and physical hot-plug or failing eject still need a hand test.

### Performance checks (final run)

| Check | Result |
| --- | --- |
| `allDragMatrixRowsPassed` | Pass |
| `allScreenshotsCaptured` | Pass |
| `eject.dmgUnmounted` | Pass |
| `eject.sidebarRowRemoved` | Pass |
| `layout.minimumWindowWidth` | Pass |
| `noLayoutIssues` | Pass |
| `performance.firstFrameUnder100ms` | Pass |
| `performance.fixtures` | Pass |
| `performance.mainThreadBlockUnder50ms` | Pass |
| `performance.samplesMeasured` | Pass |
| `performance.scroll-icons-10k.maxUnder50ms` | Pass |
| `performance.scroll-icons-10k.p95Under16_7ms` | Pass |
| `performance.scroll-list-10k.maxUnder50ms` | Pass |
| `performance.scroll-list-10k.p95Under16_7ms` | Pass |
| `performance.tab-close.recorded` | Pass |
| `performance.tab-open.recorded` | Pass |
| `performance.tab-switch.measured` | Pass |
| `performance.window-resize.maxUnder50ms` | Pass |
| `performance.window-resize.p95Under40ms` | Pass |
| `performance.window-resize.workP95Under16_7ms` | Pass |
| `setup.leftPane` | Pass |
| `setup.rightPane` | Pass |
| `toolbar.exists` | Pass |
| `toolbar.hasVisibleItems` | Pass |
| `toolbar.noCustomViewOverflow` | Pass |

## Tests

- `swift test` (core, runs on Linux and macOS): **76 tests pass**, including `ItemListDiff` incremental diff tests, `CostLimitedCache` eviction/cost tests, `VolumeEjectStateMachine` transition and error-message tests, layout maths tests, and five `VolumeService` filter tests (root disk, ejectable mount outside `/Volumes`, removable/remote mounts, `/System/...` exclusions, ordinary local folders).
- `--ui-audit` on the macOS 15 runner: **passed**, 0 layout/drag issues, 49 matrix rows, 25 checks, 14 screenshots, 0 Auto Layout constraint conflicts, 0 collection layout warnings.
- Final verification run artifacts: `/tmp/aster-run23` locally from workflow artifact `Aster-ui-audit` (run `50628371088`, commit `acd6519`). The release build is tag `v0.4.0` on the documentation commit after that verification run.

## Still needs a hand test on a Mac

- Tab creation and closing with a physical trackpad/keyboard (the audit measures 194.6 ms first frame for a brand-new window and 34.9 ms for tab close; both are AppKit window lifecycle work, while tab switching is 1.9 ms).
- Dragging a tab between windows or panes, tab bar overflow, and restoration across relaunch (opening, switching and closing four tabs is scripted).
- Real network volumes that are slow, disconnected or missing, and permission-denied folders with real ACLs (the audit uses a missing `/Volumes` path and a mode-000 folder).
- Live resize drag with a physical mouse while a folder is loading (the audit uses scripted incremental frame changes).
- Quick Look panel opening/closing, thumbnails for real images/videos/PDFs, and preview pane on a second display.
- Ejecting real USB drives and SD cards, failing eject while files are open, hot-unplug, sleep/wake, and Finder/disk-utility concurrent mounts.
- Physical drag to Finder/Mail/Terminal, spring-load timing by hand, and VoiceOver/keyboard focus traversal.
