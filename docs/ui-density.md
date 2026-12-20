# Aster UI Density Recommendations

These numbers target the "looks very small and sparse" feedback on Aster
v0.3.0. Every value below is a concrete point size or spacing, a file, and a
constant to change. Values are in points at 1x. The design goal is a Mac app
that opens into a comfortable, full workspace: one 4-point spacing scale,
13-point body text, rows at least 32 points tall, and a toolbar whose primary
actions are labelled.

The existing UI audit (`--ui-audit`) is the guardrail. Any change here must
keep all 44 layouts, the 33 drag rows, the frame overflow checks and the
zero-constraint-conflict rule green. `Tests/AsterCoreTests/LayoutMathTests.swift`
holds the pure layout expectations and must be updated with the new
thresholds.

## 1. Summary of changes

| Area | Today (v0.3.0) | Recommended | Main file and constant |
| --- | --- | --- | --- |
| Default window size | 1240 × 680 content, capped to 1280 × 800 | 1440 × 900 content, capped to `visible.width - 24` × `visible.height - 24` | `WorkspaceWindowController.swift` `init` contentRect, `fitWindowToScreen` |
| Minimum window size | 390 × 480 | 720 × 520 (compact layout still supported down to 390 by internal rules, but the window no longer opens that small) | `WorkspaceWindowController.swift` `window.minSize`; audit check `layout.minimumWindowWidth` |
| Sidebar width | default 200, range 190–320, compact min 140 | default 240, range 200–320, compact capped at 200 below 720 window width | `AppSettings.swift` `sidebarWidth`; `LayoutMath.sidebarWidth` (minimum 200) |
| Sidebar row height | 28 | 32 | `SidebarViewController.swift` `outlineView.rowHeight` |
| Sidebar section header | 11 pt semibold, 26 pt row | 11 pt semibold, uppercase off, 28 pt row, 12 pt leading | `SidebarViewController.swift` section row height and cell label font |
| Sidebar icon | 18 pt, 7 pt gap | 20 pt, 8 pt gap | `FileViews.swift` `SidebarCellView` icon constraints |
| Toolbar style | `.iconOnly`, 7 items, not customisable | `.iconAndLabel`, 9 items, customisable and saved | `WorkspaceWindowController.swift` `setupToolbar`, `toolbarDefaultItemIdentifiers` |
| Toolbar symbol size | default 16 | 18 | `WorkspaceWindowController.swift` toolbar item images |
| Toolbar search width | 210 | 240 | `WorkspaceWindowController.swift` `preferredWidthForSearchField` |
| Path bar height | 36 container, 30 content | 40 container, 32 content | `WorkspaceWindowController.swift` `installPathBar` |
| Breadcrumb font | 13, spacing 2 | 13, spacing 4 | `PathBarView.swift` `crumbStack.spacing`, button font |
| Pane header | 36 tall, title 12 semibold | 40 tall, title 13 semibold, counts 12 secondary | `FilePaneViewController.swift` header height, `paneTitleLabel.font` |
| List row height | 28, 2 pt intercell | 32, 1 pt intercell | `FilePaneViewController.swift` `listTable.rowHeight`, `intercellSpacing` |
| List text | 12 pt secondary cells | 13 pt name, 12 pt secondary columns | `FileViews.swift` `TextCellView` font; `NameCellView` label font |
| List columns | 200 / 142 / 68 / 78 | 260 / 160 / 76 / 96 | `FilePaneViewController.swift` column widths |
| List column thresholds | Size 220, Date 380, Kind 480 | Size 260, Date 440, Kind 580 | `LayoutMath.listColumns` |
| Icon grid item | 112 × 114, icon 56, label 11, inset 12, spacing 10 | 128 × 132, icon 72, label 12, inset 16, spacing 16 | `LayoutMath.iconItemLayout`; `FileViews.swift` `FileCollectionViewItem` |
| Gallery | name 15, meta 11, tile 102 × 98, filmstrip 127, info 190 | name 16, meta 12, tile 112 × 108, filmstrip 136, info 220 | `GalleryView.swift`; `LayoutMath.galleryLayout` |
| Column view | column 210, row 26 | column 240, row 30, min 180 | `ColumnBrowserView.swift` |
| Preview pane | width 300, placeholder 92, name 13, meta 11 | width 320, placeholder 104, name 14, meta 12 | `WorkspaceViewController.swift` `preferredPreviewWidth`; `PreviewPaneViewController.swift`; `LayoutMath.previewWidth` |
| Status bar | 28 tall, 11 pt, progress 48 × 6 | 32 tall, 12 pt, progress 64 × 6 | `FilePaneViewController.swift` status bar height and fonts |
| Empty state | icon 40, title 16, subtitle 12, width 360 | icon 48, title 17, subtitle 13, width 380 | `FilePaneViewController.swift` `PaneEmptyStateView` |
| Auxiliary windows | Settings 540 × 360, View Options 410 × 300, Info 390 × 480, Transfers 520 × 420 | Settings 600 × 420, View Options 440 × 340, Info 420 × 520, Transfers 560 × 440 | `AuxiliaryWindowControllers.swift` |
| Spacing scale | mixed 2, 3, 4, 6, 7, 8, 10, 12, 14 | 4 / 8 / 12 / 16 / 24 | all view files |

