# Aster UI and Drag-and-Drop Audit

This audit describes what the v0.2.0 code actually did before the v0.3.0
changes. It is based on reading every view and controller under
`Sources/Aster`, not on the feature list in the README.

## 1. Windows and chrome

### Main workspace window

- `NSWindow` content size `1240 x 680`, initial size capped at `1280 x 800`,
  minimum size `940 x 600`.
- Style mask: titled, closable, miniaturizable, resizable. Unified toolbar.
- `NSTitlebarAccessoryViewController` at `.bottom` contains the path bar in a
  container with a fixed `900 x 42` frame and `.width` autoresizing.
- Toolbar items: Sidebar, Back, Forward, View (custom `NSSegmentedControl` with
  four 34-point segments), Sort (`NSMenuToolbarItem`), New Folder, flexible
  space, Search (`NSSearchToolbarItem`, preferred width 210).
- `window.title` and `window.subtitle` show the active folder name and
  "Saved Search" for virtual folders.

### Workspace split

- Outer `NSSplitViewController`: sidebar item minimum 190, maximum 320,
  collapsible, holding priority 270; browser item minimum 520, not collapsible,
  holding priority 200.
- Inner `BrowserSplitViewController`: left and right panes minimum 250 each,
  not collapsible, holding priority 250; preview item minimum 240, maximum 400,
  collapsible, holding priority 260, initial width 300.
- Panes are rebalanced on every layout pass unless the user dragged a divider.

### Sidebar

- `NSVisualEffectView` source list with an `NSOutlineView`, one column,
  initial width 200, row height 28, section rows 26, indentation 10.
- Rows: Favorites (Home, Desktop, Documents, Downloads, Applications, AirDrop
  when present, Recents), optional iCloud Drive, Locations (Computer, Trash),
  mounted Volumes, and seven standard Tags.
- Cell: 18-point icon, single-line label, tail truncation.

### Pane

- Root `PaneRootView` with a 3-point accent bar at the top for the active pane.
- Header: fixed 36-point height; title label; right stack with transfer
  progress bar (68 points), loading spinner, search summary label, and a
  three-segment scope control fixed at 186 points.
- Content: one of four views pinned to the content area:
  - List: `NSTableView`, row height 28, columns Name, Date Modified (150),
    Size (60), Kind (84, hidden below 470 points of content width).
  - Icons/grid: `NSCollectionViewFlowLayout`, item `112 x 112`, spacing 10/12,
    section insets 16, custom `FileCollectionViewItem`.
  - Columns: horizontal stack of `NSTableView` columns, each column fixed at
    210 points, current folder rightmost.
  - Gallery: preview image plus 190-point metadata stack (priority 750) above
    a 120-point horizontal filmstrip of `102 x 98` tiles.
- Empty state overlay: `PaneEmptyStateView` centered vertically with a 340-point
  preferred subtitle width.
- Inline rename field: manually positioned frame over the selected item.
- Status bar: fixed 30-point height, single-line status label, and a second
  Sort button.

### Preview pane

- Header "Preview"; rounded preview container with `QLPreviewView` or a
  placeholder icon (112 points) and wrapping label; vertical metadata stack
  with six labels pinned to the bottom with 12-point inset.

### Auxiliary windows

- Transfers: `NSPanel` `520 x 420`, minimum `430 x 260`, SwiftUI list.
- Settings: fixed `540 x 340` window.
- View Options: `NSPanel` `410 x 300` with a fixed SwiftUI frame.
- Get Info: `NSPanel` `390 x 480`, minimum `360 x 420`; 64-point icon, title,
  two-column grid with a fixed 108-point label column; no bottom or trailing
  constraint on the Copy Path button; no scrolling for long paths.

## 2. Layout defects found

### Window and split overflow

