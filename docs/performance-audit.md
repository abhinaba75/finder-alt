# Aster v0.5.0 performance audit

This audit measures the real built app on the self-hosted Mac runner `macbook-m5`
(labels `self-hosted`, `macOS`, `ARM64`). The `Build macOS DMG` workflow in
`.github/workflows/build-macos-dmg.yml` runs only for version tags (`v*`) and
manual `workflow_dispatch`; branch pushes do not trigger it. A run builds
`AsterConvert`, runs `swift test`, builds the arm64 app and DMG, verifies the
DMG, then runs the built app with `--ui-audit` and uploads the `Aster-ui-audit`
artifact.

The current reference run is workflow run `50786751335` for tag `v0.5.0`
(commit `200bd3f`, 2026-12-21) on `macbook-m5`. It passed with:

- `swift build --product AsterConvert` and `swift test`: **297 tests, 2 skipped,
  0 failures** in 5.476 s.
- UI audit: **passed**, **0 issues**, **113/113 matrix rows**, **25/25 checks**,
  **14/14 screenshots**, 0 Auto Layout constraint conflicts, 0 collection
  layout warnings. The workflow fails if any of those checks fail.
- The `v0.5.0` GitHub release records the same result: 297 tests and 113/113 UI
  audit rows.

The app carries its own `PerformanceProbe`: `OSSignposter` phase intervals, a
main-run-loop stall observer for first-frame and blocked-time measurements, and
frame-time series for scrolling and live resize. The runner drives the built app
with `--ui-audit`, which performs scripted interactions on real windows and
fixture folders, writes `performance-report.json` and `ui-audit-report.json`,
and renders screenshots offscreen. The performance fixture creates 10,000 small
files on disk for large-folder measurements, plus normal fixture folders with
long names and deep paths for navigation and view switches.

Each interaction cell below is `first frame / main-thread blocked / total
interaction time` in milliseconds unless noted. For scroll and resize series the
cell is `average / p95 / max` frame time.

## Current measurements: v0.5.0 on macbook-m5 (run 50786751335)

Source: `performance-report.json` in the `Aster-ui-audit` artifact for run
`50786751335`.

| Interaction | v0.5.0 (run 50786751335) | Result |
| --- | --- | --- |
| `tab-open` | 124.1 / 124.1 / 329.9 ms | first 124.1 ms, blocked 124.1 ms (recorded separately) |
| `tab-switch` | 0.8 / 5.6 / 2112.2 ms | first 0.8 ms, blocked 5.6 ms |
| `tab-close` | 49.4 / 49.4 / 137.1 ms | first 49.4 ms, blocked 49.4 ms |
| `sidebar-folder-click` | 26.4 / 26.4 / 142.7 ms | first 26.4 ms, blocked 26.4 ms |
| `sidebar-selection` | 3.2 / 3.2 / 64.6 ms | first 3.2 ms, blocked 3.2 ms |
| `view-mode-switch-icons` | 0.1 / 28.1 / 82.7 ms | first 0.1 ms, blocked 28.1 ms |
| `view-mode-switch-columns` | 0.1 / 5.5 / 85.4 ms | first 0.1 ms, blocked 5.5 ms |
| `view-mode-switch-gallery` | 0.0 / 34.7 / 85.5 ms | first 0.0 ms, blocked 34.7 ms |
| `view-mode-switch-list` | 0.1 / 5.5 / 85.1 ms | first 0.1 ms, blocked 5.5 ms |
| `folder-change` | 0.3 / 36.5 / 157.2 ms | first 0.3 ms, blocked 36.5 ms |
| `large-folder-load-10k` | 0.3 / 24.1 / 850.3 ms | first 0.3 ms, blocked 24.1 ms |
| `view-mode-switch-10k-icons` | 0.1 / 15.4 / 80.2 ms | first 0.1 ms, blocked 15.4 ms |
| `view-mode-switch-10k-columns` | 0.1 / 13.5 / 85.3 ms | first 0.1 ms, blocked 13.5 ms |
| `view-mode-switch-10k-list` | 0.1 / 6.7 / 85.6 ms | first 0.1 ms, blocked 6.7 ms |
| `view-mode-switch-10k-gallery` | 0.1 / 27.2 / 85.5 ms | first 0.1 ms, blocked 27.2 ms |
| `scroll-list-10k` | avg 3.6 / p95 6.3 / max 14.2 ms | 0 frames over 16.7 ms (24 steps) |
| `scroll-icons-10k` | avg 5.0 / p95 11.3 / max 16.2 ms | 0 frames over 16.7 ms (24 steps) |
| `window-resize` | avg 15.7 / p95 22.6 / max 22.6 ms | 2 frames over 16.7 ms, 0 over 50 ms (6 steps); app work p95 2.2 ms, max 2.6 ms |
| `selection-paint-list` | 3.6 / 6.0 / 60.9 ms | first 3.6 ms, blocked 6.0 ms |
| `selection-paint-list-change` | 0.0 / 4.2 / 62.0 ms | first 0.0 ms, blocked 4.2 ms |
| `selection-paint-icons` | 0.1 / 2.1 / 64.2 ms | first 0.1 ms, blocked 2.1 ms |