## 2. Window and workspace

### Default and minimum size

- **Change** `WorkspaceWindowController.init` contentRect from
  `width: 1240, height: 680` to `width: 1440, height: 900`.
- **Change** `fitWindowToScreen` to:
  - `width = min(1440, max(720, visible.width - 24))`
  - `height = min(900, max(520, visible.height - 24))`
- **Change** `window.minSize` from `390 × 480` to `720 × 520`. Compact
  layout rules below 720 remain in `LayoutMath` so the existing audit sizes
  still pass when the window is resized programmatically.
- **Update** `UIAuditRunner.swift`: the `layout.minimumWindowWidth` check
  currently asserts `minWindowWidth <= 391`. Change it to `<= 721` and add
  `1440 × 900` to the layout matrix (list, icons, columns, gallery) and to the
  screenshot set. Keep the 390 × 480 rows as forced-frame layout checks only.
- **Why 1440 × 900:** with a 240 sidebar, one 320 preview pane and two
  dividers, each file pane gets about 438 points. List shows Name, Date
  Modified and Size; the preview inspector is on; neither pane looks cramped.
  On a 1440 × 900 MacBook display it opens almost full height without
  hiding the Dock.

### Split widths

- `WorkspaceViewController.swift`:
  - `sidebarItem.minimumThickness` 100 → 160; `maximumThickness` 320 stays.
  - `preferredPreviewWidth` 300 → 320.
  - `previewItem.minimumThickness` 120 → 160; `maximumThickness` 400 → 420.
- `LayoutMath.swift`:
  - `sidebarWidth` defaults: `minimum 140 → 200`, `maximum 320`, `browserMinimum 200 → 260`,
    compact cap below `windowWidth 720` from `180` to `200`.
  - `previewWidth`: keep the 600-point browser threshold; `minimumPreviewWidth 200 → 220`,
    `maximumPreviewWidth 400 → 420`, `minimumPaneWidth 80 → 120`.
  - `AppSettings.sidebarWidth` default `200 → 240`, clamp `190...320 → 200...320`.
- Rename the heading constants in the same pass so the audit's
  `Sidebar width ... is outside 140...320` and preview `199...401` range
  messages match the new numbers.

## 3. Type and spacing scale

Use one scale everywhere.