1. Minimum window width 940 is larger than the sum of the split minimums in
   some states. At 940 with sidebar 320 and preview 300, the browser gets about
   619 points, but the browser's children require `250 + 250 + 240 + dividers =
   742` points. Auto Layout cannot satisfy the split view minimums, so panes
   keep their minimum widths and are clipped by the window.
2. At 900, 600 and 390 points wide the window refuses to resize because of
   `minSize = 940 x 600`. The layout was never proven below 940.
3. Sidebar width is stored as 190-320 regardless of window width. Combining a
   wide sidebar with a narrow window leaves no room for two panes.
4. Preview pane minimum thickness 240 is enforced whenever it is open, with no
   check for available browser width. It squeezes both file panes.
5. `browserItem.minimumThickness = 520` and inner pane minimum 250 make it
   impossible to fit the panes inside a small window without clipping.

### Toolbar and path bar

6. The path bar lives in a fixed-height container (`42`) with a fixed 900-width
   initial frame and `.width` autoresizing. Its height constraint is a required
   `30` inside a container of height 42 with no bottom constraint.
7. Breadcrumb buttons all have required horizontal compression resistance
   inside a horizontal `NSScrollView`. Long paths do not truncate; the bar
   scrolls to the end, hiding the leading folders with no ellipsis or menu.
8. The custom `NSSegmentedControl` toolbar item has four fixed 34-point
   segments and no overflow handling. Combined with a 210-point search item
   and six other items, the toolbar is wider than a 900-point window and has
   no compact presentation.
9. The path bar is built from buttons with unbounded intrinsic widths and no
   `lineBreakMode`. A single long folder name can make the stack wider than the
   window.

### Pane header and status bar

10. The header's right stack has a required 186-point scope control and a
    68-point progress bar with trailing pinning, while the title has required
    compression resistance. On a narrow pane (below roughly 310 points) the
    title, right stack and scope control conflict or push each other outside
    the pane.
11. The scope control stays fixed at 186 points and appears only while a query
    is active, so the header changes width abruptly and overflows exactly when
    search is used in a narrow pane.
12. The transfer progress bar is duplicated in the header and status text, and
    the Sort control is duplicated in the toolbar, status bar, View menu and
    context menus. The status bar Sort button competes with the status label
    for width and there is no Cancel control during a transfer.
13. `statusLabel` truncates, but only after the sort button claims its intrinsic
    width; at narrow widths the useful status text disappears.

### List view

14. Date (150) and Size (60) columns remain at narrow widths. The Name column
    minimum is 96, so the table requires at least 306 points plus Kind. Below
    that, horizontal scrolling appears instead of hiding low-value columns.
15. `fitListColumns` changes column widths and table frame in `viewDidLayout`,
    which can trigger a second layout pass and leaves the table wider than the
    clip view at some widths.
16. Cell labels use truncation, but the Name cell's tag dots keep a required
    width and the label trailing constraint is `lessThanOrEqualTo`, so a very
    long name could leave the label wider than the cell if hugging priorities
    are not set. All labels should lower compression resistance explicitly.

### Icons/grid view

17. Flow layout item width is fixed at 112 with 16-point insets. In a pane
    narrower than 144 points the item extends past the clip view (no horizontal
    scroller), so the icon and label are clipped outside the pane.
18. `updateCollectionFrame` sets the collection view width to the clip width
    but does not reduce item size for narrow panes; labels inside items are
    centered and truncate, but the item itself can exceed the visible width.
19. The item view has a 64-point icon and two-line label inside a fixed
    `112 x 112` item; the label's bottom is not constrained, so two lines plus
    tag dots can touch or exceed the item's bottom when fonts scale.

### Column view

20. Every column has a required width of 210 points. On a 390-point window the
    first column already uses more than half of the browser; the trailing
    column is scrolled horizontally, which is expected, but the column view
    has no minimum column width change for narrow panes and no visible end
    padding. The horizontal scroller overlays the last row.
21. Ancestor columns are loaded asynchronously and selected after the fact;
    there is no placeholder state, so the column stack jumps in width.

### Gallery view

22. The preview container requires `14 + 90 (image) + 12 + 90 (info) + 14 =
    220` points inside its own 24-point margins. Below roughly 244 points wide
    the constraints conflict and the info stack or image overflows.
23. The info stack has a 190-point width at priority 750 and no top/bottom
    limits, only `centerY`. With a short window the stacked labels can extend
    above or below the preview container.
24. The filmstrip scroll view has a fixed 120-point height and no minimum
    height; at short heights the preview container collapses below the info
    stack height.
25. `GalleryTileView` name label has no bottom constraint, and the tile view
    lacks trailing/leading constraints for tag dots (none exist); two-line names
    can extend below the 98-point tile.

### Preview pane

26. The placeholder icon is fixed at 112 points and centered with a label below;
    at very short heights the label can overlap the container bottom.
27. Metadata labels are pinned to the bottom and can grow upward without a
    top bound, overlapping the preview container when paths wrap to two lines.
28. `PreviewPaneViewController` header and metadata are inside the split item
    with minimum 240; at 240 the 112-point icon fits, but the 14-point side
    insets leave 212 points, which is tight with long names.

### Sidebar

29. The sidebar has no compact width handling. At window widths below about
    700 points a 190-320 point sidebar leaves too little room for two panes.
30. Section header labels have no leading inset and no compression priority;
    long custom favorite names truncate against the outline indentation.
31. Rows use a single-line label with tail truncation, which is safe, but
    `rowHeight` is fixed at 28 and the cell has no top/bottom constraints, so
    larger accessibility fonts or icon sizes can vertically overflow.

### Inline rename and overlays

32. Rename frames are computed manually from cell/attribute frames without
    clamping to the pane's bounds. A partially scrolled row can place the field
    over the header or outside the pane.
33. `PaneEmptyStateView` has a fixed 46-point icon and a preferred subtitle
    width of 340 inside leading/trailing >= 24. At 390-pixel panes this fits,
    but in a 124-point pane the stack's fixed 340-point preferred width is
    wider than the stack maximum (leading/trailing insets allow only 76), so
    Auto Layout must break a constraint.
34. The active bar, status bar and header use fixed heights with no
    compression priority; at a 480-point window the content area still fits,
    but the gallery fixed 120-point filmstrip leaves little room.

### Auxiliary windows

35. Settings uses a fixed `540 x 340` frame and is not resizable; on a small
    display it can extend off-screen.
36. View Options fixes its content to `410 x 300`; long localized text is
    clipped by the fixed height.
37. Get Info has no scroll view or bottom constraint for the button. A long
    path wraps four lines and can push the grid past the bottom of the
    480-point panel.
38. Transfers rows use SwiftUI `lineLimit` values and work at minimum width,
    but the panel's `minSize` 430 is below the SwiftUI `minWidth` 460, causing
    an internal mismatch.

## 3. Drag-and-drop audit (pre-fix)

### Pasteboard types

- Sources write `NSURL` objects via `as NSURL`. For file URLs this offers
  `public.file-url` (`.fileURL`) and `public.url` (`.URL`).
- Destinations register only `.fileURL`.
- Reading uses `readObjects(forClasses: [NSURL.self], options:
  [.urlReadingFileURLsOnly: true])`. There is no fallback for filename-list
  pasteboards used by some older apps.
- `GalleryTileView` creates `NSDraggingItem` with `NSURL` writers and a
  48-point icon per selected item.
- List, icon and column views rely on AppKit's built-in table/collection drag
  source. Multi-row drags work only when the clicked row is already selected.

### Source inventory

| Source | View / class | Writer | Multi-item | Gaps |
| --- | --- | --- | --- | --- |
| List rows | `PaneTableView` | `tableView(_:pasteboardWriterForRow:)` | selected rows | no custom drag images; no explicit source ended handling |
| Grid items | `FileCollectionView` / `FileCollectionViewItem` | `collectionView(_:pasteboardWriterForItemAt:)` | selected items | item subviews intercept mouse; built-in drag path fragile; no explicit session from the item; no source operation callback |
| Column rows | `ColumnTableView` | `tableView(_:pasteboardWriterForRow:)` | final column selection | no forwarding to destination on column container |
| Gallery tiles | `GalleryTileView` (`NSDraggingSource`) | custom `NSDraggingItem` list | selected tiles | drag frame placed at `(10, 10)` instead of at the pointer; source operation mask includes `.generic` |
| Sidebar rows | `SidebarOutlineView` | none | none | sidebar items cannot be dragged into a pane |
| Breadcrumb | `PathBarView` buttons | none | none | not a drag source (acceptable) |
| Status bar | `NSView` | none | none | not a drag source (acceptable) |

### Destination inventory

| Destination | Registered view / class | Validation | Feedback | Gaps |
| --- | --- | --- | --- | --- |
| Pane background and items | `PaneRootView` | `validatePaneDrag` -> `validateDrop` -> `DropPlanner` | 2-point accent pane border; status text only | no target cell highlight, no insertion line, no HUD count/operation, no reason for rejection, no tint; `PaneRootView` is behind scroll views and tables/collections that may consume drags |
| List rows | `PaneTableView` not registered | none | none | drop indicators rely on parent; folder row cannot be clearly identified; hovered folder only via parent coordinates |
| Grid/icon items | `FileCollectionView` not registered | none | none | parent does not reliably receive drags over the collection view; target cell has no highlight; dropping on a folder item is unclear; custom `.generic` mask makes cursor badge ambiguous |
| Column cells | `ColumnBrowserView` not registered | parent fallback | pane border only | folder row highlight missing; target may be misread when columns scroll |
| Gallery tiles | `GalleryView` not registered | parent fallback | pane border only | folder tile highlight missing; filmstrip may receive drag events instead of parent |
| Sidebar favourite | `SidebarOutlineView` | `validateDrop` through active pane | system drop row highlight | no accent border/tint of our own; no HUD; invalid reason not shown; active pane status bar does not update |
| Sidebar Trash | `SidebarOutlineView` | `validateDrop(toTrash: true)` -> `moveURLsToTrash` | system drop row highlight | no HUD count; synchronous trash work on main thread; no reject reason for already-trashed items |
| Sidebar Recents/Tags/sections | `SidebarOutlineView` | returns nil -> clears | none | no HUD reason |
| Preview pane | `PreviewPaneViewController` not registered | none | none | not a drop target; users may expect drop into previewed folder (acceptable if documented) |
| Breadcrumb segments | not registered | none | none | not a drop target |
| Status bar | not registered | none | none | not a drop target |
| Trash when in sidebar | `SidebarOutlineView` | same as Trash | same | no confirmation/HUD |
| External apps in | via pasteboard | same as pane | same | no fallback pasteboard types; no fine-grained source mask handling for external sources |
| External apps out | NSURL writers | AppKit / custom gallery | standard cursor | source masks include `.generic`, which hides copy/move choice |

### Drag feedback gaps

- No floating label with count and operation anywhere.
- No explicit no-drop reason; only the system cursor changes.
- No target cell highlight in grid/icon view.
- No drop indicator line between items in list view.
- No accent tint on hovered destinations; pane border is 2 points on the
  root view, which can be hidden behind child views and is not visible over
  the sidebar.
- Cursor copy/move badge depends on AppKit; returning a mask with `.generic`
  plus `.copy` plus `.move` tells AppKit the destination accepts any operation
  rather than preferring one, so the badge can disagree with the operation
  that will run.
- Transfers show a progress bar in the header and a status string, but there
  is no Cancel control in the pane and no global progress status when the drop
  comes from the sidebar.

### Drag-and-drop logic gaps

- `validateDrop` returns only an operation mask. It discards the rejection
  reason (virtual folder, app bundle, folder into itself, already in folder,
  already in Trash) and does not carry item counts to the UI.
- `draggedURLs` reads only `NSURL` file URLs; filename-only pasteboards from
  other apps are ignored.
- `performDrop` computes the plan a second time after validation; if the
  source disappears or the folder changes during the drag, it can return false
  with no message.
- `moveURLsToTrash` runs synchronous file moves on the main actor and only
  refreshes the pane that initiated it; sidebar drops rely on the active pane's
  method and may not refresh the destination sidebar/pane state.
- Multi-file drops of mixed volumes can produce both `.copy` and `.move` in
  one plan, but the UI shows neither count nor split.
- Spring-loaded folders navigate after 900 ms, but no visual timer or label
  tells the user why the pane is changing, and the navigation clears the drop
  highlight until the next draggingUpdated call.
- Gallery tile drag frames are offset from the pointer, so the drag image
  jumps to the top-left instead of following the item.
- `FileCollectionViewItem` has no drop highlight state and no way to start a
  drag itself, so starting a drag from an icon depends on AppKit's internal
  collection tracking loop. That loop is also why dragging from the icon item
  can fail when the item's subviews receive the mouse event.

## 4. Layout results by target size (pre-fix)

| Width x height | Sidebar | Preview | Result before fix |
| --- | --- | --- | --- |
| 390 x 600 | collapsed | closed | Window enforces 940 minimum; cannot resize. If forced, inner browser minimum 520 clips panes. |
| 390 x 600 | 190 wide | open | Split minimums exceed window; sidebar + browser clipped. |
| 600 x 600 | 190 wide | closed | Window enforces 940 minimum. If forced, browser minimum 520 plus sidebar exceeds window. Header right stack overflows each pane. |
| 600 x 600 | 190 wide | open | Preview adds 240 minimum; panes impossible. |
| 900 x 600 | 320 wide | closed | Browser 579, panes ~289 each. Header with search summary/scope overflows. Gallery info stack conflicts below ~244 pane width; list hides Kind but keeps Date/Size and requires horizontal scrolling. |
| 900 x 600 | 320 wide | open | Browser 579 needs 250+250+240 -> clipped. |
| 1280 x 800 | 320 wide | open | Browser 959, preview 300, panes ~329 each. Header fits only when no query is active; long breadcrumb overflows path bar; gallery info column tight. |
| 1600 x 800 | 320 wide | open | Fits horizontally. Path bar, header, gallery labels still overflow with long names. |
| any x 600 with long path | any | any | Path bar scrolls instead of truncating; rename fields can escape the pane; gallery preview container can push info labels outside. |

## 5. Root causes behind the reported problems

- **Cluttered UI and overflow:** fixed minimum split widths that exceed narrow
  windows, fixed-width header scope control and progress bar, fixed 112-point
  grid items with 16-point insets, fixed 190-point gallery metadata column,
  path bar stack with required compression resistance, and no compact layout
  rules for small sizes.
- **No clear drag feedback:** the destination only changed a root border and
  status text; there was no target highlight, insertion line, floating count
  label, or rejection reason.
- **Grid drag and drop broken:** the custom collection item did not start the
  drag itself; drag source came from AppKit's collection tracking through
  subviews, and no collection/scroll view forwarded drag destination callbacks
  to the pane. The `.generic` operation mask also let the cursor badge disagree
  with the actual copy/move plan.

## 6. Post-fix verification (v0.3.0)

All fixes were verified by the built-in `--ui-audit` mode on the built
`Aster.app` on a `macos-15` arm64 GitHub Actions runner. The workflow runs the
57 core tests, builds and verifies the DMG, runs the audit and then inspects
its own logs before uploading the artifact. A run passes only when the JSON
report has no issues, every drag matrix row and screenshot passed, the log has
no `Unable to simultaneously satisfy constraints` lines and the app stderr
has no collection flow-layout warnings.

### Layout result

- 10 window sizes exercised: 390 x 480, 390 x 600, 600 x 600, 600 x 800,
  900 x 600, 900 x 800, 1280 x 600, 1280 x 800, 1600 x 600 and 1600 x 800,
  each in list, icons, columns and gallery modes (40 layouts), plus the
  collapsed-sidebar state at the four compact sizes (44 inspected layouts).
  Minimum window width observed while resizing was 390 points; toolbar items
  collapse to the overflow menu instead of escaping the titlebar.
- Frame inspection walks every visible view and checks it against its
  superview and the window, and checks labels and toolbar items for spill.
  Result: 0 issues at every size and mode.
- Preview pane stays at its 300 point preference when room allows and hides
  automatically below 600 points of browser width. At 1280 x 660 with preview
  open, list panes are about 346 points wide: Date Modified is hidden below the
  380 point threshold, so Name keeps its readable width next to Size. At
  1600 x 660 the full Name, Date Modified, Size and Kind set fits.
- Icon view now uses the custom `AdaptiveIconFlowLayout` (centered columns,
  `LayoutMath` item sizes and insets) instead of `NSCollectionViewFlowLayout`.
  It produced 0 flow-layout validation warnings across the whole run,
  including the 390 x 480 compact window and every resize transition.
- List rows use the plain table style; the filmstrip scroll view reserves
  15 points for the legacy horizontal scroller and the sidebar adaptive-width
  request is de-duplicated so compact windows settle without a feedback loop.

### Drag/drop matrix proof

All 33 rows in `matrix` passed. The rows call the same pane, collection, table,
column, gallery, sidebar, workspace and transfer methods used by the UI, with
real files in a temporary fixture. The drop decision rules (rejection reasons,
copy/move split and message wording) also have direct XCTest coverage in
`Tests/AsterCoreTests/DropValidationTests.swift`, and the sidebar audit rows
share the same decision and feedback helpers as the AppKit drag callbacks:

| Area | Rows proved | Observed proof |
| --- | --- | --- |
| Drag source URLs | 4 (one per view mode) | 3/3 selected URLs collected, `.fileURL` registered, pasteboard exposes `public.file-url` and `NSFilenamesPboardType` |
| Drop onto folder item | 16 (single, multi and Option copy in list, icons, columns and gallery; reject self in each) | Move single/multi and Option copy land in `Destination Folder`; reject shows operation 0 and the reason “cannot be dropped into itself or one of its own folders”; hover sets pane tint/border, cell or row highlight and HUD text such as “Move 3 items to Destination Folder” |
| List insertion and spring-load | 5 | Insertion line true on row hover; spring-load navigates into the hovered folder in list, icons, columns and gallery |
| External pasteboards | 2 | `.fileURL` import and legacy `NSFilenamesPboardType` property list both read and dropped |
| Sidebar | 4 | Favorite row move with highlight and HUD; outline favorite row is a drag source; move to Trash removes the file; already-in-Trash drop is rejected with “Already in the Trash” |
| Progress and Cancel | 2 | Status bar shows “Copy 2 Items to Destination Folder” with Cancel while active, job completes; 8 MB copy cancelled immediately leaves the source, removes the staging destination and ends in `cancelled` with `finished` true |

Screenshots during the drag rows show the floating HUD (“Move 2 items to
Destination Folder”), the accent destination border and tint, the highlighted
folder row in list view, the destination status bar and the 2-item selection in
the preview pane.

### Screenshots and logs

- 14 screenshots, all captured with `captureMethod = "view-cache"` (offscreen
  render of the window frame view hierarchy at 1x): 900, 1280 and 1600 widths
  at 660 points high in list and icons; sidebar at its 320 point maximum at
  1280; compact 390 x 480 icons; drag before/during/after in list and icons.
  The files are in `docs/screenshots/v0.3.0` and in the `Aster-ui-audit`
  workflow artifact with the report, stdout, stderr and unified log.
- Offscreen rendering was used because the hosted runner did not grant screen
  capture permission; it also lets the audit render 1280 and 1600 point windows
  although the runner display is 1024 x 768. Audit mode overrides the window
  frame clamp so those sizes are real layout sizes.
- Auto Layout constraint conflicts in the unified log: 0. Collection
  flow-layout warnings in app stderr: 0.
- Quick Look previews and thumbnails are disabled in audit mode because the
  headless runner has no Quick Look service; the normal app path still uses
  `QLPreviewView` and `QLThumbnailGenerator`.

### Still unchecked by automation

- Dragging from Aster out to Finder, Mail or Terminal with a physical mouse and
  the copy/move cursor badge shown by the system.
- Real spring-loaded mouse timing and navigation through the actual pointer
  tracking loop; the audit invokes the same spring-load handler directly in
  all four view modes.
- TCC permission dialogs, physical drive hot-plug and unmount, sleep/wake and
  multi-display scaling.
- Quick Look, menus and keyboard shortcuts need a hand pass on a Mac; they
  were not changed from v0.2.0 except for removing the duplicated sort
  control from the pane status bar.

## 7. Menu and context-menu audit

`MainMenuBuilder.swift` builds the menu bar. The inventory below was checked
item by item against the window controller actions, the README shortcut table
and the context-menu builders.

| Menu | Items |
| --- | --- |
| Aster | About Aster, Settings… (⌘,), Services, Hide Aster (⌘H), Hide Others (⌥⌘H), Show All, Quit Aster (⌘Q) |
| File | New Window (⌘N), New Tab (⌘T), New Folder (⇧⌘N), Open (⌘O), Quick Look (⌘Y), Rename, Duplicate (⌘D), Compress, Move to Trash (⌘⌫), Delete Immediately… (⌥⌘⌫), Get Info (⌘I), Reveal in Finder (⇧⌘R), Copy Path (⌥⌘C), Close Window (⌘W) |
| Edit | Undo (⌘Z), Cut (⌘X), Copy (⌘C), Paste (⌘V), Move Items Here (⌥⌘V), Select All (⌘A), Find (⌘F) |
| View | as Icons / as List / as Columns / as Gallery (⌘1–⌘4), Sort By submenu (Name, Kind, Date Modified, Date Added, Size, Tags, Ascending, Descending, Folders on Top, Use Sort as Default for New Folders), Show View Options… (⌘J), Show Sidebar (⌥⌘S), Show Preview Pane (⌥⌘P), Show Hidden Files (⇧⌘.), Enter Full Screen (⌃⌘F) |
| Go | Back (⌘[), Forward (⌘]), Enclosing Folder (⌘↑), Go to Folder… (⇧⌘G), Edit Path (⌘L), Home (⇧⌘H), Documents (⇧⌘O), Downloads (⌥⌘L), Applications (⇧⌘A) |
| Window | Minimize (⌘M), Zoom, Transfers, Bring All to Front |

Toolbar menus and context menus:

- The toolbar view-mode popup (`makeViewModeMenu`) and Sort By popup
  (`SortMenuBuilder`) are menu toolbar items. They collapse into the toolbar
  overflow menu on narrow windows and are rebuilt from the active pane state on
  every `syncChrome`.
- Pane item context menu (`FilePaneViewController.contextMenu`): Open / Open N
  Items, Open With submenu (apps plus Other…), Get Info, Rename, Duplicate,
  Compress, Quick Look, Copy / Copy N Selected Items, Cut, Paste Items, Move
  Items Here, Copy Path / Copy N Paths, Move to Trash, Delete Immediately…,
  Reveal in Finder. List, icons, columns and gallery all route their `menu(for:)`
  to this builder with the item under the pointer.
- Pane background context menu: New Folder, Paste Items, Move Items Here, Sort
  By submenu, Show View Options…, Reveal in Finder.
- Sidebar context menu (`SidebarViewController.menuNeedsUpdate`): Open
  <item>, Remove from Sidebar for custom favorites, Show Recents, Show “<tag>”
  Tag. Sections and Trash have no context menu.
- Path bar ellipsis menu (`PathBarView.ellipsisClicked`): lists the hidden
  ancestor folders with their full paths as tooltips.

Findings and result:

- Before v0.3.0 the pane status bar carried its own sort control next to the
  toolbar Sort By and the View ▸ Sort By menu. The duplicate was removed in
  v0.3.0; the status bar now shows only item counts, free space and transfer
  progress with Cancel, so no pane control can collide with the status text.
- View ▸ Sort By in the main menu and the toolbar/context Sort By submenu list
  the same `SortField.allCases`, Ascending/Descending, Folders on Top and
  Use Sort as Default for New Folders; `SortMenuBuilder` supplies the identical
  entries with check marks for the toolbar and context menus.
- Keyboard equivalents in the menu bar match the README shortcut table, and
  destructive actions (Delete Immediately…) are separated from Move to Trash.
  No menu command was removed except the duplicated status-bar sort control.
- Menu bar traversal, context-menu click-through and key-equivalent dispatch
  were not automated in `--ui-audit`; they still need the manual pass noted
  above.