Notes from the same report:

- `tab-open` is recorded separately and is not part of the 50 ms block-limit
  assertion. Its main-thread time is 124.1 ms, dominated by
  `TabAddWindow` 78.3 ms, `TabCreate` 38.0 ms, `ReloadItems` 21.5 ms and
  `ReloadTable` 21.0 ms.
- `tab-switch` is 0.8 ms first frame and 5.6 ms blocked. Its 2.1 s total includes
  the audit wait for the second tab to finish its own content load.
- `tab-close` is 49.4 ms first frame and blocked time, under the 50 ms block
  guard but close to it.
- `large-folder-load-10k` does its heavy work off the main thread: `FolderLoad`
  maximum 652.7 ms and `SortFilter` maximum 40.0 ms in the phase report, while
  the main thread blocks for 24.1 ms and the total interaction time is 850.3 ms.
- `window-resize` uses incremental 20 point steps. `NSWindow.setFrame` includes
  a WindowServer commit on the runner (max 20.1 ms); app layout and paint work
  is p95 2.2 ms, max 2.6 ms.

### Performance and UI audit checks (v0.5.0)

All 14 performance checks pass:

`performance.firstFrameUnder100ms`,
`performance.mainThreadBlockUnder50ms`,
`performance.scroll-list-10k.p95Under16_7ms`,
`performance.scroll-list-10k.maxUnder50ms`,
`performance.scroll-icons-10k.p95Under16_7ms`,
`performance.scroll-icons-10k.maxUnder50ms`,
`performance.window-resize.p95Under40ms`,
`performance.window-resize.maxUnder50ms`,
`performance.window-resize.workP95Under16_7ms`,
`performance.tab-open.recorded`, `performance.tab-close.recorded`,
`performance.tab-switch.measured`, `performance.samplesMeasured`,
`performance.fixtures`.

All 25 UI audit checks pass, including `allDragMatrixRowsPassed`,
`allScreenshotsCaptured`, `layout.minimumWindowWidth`, `noLayoutIssues`,
`eject.dmgUnmounted`, `eject.sidebarRowRemoved`, `setup.leftPane`,
`setup.rightPane`, `toolbar.exists`, `toolbar.hasVisibleItems` and
`toolbar.noCustomViewOverflow`. The audit observed a minimum window width of
390 points, 9 toolbar items with 6 visible at the initial size, and 0 issues.

### Interaction and conversion matrix (v0.5.0)

The `--ui-audit` matrix has **113 rows**, all passed in run `50786751335`:

- 49 rows for the file browser and existing UI paths: drag sources, move/copy
  onto folder items, self-drop rejection, insertion line, spring-load, external
  pasteboards, sidebar favorite/Trash, transfer progress and cancel,
  navigation/history, breadcrumb jump, path bar edit, sort menu, filter search,
  empty and error states, hidden files, rename, sidebar collapse/focus/keyboard,
  split panes/multi-tab, and mounted DMG eject.