| Token | Value | Use |
| --- | --- | --- |
| Space XS | 4 | Icon-to-label in tight cells, tag dot gaps, list cell vertical padding |
| Space S | 8 | Stack spacing inside status bar, pane header groups, breadcrumb segments |
| Space M | 12 | Pane header leading and trailing, status bar insets, cell horizontal padding |
| Space L | 16 | Icon grid insets, empty-state padding, preview pane insets |
| Space XL | 24 | Settings and dialog content padding, empty-state vertical gap |

Type scale:

| Role | Size and weight | Where |
| --- | --- | --- |
| Window and folder title | System window title; pane title 13 semibold | `paneTitleLabel`, active pane bold |
| Body and file names | 13 regular | List name cell, breadcrumbs, inline rename field |
| Secondary metadata | 12 regular | List Date, Size, Kind cells; status bar; pane header counts; gallery metadata; preview metadata; sidebar footer |
| Section label | 11 semibold, secondary | Sidebar sections, preview header, toolbar labels |
| Dialog heading | 16–17 semibold | Get Info title, empty-state title |
| Icon label | 12 regular, 2 lines maximum | Icon view items |
| Gallery title | 16 semibold, 2 lines | Gallery name label |
| Gallery tile label | 12 regular, 1–2 lines | Filmstrip tiles |
| Tag dots | 8 diameter, 3 gap, 5 maximum | `TagDotsView` |

## 4. Toolbar and path bar

### Toolbar

Current order: Sidebar, Back, Forward, View, Sort, New Folder, flexible,
Search. Recommended order and grouping:

1. Sidebar toggle (`sidebar.left`)
2. Navigation group: Back, Forward, Enclosing Folder (three adjacent items)
3. View mode (menu item with label "View")
4. Sort (menu item with label "Sort")
5. New Folder (labelled button)
6. Command Palette (magnifyingglass with label "Commands" or "Go") —
   optional if the search field already carries `⌘P`; place it before the
   flexible space so it stays visible.