- 64 conversion rows added for v0.5.0: donut open/highlight/cancel/keyboard/
  commit/progress/reveal and switches, menu/toolbar/shortcut/Finder Service
  entries, onboarding/history/conversions window/quit guard, output location and
  naming, collision/folder/original/archive prompts, batch joins, presets,
  settings, donut profiles/look/localization, engine detection/missing/priority/
  settings, CLI help/formats/convert/presets/engines/gates/SIGINT, format-family
  availability, and media/document editors (Merge Order, PDF Sign, PDF Pages,
  PDF N-up, PDF Finishing, Spreadsheet Print Studio, OCR, Video Clip and Crop).

The grid also exercises window layout at 390, 600, 900, 1280 and 1600 point
widths and 480–800 point heights, list/icon/column/gallery modes, compact
windows, sidebar widths, drag/drop between panes, folder targets, sidebar
favorites/Trash, external pasteboards, transfer progress/cancel, selection/view/
folder performance interactions, scripted navigation/sidebar/split-pane/tab
interactions, and volume eject. The audit renders 14 screenshots offscreen.

### Volume eject (v0.5.0)

In run `50786751335`, the audit mounted a real writable DMG at
`/Volumes/AsterEject-442278` with `hdiutil create` and `hdiutil attach`, found
the volume row (row 15), opened it, confirmed the sidebar button, pane header
button, pane context menu, sidebar context menu and File menu `⌘E` command, then
clicked the sidebar eject button. The log ended with `unmounted=true
rowRemoved=true pathGone=true paneLeft=true failure=none`. Arbitrary forced-eject
and error handling, and physical hot-plug drives, still need a hand test on a
Mac.

## Helper processes and launch cost (v0.5.0)

Aster v0.5.0 bundles two helper executables in `Aster.app/Contents/Helpers/`, and
uses optional external engines only when their routes run:

- **`AsterConvert`.** The conversion helper (`swift build --product
  AsterConvert`; copied and signed by `scripts/build-app.sh`). `ConversionClient`
  starts it lazily on the first request, not at app launch, and reuses **one
  helper process for all jobs** (`ConversionClient` documents "One helper process
  serves all jobs"). The app queue uses `maxConcurrentJobs: 2`; `aster convert`
  uses one client with `maxConcurrentJobs: 1`. Requests and events are JSON
  lines matched by id; `stop()` terminates the process. Built-in conversions run
  inside this helper with no extra process.
- **`aster` CLI.** A separate SwiftPM executable at `Contents/Helpers/aster`
  (`AsterCLI` product on macOS). Conversion commands start the same
  `AsterConvert` helper and resolve it next to the CLI or through
  `ASTER_CONVERT_HELPER`. It is a separate process from the app and starts its
  own helper.
- **Optional external engines.** Detection checks files only (own copy, managed
  copy, app bundle, `/Applications`, Homebrew directories and `PATH`) and starts
  no process. When a route needs an optional engine, `AsterConvert` launches the
  engine binary by absolute path with no shell as one child process per job
  (LibreOffice, Ghostscript, Pandoc, Tesseract, rhwp, Unhwp, office-to-image,
  FFmpeg, calibre) and terminates it on cancel. Nothing is installed or
  downloaded during launch, drag, detection or tests.

### What is measured for helper launch cost

No standalone cold-start or warm-request timing for `AsterConvert`, the `aster`
CLI or any optional engine is recorded in the repo. The only measured
end-to-end number is the real-helper test
`ConversionIntegrationTests.testHelperConvertsGeneratedPNGAndTextFile`:
**0.498 s** in run `50786751335` on `macbook-m5`. That test starts the helper,
converts one PNG to JPEG and one text file to Markdown with up to two concurrent
jobs, sends one unsupported job, and checks that the helper still answers. It is
end-to-end test time, not launch time alone.

The `--ui-audit` conversion donut stage ran from `11:13:03Z` to `11:13:20Z`
(about 17 s) in run `50786751335`, per `audit-progress.log`. That is stage
duration for scripted UI rows, not a per-conversion or helper-launch timing.

**Needs re-measuring on `macbook-m5`:** helper cold start on first conversion,
warm helper request latency, app and CLI startup with and without a helper,
per-engine launch cost for each optional engine present on that Mac, helper
memory and disk size, and helper restart/termination cost. The design doc
(`docs/filee-integration-design.md`, commit `8c4d7ce`) sets a 200 MB helper size
budget and asks to measure helper size and startup; no measured value is
recorded yet. These measurements must not be replaced with guesses.

## How to measure

Run these on `macbook-m5` (or another Mac with the same labels) and record the
runner name, commit, run id, date and artifact name with every result.

1. **Workflow run.** Push a version tag such as `v0.5.0` (or run `Build macOS
   DMG` with `workflow_dispatch` from the Actions tab). The job runs on
   `[self-hosted, macOS, ARM64]`, runs `rm -rf .build`, `swift build --product
   AsterConvert`, `swift test`, builds `Aster.app` and the arm64 DMG, verifies
   the mounted DMG, runs `--ui-audit` on the built app, fails on a failed report,
   issue, matrix row, check, screenshot, constraint conflict or collection
   layout warning, and uploads `Aster-ui-audit` and `Aster-macos-arm64-dmg`.
   Normal branch pushes do not trigger this workflow.
2. **Read the results.** Download the `Aster-ui-audit` artifact and open
   `performance-report.json` (21 samples, 14 performance checks, phase totals),
   `ui-audit-report.json` (113 matrix rows, 25 checks, issues, screenshots,
   `PERF` notes), `audit-progress.log` and the app logs. Confirm
   `passed=true`, `issues=0`, `matrix=113 passed=113` and that every
   `performance.*` check is true.
3. **Run locally from a terminal on the Mac.**
   ```sh
   rm -rf .build
   swift build --product AsterConvert
   swift test
   ./scripts/build-app.sh
   rm -rf dist/ui-audit && mkdir -p dist/ui-audit
   open -n --stdout /tmp/aster-ui-audit.stdout --stderr /tmp/aster-ui-audit.stderr \
     dist/Aster.app --args --ui-audit "$PWD/dist/ui-audit"
   cat dist/ui-audit/performance-report.json
   cat dist/ui-audit/ui-audit-report.json
   ```
   Wait for `dist/ui-audit/ui-audit-report.json` to appear (the workflow allows
   up to 240 s and stops if `Aster` exits after the first few seconds). Keep
   `/tmp/aster-ui-audit.stdout` and `.stderr` for constraint or flow-layout
   warnings.
4. **Compare and report.** Use `firstFrameMs`, `mainBlockedMs` and `totalMs`
   for interaction rows; `frameAvgMs`, `frameP95Ms`, `frameMaxMs`,
   `framesOver16ms` and `framesOver50ms` for scroll and resize; and phase totals
   for background work such as `FolderLoad` and `SortFilter`. Do not loosen a
   threshold to make a check pass. A standalone helper/engine launch measurement
   needs a separate timing harness on the same runner; none is checked in today.

## Old v0.4.0 audit on the hosted `macos-15` runner (historical)

**All numbers in this section are old.** They were measured on a GitHub-hosted
`macos-15` (Apple Silicon) runner in v0.4.0 runs `50610716738` (commit `24d83c9`)
and `50628371088` (commit `acd6519`), not on `macbook-m5`. They are kept only as
historical before/after evidence for the smoothness fixes. Do not compare them
directly with the v0.5.0 `macbook-m5` numbers above. If any of these values are
needed for a current claim, they need re-measuring on `macbook-m5` with the
workflow above.

| Interaction | Old before (run 50610716738) | Old after (run 50628371088) |
| --- | --- | --- |
| `tab-open` | 561.6 / 561.6 / 705.7 ms | 194.6 / 194.6 / 382.8 ms |
| `tab-switch` | 1.3 / 1.3 / 106.3 ms | 1.9 / 1.9 / 2115.8 ms |
| `tab-close` | 136.2 / 136.2 / 227.3 ms | 34.9 / 34.9 / 116.6 ms |
| `sidebar-folder-click` | 50.4 / 205.5 / 425.8 ms | 27.7 / 29.1 / 166.6 ms |
| `sidebar-selection` | 1.2 / 2.7 / 64.4 ms | 0.8 / 2.8 / 64.1 ms |
| `view-mode-switch-icons` | 0.1 / 52.3 / 84.4 ms | 0.2 / 37.2 / 85.4 ms |
| `view-mode-switch-columns` | 0.1 / 46.4 / 87.0 ms | 0.2 / 10.7 / 86.5 ms |
| `view-mode-switch-gallery` | 0.1 / 97.2 / 97.3 ms | 0.2 / 42.2 / 83.4 ms |
| `view-mode-switch-list` | 0.2 / 55.8 / 88.4 ms | 0.1 / 14.0 / 83.6 ms |
| `folder-change` | 0.7 / 259.5 / 449.9 ms | 0.7 / 33.1 / 139.0 ms |
| `large-folder-load-10k` | 0.4 / 656.7 / 3276.4 ms | 1.0 / 31.9 / 1080.0 ms |
| `view-mode-switch-10k-icons` | 2.8 / 331.1 / 346.4 ms | 0.1 / 11.6 / 87.5 ms |
| `view-mode-switch-10k-columns` | 7.8 / 505.6 / 513.6 ms | 0.1 / 11.0 / 91.7 ms |
| `view-mode-switch-10k-list` | 55.6 / 370.4 / 426.1 ms | 0.1 / 26.5 / 84.7 ms |
| `scroll-list-10k` | avg 8.4 / p95 16.1 / max 20.2 ms | avg 3.3 / p95 9.7 / max 14.1 ms |
| `scroll-icons-10k` | avg 7.5 / p95 14.7 / max 15.8 ms | avg 4.1 / p95 6.8 / max 13.1 ms |
| `window-resize` | avg 57.3 / p95 140.3 / max 140.3 ms | avg 12.2 / p95 14.1 / max 14.1 ms; app work p95 1.9 ms |
| `selection-paint-list` | 0.1 / 469.8 / 470.0 ms | 0.1 / 7.9 / 66.0 ms |
| `selection-paint-list-change` | 0.3 / 431.9 / 432.2 ms | 0.1 / 2.9 / 65.8 ms |
| `selection-paint-icons` | 5.1 / 503.3 / 508.6 ms | 0.1 / 2.5 / 62.5 ms |
| `view-mode-switch-10k-gallery` | 0.5 / 98499.8 / 100935.1 ms | 0.2 / 29.0 / 89.2 ms |

Old v0.4.0 audit summary: the reported hosted-runner run passed with 0 issues,
49 matrix rows, 25 checks, 14 screenshots, 0 Auto Layout constraint conflicts,
0 collection layout warnings, and 76 core unit tests (from the v0.4.0 docs).
Those v0.4.0 figures are also old and are superseded by the v0.5.0 run above
(113 matrix rows, 25 checks, 14 screenshots, 297 tests).

The v0.4.0 fixes remain in the code: folder reads, metadata and sorting run off
the main thread; incremental list/icon diffs, cost-limited icon/thumbnail caches,
lazy icon/column/gallery setup, a virtualised gallery filmstrip, index-map
selection, coalesced layout invalidation and deferred titlebar decoration are in
place. Their old hosted-runner measurements above still need re-measuring on
`macbook-m5` before they are used as current numbers.

## Still needs a hand test on a Mac

- Tab creation and closing with a physical trackpad/keyboard (the audit
  measures 124.1 ms first frame for a brand-new window and 49.4 ms for tab close
  on `macbook-m5`; tab switching is 0.8 ms first frame).
- Dragging a tab between windows or panes, tab bar overflow, and restoration
  across relaunch (opening, switching and closing four tabs is scripted).
- Real network volumes that are slow, disconnected or missing, and
  permission-denied folders with real ACLs (the audit uses a missing `/Volumes`
  path and a mode-000 folder).
- Live resize drag with a physical mouse while a folder is loading (the audit
  uses scripted incremental frame changes).
- Quick Look panel opening/closing, thumbnails for real images/videos/PDFs, and
  preview pane on a second display.
- Ejecting real USB drives and SD cards, failing eject while files are open,
  hot-unplug, sleep/wake, and Finder/disk-utility concurrent mounts.
- Physical drag to Finder/Mail/Terminal, spring-load timing by hand, and
  VoiceOver/keyboard focus traversal.
- Real conversions with each optional engine installed on a clean Mac, helper
  cold start and size, and engine launch/cancel timing (the audit uses fake
  helpers for conversion rows; the real-helper test covers one PNG and one text
  conversion only).