7. Share (optional, after 3.4)
8. Flexible space
9. Search (`NSSearchToolbarItem`, 240 preferred width, placeholder "Filter
   or Search")
10. Connect to Server (network icon)

Changes in `WorkspaceWindowController.swift`:

- `toolbar.displayMode = .iconOnly` → `.iconAndLabel`. In unified style this
  shows the system label under or beside the icon and needs no custom views.
- `toolbar.allowsUserCustomization = false` → `true`.
- `toolbar.autosavesConfiguration = false` → `true`, with
  `toolbarAutosaveName` set to `"Aster.MainToolbar.v2"`.
- Build every symbol with
  `NSImage(systemSymbolName:accessibilityDescription:)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular))`.
- `preferredWidthForSearchField` 210 → 240.
- `NSMenuToolbarItem.isBordered = true` stays; `showsIndicator = true` stays.
- Toolbar item spacing is managed by AppKit in unified style (default item
  spacing). Do not add custom views for spacing; if a fixed gap is needed
  between the navigation group and the view group, insert an empty
  `NSToolbarItem` with a 8 × 18 view.

### Path bar

- Container height in `installPathBar`: `36 → 40`.
- Pin the path bar with 12-point leading and trailing and 4-point vertical
  insets (today 12 and 2).
- `PathBarView.swift`: keep `cornerRadius = 6`, set `crumbStack.spacing = 4`,
  button font 13 with the current segment semibold, chevron 8 × 16 (today
  8 × 14), ellipsis width 26. The `LayoutMath.breadcrumbPlan` defaults
  (`chevronWidth 8`, `ellipsisWidth 26`, `spacing 2`) must change `spacing`
  to `4` and the tests in `testBreadcrumbsFitAndCollapseIntoEllipsis` must
  use `4`.
- The edit button stays 22 × 18; address field font 13.

## 5. Sidebar

In `SidebarViewController.swift`:

- `outlineView.rowHeight` 28 → 32; `intercellSpacing` height 1 → 0 (the row
  height carries the air); `indentationPerLevel` 10 → 12.
- Column width 200 → 240, min 120 → 160.
- Section row height 26 → 28. Section label font stays 11 semibold,
  secondary colour, leading inset 12, 6 points top padding.
- Outline insets: 6 points left and right of a selected row (today the
  default full-width selection). Use `outlineView.style = .sourceList` and
  keep the system selection shape.

In `FileViews.swift` (`SidebarCellView`):

- Icon 18 × 18 → 20 × 20; SF Symbol configuration point size 14 → 16.
- Icon leading 2 → 6 (inside the row insets), icon-to-label gap 7 → 8.
- Row label font: leave automatic (13 body) and set
  `label.textColor = .labelColor`, tag rows keep their colour dot at 10 pt.

Sidebar section order and visible content for a full feel:

1. Favorites: Home, Desktop, Documents, Downloads, Applications, AirDrop,
   Recents, then custom favorites (pinned by drag or the `+` button).
2. Cloud: iCloud Drive plus any File Provider folders found under
   `~/Library/CloudStorage` and legacy Google Drive or Dropbox folders.
3. Locations: Computer, Trash.
4. Volumes: mounted volumes, each with a 4-point capacity bar under the name
   when the row is 32 points and the sidebar is at least 220 points wide.
5. Tags: the seven standard tags, then custom tags.

## 6. Pane header and status bar

In `FilePaneViewController.swift`:

- Active accent bar height 3 stays.
- Header height 36 → 40.
- `paneTitleLabel`: 12 semibold → 13 semibold; active pane 13 bold; leading
  12 → 16; trailing inset 8 → 12.
- Add a count label after the title: "12 items" or "12 items · 2 selected",
  12 regular secondary, 8-point gap from the title, hidden when
  `LayoutMath.showsHeaderTitle(paneWidth:)` is false.
- `searchSummaryLabel` 11 → 12; `scopePopup` stays 104 wide, font 12,
  control size small.
- `rightStack.spacing` 6 → 8.
- Change `LayoutMath.showsHeaderTitle` threshold 230 → 240 and
  `showsSearchScope` 300 → 320.
- `renameField.font` 13 stays; set its height to 26 (today 22 everywhere:
  `ColumnBrowserView.renameFrame` and `FilePaneViewController.renameFrame`
  use 22–26; make them 26 with 4-point corner inset).

Status bar:

- Height 28 → 32; separator stays 1 point.
- `statusLabel` font 11 → 12; leading 12 → 16; trailing gap 8.
- `transferIndicator` 48 × 6 → 64 × 6; Cancel button font 12.
- Content: "12 items · 2 selected · 128 GB available". During a transfer:
  "Copy 2 Items to Documents · 45%" with the bar and Cancel on the right.
  Keep the current text exactly, only re-size.

## 7. List view

In `FilePaneViewController.swift`:

- `listTable.rowHeight` 28 → 32; `intercellSpacing` height 2 → 1.
- Default column widths: Name `200 → 260` (min 60 → 120), Date Modified
  `142 → 160` (min 120 → 130), Size `68 → 76` (min 56 → 64), Kind
  `78 → 96` (min 64 → 80).
- `fitListColumns` sets the same fixed widths; update the literals there
  (142, 68, 78) to 160, 76, 96.
- `LayoutMath.listColumns`: Size 220 → 260, Date Modified 380 → 440,
  Kind 480 → 580. Update `LayoutMathTests`:
  `testListColumnsHideLowValueColumnsOnNarrowPanes` needs new boundary
  assertions at 259/260, 439/440 and 579/580.

In `FileViews.swift`:

- `NameCellView` icon 20 × 20 → 22 × 22, leading 4 → 8, gap 7 → 8; name
  label font explicit `.systemFont(ofSize: 13)` (today it inherits the
  system table font).
- `TextCellView` font 12 and secondary colour; leading and trailing 4 → 8.
- `TagsCellView` dots 12 height stays; leading 4 → 8.
- Row height is set on the table, so no cell height constraints are needed.

## 8. Icon view

In `LayoutMath.swift` (`iconItemLayout`):

- Standard item 112 × 114 → 128 × 132.
- Insets: 0 / 2 / 8 / 12 → 0 / 4 / 12 / 16.
- Horizontal slack `- 6` → `- 8`.
- Spacing: 10 → 16; below 92 points of width 6 → 8.
- `verticalInset` 14 → 16.
- Add a size parameter (Small 96, Medium 112, Large 128, Extra Large 144)
  driven by the new View Options; keep the default at Large (128).
- Update `testIconItemsAlwaysFitInsideNarrowPane`: standard width 128,
  height 132, max item 144.

In `FileViews.swift` (`FileCollectionViewItem`):

- Item size comes from `AdaptiveIconFlowLayout`; do not add fixed item size.
- Icon 56 × 56 → 72 × 72, top offset 4 → 8 (in the item the icon is 56
  fitted inside the 128 × 132 slot; thumbnails are generated at 160 × 160
  instead of 128 × 128 in `FilePaneViewController.swift` line 1150).
- Name label font 11 → 12, top gap 4 → 6, side inset 3 → 6, max height
  30 → 32.
- Tag dots bottom inset 4 → 6.
- Selection corner radius 8 stays.

## 9. Column and gallery views

`ColumnBrowserView.swift`:

- Column width constraint 210 → 240; add a minimum of 180 when the pane is
  narrower than 520 points (a 210-point column fits a 390 window only when
  the sidebar is hidden).
- `column.rowHeight` 26 → 30; `intercellSpacing` height 2 → 1.
- Column cell text font 13; icon 18 → 20; leading icon inset 2 → 8.
- Rename frame height 22 → 26.

`GalleryView.swift` and `LayoutMath.galleryLayout`:

- Name label 15 → 16 semibold; metadata labels 11 → 12; path label 12.
- `infoStack.spacing` 4 → 6; `infoWidthConstraint` 190 → 220; info stack
  collapse threshold 250 → 280; `metadataWidth = min(220, max(100, width * 0.38))`.
- Filmstrip height 127 → 136; `filmstripLayout` filmstripHeight min 106 → 116,
  max 120 → 136, ratio 0.29 → 0.30.
- Tile 102 × 98 → 112 × 108; tile icon 48 → 56; tile label 11 → 12; tile
  max height 30 → 32; filmstrip spacing 6 → 8; edge insets 4 / 8 → 6 / 12.
- Preview container corner radius 10 stays; padding 10 → 12.
- Update `testGalleryCollapsesMetadataAndBoundsFilmstrip` for the new
  numbers (200-wide still hides metadata; 289-wide still shows it;
  metadata cap 220; filmstrip min 116, max 136).

## 10. Preview inspector

In `WorkspaceViewController.swift`: `preferredPreviewWidth` 300 → 320.

In `PreviewPaneViewController.swift`:

- Header label 12 semibold → 13 semibold; leading 14 → 16; top 12 → 14.
- Container corner radius 8 → 10; leading 10 → 12; top gap 8 → 10.
- Placeholder icon 92 × 92 → 104 × 104; placeholder label 12 → 13 with
  `preferredMaxLayoutWidth` 240 → 260.
- `metadataStack.spacing` 3 → 5; name 13 semibold → 14 semibold; metadata
  labels 11 → 12; metadata leading 12 → 16.
- `preferredMaxLayoutWidth` update in `viewDidLayout` 240 → 260.
- Preview actions row (Inspector roadmap 1.6): 28-point buttons with
  12-point labels, 8-point gap, below the metadata.

## 11. Empty state

`PaneEmptyStateView` in `FilePaneViewController.swift`:

- Background: `windowBackgroundColor` stays.
- Stack spacing 8 → 10; centre offset -8 → -4; leading and trailing minimum
  12 → 24; maximum width 360 → 380.
- Icon 40 × 40 → 48 × 48, SF Symbol point size 40 → 48, weight .light
  (from .ultraLight), `tertiaryLabelColor`.
- Title 16 semibold → 17 semibold, 2 lines maximum.
- Subtitle 12 → 13 secondary, 3 lines maximum,
  `preferredMaxLayoutWidth` 300 (the constraint already caps width at 380 -
  48).
- Action button: `.rounded`, control size `.large` when the pane is at least
  360 wide, font 13 regular. One primary action only.
- States:
  - Empty folder: folder symbol, title "This Folder Is Empty", subtitle
    "Drop files here to copy or move them into this folder.", action "New
    Folder".
  - No filter results: magnifyingglass, "No Matching Items", subtitle
    "No item in this folder matches “<query>”.", action "Clear Search".
  - Empty Recents: clock, "No Recent Items", subtitle "Folders and files
    you open in Aster appear here.", action "Go Home".
  - Loading: spinner 24 × 24 and "Loading…" only.

## 12. Auxiliary windows

In `AuxiliaryWindowControllers.swift`:

| Window | Frame | Minimum | Notes |
| --- | --- | --- | --- |
| Settings | 600 × 420 | 520 × 360 | `SettingsView` ideal size 540 × 360 → 600 × 420; padding 24 stays |
| View Options | 440 × 340 | 420 × 320 | Grows when the new view options land (1.11) |
| Get Info | 420 × 520 | 380 × 400 | Icon 64 stays; title 16 → 17; row spacing 9 → 10 |
| Transfers | 560 × 440 | 480 × 320 | List row padding 12 → 14 |

## 13. Wide versus narrow panes

This table is the contract for every surface. It matches the thresholds in
`LayoutMath` after the changes above.

| Pane width | Header | List columns | Icon grid | Gallery | Preview pane |
| --- | --- | --- | --- | --- | --- |
| < 240 | Icon and active bar only | Name only | 1–2 columns, smallest item | Image, filmstrip, no metadata | Hidden |
| 240–319 | Title (truncated) | Name, Size | 2 columns | Image and filmstrip | Hidden (browser below 600) |
| 320–439 | Title and counts, search scope popup | Name, Size | 2–3 columns | Image, filmstrip, info if width ≥ 280 | Visible if browser ≥ 600 |
| 440–579 | Title, counts, scope | Name, Date Modified, Size | 3–4 columns | Full metadata at 220 | Visible |
| ≥ 580 | Full header | Name, Date Modified, Size, Kind | 4+ columns, 128 items | Full metadata and filmstrip | Visible |

At the default 1440 × 900 window with a 240 sidebar:

- No preview: each pane is about 598 points wide, so all four list columns
  show, icon view fits four 128-point items, and the gallery shows metadata.
- With a 320 preview: each pane is about 438 points wide, so list shows
  Name, Date Modified and Size, and the gallery keeps metadata at 220.
- With a 1440-wide window and the sidebar hidden: each pane is about 718
  points wide, so every view uses its widest form.

The audit must include 1440 × 900 in list and icon view, both with and
without the preview pane, plus the existing 390, 600, 900, 1280 and 1600
layouts.

## 14. Implementation order

1. `LayoutMath.swift` values and `LayoutMathTests.swift` first. Pure numbers,
   fast to verify with `swift test`.
2. Window size, sidebar width and toolbar in `WorkspaceWindowController.swift`
   and `AppSettings.swift`.
3. Row heights and fonts in `SidebarViewController.swift`,
   `FilePaneViewController.swift`, `FileViews.swift`,
   `ColumnBrowserView.swift`, `GalleryView.swift`.
4. Path bar, preview pane, empty state, status bar.
5. Auxiliary window sizes.
6. Add 1440 × 900 rows and update the minimum-width check in
   `UIAuditRunner.swift`, then run `swift test` and the `--ui-audit` runner on
   a Mac.

Each step touches only layout and type. No file operation, transfer or drop
logic changes, so the safety rules in the README keep holding.

