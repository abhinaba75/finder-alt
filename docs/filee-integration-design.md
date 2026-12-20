# Filee in Aster — Research, Feasibility Audit and System Design

Status: design only. This document changes no app source.

Baselines reviewed:

| Project | Revision | Notes |
| --- | --- | --- |
| Aster (`abhinaba75/finder-alt`) | `main` at `f42b10c` (20 Dec 2026, v0.4.0) | Includes the v0.4.0 performance, lifecycle and volume-eject work plus later UI audit interaction checks, gallery frame layout fixes and volume-filter tests; line anchors below refer to this revision |
| Filee (`KnifeLemon/Filee`) | `main` at `47c7a5e` (18 Dec 2026) | Source version 2.7.0 plus unreleased entries; worked example of what the code does, not what the README claims |

This review is based on the source, docs, build scripts, tests and release metadata of both repositories. It ran on Linux, so no macOS build, codesign, notarisation, helper launch, or real conversion was executed. Format and feature counts below come from static parsing of Filee's tables. Anything that needs a Mac is marked as a hand test in the delivery plan.

The goal taken from the request: every Filee feature exists in Aster, on by default, and each can be switched off in Aster Settings. The feature must work from Aster's own UI: hold Option (or the chosen modifier) while dragging files in Aster, drop on a format in a donut at the cursor, see progress, and get the result next to the original, selected. Also: right-click "Convert to…", File menu and toolbar entries, and an `aster convert` command line.

---

## 1. Executive summary

### 1.1 Recommendation

Use a **hybrid sidecar design**:

1. **Bundle a headless conversion helper built from a pinned Filee commit.** It is a small C#/.NET 10 console executable (`AsterConvert`) referencing Filee's `Core`, `Engines` and `Platform.MacOS` projects, published self-contained for `osx-arm64` inside `Aster.app/Contents/Helpers/AsterConvert/`. It adds a small JSON-lines RPC mode over Filee's own route planner, job queue, preset model, output allocator and engine installer. Swift owns everything else.
2. **Write every Aster-facing surface in native Swift/AppKit.** The donut, Option-drag arbitration, menus, toolbar, queue UI, progress ring, history, settings, engine manager UI, interactive image/PDF editors, watch folders, CLI front end and local phone bridge are Swift. Do not embed Filee's Avalonia app, its global input hook, its tray, its updater or its installer.
3. **Ship built-in conversions by default.** Filee's in-process engines (images, PDF, documents, HWPX/HWP, spreadsheets, presentations, text, e-books, archives, fonts, CAD, 3D models, geospatial, data, subtitles) and its bundled components (the `rhwp` and `7zz` executables, the Unhwp native library, the Magick dylib) work offline on a clean Mac once the helper is bundled. They need no download.
4. **Treat optional engines as separate, explicit installs.** FFmpeg, Ghostscript, Tesseract, LibreOffice, Pandoc, calibre, ExifTool, whisper.cpp and Upscayl are detected, shown honestly, and installed, removed or updated only by explicit user action. Nothing is downloaded during a drag, on first launch, in the background, or in tests. Several of these have no Filee macOS download (FFmpeg, Ghostscript, Tesseract, Whisper), so "checked on by default" does not mean "present on a clean Mac".
5. **Do not port the parts that are Windows-only or are Filee's own product shell.** Explorer menus, WIC JPEG XR, Windows OCR, MSI/WeasyPrint-on-Windows, registry policy, Filee's self-updater/update checker, installer, portable mode, tray-only mode and OS-wide input hooks are dropped or replaced by macOS equivalents. Section 10 lists every one.

Raw `filee-cli` on macOS arm64 is real and self-contained (MIT, net10.0, self-contained `osx-arm64` publish; Filee's CI runs on `macos-15` arm64), but it is not enough as the integration boundary. It has no "plan these files for this preset and tell me which slices are disabled and why" command, no persistent protocol, no per-job cancel except a signal, and no rich preset/tool command surface. A thin fork of Filee's CLI/core with a JSON-lines mode is realistic; porting 50 converters to Swift is not.

### 1.2 What the research found

These numbers correct the README and the request brief:

- **Format registry:** 345 records: 344 format IDs plus the pseudo-format `folder`. 540 unique extensions. 200 records marked writable (including `folder` as an archive target); 199 writable format IDs. The README's "270 formats" is stale, and neither the README nor the registry supports "300+".
- **Converters:** 50 `IConverter` implementations in `EngineRegistry.Every`, including cross-platform in-process engines and the optional external engines. `WicImageConverter` is Windows-only.
- **Built-in content:** 190 built-in preset/group/editor IDs in `BuiltInData.cs` (161 direct literal IDs, 13 constant-backed IDs, 6 `CropVideo` presets, 5 rotate/flip presets and 5 PDF N-up presets), plus 20 built-in donut profiles. A naive count of `Id = "…"` literals gives 181, but 20 of those are donut profile IDs; the earlier 194 figure therefore double-counted profiles.
- **Format fields:** 14 always-visible fields, 12 configurable fields. Filee hides 11 of the 12 on a fresh install and keeps Developer on. Aster will instead show all fields by default, because the request says every feature is on by default.
- **Filee on macOS:** the platform project is real (Services provider, Trash, LaunchAgent, Finder selection, clipboard, key-window handling). Release package `v2.7.0` `osx-arm64` is 133.1 MiB compressed and is ad-hoc signed, not notarised. Do not copy that bundle into Aster.
- **macOS engine gaps in Filee:** `engines.json` has `osx-arm64` entries for `rhwp`, `7zip`, `pandoc`, `calibre`, `libreoffice`, `exiftool` and `upscayl-bin`. It has **no macOS entries** for `ffmpeg`, `ghostscript`, `tesseract`, `whisper`, `weasyprint` or H2Orestart/Java. Filee finds user-installed copies of the missing tools and tells the user to install them with Homebrew.
- **Every Filee feature is much wider than the CLI.** The CLI covers conversion, presets, format lookup, engine management and watch mode. It does not expose interactive editors, Filee Connect, browser drops, gallery, updater, or the donut. Those need native work or an extended helper protocol.
- **Aster today (v0.4.0) has multi-selection but no conversion.** `PaneModel.selectedIDs` / `selectedItems` store and expose a multi-file selection, and `syncSelectionToViews()` mirrors it in all four views; reveal/reload is still single-item (`pendingSelectionID`). Aster has no CLI target, no conversion code, no LICENSE file and no reset-to-defaults API. `docs/features-roadmap.md:646-648` explicitly puts "PDF or image conversion tools" under "What we will not build"; this design supersedes that line.

### 1.3 Meaning of "on by default"

Two different things must not be mixed:

- **Feature toggles** are on by default. They control whether a capability exists in Aster's UI and is accepted by the helper/CLI. Turning one off removes its commands, slices, settings sections, watchers and jobs, and makes the helper and CLI refuse it with a clear reason.
- **Behaviour options** keep Filee's safe defaults. Examples: collision policy is Rename (`name (2).ext`), image metadata and colour profile are kept, originals are not replaced or trashed unless the user chooses those options per preset, local-network browser downloads are off, and archive passwords are not stored. A feature toggle being on never turns on a destructive option.

Every toggle listed in section 6.3 is on by default. A toggle appears in Settings only from the slice that makes it real. A setting that does nothing is not shown.

### 1.4 Main constraints accepted by this design

1. **Option-drag already means copy in Aster.** Drop planning treats Option as "force copy", Command as "force move" (`FilePaneViewController.swift:2231-2239`, `DropPlanner.swift:91-98`). Conversion is therefore implemented as a source-side cursor gesture, not a drop target and not a private pasteboard type. When the conversion gesture is active, Option-at-drag-start in a file view opens the donut; plain drag still copies, Command still moves, and Option pressed after a normal drag began still forces copy. This trade-off is explicit and the modifier is changeable.
2. **Late modifier is not available inside Aster.** Filee's `AllowLateModifier` works because a global hook watches a drag started in Explorer. Once Aster starts an `NSDraggingSession`, the source view no longer owns the drag and cannot switch to a donut. Aster requires the modifier at mouse-down. This is a documented difference.
3. **The donut is a separate, screen-level panel.** It must not live inside the workspace window: at 390 × 480 a 308 pt ring (412 pt with groups) cannot fit, the existing `DragHUDView` would collide with the pane, and `UIAuditRunner.inspectTree` walks visible window subviews. The donut uses its own borderless non-activating panel, clamped to the cursor's screen.
4. **On by default requires bundling the helper.** The only way to make Filee's built-in catalogue work offline on a clean Mac is to ship its engines inside Aster. Optional engines still cannot be present by default.
5. **Aster stays unsandboxed under Developer ID and hardened runtime.** The helper, nested .NET runtime and downloaded tools do not work under App Sandbox or Mac App Store rules. Section 10 makes this an explicit open question.
6. **GPL/AGPL engines are not bundled.** Bundling the MIT Filee helper with its permissive/LGPL components is separate from shipping or installing GPL/AGPL optional engines. Legal review gates those install buttons (section 3.7).
7. **Running jobs are not persisted across app quit.** History and queued watch rules persist; active jobs are cancelled on confirmed quit, temp files are swept on next launch, and the job is shown as interrupted.

### 1.5 Shape of the work

The delivery plan has 14 slices. The first working vertical is Slice 2 (helper + images/PDF/text + accessible "Convert to…" menu). The signature donut and Option-drag land in Slice 3. Output rules, batch and the preset editor land in Slice 5; donut customization and localization in Slice 6; optional engines in Slice 7; the `aster` CLI in Slice 8; the remaining 14 format families in Slice 9; native media/document editors in Slice 10; image/privacy/metadata editors in Slice 11; automation in Slice 12; AI features, Phone Bridge and managed policy in Slice 13; hardening and release in Slice 14. Each slice leaves the app buildable and testable without network or engine downloads.

### 1.6 System design audit checklist

| Request or quality bar | Design response | Where |
| --- | --- | --- |
| Every Filee feature is present, on by default, switchable off | 85 default-on toggles including the master switch, one-click off and reset; every feature area appears in the parity ledger | Sections 6.3–6.7 |
| Works from Aster's own UI in list, icons, columns and gallery | Native Option-drag source gesture, donut panel, right-click, File menu, toolbar, shortcut and Finder Service; hooks matched to the v0.4.0 views | Sections 4.7, 5.1–5.2 |
| Feasible on macOS 15 arm64 without rewriting Filee | Hybrid sidecar helper for converters plus native Swift for all Aster surfaces; explicit macOS engine matrix and GPL/AGPL gate | Sections 1.1, 3 |
| Fits Aster's current architecture | New `AsterConversion` target, `Aster/Conversion` UI and `aster` CLI; separate `ConversionCenter` leaves `TransferCenter` untouched; result selection builds on existing `selectedIDs` | Section 4 |
| Correct on screen and accessible | Donut clamped to `visibleFrame` on every screen (including negative origins), keyboard/VoiceOver chooser, reduced motion, no overflow at 390 pt | Sections 5.3–5.6 |
| Safe by default and honest offline | Rename collisions, originals kept, metadata/ICC kept, optional engines explicit, never downloaded silently, missing engines shown as disabled with reasons | Sections 1.3, 2.5, 6.6, 7.2 |
| Testable without network or engine downloads | Pure core tests, fake-helper protocol tests, opt-in real-helper fixture job in a separate PR workflow, hand-test checklist | Sections 3.6, 9.0–9.1, 10.4 |
| Risks, limits and open questions stated | Queue and disk/memory budgets, signing/TCC, licence, App Sandbox/MAS and GPL decisions, not-feasible list | Sections 3.6–3.7, 4.4, 10 |

---

## 2. Filee: what the project actually contains

### 2.1 System shape

Filee has four layers (`docs/ARCHITECTURE.md:3-30`):

- `Filee.App` — Avalonia 12.1.6 desktop UI, global triggers (SharpHook), donut window, Home/settings/preset gallery, toasts, tray, Filee Connect, update service. Not reusable in Aster.
- `Filee.Core` — target-agnostic domain: formats, presets, profiles, settings, route planner, job queue, output rules, work folders. Reusable.
- `Filee.Engines` — 50 converters, engine discovery, pinned engine manifest and installer, Apple Vision bridge. Reusable.
- `Filee.Cli` — `filee convert`, `watch`, `formats`, `presets`, `engines`, `help`, `version`; references Core, Engines and all three platform projects, embeds the app's English string file for error/preset text.

Platform projects: `Filee.Platform.MacOS`, `Filee.Platform.Windows`, `Filee.Platform.Linux`. All projects target `net10.0` with SDK 10.0.100 pinned (`Directory.Build.props:8`, `global.json`).

### 2.2 Format catalogue

`FormatRegistry.Known` (`src/Filee.Core/Formats/FormatRegistry.cs:19-524`, with constants `Folder` at line 11 and `Program` at line 16) is the single table. Each `FileFormat` has id, display name, category, extensions, and readable/writable flags. Lookup is case-insensitive and understands compound extensions (`tar.gz`, `kepub.epub`).

| Family | Records | Writable records | Examples and notes |
| --- | ---: | ---: | --- |
| Image | 48 | 33 | PNG, JPG, WebP, TIFF, GIF, ICO, AVIF, HEIC, JXL, JP2, PSD/PSB, TGA, ICNS, QOI, PCD, EXR/HDR, FITS, HGT, CAL, DICOM, XCF, KRA, PDN, VTF, BLP, ILBM, LIVP, camera RAW, `exe` (PE icon input) |
| Vector | 20 | 7 | SVG/SVGZ, EPS/PS, AI, EMF/WMF, CDR, CGM, PLT, VSD, ODG/FODG, embroidery DST/JEF/PES, Obsidian Canvas, draw.io, XMind, MOL |
| PDF | 1 | 1 | PDF |
| Document | 30 | 10 | DOCX/DOCM/DOTX/DOTM, DOC, WBK, ODT/FODT/OTT, RTF, WPS, OFD, XPS/OXPS, WordPerfect, AbiWord, Pages, legacy Mac/Windows word processors, EML, MSG, PST, P7M, BAK |
| HWP | 2 | 2 | HWPX, HWP |
| Spreadsheet | 15 | 9 | XLSX/XLSM/XLTX, XLS/XLT, XLSB, ODS/OTS/FODS, CSV, TSV, ET, Numbers, SDC, OMV |
| Presentation | 13 | 9 | PPTX/PPTM/POTX/POTM/PPSX/PPSM, PPT, ODP/OTP/FODP, Keynote, DPS, SDA |
| Text | 15 | 14 | TXT, Markdown, HTML, MHTML, RST, LaTeX, Org, AsciiDoc, Typst, MediaWiki, DocBook, Jupyter, Textile, man, OPML |
| Data | 21 | 14 | JSON/JSONL, YAML, TOML, palettes (GPL/ACT/PAL), XML, vCard, HAR, iCalendar, plist, MDB, Sogou SCEL, NEXUS/FASTA/PHYLIP/DNA/GenBank, FCPXML/FCP7 XML |
| E-book | 24 | 16 | EPUB, KEPUB, MOBI, AZW3, AZW/AZW4/PRC, FB2, CBZ/CBR/CB7/CBT/CBC, HTMLZ/TXTZ, CHM, LIT, LRF, PDB, PML, RB, SNB, TCR, OEB |
| Video | 32 | 17 | MP4, M4V, MOV, MKV, WebM, AVI, WMV, FLV, MPG, TS/M2TS, 3GP/3G2, OGV, VOB, IFO, MOD, DV, MXF, RM, SWF, WTV, CAVS, USM, M4S, M3U8, DAV, NOV, BIK, FLC, H.264/H.265 |
| Audio | 37 | 24 | MP3, M4A/M4B/M4R, AAC, WAV, FLAC, OGG, OPUS, WMA, AIFF, AC-3/E-AC-3, AMR, AU, CAF, WavPack, TTA, W64, APE, MPC, TAK, DSF/DFF, DTS, tracker modules, MIDI, MusicXML and more |
| Archive | 47 | 17 | ZIP, 7Z, RAR, TAR/TGZ/TBZ2/TXZ/TAR.ZST, GZ/BZ2/XZ/ZST, ISO, DMG, CAB, CPIO, DEB/RPM, MSI, VPK/BSP, GMA, Minecraft packs, Android packages, JAR, NuGet, ZXP, LZ/ARJ/ALZ/EGG/split, folder pseudo-format |
| CAD | 4 | 2 | DWG, DXF, Gerber, G-code |
| Font | 6 | 5 | TTF, OTF, WOFF, WOFF2, EOT, FON |
| Subtitle | 11 | 7 | SRT, ASS, SSA, WebVTT, SAMI, LRC, KRC, TTML, SUB, SCC, SUP |
| 3D model | 10 | 7 | GLB, glTF, STL, OBJ, 3MF, PLY, FBX, 3DS, Source MDL, SMD |
| Geospatial | 9 | 6 | GeoJSON, KML, KMZ, GPX, Shapefile, FIT, OSM, GeoPackage, RTZ |
| **Total** | **345** | **200** | 344 format IDs + `folder`; 540 unique extensions |

A writable record is not a promise that every source can reach it without an engine. For example, video/audio targets need FFmpeg, PDF/A and EPS/PS need Ghostscript, many Office/legacy routes need LibreOffice, rare e-books need calibre, and OCR fallback needs Tesseract. `filee formats <source> --json` distinguishes `targets` (available now), `withEngines` and `needsEngines` (`src/Filee.Cli/Cli.cs:473-501`).

A second classification, `FormatFields` (`src/Filee.Core/Formats/FormatFields.cs:15-85`), assigns every format to a field and a grade (Everyday, General, Specialist, Legacy). The 12 configurable fields are `cad`, `model3d`, `geo`, `font`, `game`, `design`, `science`, `writing`, `video-pro`, `audio-pro`, `legacy`, `developer`. Turning every field of a format off hides it from donut slices, the preset target picker, toolbar palette and library. Recognition, presets and the CLI still work. A dropped file still gets outputs from its own fields even when those fields are off. A preset that uses AI is hidden when the admin policy disables AI.

**Built-in donut profiles (20):** `images`, `pdf`, `office`, `spreadsheets`, `presentations`, `hwp`, `text`, `ebooks`, `video`, `audio`, `subtitles`, `vector`, `archives`, `folders`, `cad`, `fonts`, `data`, `models`, `geo`, `mixed`. `BuiltInData.CreateProfiles()` (`src/Filee.Core/Presets/BuiltInData.cs:936-1198`) puts at most 8 slices on each face. Examples are below; Appendix C lists all 20 layouts and all 190 preset/group/editor IDs.

- Images front: PNG, JPG, WEBP, GIF, PDF, Merge PDF, Trace SVG. Back: Crop, Rotate, Remove background, Merge images, Compress image, Half size, Edit pictures, One ZIP.
- PDF front: PNG, JPG, DOCX, XLSX, PPTX, TXT, HWPX, HWP. Back: Edit, Split PDF, Merge PDF, Compress PDF, Remove metadata, TIFF, HTML, One ZIP.
- Video front: MP4, MP4 720p, MOV, GIF, MP3, Caption. Back: Cut a clip, Crop video, Compress video, Merge videos, Remove metadata, MP4 AV1, Extract frames, One ZIP.
- Audio front: MP3, MP3 128k, M4A, WAV, Caption. Back: Compress audio, Merge audio, Remove metadata, ALAC, One ZIP.
- Data front: JSON, YAML, XML, CSV, XLSX. Back: ODS, HTML, Markdown, One ZIP.
- Mixed front: PDF, Merge PDF, One ZIP, PNG, TXT. Back: JPG, WEBP, DOCX, Markdown, HTML, Compress PDF.

Appendix A lists every registry ID by family. Appendix B lists source files. Appendix C lists the built-in donut profiles and the complete preset/group/editor catalogue.

### 2.3 Conversion pipeline

- **Contracts.** Each converter (`IConverter`) exposes a directed graph of `ConversionEdge`s with cost and flags (`ImageSourcesOnly`, `NotForImageSources`, `DirectOnly`, `FrameSequence`, `Unshaped`, `MotionPhoto`, `LivePhoto`, `Ocr`, `Caption`, `Translate`, `Metadata`, `Upscale`, `Sources`). `RoutePlanner` (`src/Filee.Core/Conversion/RoutePlanner.cs`) runs a cheapest-path search with **at most 3 hops**; engine priority breaks ties. Same-format edits need an explicit self-edge. Envelopes (`.p7m`, some `.wbk`/`.bak`, local HLS) are opened first, then routed from the inner format.
- **50 converters.** Registered in `src/Filee.Engines/EngineRegistry.cs:46-99`: Magick, Folder ISO, PDFsharp, PDFium, rhwp, Unhwp, Markdown, Spreadsheet, OOXML, Slides Markdown, HWPX, Translate, Archive, Vector, Palette, ICNS, Font, DOCX writer, PDF text/slides/tables, Document tables, EML, P7M, Word backup, backup, HLS, Data, FCPXML, Subtitle, MIDI, WIC (Windows only), Whisper, ExifTool, Upscayl, FFmpeg, CAD, XPS, G-code, 3D model, image-to-3D, Geo, E-book, Pandoc, Ghostscript, Apple Vision OCR, Tesseract, calibre, WeasyPrint, LibreOffice.
- **Job queue.** Filee's `JobQueue` has one worker reading an unbounded channel: jobs run one at a time, files inside one job run in parallel, each converter call is gated by a per-engine `SemaphoreSlim`. ImageMagick instead uses `ImageMemoryGate`: Auto allows up to one per core but pauses when free memory is below `max(1.5 GiB, 10% total RAM) + estimated next image`. There is no queue-wide disk budget or global memory cap. A single large video job blocks later jobs.
- **Work folders.** `%TEMP%\Filee` on Windows, `~/Library/Caches/Filee` on macOS and `$XDG_CACHE_HOME/filee` on Linux, mode 700, per-job folder, swept at startup. Sources are never write targets. Outputs are named by `OutputPathResolver` and tracked by `FinalAllocator`. Failed or cancelled jobs delete only paths they created themselves; pre-existing files targeted by "Overwrite" are not deleted on failure; empty folders the job created are removed.
- **Process control.** `ProcessRunner` runs external engines without a shell, with redirected stdin, lowered priority, timeouts/stall detection, and process-tree kill on cancel/timeout. Windows uses Job Objects for memory/process limits; macOS/Linux poll memory and kill over-limit processes.
- **Progress/cancel.** `ConversionJob.Progress` is an average of file progress; file progress is monotonic across steps. Events drive UI, toasts and CLI. Cancel cancels the token and kills the engine process tree. There is no pause/resume. Long/failed jobs hand over to a toast; on failure the toast always opens.
- **Validation.** Missing engines are removed from the planner; presets that cannot run are disabled with a localized reason naming the missing package. Shaping checks reroute documents away from engines that cannot shape Arabic/Indic scripts. PDF finishing (watermark, page numbers, password) and PDF/A run after the producing step. Edits that need rotation/flip/hidden-area/clean-scan support require a compatible step.

### 2.4 Donut, gestures and presets

`TriggerGesture` defaults (`src/Filee.Core/Settings/TriggerGesture.cs:116-131`) use **Option (Alt) + left drag on macOS** and Ctrl on Windows/Linux; the code comment explains that Ctrl-click is right-click on macOS and Option means copy in Finder. A second default is Ctrl+Alt+Space (selected files), and a third opens Filee Connect. Gesture kinds are Drag, Hold, KeyChord and Click; fields include modifiers, mouse button, optional key, scope (file manager only or anywhere), face (front/back), drag threshold (0 = system default), hold duration (450 ms), `AllowLateModifier` (true), `Clipboard` and `OpensClean` (both false). Multiple gestures are allowed; excluded apps suppress triggers; tray "Paused" suspends all.

- **Profile selection.** First normal profile whose extensions cover every input; then a mixed profile with explicit extensions covering every input; then the catch-all mixed profile; then the first profile. Companion shapefile parts and DVD folders collapse first. A face with no usable slice is not shown/flipped to. Disabled slices remain visible but greyed out with a reason; if an optional engine would enable them, the reason names the package.
- **Geometry.** Slices clockwise from 12 o'clock, radius 150 logical px, hole ratio 0.42, opacity 0.96 minimum 0.1, hard cap 12 slices per face, built-ins at most 8. Labels use `SliceLabelLayout` (auto icon+text / text / icon-only, wrapping, shrinking, curved labels and RTL exceptions). The window is clamped into the screen work area.
- **Groups.** A group opens a sub-ring: 46 px deep, 6 px gap at scale 1, max 6 members, no nested groups. Hover 160 ms or moving 10 px outward opens it; it survives the gap and neighbour seams; folds on another slice, hub or leaving. Keyboard Left/Right/Up/Down cycles, Enter/Space opens or converts, Esc/Backspace folds a group first, then closes. Right-click edits. The window reserves sub-ring room.
- **Faces.** Tab flips by default (remappable, empty disables); wheel flip is on by default with notch quieting. Flip animates 200 ms; Reduce Motion swaps instantly. During a drag the panel can take key-window status without activating the app, so Tab works and Finder's Show Desktop/Exposé are not interrupted; key status returns after drop/close.
- **Progress ring.** After drop, slices collapse (about 280 ms) to a ring of radius 36 with a 6 px arc and percent; optional 60-tick style. Shows at least 600 ms; success check holds 900 ms then fades 250 ms; failure/cancel shows a badge and hands to a toast. Ring has a Cancel ×; clicking a finished ring opens the output folder. Ring stays at cursor for 5 s by default (5/10/15 s or Always), then hands over to the toast. A download badge shows speed/bytes or batch position.
- **Fields and profile editing.** "Donut toolbar" settings edits profiles by drag and drop, front/back lists, groups, icons, labels, slice layout and a live preview window. "Fields" hides/shows specialist fields. Every built-in preset has an editor with grouped options and an icon picker. The preset gallery installs community presets from `filee.sh/presets`, exports your own, and validates presets with `presets check`.
- **Preset options.** `Preset` carries target plus option groups for Image, PDF, Document, Media, Archive, Trace, CAD, G-code, Translate, Upscale, Clean, Metadata and Output. The editor exposes: quality and size range; resize/DPI/resampling/rotation/flip/colour profile/metadata; clean scan; transparent trim; background removal; TIFF/WebP/ICO/animation/RAW/FITS options; PDF page selection, N-up, long image, trim margins, split/tall image, compression, metadata, flatten, watermark, page numbers, password, PDF/A, OCR language, editable slides; merged-cell modes; translation language/server; media codecs, bitrates, hardware encoding, channels, sample rate, max height, target size, crop, upright, frame extraction, captions, Live/Motion Photo, ringtone, exact cut/split, slideshow/crossfade, joins, metadata; archive ISO filesystem/label and ZIP result; output pattern and rename rules. CLI exposes only a subset, which is why rich preset options must travel as structured preset JSON to the helper, not as CLI flags.

### 2.5 Output, naming, collisions, safety and errors

- **Locations.** Default (resolved through General default), Same folder, Subfolder (`converted` by default, supports `{name}`), Custom folder, plus "Ask every time" (save panel once per batch; app only).
- **Naming.** Tokens `{name}`, `{ext}`, `{preset}`, `{date}` (`yyyyMMdd`), `{time}` (`HHmmss`), `{index}`. Rename steps: replace/remove text (case-insensitive), prefix, suffix, spaces→underscores, remove copy number `(2)`, remove brackets, remove leading number, remove symbols, lowercase, uppercase, regex (250 ms timeout). Live preview. Names are sanitised and capped at 255 UTF-8 bytes.
- **Collisions.** Rename default (` (2)`, ` (3)`…), Overwrite, Skip. **The source file is never overwritten**, even with Overwrite. Names are reserved across a batch. "Replace original" is a separate explicit option for same-format results and moves the original to Trash only if Trash succeeds; otherwise both stay with a notice. "Move original to Trash after convert" is separate and never applies to watch, browser, CLI, merge or ZIP jobs. "Only if smaller" keeps/copies the original when compression did not help. "Keep dates" copies creation/modification dates; not for merged outputs. "Keep folders from" preserves relative folder trees.
- **Batch joins.** Merge PDF (bookmarks, blank page, normalise paper, links/forms), merge images, merge videos/audio, slideshow/frames-to-video, compress into one archive, one ZIP. Merge order window with card sorting, drag/Alt+arrows, per-type options. ZIP result for multi-file outputs (e.g. shapefiles). Folder targets for ZIP/7Z/TAR/ISO. Password prompt for encrypted archives, retried per archive, then forgotten.
- **Metadata.** Image: keep metadata and colour profile by default; strip options; grayscale. PDF: remove metadata, flatten, PDF/A, watermark, page numbers, password; flattening/editing can invalidate certificate signatures. Media: remove metadata; editing EXIF/metadata is through ExifTool (read/edit/remove location/remove all). Video track location cannot be removed; PDF edits can leave earlier values recoverable. Notices appear for adjusted results.
- **Failures and reporting.** Per-file status: Done / `n of m failed` / Conversion failed / Cancelled / Skipped (exists). Job card/toast: progress, Cancel, Retry failed files with the snapshot of the preset used, Show/Open folder, Copy details, notices, Request this format for unknown inputs, missing-font link. Around 195 English `error.*` keys cover unsupported/empty sources, envelopes, unsupported routes, limits, geospatial CRS, CAD/G-code/MIDI/DNA/SCEL/Canvas/draw.io/XMind/XPS/OFD/FCPXML, DVD, translation/AI server rules, upscale engine/GPU/model errors and Trash failures. Error details include engine stderr or size specifics. Sources are never hard-deleted.

### 2.6 Complete user-visible feature inventory

The tables below are the parity source for sections 6 and 9. "Keep" means Aster gets the behaviour; "adapt" means the behaviour exists in a macOS/Aster form; "omit" is explained in section 10.

#### A. Surfaces and workflows

| Feature | Actual Filee behaviour | Evidence | Decision for Aster |
| --- | --- | --- | --- |
| Donut at cursor | Modifier + drag opens a two-faced ring of valid presets; hover/drop; disabled slices with reasons; keyboard and wheel | `RadialController.cs`, `Controls/DonutMenu*`, `docs/ARCHITECTURE.md:150-216` | Keep; native Swift panel + gesture |
| Context menu | Windows Explorer "Convert with Filee" / "Clean with Filee"; macOS Finder Service "Convert with Filee"; Linux file-manager actions | `SystemIntegrationService.cs`, `Platform.MacOS/MacOSPlatformServices.cs:108-140` | Adapt: Aster pane context menu "Convert to…" plus optional macOS Finder Service |
| Home drop zone | Drop files, or collect into a staging list; opens donut for chosen files | `HomePage.axaml`, `HomePageViewModel.cs:322-390` | Adapt: Conversions window drop area; selection replaces staging list |
| Recent conversions | Thumbnail cards, search, Open, Open folder, Open with, Undo, Retry failed, remove, clear | `HomePage.axaml:39-281`, `HistoryEntry.cs` | Keep as Conversions window history; no separate Home |
| Staging list | Reorderable "Files to convert" list on Home; Alt+↑/↓, Delete, Choose action | `README.md:159-161`, `AppSettings.CollectDroppedFiles` | Omit as redundant in a file manager; batch selection and Conversions queue cover it |
| Browser drag-in | Drag picture/link/download out of Chrome/Edge/Firefox/Safari with trigger key; download without browser cookies; save to Downloads or chosen folder; save-only-converted; local-network gate | `README.md:136-138`, `docs/ARCHITECTURE.md:86-149`, `AppSettings.cs:564-578` | Adapt: drop links/file promises onto Conversions window; native downloader; never background/global |
| Filee Connect | LAN phone bridge: QR/PIN pairing, quick notes, clipboard sync, shared folder upload/browse/preview/ZIP, live WebSocket sync, quotas | `docs/FILEE-CONNECT.md:1-119`, `Services/Connect/*` | Adapt as "Phone Bridge", native server, explicit Start only |
| Tray / menu bar | Open, Pause/Resume triggers, update item, Quit; close-to-tray/ask; macOS hide Dock and template/coloured bar icon | `TrayService.cs`, `AppSettings.cs:238-298` | Omit; Aster is a normal windowed app |
| Start with system | Login item/LaunchAgent (default true) | `AppSettings.StartWithSystem` | Omit; not conversion-specific |
| Global triggers | SharpHook gestures anywhere/in file managers; hold, chord, click, clipboard, opens Clean, excluded apps, Paused | `TriggerGesture.cs`, `TriggerService.cs` | Omit OS-wide hook; in-app gesture, menu shortcut and Finder Service remain |
| First-run | No product tour; engine selection window after first launch, packages unticked; update notice toggle | `App.axaml.cs:535-579`, `EngineSetupViewModel.cs` | Adapt: conversion setup sheet explaining built-in vs optional engines, explicit choices only |
| What's new | 5-slide post-update carousel once per version; About reopens it; fresh installs skip | `docs/ARCHITECTURE.md:669-723`, `Assets/WhatsNew/latest/slides.json` | Adapt: native conversion What's New carousel once per version |
| Update check / self-update | Check GitHub at start and every 6 h (`CheckForUpdates` default on); levels; download/checksum/install; skip/later; macOS tar + `install.sh --upgrade` | `UpdateService.cs`, `AppSettings.CheckForUpdates`, `docs/ARCHITECTURE.md:958-1009` | Omit. Aster v0.4.0 has no in-app update checker; releases are manual GitHub DMG downloads and the bundled helper updates only when the user replaces the app |
| Network proxy | Custom HTTP/SOCKS proxy for Filee's own downloads (engines, updates, OCR languages, browser-dragged links); empty = system proxy/`HTTPS_PROXY`; local addresses bypass it | `AppSettings.Proxy`, `Web/ProxySetting.cs`, `GeneralPage.axaml:167-177` | Omit custom proxy field. Aster downloads use URLSession / the macOS system proxy; no proxy credentials stored. Section 10.2 lists this omission |
| Marked video frames | In Cut a clip, mark video frames with time, note and caption strip; export all marked frames as one PDF (default) or a folder of PNGs next to the video, remembered as a choice | `AppSettings.FrameExportAsPdf`, `Presets/FrameExport.cs`, `ClipWindow.axaml:590-713`, `MarkedFrameItem.cs` | Adapt in native Clip editor; option PDF or PNG folder, default PDF |
| Portable mode | `filee.portable` marker, adjacent `data/`, one-time import, cleanup of old integration | `docs/PORTABLE.md`, `PortableMode.cs` | Omit; macOS app bundle always uses Application Support |
| Admin policy | Windows registry `DisableAiFeatures`: blocks Whisper/Upscayl/Translate, hides Engines page; Windows only | `FOR-IT-ADMINS.md`, `Platform/AiPolicy.cs` | Adapt: macOS managed preferences for master/AI/engine installs |
| Settings export/import | Bundles presets/profiles and/or selected app settings; excludes machine-specific and sensitive values | `BundleSettings.cs`, `en.json:general.parts_*` | Keep as conversion settings export/import |
| Feedback prompts | One feedback card after 3 successful conversions; format request on unknown inputs | `ConversionService.cs:20-22,309-340` | Omit feedback card; keep "Request this format" |
| Themes and language | Soft/Material You, light/dark/system, accent, corner radius, donut opacity/captions/ring, UI scale, 24 languages with RTL | `ThemePage.axaml`, `AppLanguages.cs`, `docs/ARCHITECTURE.md:634-668` | Adapt: donut/conversion appearance and localized conversion UI; Aster shell design stays |

#### B. Conversion families and presets

| Area | Built-in capabilities | Evidence | Aster path |
| --- | --- | --- | --- |
| Images | Core conversions; quality presets; JPG 70%; AVIF/HEIC/JXL; half/double; grayscale; trim transparent; remove background; rotate/flip; compress with target size; merge images; resize/DPI; RAW develop; Crop; Edit pictures; Annotate; Hide; Background; Clean; Metadata; Upscale; Trace; image sequences; Live/Motion Photos; copy-to-folder | `BuiltInData.cs:51-880`, `PresetEditorView.axaml` | Helper engines + native editors |
| PDF | PDF→DOCX/XLSX/HWPX/TXT/MD/HTML/images/TIFF/CBZ/PPTX/SVG/EPS/PS/PDF-A/greyscale; merge/split; long image; N-up; compress; OCR; clean scan; flatten; page editor; crop; sign; watermark/page numbers/password; page ranges; trim margins; split tall image | `BuiltInData.cs`, `PdfSlidesConverter`, `PdfTablesConverter`, `docs/ARCHITECTURE.md:217-505` | Helper + native PDF editor/sign UI |
| Documents and text | DOCX/DOCM/DOTX/EML/MSG/PST/XPS/OFD/WBK/BAK/Pages etc. → PDF, DOCX, HWPX, EPUB, TXT, HTML, ODT, RTF, Markdown, images; tables → spreadsheets; MSG→EML; PST→EML folder/ZIP; MHTML; HWP↔HWPX and HWP→PDF/DOCX/etc.; markup formats; document translation | `BuiltInData.cs`, `EngineRegistry.cs`, `docs/ENGINES.md` | Helper + optional LibreOffice/Pandoc |
| Spreadsheets | XLSX/XLSM/XLS/XLSB/XLT/ODS/CSV/TSV/OMV ↔ PDF/XLSX/ODS/CSV/TSV/JSON/HWPX/HTML; table extraction from PDF/Word/HTML; Print Studio | `SpreadsheetConverter`, `SpreadsheetPrintStudioWindow` | Helper + native Print Studio UI |
| Presentations | PPTX/PPTM/POTX/PPT/ODP/OTP/PPS/Keynote → PDF/PNG/JPG/DOCX/HWPX/Markdown; ODP | `SlidesMarkdownConverter`, `LibreOfficeConverter` | Helper + optional LibreOffice |
| E-books | EPUB/KEPUB/MOBI/AZW3/FB2/CBZ/CBR/CB7/CHM/LIT etc. → PDF/EPUB/KEPUB/DOCX/TXT/HTML/HWPX/MOBI/AZW3; comic extraction; translation | `EbookConverter`, `CalibreConverter` | Helper + optional calibre |
| Video | Containers/codecs (MP4 H.264/HEVC/AV1, MOV H.264/HEVC/HAP, MKV, AVI, WebM, GIF/APNG/WebP, MP3/M4A); 720p; split; extract audio; keep subtitles; HLS; DVD; Live/Motion Photo; quality/height/size/codecs/hardware/bitrate/audio options; frames-to-video; slideshow; merge; ringtone; exact/fast cut; clip/crop; metadata | `FfmpegConverter`, `BuiltInData.cs`, `MediaEncoding.cs` | Helper + explicit FFmpeg/ffmpeg-full; native trim UI |
| Audio | MP3/M4A AAC/ALAC, WAV, FLAC, OGG, OPUS, AAC, WMA, AIFF, AMR, APE, WavPack, TTA, DSD, DTS, AC-3/E-AC-3, modules; M4R ringtone; sound from video; merge/compress; remove metadata; MIDI→MusicXML | `FfmpegConverter`, `MidiConverter` | Helper + explicit FFmpeg |
| Subtitles | SRT/ASS/SSA/WebVTT/SAMI/LRC/KRC/TTML/MicroDVD/SCC conversions; extract text tracks; picture subtitles (SUP, DVD) via OCR | `SubtitleConverter`, `Ocr` | Helper + Vision/Tesseract |
| Archives | ZIP/7Z/RAR read/TAR variants/GZ/ZST/ISO/CAB/DMG/ALZ/EGG/GMA/VPK/BSP/JAR/NUPKG/APKS/XAPK/APKM/AAB/ZXP/MSIX/APPX/MSI/BIN+CUE read; extract, ZIP/7Z/TAR/TAR.GZ/GMA; folders→ZIP/ISO/GMA; BIN/CUE→ISO; combine into one archive | `ArchiveConverter`, `FolderIsoConverter`, bundled `7zz` | Helper; 7zz bundled |
| CAD / G-code | DWG↔DXF, DWG/DXF→PDF/SVG/images, AutoCAD version and colour options; Gerber→PDF/image; G-code→PDF/SVG/PNG | `CadConverter`, `GcodeConverter` | Helper |
| 3D | GLB/glTF/STL/OBJ/3MF/PLY↔ each other; preview PNG/JPG/WebP; FBX/3DS read; MDL→QC+SMD; image→3D relief | `ModelConverter`, `ImageTo3DConverter` | Helper |
| Fonts | TTF/OTF/WOFF/WOFF2/EOT each other; FON read | `FontConverter` | Helper |
| Data | JSON/JSONL/YAML/TOML/XML/CSV/TSV/HAR/plist/vCard/iCalendar/MDB; Sogou SCEL→TXT/Rime; palettes; NEXUS/FASTA/PHYLIP; SnapGene DNA; FCPXML→FCP7; MIDI→MusicXML | `DataConverter`, `PaletteConverter`, `FcpXmlConverter`, `MidiConverter` | Helper |
| Geospatial | Shapefile/GeoJSON/KML/KMZ/GPX/RTZ/CSV with coordinates; FIT/OSM/GPKG read; CRS reprojection; warnings; GeoTIFF/HGT raster maps and band operations; zip geo results option | `GeoConverter`, `docs/ENGINES.md` | Helper |
| Special inputs | P7M envelopes, WBK/BAK, EXE/DLL icons, DICOM, FITS, HGT, CALS, LIVP, Insta360 INSP, XCF/KRA/PDN, textures, ANI/MNG, embroidery, Obsidian Canvas, draw.io, XMind, MOL, HLS, MIDI, FCPXML | `FormatRegistry.cs`, `EngineRegistry.cs` | Helper; Windows-only exceptions in section 3 |

#### C. Editors, AI, CLI and engines

| Feature | Actual Filee behaviour | Evidence | Aster path |
| --- | --- | --- | --- |
| Crop | One-by-one overlay: free/original/1:1/5:4/4:3/3:2/16:9/custom, portrait/landscape, queue strip, skip/reset, arrow nudge, perspective correction for pictures, summary | `docs/ARCHITECTURE.md:446-505`, `CropOverlayWindow` | Native canvas + helper export |
| Edit pictures | Width/height in px/cm/mm/in, unit, DPI, keep aspect, fit/limit, rotation; remembers choices | `ImageEditWindow` | Native editor + helper export |
| Hide | Pixelate/blur/black box, strength 1–10, drag boxes, move/resize/delete/clear/undo; images and marked video frames | `HideWindow`, `docs/ARCHITECTURE.md:217-232` | Native canvas + helper export |
| Annotate | Pen, arrow, box, highlight, text, numbered stamp; thickness/colour; undo/redo; save; save & next; image/video frames | `AnnotateWindow`, `docs/ARCHITECTURE.md:217-232` | Native canvas + helper export |
| Add background | Gradient/solid/own picture, padding, corners, shadow, canvas auto/square/16:9/4:5, same look or per picture | `BackgroundWindow`, `docs/ARCHITECTURE.md:274-305` | Native editor + helper export |
| Clean | Auto OCR or manual boxes for email, phone, IP, username path, API keys/tokens, high-entropy secrets, Luhn card numbers; toggle findings; redact; remove EXIF/GPS/author; shrink to size or chat limits; PDFs metadata only; blur warning | `CleanWindow`, `docs/ARCHITECTURE.md:233-273` | Native UI; helper apply; Vision/Tesseract |
| Metadata | ExifTool fields for pictures/PDF/video/audio, search, edit/remove, undo, Remove location, Remove everything, Save / Save copy / Save & next; read-only files explained; PDF append caveat; video track location caveat | `MetadataWindow`, `docs/ARCHITECTURE.md:306-375` | Native table UI + helper; ExifTool optional |
| RAW Develop | White balance, exposure, contrast, highlights/shadows/whites/blacks, saturation, sharpening, noise reduction, demosaic; before/split/after; reset; same for all; save to preset; "adjust each picture" | `RawDevelopWindow` | Native sliders + helper preview/export |
| Upscale | NCNN model picker, custom `.param/.bin` import with validation/checksum, scale 2×/3×/4×, tile size, output format, on-demand model download, preview | `UpscaleWindow`, `upscale-models.json` | Native UI; engine + models explicit; AI toggle |
| Translate | Local Ollama or local OpenAI-compatible server; target language, optional model, chunks; documents/books and captions; cloud models blocked; loopback only | `Translation`, `docs/ENGINES.md` | Helper + native local-server settings/test; AI toggle |
| Captions | Whisper speech-to-text, spoken language, translate captions, keep original captions; requires Whisper + model and FFmpeg | `WhisperConverter` | Helper + explicit own copy/model; AI toggle |
| PDF Sign | Per-PDF window; draw/type/photo signature, ink colour, placement, move/resize/nudge/delete; refuses encrypted PDFs; warns certificate signatures become invalid; never replaces/trashes original; `_signed` | `PdfSignWindow`, `BuiltInData.PdfSignId` | Native signing canvas + helper composite |
| PDF page editor and finishing | Reorder/rotate/delete/insert/replace/extract, multi-select, drag; crop overlay; N-up / pages-per-sheet; watermark, page numbers, password, split; flatten | `PdfPageEditorWindow`, `docs/ARCHITECTURE.md:446-505,592-612` | Native thumbnails/sheet UI + helper |
| Spreadsheet Print Studio | Per-sheet/region print setup: area, paper, orientation, scale, pages wide/tall, margins, order, hidden rows/columns, manual breaks, preview matching export, one PDF or one per sheet, add regions | `SpreadsheetPrintStudioWindow`, `docs/ARCHITECTURE.md:592-612` | Native setup UI + helper render |
| Clip / Crop video | Clip start/end with preview, exact vs fast cut; crop frame/position; split by length/parts; mark frames with time/note and export as one PDF or a PNG folder | `ClipWindow`, `docs/ARCHITECTURE.md:506-572`, `FrameExport.cs` | Native AVPlayer preview + helper export |
| Merge order | Cards, sort by name/modified/created asc/desc/custom, drag or Alt+↑/↓, Delete, per-type options; applies to merge PDF/images/video/audio/archive | `MergeOrderWindow` | Native sheet + helper |
| Prompt dialogs | Archive password, page range, compression level, ISO label, ISO filesystem, DVD title/audio/subtitle, Live Photo options, ringtone part | `Ask*Window`s | Native SwiftUI sheets |
| Engine management | Optional engine cards with status, sizes, install/update/cancel/remove, Use my copy, offline install/save files/copy links, LibreOffice overrides, Whisper extra args, Check again, priority reorder; first-run engine setup | `EnginesPage.axaml`, `EngineDownloads.cs`, `docs/ENGINES.md` | Native UI; helper performs install/remove; explicit only |
| Preset gallery | Browse/install from `filee.sh/presets`, export your own; validate bundles with `presets check` | `PresetGalleryWindow`, `GalleryExportWindow` | Native UI + helper validation; service contract to confirm |
| CLI | `convert`, `watch`, `formats`, `presets`, `presets check`, `engines`, `help`, `version`; JSON events and final JSON; exit codes 0/1/2/3 | `Filee.Cli/Help.cs`, `CliOptions.cs`, `Cli.cs` | New `aster` CLI sharing helper/core; same semantics |
| Watch folders | Rules with folder, preset, on/off, output folder, include globs, filename pattern + renames, subfolders, originals keep/move; settle 5 s on macOS; ignores temp/output/symlinks; loop guard; no prompts; never replace/trash originals | `WatchFoldersPage.axaml`, `WatchRule.cs`, `FolderWatcher.cs`, `docs/ARCHITECTURE.md:725-745` | Native watcher + helper; Settings UI |
| AI policy | Windows registry disables Whisper/Upscayl/Translate, hides Engines page; installed engines stay | `AiPolicy.cs`, `docs/FOR-IT-ADMINS.md` | Native managed preferences; also per-feature toggles |

### 2.7 CLI surface

`filee` commands and options (`src/Filee.Cli/Help.cs`, `CliOptions.cs`):

- `convert <files/folders...> (--to <format> | --preset <preset>)`: `--iso-filesystem joliet|udf201`, `--iso-label`, `--password <pw|->`, `-o/--output`, `-r/--recursive`, `--sort`, `-q/--quality 1-100`, `--merged-cells smart|keep|fill`, `--pages`, `--split-every`, `--split-parts`, `--overwrite`, `--skip`, `--keep-dates`, `--zip`, `--json`, `--quiet`.
- `watch <folder>`: target/preset, output, recursive, `--move-originals`, `--settle`, `--keep-dates`, `--zip`, `--json`, `--quiet`.
- `formats [<format>] [--json]`: registry plus current/with-engines targets and needs-engines map.
- `presets [--json]`; `presets check <folder> [--json] [--quiet]`.
- `engines [--json]`; `engines install <id> [--from <path>...]`; `engines download <id> -o <folder>`; `engines remove <id>`.
- `help [<command>]`, `version`.

`convert --json` writes progress/file events to stderr and one final JSON document to stdout; errors include `error` and `errorKey`. Exit codes: 0 success (skips count as success), 1 some failed/cancelled, 2 bad arguments/missing input, 3 nothing to convert. CLI treats `Default` output as next-to-source, refuses interactive presets, and disables Replace/Trash original. There is no per-selection route-plan JSON and no persistent job cancellation.

### 2.8 Engines, installation and macOS status

Discovery order (`EngineEnvironment.cs`): user-selected own copy → Filee's downloaded/bundled copy → system copy (PATH plus `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `/opt/local/bin`; `/Applications` and `~/Applications` for LibreOffice and calibre). `weasyprint`, `rhwp` and `7zip` are never taken from system.

`engines.json` (`src/Filee.Engines/Infrastructure/engines.json`) pins URLs, versions, SHA-256, sizes and archive kinds; `EngineInstaller` downloads to a staging folder, verifies hash, atomically replaces, writes a `.filee-component` marker, supports DMG installs with `hdiutil attach` + `ditto`, and never deletes user/system copies. Offline: `engines download` then `engines install --from`, each file hash-checked. Filee's macOS pin list (`osx-arm64`):

| Component | Pinned version | Download | Runs on macOS? | Licence |
| --- | --- | ---: | --- | --- |
| rhwp | 0.8.7 | 12.3 MiB, bundled in Filee package | Yes, tested in CI | MIT |
| 7zip (`7zz`) | 25.01 | 1.8 MiB, bundled | Yes | LGPL-2.1+ with unRAR restriction |
| Pandoc | 3.14 | 41.7 MiB zip | Yes | GPL-2.0-or-later |
| calibre | 9.17.0 | 341.2 MiB DMG, minimum macOS 14 | Yes | GPL-3.0 |
| LibreOffice | 26.2.6 | 284.0 MiB DMG | Yes; no H2Orestart/JRE on macOS | MPL-2.0 |
| ExifTool | 13.68 | 7.7 MiB tar.gz; needs Perl | Yes when Perl is present | Perl Artistic / GPL |
| Upscayl NCNN | 20251207 | 8.9 MiB zip | Package exists; needs Vulkan-capable GPU (MoltenVK); not verified by Filee tests | AGPL-3.0; models under their own licences |
| FFmpeg | 9.1 on Windows/Linux only | **No macOS download** | User copy only; HAP needs `ffmpeg-full` | Build-dependent; typically GPL-3.0+ |
| Ghostscript | Windows bundled/Linux only | **No macOS download** | User copy only via Homebrew | AGPL-3.0 for Artifex/conda builds |
| Tesseract | 5.x on Windows/Linux only | **No macOS download** | User copy only; Apple Vision covers supported OCR languages | Apache-2.0 |
| whisper.cpp | Windows only | **No macOS download** | User copy + `ggml-*.bin` model; Filee docs call macOS untested | MIT |
| WeasyPrint | Windows only | **No macOS package** | Not offered | BSD-3-Clause and dependency licences |

Bundled/in-process on macOS arm64: Magick.NET 15 (Q8) with Filee's custom macOS ImageMagick dylib, PDFsharp 6.2, PDFium via PDFtoImage, SkiaSharp/Svg.Skia, PdfPig, ACadSharp, SharpGLTF, SharpCompress, LCA/ISO/UDF libraries, MimeKitLite/MsgReader, YamlDotNet/Tomlyn, Unhwp native library, and all Filee-authored C# engines. Filee's own CI (`portable.yml`) publishes self-contained `osx-arm64`, runs five test projects and a macOS smoke test (`TXT → HWPX → HWP → PDF` through rhwp plus `7zz`).

### 2.9 Licence and notices

Filee is MIT: "Copyright (c) 2026 Myeonggu Kim (KnifeLemon) and Filee contributors" (`LICENSE`). Reuse or a derivative helper must reproduce that notice. Bundling Filee's dependencies also requires reproducing the relevant parts of `THIRD-PARTY-NOTICES.md` and the bundled dylib/executable licences (Magick.NET/ImageMagick and delegates, PDFium, SkiaSharp, PDFsharp 6.2, 7-Zip, Unhwp, rhwp and the rest). PDFsharp is pinned to 6.2 because 6.5 is AGPL-3.0-only; do not bump it casually. Optional engines have their own licences, listed above. Filee's MIT licence gives no trademark rights; do not call the integrated feature "Filee" or use its icon as Aster's identity. Aster currently has **no LICENSE file**; that must be resolved before distributing a bundle containing third-party code.

### 2.10 README and docs versus code

| Claim or gap | What the code does |
| --- | --- |
| "270 formats" / brief's "300+" | Registry has 344 format IDs + `folder` (345 records); 200 writable records; many targets depend on optional engines |
| Engines "downloaded only when needed" | Nothing auto-downloads when a conversion needs an engine. Slices are disabled with the package name; installs happen only from explicit UI, first-run choice or CLI |
| `ADDING-A-CONVERTER.md:67-68` says Filee never uses PATH/system programs | False for optional engines: `EngineEnvironment` finds/spawns system and own copies, including Homebrew paths and `/Applications` bundles |
| `ARCHITECTURE.md:777` says macOS "will get its own project" | `Filee.Platform.MacOS` already exists and is wired into the CLI and app |
| README says Finder right-click / Clean context | macOS gets an `NSServices` Finder Service ("Convert with Filee"), not an injected context-menu item; "Clean with Filee" context entry is Windows-only |
| Admin policy described alongside macOS | `AiPolicy` reads the Windows registry only; no macOS/Linux policy implementation |
| First-run onboarding | No product tour; only engine selection and post-update What's New slides |
| Filee Connect | Not mentioned in the main README feature list; fully documented and implemented in the app |
| "Clean" on PDF | Only removes metadata; text redaction applies to pictures |
| macOS packaging | Filee's release is ad-hoc signed, not notarised; README/architecture wording about signing should not be read as trusted distribution |

---

## 3. Feasibility audit for macOS 15+ and Aster

### 3.1 Can Filee itself run on macOS arm64?

Yes. Evidence:

- `net10.0` projects; `osx-arm64` self-contained publish in `build/build-portable.ps1:103-108`; CI runner `macos-15` for arm64; release `v2.7.0` `Filee-2.7.0-osx-arm64.tar.gz` is 133.1 MiB (142.1 MiB DMG) and contains `Filee.app` plus `filee-cli`.
- `Filee.Platform.MacOS` is real, not a placeholder: Finder selection via `osascript -l JavaScript` (Automation permission), Trash via `NSFileManager trashItemAtURL:`, Services provider through the Objective-C runtime, `pbs` service registration, LaunchAgent startup, key-window handling without app activation, clipboard, reveal.
- Bundled macOS engines are smoke-tested in CI. Optional engines are not all tested there, and FFmpeg/Ghostscript/Tesseract/Whisper have no macOS download.

What it does **not** give Aster for free: Filee's macOS app is not notarised, is unsandboxed, depends on Avalonia and SharpHook, requests Accessibility/Input Monitoring/Automation, owns its own settings and lifecycle, and is not designed to be embedded. `Filee.App` is not reused.

### 3.2 Reuse options compared

| Option | What it gets | What it costs | Verdict |
| --- | --- | --- | --- |
| Embed Filee.app or link Filee.App assemblies | All Filee UI immediately | Two apps in one, Avalonia + AppKit, duplicate windows/menus/settings/tray/updater, global input hook and TCC prompts, rebranding, no native Aster UI, dead on Mac App Store | **Reject** |
| Spawn stock `filee-cli` per action | Self-contained helper, JSON output, presets, format list, engines | No plan/availability JSON for a selection, no persistent worker or per-job cancel, no interactive tool commands, cold .NET startup per drag/drop, one job per process, schema scraping | **Spike only**; not the product boundary |
| Thin helper built from pinned Filee Core/Engines/MacOS with JSON-lines RPC | All 50 converters, route planner, preset options, output allocator, Trash/replace safety, engine installer, Apple Vision OCR, bundled rhwp/7zz | Maintenance of a small upstream patch, ~200 MB app growth (budget; measure), .NET + notarisation work, must sign every Mach-O | **Recommended** |
| Native Swift converter with ImageIO/PDFKit/AVFoundation + external binaries | Small app, no .NET | Covers a fraction of the 344 formats and route chains; loses PDF→DOCX/PPTX/XLSX, HWP, CAD, 3D, geo, data, fonts, e-books, archives; a second preset/collision/security engine must be written | **Reject for parity**; optional fast path later only |
| Port Filee converters to Swift | No sidecar | 50 converters, tens of thousands of lines of C# and format edge cases; years of work, permanent parity gap | **Reject** |

**Decision:** the helper is an internal, version-locked executable, not a second app. Swift remains the only UI. A pinned compatibility contract (`protocolVersion`, Filee commit, schema version, catalogue hash) is checked in `hello`; mismatches disable conversion with an explicit "reinstall Aster" message instead of running with mismatched presets.

The helper is a small fork/extension of `Filee.Cli`, or a sibling project `AsterConvert`, referencing `Filee.Core`, `Filee.Engines` and `Filee.Platform.MacOS` (not `Filee.App`), embedding the same `en.json` for error/preset keys. Keep the patch small and upstreamable. Build steps: pin Filee commit, apply `helpers/aster-convert.patch`, publish `-r osx-arm64 --self-contained true -p:PublishReadyToRun=false`, copy licences, sign inside-out, notarise with Aster. Exact helper-only size is unmeasured; budget 200 MB and measure in Slice 2. Filee's whole `osx-arm64` tarball is 133.1 MiB compressed.

### 3.3 Format-family feasibility and recommendation

"Sidecar" means the bundled helper uses Filee's built-in engine for that family, so it works offline without any optional install. A native macOS framework is recommended only for previews/thumbnails/canvas rendering, not as a second conversion engine.

| Family / subsystem | Filee engine(s) on macOS | What macOS offers natively | External tool needed for full parity | Recommendation |
| --- | --- | --- | --- | --- |
| Raster and long-tail images | Magick.NET + custom ImageMagick dylib; SkiaSharp; own readers/writers; LibRaw paths; Apple frameworks unused | ImageIO/CoreGraphics/NSImage/sips handle common stills (PNG, JPEG, HEIC, TIFF, GIF, BMP, ICO, ICNS); write support varies by OS and is narrow | None for most; optional engine already bundled | **Sidecar** for conversion; ImageIO/Quick Look for previews only. JPEG XR (`jxr`) is WIC-only → unsupported on macOS |
| PDF | PDFsharp, PDFium, PdfPig, own text/table/slide converters; Ghostscript optional for PDF/A, EPS/PS, some compression/greyscale | PDFKit/Quartz render, merge, reorder, draw; no PDF→Office/table extraction/PDF-A | Ghostscript (Homebrew/own copy) for PostScript, PDF/A, some compression | **Sidecar** + native PDFKit preview/sign canvas; Ghostscript explicit |
| Word processing, spreadsheets, presentations | Own OOXML/HWPX/DOCX/PDF converters, rhwp; LibreOffice optional for legacy/ODF/RTF/Pages and some slides | `textutil` handles a low-fidelity text subset; no native DOCX/XLSX/PPTX authoring or layout engine | LibreOffice for legacy/ODF filters; Pandoc for markup | **Sidecar**; LibreOffice explicit (MPL-2.0) |
| HWP / HWPX | Unhwp native library + bundled `rhwp` | None | LibreOffice HWP import would need H2Orestart + Java, absent on Filee's macOS package | **Sidecar** with bundled rhwp/Unhwp. Do not promise LibreOffice HWP import on macOS |
| Text, markup, data, e-mail, subtitles | Own managed parsers/writers, Pandoc optional, MimeKit/MsgReader, Markdig | Foundation/NSString/AttributedString/WebKit cover basic text; no parity | Pandoc for the full markup matrix | **Sidecar** |
| E-books | Own E-book engine; calibre optional | None | calibre (GPL-3.0) for MOBI/AZW3/Kindle/rare formats | **Sidecar**; calibre explicit |
| Video, audio, Live/Motion Photo | FFmpeg converter (with VideoToolbox hardware encode) | AVFoundation/CoreMedia/VideoToolbox/`avconvert`/`afconvert` cover common MP4/MOV/M4A H.264/HEVC/AAC paths and hardware encode, not the container/codec matrix | FFmpeg (Homebrew `ffmpeg`; `ffmpeg-full` for HAP) | **Sidecar + explicit FFmpeg**; AVFoundation for previews. Without FFmpeg these slices are disabled with the package reason |
| Subtitles, OCR | Own subtitle engine; Apple Vision bridged first; Tesseract optional | Vision (`VNRecognizeTextRequest`) is native and already used by Filee | Tesseract for extra languages | **Sidecar**; Vision built in, Tesseract explicit. Native Vision for previews/Clean boxes optional |
| Archives, disc images, packages | SharpCompress/own readers, bundled 7zz, own ISO/UDF writers | `ditto`, `bsdtar`, `tar`, `hdiutil` handle common ZIP/TAR/DMG/ISO basics, not the full read list or GMA/VPK/BSP | None for parity (7zz bundled) | **Sidecar**; never execute downloaded installers |
| Vector, CAD, G-code, Gerber | Svg.Skia/SkiaSharp, ACadSharp, own parsers; Ghostscript optional for EPS/PS | PDFKit/Quick Look previews only; CoreGraphics has no DWG/DXF/PCB/G-code converters | Ghostscript for EPS/PS/AI/PDF→EPS | **Sidecar**; Ghostscript explicit |
| 3D models | SharpGLTF + own parsers/renderers | ModelIO/SceneKit/RealityKit preview OBJ/STL/PLY/USDZ; no glTF/GLB/FBX/3DS/3MF conversion parity | None for parity | **Sidecar**; Quick Look/SceneKit optional previews |
| Fonts | Own Font engine (TTF/OTF/WOFF/WOFF2/EOT) | CoreText reads fonts, no converter | None | **Sidecar** |
| Geospatial | Own Geo engine (Shapefile, GeoJSON, KML/KMZ, GPX, FIT/OSM/GPKG, RTZ, CSV) | None built in | Not needed (GDAL unnecessary) | **Sidecar** |
| AI translation | Built-in translator calling local Ollama/OpenAI-compatible server | URLSession can call loopback | Local model server installed by user | **Helper** (or native client later); local-only, explicit AI toggle |
| AI upscaling | Upscayl NCNN (Vulkan/MoltenVK), pinned macOS zip | Core ML alternative would be a rewrite | upscayl-bin + models; AGPL-3.0, GPU not verified | **Explicit optional, experimental**; do not bundle |
| Speech captions | whisper.cpp + ggml model | No native Whisper; Speech framework is not a file transcriber of comparable scope | whisper-cli + model + FFmpeg; upstream macOS untested | **Detect own copy only**; honest missing state |
| Engine management | `EngineDownloads`, `EngineInstaller`, `EngineEnvironment` | `URLSession`, `Security`, `codesign`, `hdiutil`, `ditto`, `NSFileManager` for UI and verification | Upstream URLs | **Reuse helper installer logic; native Swift UI**, explicit actions only |
| Donut, gestures, menus, progress, settings, editors, history | Avalonia/AppKit-incompatible UI | AppKit/SwiftUI, `NSPanel`, accessibility APIs, `NSScreen.visibleFrame` | None | **Native Swift reimplementation** |
| CLI | `filee-cli` command model | Swift executable target | None | **Native `aster` front end** sharing helper and pure core |
| Watch folders, browser drops, Phone Bridge | Avalonia services / Kestrel / browser integration | DispatchSource/FSEvents, URLSession, Network.framework, CoreImage QR | None | **Native Swift reimplementation** |
| Updates, installer, portable, tray, global hook, Windows policy | Windows-first or Filee-shell-specific | macOS app lifecycle, MDM preferences | None | **Omit or replace**; section 10 |

### 3.4 Why a helper RPC instead of scraping `filee-cli`

The helper must answer four questions the stock CLI cannot answer well:

1. **"What can these selected files become, and why is a slice disabled?"** The donut needs availability and missing-engine/reason data before drop. `filee formats <one format>` helps one source format only, not a mixed batch or a custom preset. A build-time catalogue snapshot (generated by the helper from `FormatRegistry`, `BuiltInData` and `ConverterCatalog`) solves the instant case; RPC `plan` confirms exact routes for custom presets/mixed inputs.
2. **"Run this preset with these options and stream progress, notices and per-item failures."** Rich options are preset JSON, not CLI flags. `convert.start` takes a full preset payload plus output overrides and returns typed events. It is not limited to the CLI flag subset.
3. **"Cancel this job, not the process."** `convert.cancel {jobId}` reaches Filee's cancellation token and process-tree kill. SIGINT is not enough for a queue with multiple jobs.
4. **"Open a tool session."** Interactive editors need preview/render/export round trips (`tool.begin`, `tool.render`, `tool.export`, `tool.close`) and preset validation (`presets.validate`). None exist in `filee-cli`.

RPC also avoids cold start: one warmed planning helper and a small pool of conversion workers stay ready, while stdout carries framed JSON only and stderr goes to a rolling log file.

### 3.5 macOS platform changes from Filee's Windows-first behaviour

| Area | Filee / Windows-first behaviour | Aster on macOS 15+ |
| --- | --- | --- |
| Trigger modifier | Ctrl + drag on Windows/Linux; Alt (Option) in code defaults on macOS | Default **Option**; the user can pick Option, Command or Shift in Settings. Control is not offered because macOS treats Control-click as a secondary (context) click. Option-at-drag-start in Aster file views opens the donut; Option after a normal drag began still means copy. |
| Late modifier | Global hook detects a modifier pressed after dragging starts | Not supported inside Aster; modifier must be down at mouse-down. No Accessibility/Input Monitoring prompt. |
| Source of drag | Global hook + transparent window accepts an OS drag from Explorer/Finder; files arrive on first DragEnter | Source-side gesture in Aster's views before `beginDraggingSession`; Aster already knows the selected files. External Finder drags use Finder Service/chooser, not the in-app gesture. |
| Paths | `%APPDATA%\Filee`, `%TEMP%\Filee`, `C:\` paths, case-insensitive assumptions | `~/Library/Application Support/Aster/Conversion/filee` (`FILEE_DATA_DIR`), `~/Library/Caches/Aster/Conversion` for work folders, POSIX paths, Unicode NFD/NFC normalisation, APFS case-insensitivity handled by file system APIs, never touch a real Filee profile |
| Context menu | Explorer shell verbs (classic and Windows 11), Send To | Aster pane context menu "Convert to…" + optional `NSServices` Finder Service "Convert with Aster". No Finder injection. |
| App model | Tray/Dock optional, start with system, close-to-tray, portable marker | Normal windowed app; no tray-only mode; no portable mode; helper data under Application Support |
| Sandbox | Filee not sandboxed; App Sandbox not used | Aster stays **not sandboxed** (Developer ID + hardened runtime). App Sandbox / Mac App Store is incompatible with the helper architecture; open question in section 10 |
| TCC | Accessibility + Input Monitoring for global hook; Automation for Finder selection | No Accessibility/Input Monitoring needed. Aster's existing Desktop/Documents/Downloads/removable/network-volume usage strings cover direct access. Child helper and `.app` engines may be attributed differently by TCC → verify per engine, copy source into work folder when a child is denied, never ask for Full Disk Access |
| Gatekeeper and signing | Filee macOS builds are ad-hoc signed, not notarised; `install.sh` strips quarantine | Build helper and Aster with Developer ID; sign every nested Mach-O inside-out (helper main executable with `com.apple.security.cs.allow-jit`, libraries without); notarise and staple app and DMG; never use `xattr -dr com.apple.quarantine` |
| App bundles | `.app` inside DMG; install.sh copies to `~/Applications` | `Aster.app/Contents/Helpers/AsterConvert/` and `Contents/Helpers/aster`; nested code is part of Aster's signature/notarisation. Downloaded engines live in Application Support, outside the bundle, so they are separate processes and must be verified before launch |
| Payload sizes | Windows installer bundles engines; macOS tar 133.1 MiB | Budget +200 MB compressed for Aster+helper; measure. Never bundle optional engines inside `Aster.app` |
| File identity | Windows case-insensitive, `Zone.Identifier` Mark of the Web on browser downloads | APFS semantics; quarantine attribute for received Phone Bridge files; browser downloads from Aster are tagged/recorded in history and kept inside Aster's work folder |
| Downloading engines | Explicit install in app/CLI, SHA-256 verified, hdiutil/ditto for DMG; macOS missing tools directed to Homebrew | Same explicit model, plus code-signature verification where available, no silent download, no `brew install` execution, no stripped quarantine. Filee's missing-engine matrix becomes user-facing guidance + Check Again |
| Admin policy | Windows registry `DisableAiFeatures`; Filee's docs say it is Windows-only and macOS/Linux ignore it | MDM managed preferences in bundle domain `app.aster.files`, read-only to the app: `DisableAiFeatures` (same semantics as Filee: blocks Whisper, Upscayl and Translate, hides their presets and engine controls, leaves installed engines on disk, leaves Tesseract OCR alone) plus Aster-defined `DisableConversion` (master switch) and `DisableEngineInstall` (blocks engine install/update/remove). Managed values always win; Settings shows a "Managed by your organisation" banner |
| User-facing terminology | "Explorer", "Recycle Bin", "PC", "Filee" | "Finder", "Trash", "Mac", "Aster"; helper attribution in About/Acknowledgements |
| Language/theme | Avalonia resource dictionaries, custom themes, UI scale | Aster uses native macOS appearance and its own layout/density scale; port only conversion-UI localization and donut look options. No Material You re-skin of Aster |
| Updater | Filee self-update via GitHub + install.sh | Not ported. Aster v0.4.0 has no in-app update checker or updater; the helper version is fixed by the Aster release, and engine updates are explicit per-engine actions |

### 3.6 Packaging, signing and notarisation plan

1. **Build helper:** `scripts/build-helper.sh` verifies the .NET 10.0.100 SDK, checks out pinned Filee commit into a build cache, applies `helpers/aster-convert.patch`, publishes `AsterConvert` self-contained `osx-arm64` with `PublishReadyToRun=false`, and copies `LICENSE`, `THIRD-PARTY-NOTICES.md`, engine licence files and the generated catalogue snapshot into `dist/helper/`.
2. **Build Aster:** `swift build -c release --product Aster` and `--product aster` (Slice 8+). Copy into `dist/Aster.app/Contents/MacOS/`, `Contents/Helpers/aster`, `Contents/Helpers/AsterConvert/`, `Contents/Resources/Licenses/`.
3. **Sign inside-out:** every `.dylib`, `.so`, bundled executable (`AsterConvert`, `rhwp`, `7zz`, if not already inside helper payload), then helper main executable with hardened runtime, timestamp, and JIT entitlement; then `aster`; then `Aster` main; then `Aster.app`. Do not rely on `codesign --deep` for signing. `scripts/build-app.sh` currently signs only the app; it must be extended.
4. **Verify:** `codesign --verify --deep --strict --verbose=2 Aster.app` (verify only), check `LSMinimumSystemVersion` of all bundled Mach-Os is ≤ 15.0, check no helper Mach-O loads from user-writable paths, check bundled library validation. Filee's custom ImageMagick dylib is built with minOS 13 and pinned by SHA-256; rebuild or trust-verify it as part of helper build.
5. **Notarise:** sign DMG, `xcrun notarytool submit --wait`, staple app and DMG. CI runs `swift test`, helper contract tests with fixtures, builds DMG, verifies signature, and runs `--ui-audit`; no network or engine installs in CI tests. The v0.4.0 `build-macos-dmg.yml` job is gated to `workflow_dispatch` and `v*` tags, so add a separate pull-request macOS test workflow for `swift test`, fake-helper contract tests and catalogue checks, and keep the guarded DMG job as the release gate.
6. **Runtime locations:** helper resolves its data folder from `ASTER_CONVERSION_DATA_DIR` or defaults to `~/Library/Application Support/Aster/Conversion/filee`; work dir from `ASTER_WORK_DIR` (default `~/Library/Caches/Aster/Conversion`); `TMPDIR` per job. Logs in `Conversion/logs/` (rolling 7 days/50 MB).
7. **Running from source:** `AsterConvert` accepts `--helper-path` / dev override resolved from `ASTER_CONVERT_HELPER` for development; release builds ignore environment overrides unless signed build enables Debug. Tests use a fake helper executable, never the network.

### 3.7 Licence and distribution policy

- **Bundled helper:** include Filee's MIT notice; mark it as a modified/derived work ("AsterConvert, based on Filee, Copyright …"); include Aster's own LICENSE (must be added before release; not in scope of this document); include the exact third-party notices produced by the helper's dependency graph and bundled binaries. Show these in Aster > About Aster > Acknowledgements and ship `Contents/Resources/Licenses/`.
- **Permissive/MIT/BSD/Apache/MPL bundled components:** okay with notices. PDFsharp stays 6.2. 7-Zip is LGPL-2.1+ with unRAR restriction: RAR is read-only. Do not ship a RAR creator.
- **GPL/AGPL optional engines:** Pandoc (GPL-2.0+), calibre (GPL-3.0), Ghostscript (AGPL-3.0), upscayl-bin (AGPL-3.0), FFmpeg builds (commonly GPL-3.0+), and Homebrew tools are **not bundled**. The engine manifest marks each package with a `distribution` field:
  - `bundled` (inside helper, e.g. rhwp, 7zz, Magick),
  - `managedDownload` (Aster downloads from pinned upstream URL after explicit user action + licence display),
  - `detectOnly` (detect user/system copy, show Homebrew command and licence link, do not download or run `brew`).
  Initial public-release policy after legal review: `bundled` for Filee's bundled components; `managedDownload` for LibreOffice (MPL-2.0) and ExifTool (Artistic/GPL dual, Perl detected); `detectOnly` for Pandoc, calibre, FFmpeg, Ghostscript, Tesseract, whisper.cpp, upscayl-bin until legal signs off on distribution and source-offer obligations. The UI wording is identical either way ("Not installed — Install…" vs "Not installed — Install with Homebrew or choose a copy"). This is a policy switch in the manifest, not a code change.
- **AI policy:** managed settings can hide/block AI features and engine downloads; they do not delete engines already on disk.
- **No trademark:** product text says "Conversion engine based on Filee (MIT)" in acknowledgements, not "Filee" as the feature name. The donut icon style should be Aster's own.

---

## 4. Target architecture

### 4.1 Layers and SwiftPM targets

```
AsterApp (AppKit + SwiftUI)                 aster CLI (Foundation only)
  ConversionCenter, DonutController,          convert / watch / formats / presets /
  menus, settings, editors, history           engines / help / version
            │                                           │
            └───────────────┬───────────────────────────┘
                            ▼
AsterConversion (macOS 15+, Foundation)      AsterCore (platform-neutral, tested on Linux)
  HelperClient, HelperProcess,                 ConversionFormat, ConversionCatalogue,
  ConversionRunner, engine leases,             ConversionPreset, ConversionProfile,
  ConversionPreferences, HistoryStore,         ConversionPlan, ConversionNaming,
  ConversionEngineService, tool sessions,      ConversionSettingsStore, DonutGeometry,
  WatchFolderService, BrowserDropService,      ConversionGestureTracker, DonutLayout,
  PhoneBridgeService                           ConversionQueuePolicy
                            │
                            ▼
Aster.app/Contents/Helpers/AsterConvert/      (pinned Filee Core + Engines + Platform.MacOS)
  AsterConvert (net10.0, self-contained)  ──►  in-process engines, rhwp, 7zz, Unhwp,
  Magick dylib, managed engines under              optional engines (FFmpeg, LibreOffice, …)
  ~/Library/Application Support/Aster/Conversion/
```

- `AsterCore` stays free of AppKit, Process and macOS-only APIs. Every model that the donut, plan preview, naming planner, toggle store, gesture state machine and Linux-runnable tests need lives here. The pure `ConversionSettingsStore` and `ConversionGestureTracker` therefore live here, not in the app target, so `AsterCoreTests` covers reset/defaults/off-all logic and gesture thresholds on Linux; the observable `ConversionPreferences` wrapper lives in `AsterConversion` and gets a small main-actor test in `AsterConversionTests`. The checked-in `conversion-catalogue.json` is a SwiftPM resource of `AsterCore`.
- `AsterConversion` is a new, macOS-only library target shared by `AsterApp` and `AsterCLI`. It owns process/IPC, queue scheduling, engine leases, helper supervision and the macOS network/file-watch services. Putting this in `AsterCore` would make Linux compilation guard-heavy; putting it in `AsterApp` would duplicate it in the CLI.
- `AsterApp` keeps all AppKit/SwiftUI. `AsterCLI` is a new executable product `aster` that never links AppKit.
- The helper is version-locked to the app. Swift never imports Filee assemblies and never writes Filee's JSON files directly; it uses RPC for mutation and a generated snapshot for read-only display. This keeps Aster insulated from Filee's settings schema (currently 142) and preset migrations.

### 4.2 Core types

New pure types in `Sources/AsterCore/Conversion/`:

| Type | Responsibility and key data |
| --- | --- |
| `ConversionFormatID`, `ConversionFormat` | Stable id (`png`, `pdf`…), display name, primary `ConversionFamily`, extensions, readable/writable flags, `Set<ConversionField>`, grade, sort order, and `familiesRequired` for routes. Decoded from the catalogue snapshot. |
| `ConversionFamily` | 18 cases: `image`, `vector`, `pdf`, `document`, `hwp`, `spreadsheet`, `presentation`, `text`, `data`, `ebook`, `video`, `audio`, `subtitle`, `archive`, `cad`, `font`, `model3D`, `geo`. Drives family toggles and preset grouping. |
| `ConversionField` | 14 always-on fields plus the 12 configurable fields (`cad`, `model3D`, `geo`, `font`, `game`, `design`, `science`, `writing`, `videoPro`, `audioPro`, `legacy`, `developer`). |
| `ConversionPresetID`, `ConversionPreset` | Built-in/custom id, name/key, icon, target format, kind (`convert`, `merge`, `split`, `edit`, `editor`, `copyToFolder`, `group`), group members, summary, required families/fields/engines/tools/AI, `payload: Data` (lossless Filee preset JSON), output summary. `summary` drives menus/chooser without decoding every option. |
| `ConversionProfile`, `ConversionProfileLibrary` | Donut profile: id, name, extensions, front/back preset ids (max 12 each), fallback flag, label visibility/scale. `ProfileSelector` implements Filee's matching order (`ProfileSelector.Select`, `ToolbarProfile.cs:89-126`). |
| `ConversionAvailability` | Pure evaluation: `(preset, detected source formats, ready engine ids, enabled toggles, managed policy) -> ConversionAvailability` with `.available`, `.needsEngine([ConversionEngineID])`, `.disabled(reason)`. Used to build donut faces and menu items without a helper round trip. |
| `ConversionRequest` | `id`, source URLs, target (`.preset(id)`, `.format(id)` or `.editor(toolID)`), option overrides, output overrides, origin (`.donut`, `.contextMenu`, `.menu`, `.toolbar`, `.shortcut`, `.finderService`, `.cli`, `.watch`, `.browserDrop`, `.phoneBridge`, `.retry`), priority (`.interactive`, `.background`), requested at date. |
| `ConversionOutputRule` | Location (`.sameFolder`, `.subfolder(name)`, `.customFolder(URL)`, `.askEveryTime`), name pattern, rename steps, conflict (`.rename`, `.overwrite`, `.skip`), flags keep dates, ZIP result, only-if-smaller, subfolder-only-for-multiple, keep folders, replace original, trash original, copy/move ask. Safety invariant: never write the source path. |
| `ConversionStep`, `ConversionItemPlan`, `ConversionPlan` | Per-item detected format, target, converter route (≤ 3 hops, Filee route planner result), required/missing engines, output filename candidates, warnings/notices, state (`ready`, `skipped`, `disabled(reason)`); plan summary counts. The helper remains the authority for final names and collisions. |
| `ConversionNaming` | Pure template expansion (`{name}`, `{ext}`, `{preset}`, `{date}`, `{time}`, `{index}`), Filee rename steps, sanitisation, 255 UTF-8 byte cap, collision simulation with a reserved-name set, ` (2)` numbering. Used for editor previews and tests; helper's `OutputPathResolver`/`FinalAllocator` do the real allocation. |
| `ConversionEngineID`, `ConversionEngineDescriptor`, `ConversionEngineState` | Engine manifest entry (name, bundled/managed/detect-only, download size, version, licence, capabilities, macOS minimum, `requiresPerl`/`requiresGPU` flags) and runtime state (`.ready(source: bundled \| managed \| userCopy \| system)`, `.missing`, `.needsPerl`, `.needsGPU`, `.outdated`, `.installing(fraction)`, `.failed(message)`, `.unsupported`). |
| `ConversionSettingsKeys`, `ConversionToggle`, `ConversionSettingsStore` | Every key, default value and toggle identifier in one place; `ConversionToggle` enum drives Settings rows, feature gates and tests. `ConversionSettingsStore` wraps an injected `UserDefaults` suite with explicit default-true reads (`object(forKey:) as? Bool ?? true`; `bool(forKey:)` returns false for an absent key), `resetToDefaults()`, `turnOffAll()` (master and every child), `turnOffMasterOnly()`, export/import and managed-policy merge. It is Foundation-only and tested on Linux in `AsterCoreTests`. |
| `ConversionQueuePolicy` | Queue/concurrency/resource limits (section 4.4), engine lease table and `ConversionCost` classification. |
| `ConversionJob`, `ConversionIssue`, `ConversionHistoryEntry` | Job state (`queued`, `planning`, `running`, `finishing`, `succeeded`, `partiallySucceeded`, `failed`, `cancelled`, `interrupted`), progress, outputs, per-item issues/notices, timings, retry snapshot, origin, watch rule id; history record capped by count. |
| `ConversionWatchRule` | Folder, enabled, preset id, output folder, include globs, filename pattern, rename steps, subfolders, originals mode (`keep`/`move`), last status. |
| `DonutGeometry`, `DonutLayout`, `DonutSlice`, `DonutHit`, `DonutFace` | Pure point/rect math independent of AppKit: slice angles from 12 o'clock, hit testing, group sub-ring, face flipping, label fit, screen selection and clamped panel placement (section 5.3). Uses `Double`-based `DonutPoint`/`DonutSize`/`DonutRect`. |
| `DonutPresentation` | Built face: list of slices (preset, enabled, reason, group members, label, icon), hub text, face availability, panel size, hasGroups. |

Generated snapshot: `Sources/AsterCore/Resources/conversion-catalogue.json`, produced by a helper build command (`AsterConvert catalogue generate`) at the pinned Filee commit. It contains formats, fields, engine descriptors, built-in presets/groups, built-in profiles, and a route-requirement matrix `(source extension, preset id) -> required engine ids + families`. A CI check regenerates it and fails if it differs from the checked-in file. Installation availability is overlaid at runtime from engine states; user-made presets and custom profiles come from RPC (`presets.list`, `profiles.list`, `plan`) because they are not in the snapshot.

### 4.3 Helper protocol

Transport: newline-delimited JSON over stdin/stdout. One request or event per line, UTF-8, maximum frame 4 MiB. `stdout` carries protocol frames only; helper logs go to `stderr` (captured into `Conversion/logs/helper.log`) or a log file. Binaries and previews are exchanged as file paths inside the job work folder, never base64 in frames. 

Request/response:

```json
{"v":1,"id":"42","method":"plan","params":{"sources":["/Users/me/a.heic"],"presetId":"to-png","origin":"donut"}}
{"v":1,"id":"42","ok":true,"result":{"planId":"…","items":[…],"warnings":[…]}}
{"v":1,"event":"job.progress","params":{"jobId":"…","fraction":0.42,"itemIndex":0,"itemCount":3}}
```

Methods:

| Method | Purpose |
| --- | --- |
| `hello` | Protocol version, helper version, pinned Filee commit, schema version, catalogue hash, capability flags, data/work dirs. Mismatch disables conversion with a clear error. |
| `catalogue.get` | Optional full snapshot refresh; Swift normally uses the build-time JSON. |
| `plan` | Parameters: sources, preset id or preset payload, option overrides, output rule, engine copy settings. Returns `ConversionPlan`: routes, required/missing engines, disabled/skip reasons, output candidates, notices, cost class. No destination file is created. |
| `convert.start` | Parameters: `jobId`, sources, resolved preset payload or id, option/output overrides, work dir, safety limits, origin. Returns an acknowledgement, then emits `job.progress`, `job.itemFinished`, `job.notice`, `job.finished` (outputs, issues, history metadata). One active job per conversion worker process. |
| `convert.cancel` | Cancels one job id through Filee's cancellation token and `ProcessRunner` process-tree kill. Events confirm `job.cancelled` and cleanup. |
| `engines.status` | Returns every optional engine's state, version, path, download availability on macOS, minimum OS, missing prerequisites (Perl, GPU), update availability, and converter ids. |
| `engines.install` | Online (`packageId`) or offline (`fromPaths`). Explicit user action only. Progress events `engine.progress`; SHA-256 checked; DMG installs via `hdiutil` + `ditto` in staging. |
| `engines.remove`, `engines.cancelInstall`, `engines.setOwnCopy`, `engines.setPriority` | Remove only managed copies when no job holds the engine; cancel install; store a user-chosen copy (file/app/folder) after validation; persist engine priority. |
| `presets.list`, `presets.save`, `presets.delete`, `presets.validate`, `profiles.list`, `profiles.save` | CRUD for presets/profiles through Filee's model and migrations; validation mirrors `presets check` and returns errors/warnings/derived info. |
| `tool.begin`, `tool.render`, `tool.export`, `tool.close` | Editor session: begin with tool id/sources/options; render preview proxy (PNG/PDF page) with pending edits; export with resolved preset/options/output rule (emits job events); close cleans session temp files. |
| `settings.get`, `settings.set` | Only for helper-scoped settings that are not Aster toggles (e.g. LibreOffice route overrides, Whisper extra arguments, engine priority, own copies). |

Swift's `HelperClient` is an actor with typed request/response continuations, per-request timeouts, incremental line buffering, and cancellation. It never blocks the main thread and never reads an unbounded stdout buffer. `HelperProcess` launches the helper in its own process group so an unresponsive worker and all engine children can be terminated together. 

Worker layout:

- **Planning helper:** one prewarmed, lightweight helper used for `plan`, `presets.validate`, `hello` and catalogue refresh. It never runs a conversion. Donut opening does not need it: it uses the snapshot.
- **Conversion workers:** zero to two helper processes (`maxStandardJobs`), one heavy job alone. Each runs one job. Warm spare is started lazily after the first conversion request, not at app launch.
- **Engine helper:** one separate helper for install/remove/status so a 300 MB engine install never blocks conversion planning. Only one install runs at a time.
- **Tool helper:** interactive editor sessions use the planning helper while idle or a dedicated third helper; an export job goes through the normal conversion queue. Editor previews are capped at one in flight per session (latest request wins).

If the helper is missing, fails `hello`, or crashes three times in ten minutes, conversion enters a circuit-open state: UI shows "Conversion engine unavailable" with Repair/Reveal Logs, and no half-broken conversion is attempted. Filee's tool path is resolved from the helper bundle; in debug builds only, `ASTER_CONVERT_HELPER` may override it.

### 4.4 Jobs, queue, concurrency, memory, disk and cancellation

Aster gets a separate `ConversionCenter`, not a new `TransferJob` case. `TransferCenter` is @MainActor, has no concurrency cap, cancels the first active job globally, and its UI/quit/undo paths assume copy/move. Reuse its proven patterns instead: staging, cancellation checks, 80 ms progress throttling, conflict-free publication and undo registration.

**Single ownership rule:** the `ConversionRunner` actor in `AsterConversion` is the sole authority for live jobs, the bounded queue, engine leases, worker assignment, temp budgets and job events (including per-job cancel by id and retry). `ConversionCenter` is a `@MainActor` read-only projection for SwiftUI/AppKit: it mirrors jobs and `lastCompletion`, forwards start/cancel/retry/clear commands to the runner, and posts notifications. It does not schedule work or own queue state. `ConversionHistoryStore` (an actor in `AsterConversion`) is the only writer of persisted history; the runner records completed jobs into it and `ConversionCenter` reads snapshots for display.

**State machine**

`queued → planning → waitingForLease → running → finishing → succeeded | partiallySucceeded | failed | cancelled | interrupted`

- `queued → planning`: the planning helper resolves routes, validates toggles/engines/policy, output rule, and cost class. This is where a stale availability snapshot is corrected before any work starts.
- `waitingForLease`: all-or-nothing engine leases are held before a conversion worker is assigned. No partial lease holding, so two jobs cannot deadlock.
- `running`: worker streams events. `finishing`: helper runs PDF finishing/PDF-A, move-to-Trash/replace-original handling, publishes outputs, removes its work folder.
- `cancelled` is allowed from `planning` through `finishing`; UI immediately shows "Cancelling…". `interrupted` is written only for jobs that were active when the app quit or crashed.
- Retry creates a new job id with the failed source list and the snapshot of preset/options/output rules; it never reuses the old work folder.

**Scheduling defaults** (`ConversionQueuePolicy.default`)

| Limit | Default | Notes |
| --- | ---: | --- |
| Standard concurrent jobs | 2 | Advanced setting allows 1–4 |
| Heavy concurrent jobs | 1 | Heavy jobs occupy both standard slots, so a video encode never shares the pool with another job |
| Planning helper | 1 | Serializes cheap plan calls; heavily debounced for hover preview |
| Conversion workers | 2 | Process-per-job; warm spare after first conversion |
| Engine installer | 1 | Separate helper; never counted as a conversion worker |
| UI progress cadence | 10 Hz (100 ms) | Coalesce helper events; progress never moves backwards |
| Helper frame limit | 4 MiB | Oversized or malformed frame kills the worker (crash recovery path) |
| Job temp budget | 16 GiB | Configurable 4–64 GiB; measured across work folder and partial outputs |
| Total temp budget | 32 GiB | Sum across active jobs; queued work waits or fails with a clear reason |
| Free-space floor | 2 GiB | Never start or finish a job below this; pause publishing and cancel if free space falls under floor |
| Per-job reservation | `max(1 GiB, 1.5 × estimated temp + estimated output)` | Estimated from input sizes, target family, and helper probe (duration/bitrate) when available |

`ConversionCost.heavy` is set when the target or required route is video, 3D model, disc image creation/extraction, RAW develop, upscale, Whisper captioning, or when total input exceeds 1 GiB, estimated temp exceeds 2 GiB, or estimated duration exceeds 5 minutes. Audio-only FFmpeg jobs are standard cost but still hold an FFmpeg lease. Watch-folder and browser-drop jobs use background priority; interactive drag/menu jobs are dequeued first, FIFO within each priority.

**Engine leases (global across workers):** built-in managed engines use the worker count; `magick` 2 workers plus Filee's `ImageMemoryGate`; `ffmpeg` 2 (a heavy video job already runs alone); `libreoffice` 1; `calibre` 1; `ghostscript` 1; `tesseract` 1; `whisper` 1; `upscaler` 1; `exiftool` 2; `pandoc` 2; `rhwp`/`unhwp` built-in 2. A job requests leases for every external/stateful engine in its plan; built-in managed engines need no lease. `engines.remove` refuses while any active or queued job requires that engine, and `EngineService` drains naturally.

**Memory limits**

- Soft/hard watchdog cap per conversion worker: standard `min(max(1.5 GiB, 25% physical RAM), 8 GiB)`; heavy `min(max(2 GiB, 40% physical RAM), 12 GiB)`. Sampled every 250 ms via `proc_pid_rusage`. At the cap, the job is cancelled, a clear "Conversion exceeded its memory limit" error is shown with a lower-quality/smaller-batch hint, and the worker process group is terminated if it does not exit within 3 s. This is a watchdog, not a hard OS limit (macOS has no reliable per-process memory rlimit for .NET).
- Filee's `ImageMemoryGate` remains enabled for Magick jobs. Large image merges keep Filee's existing 200 MP refusal and similar pre-checks.
- Heavy-alone scheduling bounds worst-case total helper RSS. Source files are streamed by engines, not loaded into Swift memory; Swift holds only plan metadata and file URLs.

**Disk and large files**

- Before starting, check free space on the work volume and the destination volume. Require `free ≥ 2 GiB + min(jobReservation, remaining total budget)`. If the estimate is unavailable (e.g. unusual video), fall back to `max(1 GiB, 1.5 × total input size)` and allow the job to start only if free covers that plus the floor.
- The helper reports temp bytes with progress events; the scheduler polls the work folder every 500 ms and enforces per-job/total budgets. Exceeding a budget cancels the job, removes only its own partial files and reports "This conversion needs more working space than the limit. Raise the limit in Settings or choose a lower quality/smaller source."
- Video is never copied into the work folder just to read it when the engine can stream from the source; only intermediates and outputs being finalized count toward temp. If a child engine cannot read a TCC-protected source (section 4.6), Aster copies that source into the work folder and the copy counts toward the reservation.
- Large jobs are not rejected by size alone. Inputs over 4 GiB, or estimated runs over 10 minutes, get a "Large job" label on the queue card and ring; interactive jobs may proceed immediately. The ring hands off to the Conversions window after its display time while the job continues.
- Temporary folders live under `~/Library/Caches/Aster/Conversion/<jobUUID>/` (0700), not under the user's Filee cache. Abandoned folders are removed at launch and after each job. On cancel, helper first tries graceful cleanup (3 s), then terminates the worker process group (2 s), then sends `SIGKILL`. The process group includes engine children, preventing orphans.

**Progress and results**

Overall job progress is the byte-weighted average of item progress (or equal weights when sizes are zero); a single item follows its current step monotonically. Planning and preparing states are indeterminate. Events update `ConversionCenter.jobs` on the main actor at most 10 times per second. Completed jobs record outputs, notices, per-file failures, engine used and timings in history (unless history is off). Jobs do not survive relaunch; the quit guard in `AppDelegate.swift:74-96` is extended to ask before quitting with active transfers **or** conversions, and confirmed quit cancels conversions, records interrupted state, and lets the helper clean up as far as the 5 s shutdown grace allows.

### 4.5 Completion, selection, reveal and undo

`ConversionCenter` publishes `lastCompletion` and posts `.asterConversionDidFinish` with job id and outputs. `WorkspaceViewController.observeFileSystemChanges` already listens for transfer and file-system notifications (`WorkspaceViewController.swift:535-551`); it adds a conversion observer.

- **Default same-folder result:** output URLs share the source's parent directory. For each visible pane whose `model.currentURL` equals an output's parent, the controller asks the model to reload and select all matching output item ids. Active pane wins if both match. This works in list, icon, column and gallery views because they share one `PaneModel`.
- **Other-folder result (subfolder/custom/Downloads):** if the destination equals the other pane's folder, select there. Otherwise call `NSWorkspace.shared.activateFileViewerSelecting(outputs)` when `ui.revealResult` is on, and keep outputs listed in the Conversions window with Show in Aster / Reveal in Finder. A conversion never navigates a pane away from what the user was browsing.
- **Batch outputs and selection:** `PaneModel` already holds multi-selection in `selectedIDs` and returns it sorted in `selectedItems` (`PaneModel.swift:32, 112-119`); `FilePaneViewController.syncSelectionToViews()` mirrors it in list, icons, columns and gallery (`FilePaneViewController.swift:1308-1343`). Only pending reveal is single-id (`pendingSelectionID`, `PaneModel.swift:87`). Add `pendingSelectionIDs: Set<FileItem.ID>?` alongside it (keep the existing single-id API for callers), plus `refresh(selecting ids: Set<FileItem.ID>)` and `revealInFolder(_:selecting ids:)`. After a reload, resolve pending IDs through the new index and intersect with existing items, so outputs that vanished are dropped.
- **Column view:** multi-selection is only valid in the final column (`ColumnBrowserView.swift:186`, `column.allowsMultipleSelection = isFinal`). Selecting outputs in a parent folder navigates the final column to that folder as usual; selecting outputs that are files sets the final column selection and scrolls to the first.
- **Undo:** register an undo entry only when every output was newly created and not written with Overwrite/Replace original. Undo moves those outputs to Trash and does not touch sources or overwritten files. Jobs that replaced or overwrote anything are not undoable; history explains why. This is safer than Filee's Home "Undo" and matches Aster's existing `UndoService` pattern.
- **Status and Conversions window:** `FilePaneViewController.updateTransferProgress` / `updateStatus` keep showing copy/move activity; a compact second activity indicator for conversions appears in the pane header when there is room and in the status bar as icon + percent (or a thin bar) without changing the 390 pt layout. The full queue, per-file errors, notices, Retry, Copy Details and Show are in the Conversions window.
- **Window placement:** the Conversions window is an `NSPanel`/`NSWindow` with min 440 × 280, ideal 560 × 420, toolbar with Pause Queue/Resume Dequeue, Clear Finished, Reveal, and a drop area for files/links (browser drops). It lists active jobs first, then history. No modal toast window. On failure, if `ui.openConversionsOnFailure` is on, the window opens once and selects the first failed job; the ring/status bar also show the failure state.

### 4.6 Aster files to add and change

**New files**

| Path | Contents |
| --- | --- |
| `Sources/AsterCore/Conversion/*` | Types in section 4.2; `ProfileSelector`, `ConversionNaming`, `ConversionSettingsStore`, `ConversionGestureTracker`, `DonutGeometry`, `ConversionCatalogue` |
| `Sources/AsterCore/Resources/conversion-catalogue.json` | Generated snapshot, updated only by re-pinning Filee |
| `Sources/AsterConversion/HelperProtocol.swift` | Codable request/event/result DTOs, protocol version constants |
| `Sources/AsterConversion/HelperProcess.swift` | Locate helper, launch in process group, env (`FILEE_DATA_DIR`, `ASTER_WORK_DIR`), pipe capture, termination |
| `Sources/AsterConversion/HelperClient.swift` | Actor JSON-lines transport, request continuations, timeouts, crash restart |
| `Sources/AsterConversion/ConversionRunner.swift` | Sole authority for live jobs, bounded queue, engine leases, worker pool, budgets, watchdog, job events, per-job cancel and retry snapshots |
| `Sources/AsterConversion/ConversionPreferences.swift` | Observable `@MainActor` wrapper over `ConversionSettingsStore` for app/Settings binding; publishes changes on the main actor; includes `resetToDefaults()`, `turnOffAll()`, `turnOffMasterOnly()`; tested in `AsterConversionTests` |
| `Sources/AsterConversion/ConversionHistoryStore.swift` | Actor and JSON persistence for conversion history (Application Support, capped count, clear); only writer of history records; injected into runner and center |
| `Sources/AsterConversion/ConversionEngineService.swift` | Native fast probes (PATH/Homebrew/app bundles), helper status refresh, install/remove/offline import, own copy, version and licence metadata |
| `Sources/AsterConversion/ConversionToolSession.swift` | Preview/export session wrapper for interactive editors |
| `Sources/AsterConversion/WatchFolderService.swift` | FSEvents/DispatchSource watcher, settle rules, loop guard, watch history |
| `Sources/AsterConversion/BrowserDropService.swift` | URL/file-promise downloader with SSRF/local-network safeguards and limits |
| `Sources/AsterConversion/PhoneBridgeService.swift` | Network.framework LAN bridge server, pairing, tokens, quotas, ephemeral storage |
| `Sources/AsterConversion/ManagedPolicy.swift` | Read managed preferences (`DisableConversion`, `DisableAiFeatures`, `DisableEngineInstall`) and merge into effective settings |
| `Sources/Aster/Conversion/ConversionCenter.swift` | @MainActor read-only projection of runner jobs/queue and history snapshots; forwards start/cancel/retry/clear to `ConversionRunner`; completion notification |
| `Sources/Aster/Conversion/ConversionCoordinator.swift` | Single entry point: gesture drop, context menu, menu, toolbar, shortcut, Finder Service, browser drop, watch, retry; builds `ConversionRequest` |
| `Sources/Aster/Conversion/DonutController.swift` | Gesture lifecycle, local key/wheel monitor, hover delay, face flip, drop/cancel, announcements, progress handoff |
| `Sources/Aster/Conversion/DonutPanel.swift`, `DonutRingView.swift`, `DonutProgressView.swift` | Borderless non-activating panel, custom-drawn ring and sub-ring, labels, disabled state, ring/ticks/tick marks, cancel/reveal hit targets |
| `Sources/Aster/Conversion/ConversionChooserView.swift` | Accessible searchable format/preset chooser (keyboard, VoiceOver) used by context menu, menu, toolbar, shortcut |
| `Sources/AsterCore/Conversion/ConversionGestureTracker.swift` | Pure state machine (uses `ConversionPoint`, not AppKit): pressed item, threshold, modifier validity, selection snapshot, hover/keyboard selection; tested in `AsterCoreTests` |
| `Sources/Aster/Conversion/ConversionsWindowController.swift`, `ConversionsView.swift` | Active jobs, history, drop area, errors, notices, retry, copy details |
| `Sources/Aster/Conversion/ConversionSettingsView.swift` + subviews | Conversion tab: General, Formats & Editors, Donut, Output & Presets, Automation, Engines, AI, Advanced |
| `Sources/Aster/Conversion/Editors/*` | Native canvases/sheets for Crop, Edit pictures, Hide, Annotate, Background, Clean, Metadata, RAW Develop, PDF Sign, PDF page editor, Print Studio, Video clip/crop, Merge order, Upscale, Ask sheets |
| `Sources/Aster/Localization/conversion-*.xcstrings` | Conversion-only UI strings ported from Filee's 24 languages (with attribution) |
| `Sources/AsterCLI/main.swift` and `Commands/*` | `aster` commands, JSON/quiet output, exit codes, settings/policy gate |
| `helpers/aster-convert/` | .NET helper project/patch, protocol types, `aster-convert.patch`, pinned commit file, build notes |
| `scripts/build-helper.sh`, `scripts/sign-app.sh`, `scripts/check-catalogue.sh` | Reproducible helper build, inside-out signing, snapshot check |
| `Tests/AsterCoreTests/Conversion*Tests.swift` | Pure catalogue, selector, naming, geometry, toggles, policy, queue math tests |
| `Tests/AsterConversionTests/Conversion*Tests.swift` | macOS-only helper protocol/lease/runner contract tests with a fake helper; no network |
| `Tests/Fixtures/` | Tiny generated fixtures listed in section 9.1 |

**Changed files and exact hooks**

| File | Change |
| --- | --- |
| `Package.swift` | Add `AsterConversion` library and `aster` executable (macOS condition), CLI depends on `AsterCore` + `AsterConversion`; add resources to `AsterCore`; add macOS test target |
| `Sources/Aster/App/AppSettings.swift` | Add `let conversion: ConversionPreferences` initialized with the same `UserDefaults`; add effective-setting check against `ManagedPolicy`; keep existing settings unchanged |
| `Sources/Aster/App/AppCoordinator.swift` | Construct engine service, preferences, runner/center, policy, coordinator, watch service lazily; add to `AppContext` (`AppSettings.swift:141-173`); inject into `SettingsWindowController` in `showSettings()` (`AppCoordinator.swift:196-207`); add `showConversions()`; wire completion to undo/refresh |
| `Sources/Aster/App/AppDelegate.swift` | Extend quit guard (`74-96`) to conversions; handle Finder Service message (`convertWithAster`) and deliver URLs to `ConversionCoordinator`; stop helper/processes on terminate |
| `Sources/Aster/App/MainMenuBuilder.swift` | File menu: Convert To submenu, Convert Selection… (⌃⌥Space default), Conversions…, Watch Folders…; Window menu Conversions item; validation via responder chain |
| `Sources/Aster/Window/WorkspaceWindowController.swift` | Add `.asterConvert` toolbar item (`NSMenuToolbarItem` with format submenu; AppKit overflow at narrow widths), `convertSelection`, `showConversions`, `showWatchFolders`; extend toolbar item identifiers (`461-588`) and `validateMenuItem` (`928-1003`) |
| `Sources/Aster/Pane/FilePaneViewController.swift` | Add "Convert to…" submenu in `contextMenu(for:event:)` (`2068-2149`), validation (`2157-2185`), wire gesture hooks, status/progress hooks, result refresh/select, audit hooks; keep `dropModifier` (`2231-2239`) and normal drag/drop unchanged |
| `Sources/Aster/Views/FileViews.swift` | `PaneTableView` conversion mouse interception; `FileItemRootView` modifier-aware drag-start callback; no change to normal drag session behavior |
| `Sources/Aster/Views/ColumnBrowserView.swift` | `ColumnTableView` conversion mouse interception; use final-column selection; context callback already routes to pane |
| `Sources/Aster/Views/GalleryView.swift` | `GalleryTileView` conversion hook before `beginDraggingSession`; add drag-ended cleanup analogous to icons |
| `Sources/Aster/Pane/PaneModel.swift` | Add multi-id pending selection and batch reveal/refresh on top of existing `selectedIDs` / `selectedItems` (section 4.5) |
| `Sources/Aster/Views/WorkspaceViewController.swift` | Observe `.asterConversionDidFinish` beside the existing observers (`535-551`), select/reveal results, update active pane chrome |
| `Sources/Aster/Settings/SettingsView.swift`, `Window/AuxiliaryWindowControllers.swift` | Third "Conversion" tab with scrollable inner sections; larger Settings window; Conversions window controller; chooser panel; min sizes tuned to density pass |
| `Sources/Aster/Automation/UIAuditRunner.swift` | Conversion settings, donut edge/face/group snapshots, Option-drag matrix in four views, 390 pt checks, progress/failure/result-selection checks |
| `Packaging/Info.plist` | `NSServices` for "Convert with Aster" (send file URLs); `NSLocalNetworkUsageDescription` for Phone Bridge only; no Accessibility/Input Monitoring/Automation keys needed |
| `scripts/build-app.sh`, `scripts/build-dmg.sh`, `.github/workflows/build-macos-dmg.yml` (+ new PR test workflow) | Build/copy/sign/verify helper and CLI, licences, notarisation; run helper contract tests and catalogue check. `build-macos-dmg.yml` is now tag/manual-only (v0.4.0), so put PR tests in a separate macOS workflow and keep the release job guarded |
| `README.md`, `docs/features-roadmap.md` | Replace the "will not build conversion tools" line; document conversion features and the Option-drag change (implementation slices, not this document) |

`TransferCenter.swift`, `TransferService.swift`, `TransfersView.swift`, `LocalFileSystem.swift` and `DropPlanner.swift` need no functional change. `DropPlanner` messages still say Option = copy for normal drags, which remains true; the conversion gesture is intercepted before a normal drag starts.

### 4.7 Runtime flows

**Option-drag in Aster (donut)**

1. Left mouse down on a file row/tile with the conversion modifier held and `entry.dragGesture` effective-on. List and column tables do not call `super.mouseDown` (so NSTableView's own drag tracking never starts); icon and gallery views record the armed modifier and do not begin an `NSDraggingSession`. The view asks the pane for the drag selection (pressed item if already selected → all selected files; if unselected → that item only, matching existing icon/gallery drag behavior). Folders are allowed; Filee decides if a folder target/preset accepts them.
2. Once pointer movement passes 4 pt, `ConversionGestureTracker` enters `.donut`. `ConversionCoordinator` builds `DonutPresentation`: selected source formats → profiles (snapshot + custom profiles) → faces with availability from cached engine states and enabled toggles. A folder or unsupported input still opens with the mixed/fallback profile; if no slice is available, the donut shows the hub reason and "Esc to cancel" rather than converting.
3. `DonutPanel` appears at the cursor on the cursor's screen. The pointer is still owned by the source view (`mouseDragged` keeps arriving while the button is held, even outside the window). The tracker hit-tests `NSEvent.mouseLocation` against the current face/sub-ring, updates hover, opens groups after 160 ms/10 pt, and handles Tab/wheel/Esc via a temporary local event monitor.
4. Mouse up on an enabled slice or sub-slice: panel closes, `ConversionRequest(origin: .donut)` is enqueued, progress ring takes over. Mouse up on a disabled slice: no job; panel shakes subtly (unless Reduce Motion), shows the reason, and stays open until the next release is on a valid slice or Esc/outside click cancels. Mouse up on a group header, hub or outside cancels. Releasing the modifier before drop cancels, so a user can abandon by letting go of Option. Esc cancels immediately.
5. If the panel is cancelled, no state outside the gesture changed except the row selection from mouse-down; that is ordinary click selection.

**Context menu / menu / toolbar / shortcut**

1. "Convert to…" builds a submenu from available presets for the selection, grouped by family with a searchable first item "Choose Format…" that opens `ConversionChooserView`. Items for engine-missing presets are always shown disabled with the reason ("Needs FFmpeg"), matching Filee's greyed slices, so users learn why a format is missing; they never auto-download.
2. Choosing a preset directly starts the same `ConversionCoordinator.submit`. "Choose Format…" opens an accessible panel: search field, family filter, list of presets with target, summary (quality/resize/etc.), availability and disabled reason, Return to convert, Esc to cancel. This is the VoiceOver-friendly equivalent of the donut and is also used when the donut has no available slice.
3. Shortcut (default ⌃⌥Space when `entry.selectionShortcut` is on) opens the chooser for the active pane selection. It is a menu key equivalent on the Convert Selection… item; it only works while Aster is active. No system-wide hotkey is registered.

**Finder Service**

`NSServices` sends file URLs to Aster's `convertWithAster` handler. If Aster is not running, macOS launches it; `AppDelegate` queues the URLs until `AppCoordinator` is ready, then opens the chooser (not a pointer gesture, since Finder owns the drag). `entry.finderService` off disables handling and unregisters the service.

**CLI**

`aster convert` runs the same `AsterCore` request builder and `AsterConversion.ConversionRunner`, but with no AppKit UI. It prints human text or framed JSON to stdout/stderr and exits with Filee-compatible codes. It refuses when the master switch, `entry.cli`, a required family/tool, AI, or managed policy disables the request (exit 2 with `conversion.disabled` reason; no bypass).

**Watch folder**

`WatchFolderService` (in Aster app when enabled) or `aster watch` (standalone) emits the same `ConversionRequest(origin: .watch, priority: .background)`. File stability, include/ignore patterns, output loop guard, never-replace/never-trash rules and history tagging are native Swift; conversion engine, naming and collision handling are helper. Watchers stop when master or `watchFolders` is off.

**Browser drop**

Dropping an `http(s)` URL or a file promise onto the Conversions window's drop area sends it to `BrowserDropService`. It downloads to the work folder, validates each redirect and resolved IP against the local-network option (default off), enforces timeout and maximum download size (default 2 GiB, configurable), never sends browser cookies or credentials, then opens `ConversionChooserView` for the downloaded file(s). With "Keep only converted files" on, the downloaded original is removed after the chosen output is published. Images still need no engine; video downloads tell the user FFmpeg is required before they start.

**Phone Bridge**

On explicit Start (menu/toolbar/Settings), `PhoneBridgeService` binds a `Network.framework` listener to the Mac's private LAN address (RFC 1918 / ULA / link-local only), shows a QR code and rotating 6-digit PIN, and serves the mobile web UI. Pairing, device tokens, origin/host validation, rate limits, neutral storage names, quarantine tagging, 2 GB shared-folder quota, 500 MB upload cap and ephemeral wipe-on-start/end follow Filee Connect's model (`docs/FILEE-CONNECT.md`). No listener starts at app launch. Closing the window or switching the toggle off stops the listener and revokes tokens. Received files can be sent straight to the chooser/conversion queue.

---

## 5. Donut, gesture, accessibility and narrow-window design

### 5.1 Gesture ownership and the Option conflict

Aster's drop contract is: plain drag copies, Command forces move, Option forces copy (`DropPlanner.swift:91-98`, `FilePaneViewController.swift:2231-2239`). AppKit's `NSDraggingSession` takes over after `beginDraggingSession`; the source view cannot later turn that drag into a donut. Filee's answer is a global input hook and a topmost window waiting for the OS drag. Aster will not request Accessibility/Input Monitoring and will not run an OS-wide hook, so the gesture is handled **before** a normal drag starts.

Resulting contract:

- With `entry.dragGesture` effective-on, holding the chosen modifier (default **Option**) and pressing the left mouse button on a file in Aster, then moving 4 pt, opens the donut and never starts an `NSDraggingSession`.
- Plain drag in Aster still performs normal copy/move drops as today. Command-drag still forces move. Option pressed **after** a normal drag has started still forces copy at the drop target, because that session was started without the modifier.
- Option-at-drag-start inside Aster no longer forces copy; it opens conversion. Users who prefer old behaviour can set the gesture modifier to Command or Shift, or turn `entry.dragGesture` off, which restores Option-copy and Command-move for normal drags completely.
- **Control is not a gesture choice.** macOS treats Control-click as a secondary (context) click, so a Control+left-drag path would fight context menus and right-drag delivery. The picker offers Option (default), Command and Shift; choosing Command or Shift repurposes that modifier at drag-start in Aster file views, and the picker labels say so. Control-click always opens the normal context menu. Default remains Option.
- Modifier must be down at mouse-down. `AllowLateModifier` is not offered in Aster's UI (documented difference). Releasing the modifier before mouse-up cancels the gesture.
- Right-click never starts a conversion gesture.
- A drag that starts on an unselected item uses only that item. A drag that starts on an already selected item uses the full current selection, matching existing icon/gallery drag behaviour (`iconDraggedItems`).
- Selected folders are included. Helper plan decides whether the preset accepts folders (ZIP/ZIP/7Z/TAR/ISO/GMA targets or copy-to-folder); otherwise they are reported as skipped/disabled per item rather than silently dropped.
- No new pasteboard type is written. Other panes, Finder and the sidebar never see a half-started conversion drag, and no drag HUD text is shown. A small "Convert 3 items" pill can sit under the cursor as part of the donut panel when the gesture opens, replacing the old drag image.

### 5.2 Wiring each of Aster's four views

All four views share `PaneModel` and call `FilePaneViewController.activate()` before showing pane actions. v0.4.0 stores multi-selection in `model.selectedIDs` and exposes `model.selectedItems` (`PaneModel.swift:32, 112-119`); `syncSelectionToViews()` mirrors it in every view (`FilePaneViewController.swift:1308-1343`). The gesture hook is a set of closures supplied by `FilePaneViewController` for mouse-down, drag, mouse-up and drag-ended events. Each hook returns `Bool` (true = event consumed). A view only arms the hook when the mouse-down event carries the configured modifier and the pane is not in inline-rename or search-field editing. The modifier must be down at `mouseDown`; a modifier pressed later never starts a conversion.

All views take the same selection snapshot as existing drags: pressed item already in the selection → all selected files; pressed item outside it → that item only.

| View | Current code | Hook |
| --- | --- | --- |
| List | `PaneTableView` (`FileViews.swift:118-190`) inside `FilePaneViewController`; standard table drag source is `pasteboardWriterForRow` (`FilePaneViewController.swift:3026-3030`) | Add `onConversionMouseDown/Dragged/Up` callbacks to `PaneTableView`. With the modifier armed on a valid row, do not call `super.mouseDown`, so NSTableView's own drag tracking never starts. Keep the current multi-selection if the row is in `model.selectedIDs`; otherwise select only that row first, through the pane. `mouseDragged` feeds the tracker; past 4 pt it opens the donut. A mouse-up before 4 pt is an ordinary click: selection was already updated at mouse-down, and a multi-selection collapses to the clicked row (matching `handleIconMouseUp`). Without the modifier, every call goes to `super` unchanged. |
| Icons | `FileItemRootView` (`FileViews.swift:289-330`) + `handleIconClick`/`handleIconDrag` (`FilePaneViewController.swift:3078-3166`); selection snapshot is `iconDraggedItems` (`3131-3139`) | Add `onConversionDrag: ((NSEvent) -> Bool)?` beside `onDrag`. `handleIconClick` already receives the mouse-down event and preserves a multi-selection until mouse-up (`iconPendingCollapseID`); when the modifier is set, record the armed state there. In `handleIconDrag` (`3141-3166`), after the existing 16 sq pt (4 pt) threshold, call the conversion closure before building `NSDraggingItem`s; if it returns true, skip `beginDraggingSession`. Existing `onDragEnded` handles cleanup. |
| Columns | `ColumnBrowserView` + `ColumnTableView` (`ColumnBrowserView.swift:7-475`, subclass at `386-475`, `mouseDown` at `440`); only the final column multi-selects | Add the same mouse-down/dragged/up overrides to `ColumnTableView`, active only on the final column; non-final column clicks keep normal folder navigation. Ask the column for its `selectedItems` at mouse-down, then hand the snapshot to the pane; apply the same click-collapse rule described for the list. Standard row dragging stays unchanged when the modifier is not held. |
| Gallery | `GalleryView` `GalleryTileView.mouseDown/mouseDragged` (`GalleryView.swift:793-825`, tile class at `716-833`) | Add an armed flag plus `onConversionDrag` and `onDragEnded` closures. On modifier + `mouseDown`, record the point and armed state and do **not** call `onSelect` yet; this stops `setSelection([item.id])` from collapsing a multi-selection before the drag starts. Past 4 pt in `mouseDragged`, call the conversion closure before `beginDraggingSession` and consume the gesture. For a click without drag, deliver the normal selection on `mouseUp`, preserving Command/Shift click behaviour. Without the modifier, existing behaviour is unchanged; also add drag-ended cleanup for normal gallery drags. |

`ConversionGestureTracker` is a small deterministic state machine, unit-tested without AppKit:

`.idle → .tracking(anchorPoint, urls, axis) → .donut(gestureSession) → .finished(choice | cancel)`

It records whether the threshold was crossed, ignores repeated mouse-down, and exposes `updateHover(point)`, `key(.tab/.escape/.left/.right/.up/.down/.return)`, `end()`. `DonutController` owns the AppKit panel and uses this tracker; the pane owns no donut state. If the source view disappears during tracking (navigation/reload), the pane calls `cancel`.

Edge cases to test by hand and in audit: multi-select + Command-click then Option-drag in every view; Option-drag on a folder; modifier released mid-drag cancels; dragging past the window edge; full-screen window; two windows side by side; sidebar drags (sidebar drop targets are not conversion sources); inline rename active; Option-click without drag keeps normal selection; Control-click context menu remains intact.

### 5.3 Panel, geometry, multiple screens and overflow

**Panel:** `DonutPanel: NSPanel` with `.borderless`, `.nonactivatingPanel`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, `level = .popUpMenu`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]`, `hidesOnDeactivate = false`, `becomesKeyOnlyIfNeeded = true`. While the drag gesture is active, `ignoresMouseEvents = true` and it never becomes key, so focus stays in the pane and the source view keeps receiving mouse events. All drawing is in a flipped-free custom `DonutRingView` (Core Graphics/AppKit) inside a layer-backed content view; shadows/strokes are drawn inside the panel bounds. After drop, a separate `DonutProgressView` panel (or the same panel switched to progress mode) becomes clickable for Cancel/Reveal without activating Aster (`.nonactivatingPanel`); it never steals key focus from the previous app.

**Geometry defaults (matching Filee):** outer radius 150 pt, hole ratio 0.42 (inner radius 63), ring thickness 87 pt, max 12 slices per face, built-ins ≤ 8, sub-ring depth 46 pt + 6 pt gap at scale 1, max 6 members, group ring scale 0.75–1.5, spread 1–3. Label rules follow Filee's three modes (icon+text, text, icon-only) with wrapping/shrinking and RTL-safe drawing. A face with groups reserves sub-ring depth for the whole gesture so the panel does not resize on hover; this avoids hit-test jumps.

`DonutGeometry` (AsterCore) owns:

- `panelSize(radius:hasGroups:groupScale:)` = `2 × (radius + subRingDepth + 4 pt stroke padding)`. At defaults this is 308 pt without groups and 412 pt with groups (sub-ring depth = 46 pt + 6 pt gap, plus 4 pt stroke padding); no workspace width is involved.
- `sliceAngles(count:)` clockwise from 12 o'clock, equal angles for the face; `hitTest(pointInPanel:)` checks hub, outer annulus, open sub-ring annulus, and group header. Points inside gaps return `.outside`. Group header hit area includes the outer arc plus a 6 pt lead-in along the group's radius; sub-slices use the sub-ring annulus and angular spread.
- `place(cursor:panelSize:visibleFrame:)` returns the panel frame and ring center. Cursor and visible frame are in AppKit global screen coordinates (origin bottom-left; negative coordinates are valid for screens left of/below the main screen).

Placement algorithm:

1. Pick the screen whose `frame` contains the cursor at the moment the donut opens (`NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) }`, else `NSScreen.main`, else `screens[0]`). `visibleFrame` excludes the menu bar and Dock and is the only allowed area for panel bounds. If the cursor moves onto another screen while the gesture is active, re-evaluate the screen and re-place the panel; keep the hovered preset if it exists on that profile.
2. Compute `size = panelSize(...)`. If `visibleFrame` is smaller than `size` (unlikely: smallest Mac screens are far larger than 412 pt, but external sidecar/Stage Manager layouts can be odd), scale the ring down uniformly to fit `visibleFrame` with a floor of 0.6×; if it still cannot fit, show the accessible chooser and cancel the gesture (never draw off-screen).
3. Start with `origin = cursor − size/2`. Clamp `origin.x` to `visibleFrame.minX ... visibleFrame.maxX − size.width` and `origin.y` to `visibleFrame.minY ... visibleFrame.maxY − size.height`. Ring center = `origin + size/2`.
4. Convert the cursor into panel coordinates with the clamped center and run hit testing. Near an edge the ring shifts inward, so the cursor starts at the outer stroke padding, at most 4 pt from the ring's outer edge; a tiny inward move lands on a slice. This guarantees the panel, stroke, labels and sub-ring never cross the visible frame, the menu bar or the Dock.
5. Snap to whole points when setting the window frame. Do not use backing-scale pixels in the math; Core Graphics handles Retina. Each screen can have a different scale and visible frame; all math stays in points.

`DonutController` updates the frame only on open, screen change, face with groups changing reserved size, or user resizing donut settings; it does not chase every mouse move. Hover is local hit testing, so the panel stays stable under the cursor except at edges.

### 5.4 Keyboard, VoiceOver and reduced motion

- **During the pointer gesture:** a local event monitor active only while the tracker is `.donut` captures Esc (cancel), Tab / Shift-Tab (flip face if `ui.flipFaces` is on and the other face has an enabled slice), arrow keys (move a keyboard highlight clockwise/counter-clockwise; Up/Right/Down/Left follow sector order and group entry; Escape closes), Return (convert highlighted slice immediately and cancel pointer tracking), scroll wheel (optional face flip with wheel quieting). The monitor swallows only keys it uses; Cmd-Q and other system shortcuts still work. Because the panel never becomes key, these events go through the monitor, not through an invisible overlay.
- **Accessible chooser:** the primary keyboard/VoiceOver path is `ConversionChooserView` from the context menu, File menu, toolbar, shortcut and Finder Service. It is a normal SwiftUI panel/NSMenu with search, family filter, preset rows (name, target format, short summary, availability), disabled reasons and Return/Esc. Native `NSMenu` submenus also expose the same items through Aster's menu bar.
- **VoiceOver:** announcement on donut open ("Convert 3 files. 8 formats, 2 pages. Use arrow keys to choose, Return to convert, Escape to cancel"), on hovered preset change (debounced 250 ms; announce format, quality hint, and "Needs FFmpeg" when disabled), on face flip, on completion and on failure. Use `.announcementRequested` with `.medium` priority; do not post on every mouse pixel. The progress panel and status bar have accessibility labels/value (`"Converting 2 of 3 items, 45 percent"`) and buttons (`Cancel`, `Show in Aster`). Menu items use standard titles.
- **Colour independence:** disabled slices have reduced opacity, a lock glyph and a hover reason pill, not just grey. Progress shows numeric percent; success/failure use symbol + text. Increase Contrast adds a 2 pt opaque stroke and fully opaque backgrounds. Differentiate Without Colour adds a badge to disabled slices.
- **Reduce Motion:** respect `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` (and Filee's per-donut override only if `ui.appearance` is on): no spring scale, no 200 ms face rotation (instant swap), ring appears without collapse animation, success check fades without bounce. Progress arc still updates.
- **Pointer size and hit areas:** hit testing uses geometry, not glyph frames; the whole slice sector is clickable, with a minimum 12 pt angular label hit at 12 slices. The Cancel × on the progress ring has a 28 pt hit target.
- **Preferences shortcut conflicts:** the default ⌃⌥Space is checked against existing Aster menu equivalents when the shortcut is installed; if it conflicts, Aster leaves the menu item unbound and shows a warning in Settings rather than stealing the other shortcut. Gesture flip key Tab is fixed to Tab/Shift-Tab (Filee's remappable flip key is reduced to this toggle because a remap UI adds no value on macOS and conflicts with focus navigation).

### 5.5 Progress ring and result feedback

After a valid drop, the donut collapses to a compact ring at the same ring center (same clamped panel origin, so it never jumps off-screen): 72 pt outer diameter, 6 pt arc, percent in the hub when determinate, indeterminate sweep during planning/preparing. Tick style draws 60 tick marks with every fifth longer, at 10 Hz. The ring's appearance is controlled by `ui.progressRing` and `ui.appearance`; with progress ring off, the panel closes and feedback lives in the pane status/header and Conversions window.

- Minimum visible time 600 ms so fast conversions do not flash; success shows a check for 900 ms then fades 250 ms. Clicking the ring after success reveals outputs. While running, a Cancel × appears on hover/always (always if `Reduce Transparency` or VoiceOver is active); clicking cancels that job by id. The ring panel never activates Aster.
- Failure or cancellation updates the ring badge (red exclamation / grey stop) for 1.5 s. Failure also opens the Conversions window if `ui.openConversionsOnFailure` is on, and posts a VoiceOver announcement with the first error. Cancel does not open the window.
- Display time in the ring is 5 s default, selectable 5/10/15 s or Always, after which the ring fades and the job stays visible in the pane status/header and Conversions window. Any new gesture hides the previous ring immediately; the job continues.
- The result selection/reveal logic in section 4.5 runs when the helper publishes outputs, independent of whether the ring is still visible. If outputs appear next to the original in the active pane, refresh and select them; `ui.revealResult` off leaves selection unchanged and only updates history/status.

### 5.6 Behaviour in Aster's 390 pt narrow layout

- The donut is a screen-level panel, never a subview of the workspace. It does not participate in workspace Auto Layout and cannot overflow the 390 × 480 audit frame. Its own size/clamping tests use the visible frame, not the window.
- Toolbar: `Convert` is an `NSMenuToolbarItem` (image + label where density allows) or standard `NSToolbarItem` with a menu, never a fixed-width custom `NSView`. AppKit moves it to the overflow menu at narrow widths. `UIAuditRunner`'s existing `toolbar.noCustomViewOverflow` check stays green. The Conversions window and Settings remain separate windows and keep their own minimum widths.
- Pane status: a conversion indicator may replace the free-space portion of the existing 28/32 pt status bar. At narrow pane widths it shows a compact glyph plus percent (no full job title); the full title is in the tooltip, Conversions window and VoiceOver label. `LayoutMath.showsConversionStatus(paneWidth:)` controls this and is tested at the 390, 600, 900, 1280 and 1600 pt audit widths. The status bar never grows a second row.
- Context menu and menu bar always carry "Convert to…" and the accessible chooser even when the toolbar item is in overflow. No feature depends on the toolbar item being visible.
- `FilePaneViewController`'s existing header right stack (search summary/scope) keeps priority; conversion percent moves to the status bar at narrow widths rather than adding a fourth header control.

### 5.7 Audit hooks

`UIAuditRunner` uses the built app with a temp fixture and writes screenshots/JSON. Add:

- `--ui-audit-conversion` (implied by `--ui-audit`) sets a deterministic fake helper and engine state so no real helper binary, network, model or engine is needed. The fake helper converts fixture text/image files by copying/writing small outputs and emits scripted progress/failure events.
- Layout matrix additions: run the conversion checks inside the existing rows `(390, 480)`, `(390, 600)`, `(600, 600)`, `(600, 800)`, `(900, 600)`, `(1280, 600)` and `(1600, 600)` (plus their 800 pt partners) in all four views, with master/Conversion settings open and the Conversions window open. Add a 720 × 520 row only if the density proposal in `docs/ui-density.md` changes `window.minSize` from 390 × 480 to 720 × 520; today's code keeps 390 × 480.
- Donut snapshots in all four views: closed, open (images profile), back face, group sub-ring open, disabled slice hover reason, narrow frame, with grayscale/dark appearance; rendered offscreen by compositing `DonutRingView` over a neutral background with the cursor marker, because the ring is a separate window.
- Geometry audit: for each screen in a virtual two-screen layout (including a negative-origin screen) and cursor positions at corners/edges/centre, assert the panel frame is inside `visibleFrame` and the fixture slice hit test agrees with the drawn slice under the cursor; pure unit tests cover the same matrix exhaustively.
- Interaction audit: synthesize Option-drag in list/icons/columns/gallery against fixture rows, verify conversion starts once and no normal drag begins; Esc cancels; Tab flips; drop on disabled slice does nothing; 3-file batch shows progress; cancel stops the fake helper; success selects outputs in the pane; failure opens the Conversions window when enabled. These checks are exposed through existing audit-only hooks and a new `--ui-audit-conversion` seam; they are not needed in production paths.
- Settings audit: every row has an accessibility identifier, default-on state, toggle-off removes the matching UI command/row (checked for master, gesture, context menu, progress ring, history, family, engine management), Reset restores defaults, one-click Off hides all conversion surfaces.
- Accessibility: accessibility labels on chooser rows, donut progress, Cancel/Reveal, status indicator, Conversions window controls; live-region announcements logged in audit mode for deterministic assertions.

---

## 6. Settings design and feature parity ledger

### 6.1 Storage and precedence

- All toggles and conversion options live in `UserDefaults` under `aster.conversion.*` in the same standard domain as the rest of Aster's settings (`AppSettings.swift:42-52` uses `aster.settings.*`). `ConversionPreferences` is initialized with the same `UserDefaults` instance in `AppSettings.init`, so tests can inject a throwaway suite.
- Defaults are declared once in `AsterCore.ConversionSettingsKeys` and read with `defaults.object(forKey:) as? Bool ?? true`. Codable arrays/dictionaries (donut profiles, engine own copies, watch rules) use explicit defaults and validation. `ConversionPreferences` publishes changes on the main actor; services read an immutable `effectiveSettings` snapshot built from preferences + managed policy.
- Precedence, highest first: **managed policy** → **master switch** → **child toggle** → **family/field/tool gate** → **engine availability**. A managed-off feature cannot be re-enabled by the user; Settings shows the row disabled with a "Managed by your organisation" note. The master switch off hides every child section and makes all conversion gates false; child values are preserved so turning the master back on restores previous choices.
- History, watch rules, custom presets/profiles, engine copies and logs are data, not settings. They live under `~/Library/Application Support/Aster/Conversion/` and are not removed when a toggle goes off. Explicit "Clear History", "Remove Managed Engines" and "Reset Presets" actions delete them with confirmation.
- Filee's machine-specific files (`settings.json` of Filee, engine own-copy paths) are never copied from a real Filee installation. `ConversionSettingsKeys` is the only source of defaults; the helper's Filee settings are written only via `settings.set`.

### 6.2 Settings window layout

`SettingsView` gains a third top-level tab **Conversion** beside General and Storage (`SettingsView.swift:9-16`). The tab uses a scrollable container and an inner `Picker` with `.segmented`/menu style for sections so the window stays usable at 600 × 420 (density target) and doesn't require a tall fixed layout:

| Inner section | Contents |
| --- | --- |
| **General** | Master switch; "Turn Off All Conversion" (one click, master and every child off); always-visible "Turn Off Master Only (Keep My Choices)"; "Reset Conversion Settings to Defaults"; entry points (drag, context menu, menu/toolbar, shortcut + recorded modifier/key, Finder Service, CLI); feedback & onboarding toggles; Export/Import Conversion Settings; Advanced link |
| **Formats & Editors** | 18 family toggles; format fields master + 12 field toggles; 19 editor/capability toggles; explanation of the difference between disabling a family and hiding its field |
| **Donut** | Drag gesture on/off + modifier picker (Option/Command/Shift); progress ring; flip faces; flip key (Tab fixed display) and flip with wheel; groups; custom profiles (opens Donut Editor with live preview, front/back, drag reorder, groups, labels, icon picker); appearance (radius, hole, opacity, captions, group scale/spread, arc/ticks, ring display time, Reduce Motion follow OS/always, contrast); localization (language picker with System + 24 Filee languages) |
| **Output & Presets** | Output location, naming, collision and original-handling toggles; default output folder, subfolder name, name pattern/rename steps; default collision (Rename/Overwrite/Skip); marked-frame export (PDF or PNG folder); batch; custom presets; preset gallery; library reset; preset editor entry |
| **Automation** | Watch folders list (add/remove/edit rules, status, Open folder); browser drops (Downloads folder, keep only converted, allow local network — off by default); Phone Bridge (Start/Stop, QR/PIN window, shared folder, disconnect devices, quotas) |
| **Engines** | Optional engine management; cards for each engine with status, version, path, size, licence, Install/Update/Cancel/Remove, Use my copy…, Install from Files…, Homebrew guidance + Check Again, download-progress; engine priority list; LibreOffice per-family overrides (Slides on, Documents/Sheets/HWP off by default); Whisper extra arguments; "Engine downloads are never automatic" note |
| **AI** | AI master; Translate; Captions; Upscale; local server picker (Ollama / local OpenAI-compatible URL), model, Test Connection, timeout; allowed address rule (loopback/private local only); policy banner when managed-off |
| **Advanced** | Queue concurrency (standard 1–4, heavy 1), temp budgets, free-space floor; network note (downloads follow the macOS system proxy; no custom proxy field); work/data folder reveal; open logs; clear history; remove managed engines; reset presets; reset all conversion settings |

Sizes: Settings window min 600 × 420, ideal 680 × 560 (the density doc already recommends raising it from 540 × 320). Inner content scrolls vertically; no section uses horizontal-only layout. Every row has an accessibility identifier `conversion.<toggle-key>` and state label. The Conversions window and Donut Editor are separate windows; they do not increase Settings minimum size.

### 6.3 Complete toggle catalogue (all default on)

Keys below are relative to `aster.conversion.`. "Default: on" applies to every row in this table. The "Off removes" column says what disappears from the UI and what the helper/CLI refuse. Data already on disk is kept unless stated.

#### General and entry points

| Key | Location | Default | Off removes | Lands in |
| --- | --- | --- | --- | --- |
| `enabled` | General (master) | on | All conversion commands, slices, progress, settings sections, watchers, engine downloads, CLI and Finder Service; queued and active jobs are cancelled after confirmation; helper stops | S1 |
| `entry.dragGesture` | General / Donut | on | Drag-to-donut gesture; normal drag modifiers are restored (Option copies, Command moves, matching existing drop rules); context menu, chooser, menu and toolbar remain; modifier picker hidden | S3 |
| `entry.contextMenu` | General | on | "Convert to…" submenu in pane context menus; other entry points remain | S2 |
| `entry.menuAndToolbar` | General | on | File ▸ Convert To / Convert Selection… and toolbar Convert item; Conversions window remains reachable via status ring and Window menu | S4 |
| `entry.selectionShortcut` | General | on | Menu key equivalent ⌃⌥Space and shortcut recorder; Convert Selection… can still be run from the menu | S4 |
| `entry.finderService` | General | on | Finder Services/Quick Action "Convert with Aster"; handler rejects requests and service is unregistered | S4 |
| `entry.cli` | General | on | `aster convert/watch/presets/engines` refuse with `conversion.disabled` (exit 2); "Install Command-Line Tool…" hidden; read-only `aster help/version` still work | S8 |
| `settings.exportImport` | General | on | Export/Import Conversion Settings buttons and import file picker | S5 |

#### Donut, feedback and history

| Key | Location | Default | Off removes | Lands in |
| --- | --- | --- | --- | --- |
| `ui.progressRing` | Donut | on | Cursor progress ring after drop; progress lives only in Conversions window and pane status/header | S3 |
| `ui.flipFaces` | Donut | on | Back-face presets and Tab/wheel flip; donut always opens front; flip settings hidden | S6 |
| `ui.groups` | Donut | on | Group slices and sub-ring; group presets/editors hidden from donut, chooser, menus (members still in preset library); group editing hidden | S6 |
| `ui.customProfiles` | Donut | on | Donut Editor edits, custom profiles and per-profile drag/reorder; built-in profiles used read-only; custom data kept but inactive | S6 |
| `ui.formatFields` | Formats & Editors | on | Field filter controls and 12 field toggles (below); all fields shown in donut/chooser/pickers | S6 |
| `ui.field.cad` | Formats & Editors | on | Formats whose only fields are off disappear from donut, chooser and preset target lists; recognition, presets and CLI remain (Filee rule) | S6 |
| `ui.field.model3D` | Formats & Editors | on | Same field-hiding rule for 3D models | S6 |
| `ui.field.geo` | Formats & Editors | on | Same for geospatial | S6 |
| `ui.field.font` | Formats & Editors | on | Same for fonts | S6 |
| `ui.field.game` | Formats & Editors | on | Same for game/data-pack formats (VTF, GMA, VPK, BSP, Minecraft packs) | S6 |
| `ui.field.design` | Formats & Editors | on | Same for design and print formats | S6 |
| `ui.field.science` | Formats & Editors | on | Same for science/medical formats (DICOM, FITS, bio, etc.) | S6 |
| `ui.field.writing` | Formats & Editors | on | Same for technical writing/publishing formats | S6 |
| `ui.field.videoPro` | Formats & Editors | on | Same for video-production/broadcast formats | S6 |
| `ui.field.audioPro` | Formats & Editors | on | Same for pro-audio formats | S6 |
| `ui.field.legacy` | Formats & Editors | on | Same for legacy/old formats | S6 |
| `ui.field.developer` | Formats & Editors | on | Same for developer formats (TAR, GZ, YAML, …) | S6 |
| `ui.appearance` | Donut | on | Donut appearance controls (radius, hole, opacity, captions, group scale, ticks, ring time, motion, contrast); built-in default look is used | S6 |
| `ui.localization` | Donut / General | on | Conversion UI localization and language picker; conversion strings use English (Aster shell strings are unaffected) | S6 |
| `ui.revealResult` | General | on | Automatic selection/reveal of outputs on completion; results remain in Conversions window and status | S3 |
| `ui.history` | General | on | Persisted conversion history and Recent list; Conversions window shows current-session jobs only; Undo last conversion stays until quit | S4 |
| `ui.openConversionsOnFailure` | General | on | Automatic opening of Conversions window on failure; ring badge, status and VoiceOver announcement remain | S3 |
| `ui.onboarding` | General | on | First-use conversion onboarding sheet; engine setup remains in Settings, never automatic download | S4 |
| `ui.whatsNew` | General | on | Post-update conversion What's New carousel | S12 |
| `ui.requestFormat` | General | on | "Request this format" button on unsupported inputs and format-request link | S12 |

**Difference from Filee:** Filee hides 11 of 12 fields by default on a fresh install (`FormatFields.cs:15-56`, `UserDataStore.cs:61-82`). Aster turns all 12 field toggles **on** so every format family is visible by default, as requested. Users who want Filee's quieter initial donut can turn fields off; turning a **family** off is stronger and disables that capability entirely.

#### Format families (all on)

A family toggle off hides every format with that primary family, every preset/editor/group targeting it, and every cross-family route that needs both families (e.g. SVG→PNG needs Vector and Image). Helper and CLI reject jobs requiring the family; queued jobs are cancelled, running ones finish. Sources from a disabled family are no longer recognised by the donut or chooser. Field toggles only hide from pickers; family toggles disable.

| Key | Family / what it covers | Lands in |
| --- | --- | --- |
| `family.images` | Raster, layered, textures, camera RAW, image sequences, Live/Motion Photo photos | S2 (core), S9 (long tail) |
| `family.pdf` | PDF conversion, finishing presets, PDF editors | S2 (core), S7 (engine-backed), S10 (editors) |
| `family.documents` | Word processing, office documents, e-mail, XPS/OFD, backups | S9 |
| `family.hwp` | HWPX/HWP conversions and HWPX output | S2 (HWPX writer), S9 (rhwp routes) |
| `family.spreadsheets` | Spreadsheet formats, table extraction, Print Studio presets | S9 |
| `family.presentations` | Presentation formats and slide output | S9 |
| `family.text` | Text and markup formats | S2 (plain text/Markdown/HTML core), S9 (full markup matrix) |
| `family.data` | Data, palettes, bio, MIDI, FCPXML and similar | S9 |
| `family.ebooks` | E-books and comics | S9 |
| `family.video` | Video, containers, Live/Motion Photos, HLS, DVD, frames-to-video, slideshows | S9 |
| `family.audio` | Audio, ringtones, MIDI→MusicXML, audio merge/compress | S9 |
| `family.subtitles` | Text subtitles, extraction, picture subtitles/OCR | S9 |
| `family.archives` | Archives, disc images, package readers, folder→ZIP/ISO/GMA | S9 |
| `family.vector` | SVG/SVGZ, EPS/PS, diagrams, embroidery, vector outputs | S9 |
| `family.cad` | DWG/DXF, Gerber, G-code | S9 |
| `family.fonts` | TTF/OTF/WOFF/WOFF2/EOT and FON input | S9 |
| `family.models3D` | GLB/glTF/STL/OBJ/3MF/PLY, FBX/3DS/MDL input, image→3D | S9 |
| `family.geo` | Shapefile, GeoJSON, KML/KMZ, GPX, RTZ, FIT/OSM/GPKG, GeoTIFF/HGT | S9 |

#### Output, presets, editors, engines, automation and AI

| Key | Location | Default | Off removes | Lands in |
| --- | --- | --- | --- | --- |
| `output.location` | Output & Presets | on | Output location choices (same folder, `converted` subfolder, custom folder, Ask Every Time, subfolder name); off removes the location controls and always writes next to the source | S5 |
| `output.naming` | Output & Presets | on | Custom filename pattern, rename steps, token help and live preview; off hides the pattern/rename editor and uses `{name}` | S5 |
| `output.collision` | Output & Presets | on | Collision policy controls (Rename default, Overwrite, Skip) and overwrite confirmation; off locks collision to Rename only and hides Overwrite/Skip in preset editor and CLI. The source is never a target in either case | S5 |
| `output.originalHandling` | Output & Presets | on | "Originals & extras" controls: Replace original, Trash original, Only if smaller, Move instead of copy, ZIP result, Keep dates; off hides them and locks to keep originals and plain outputs. Each option is still off unless a preset opts in | S5 |
| `batch.enabled` | Output & Presets | on | Multi-file batches and joining presets (Merge PDF/images/video/audio, slideshow, frames-to-video, combine archives, multi-file ZIP); Convert disabled when more than one file is selected, with an explanation; single-file conversion remains | S5 |
| `presets.custom` | Output & Presets | on | New/Edit/Duplicate/Delete preset controls, preset editor, target edits; built-in presets remain; custom presets are kept on disk but hidden and rejected by helper/CLI | S5/S9 |
| `presets.gallery` | Output & Presets | on | Preset Gallery window, download/install from the gallery and "Export for the gallery"; local preset import/export stays under custom presets | S12 |
| `tools.crop` | Formats & Editors | on | Crop slices/editors for pictures and PDFs; crop options hidden from preset editor; helper rejects crop tool requests | S11 |
| `tools.imageEdit` | Formats & Editors | on | Edit pictures editor and its slices; resize/DPI advanced editor UI hidden (simple quality/resize preset options remain) | S11 |
| `tools.hide` | Formats & Editors | on | Pixelate/blur/black-box editor for pictures and video frames | S11 |
| `tools.annotate` | Formats & Editors | on | Annotate editor (pen, arrow, box, highlight, text, numbered stamp) | S11 |
| `tools.background` | Formats & Editors | on | Add Background editor (gradient/solid/image, padding, shadow, canvas) | S11 |
| `tools.clean` | Formats & Editors | on | Clean editor, manual redaction boxes/slices, metadata strip, shrink-to-size presets; manual Hide box remains if enabled | S11 |
| `tools.cleanPii` | Formats & Editors | on | PII auto-detection in Clean (email, phone, IP, username path, API keys/tokens, high-entropy secrets, Luhn card numbers) and auto-redaction suggestions; manual Clean boxes remain | S11 |
| `tools.metadata` | Formats & Editors | on | Metadata editor (read/edit/remove location/all), metadata-only preset; preset-level "Remove metadata" options remain | S11 |
| `tools.rawDevelop` | Formats & Editors | on | RAW Develop editor and per-picture adjust flow; RAW inputs can still convert with default rendering | S11 |
| `tools.trace` | Formats & Editors | on | Trace SVG/line-art presets and options | S9 |
| `tools.pdfSign` | Formats & Editors | on | Sign PDF editor, slice and presets | S10 |
| `tools.pdfPages` | Formats & Editors | on | PDF page editor (reorder/rotate/delete/insert/replace/extract) and PDF crop overlay; basic PDF→images/Office and Merge PDF remain | S10 |
| `tools.pdfNup` | Formats & Editors | on | PDF N-up/Print Studio for PDF and pages-per-sheet preset options; basic PDF conversions remain | S10 |
| `tools.pdfFinishing` | Formats & Editors | on | PDF finishing presets and controls (watermark, page numbers, password, split options, flatten/PDF-A); basic PDF→images/Office and Merge PDF remain | S10 |
| `tools.printStudio` | Formats & Editors | on | Spreadsheet Print Studio editor; basic spreadsheet→PDF presets remain | S10 |
| `tools.videoClip` | Formats & Editors | on | Clip editor (trim range, AVPlayer preview, exact-cut vs fast-copy UI, marked-frame export); split every/parts preset options and split preset remain under `family.video` | S10 |
| `tools.videoCrop` | Formats & Editors | on | Crop video editor (auto and ratio crops); crop preset options hidden | S10 |
| `tools.mergeOrder` | Formats & Editors | on | Merge Order editor for joins; joins still use the current selection order | S5/S10 |
| `tools.ocr` | Formats & Editors | on | OCR searchable PDF presets, OCR language controls, subtitle picture OCR, Clean automatic OCR scanning; Apple Vision/Tesseract engine rows stay only if another enabled feature needs them | S7/S9/S11 |
| `engines.optional` | Engines | on | Optional engine management UI and CLI install/remove commands; optional engines are treated as unavailable (bundled engines only), with an honest "optional engines turned off" reason. Installed engine files stay on disk, not deleted | S7 |
| `watchFolders` | Automation | on | Watch Folders list, rules editor and running watchers; rules are kept but paused; CLI `aster watch` refuses | S12 |
| `browserDrops` | Automation | on | Link/file-promise drop handling on Conversions window and its downloader; direct local file drops still work | S12 |
| `phoneBridge` | Automation | on | Phone Bridge menu/window/settings; any active listener stops and device tokens are revoked | S13 |
| `ai.enabled` | AI | on | All AI rows below, AI presets/editors, local-server settings, AI engine entries; helper blocks; engines already installed stay but are listed as blocked | S13 |
| `ai.translate` | AI | on | Translate presets, document/book/caption translation options and settings | S13 |
| `ai.captions` | AI | on | Caption/transcribe presets, Whisper engine entry and caption translation options (translation also needs `ai.translate` and `ai.enabled`) | S13 |
| `ai.upscale` | AI | on | Upscale editor/engine/models, upscale preset options | S13 |

#### Complete toggle count

General/entry 8 + donut/feedback/history 13 + field toggles 12 + families 18 + output/presets 7 (4 output + batch + 2 preset toggles) + editors/engine-management 20 (19 editors/tools + `engines.optional`) + automation/AI 7 (3 automation + 4 AI) = **85 toggles** (1 master + 84 child/field/family toggles), all default on. `settings.exportImport` is counted in General. No hidden feature gates exist outside this list; future Filee features must add a row here, or be listed under section 10 as not ported.

### 6.4 What turning features off looks like in the UI

- **Master off:** Settings ▸ Conversion shows only the master switch (off), a short explanation, and the always-visible controls: Reset to Defaults, Turn Off All Conversion (one click, master and every child off) and Turn Off Master Only (keep my choices). All other sections, toolbar Convert, File/context Convert items, status indicator, ring, Finder Service, helpers, watchers and Phone Bridge disappear or stop. The Window ▸ Conversions item is disabled. Existing CLI returns exit 2 with "Conversion is turned off in Aster Settings." History, presets and engine data remain on disk, and the Settings page shows links to Reveal Data Folder / Remove Managed Engines.
- **Child toggle off:** the row stays visible (off) with a reset-to-on control; its commands, slices, menu items, settings sub-rows and jobs are removed immediately. A tooltip under each row states the consequence. No hidden half-working UI remains.
- **Changed defaults:** Switching the modifier away from Option immediately restores Option-copy for normal drags. Choosing Command or Shift repurposes that modifier at drag-start; the picker labels state this, and turning `entry.dragGesture` off restores all normal drag modifiers. Switching `ui.progressRing` off removes the cursor ring, not the effect on selection or history.
- **Managed-off:** row is disabled with a lock glyph and "Managed by your organisation". Clicking does nothing; tooltip names the policy key.

### 6.5 Reset, one-click off, and data actions

In Settings ▸ Conversion ▸ General, and in the Conversions window gear menu:

| Action | Effect | Does not do |
| --- | --- | --- |
| **Reset Conversion Settings to Defaults** | Sets all 85 toggles on and restores the options in section 6.6 to defaults (modifier Option, donut look defaults, language System, queue limits defaults). Managed policy still applies. | Does not delete custom presets/profiles, history, watch rules, engine copies or managed engine files |
| **Turn Off All Conversion** (one-click off-all; always visible) | Sets the master switch **and** every child toggle off. All conversion surfaces vanish in one click; turning the master on later starts from all-off. If jobs are active, a confirmation first explains that they will be cancelled. | Does not delete files, history, presets, engines or toggle choices |
| **Turn Off Master Only (Keep My Choices)** (always visible) | Sets only the master switch off and keeps child choices for when conversion is turned back on; confirmation only if jobs are active. | Does not delete files, history, presets, engines or settings |
| **Reset Presets and Donut Profiles…** | Replaces custom presets and profiles with built-ins after confirmation; history untouched | Does not change settings toggles or engines |
| **Clear Conversion History…** | Deletes persisted history; active jobs unaffected | Does not delete output files |
| **Remove Managed Engines…** | Deletes only engines Aster/helper downloaded into its own directory, refusing engines in use; lists sizes first | Does not delete user copies, Homebrew/system copies, presets, outputs |
| **Reveal Conversion Data / Logs** | Opens Application Support/Caches folders in Aster | Does not expose Filee's original data folders |
| **Export / Import Conversion Settings…** | Writes/reads `.asterconversion` JSON bundle: toggles, options, custom presets, donut profiles. Import validates schema, shows a diff summary, and never enables AI/engine installs blocked by policy. | Excludes history, watch rules, engine paths/downloads, Phone Bridge state, secrets and machine-specific paths |

All three actions are always visible in Settings ▸ Conversion ▸ General and in the Conversions gear menu; a dialog never hides the choice between turning all toggles off and turning only the master off. `Reset Conversion Settings to Defaults` is available even when master is off. Imported settings do not silently start any install, watcher or network listener; those actions remain explicit.

### 6.6 Behaviour and option defaults (not availability toggles)

These are values, not on/off feature switches. They preserve Filee's default behaviour unless a safety reason requires a stricter Aster default.

| Option | Default | Notes |
| --- | --- | --- |
| Gesture modifier | Option (`⌥`) | Choices: Option, Command, Shift. Control is not offered (macOS treats Control-click as a secondary click). Choosing Command or Shift repurposes it at drag start; turn `entry.dragGesture` off to restore normal drags. Late modifier not supported |
| Drag threshold | 4 pt | Matches existing icon/gallery drag threshold and Filee's default |
| Default output location | Same folder as source | Choices: Same folder, Subfolder (`converted`), Custom folder, Ask Every Time (app only) |
| Subfolder name | `converted` | Supports `{name}`; sanitised |
| Default name pattern | `{name}` | Tokens and rename steps as in section 2.5 |
| Default collision | Rename (`name (2).ext`) | Overwrite and Skip available when `output.collision` is on; source is never a target |
| Replace original / Trash original / Only if smaller / ZIP result / Keep dates / Move instead of copy | Off | Per-preset opt-ins available only when `output.originalHandling` is on; watch/CLI/browser rules as Filee (never replace/trash originals; CLI disables these) |
| Image metadata / colour profile | Keep / keep | Per-preset strip options |
| Zip geospatial results | Off | Global override and per-preset option |
| Keep file dates (global override) | Off | Per-preset Keep dates |
| Preset `Ask every time` (save panel / password / compression / ISO label / DVD title) | Off per preset unless built-in says otherwise | Built-ins such as Split PDF, Compress PDF, ISO prompts keep Filee's prompt flags |
| PDF editable slides | On | Off = picture per slide |
| Marked-frame export | One PDF | In the Clip editor, export all marked video frames as one PDF or a folder of PNGs next to the video; the choice is remembered, matching `FrameExportAsPdf` |
| Network proxy | macOS system proxy | Engine, gallery and browser-drop downloads use URLSession / macOS system proxy; Filee's custom HTTP/SOCKS proxy field and credentials are not ported (section 10.2) |
| Media crossfade | On | Slideshow only |
| Image parallelism | Auto | Choices 1/2/4/8/16; Filee ImageMemoryGate memory check remains |
| Donut radius / hole / opacity | 150 pt / 0.42 / 0.96 | Controls under Donut ▸ Appearance |
| Donut captions | On | Second-line output hint |
| Group ring scale / spread | 1.0 / 1.0 | Ranges 0.75–1.5 / 1–3 |
| Flip key / wheel | Tab (Shift-Tab reverse) / On | Fixed key; wheel can be off |
| Progress ring style / display time | Arc / 5 s | Also 60-tick style; 5/10/15 s or Always |
| Reduce motion | Follow system | Override: always reduce |
| Donut language | System | System + 24 Filee languages for conversion UI when `ui.localization` is on |
| Appearance | Follow system (light/dark, accent) | Donut uses system accent by default; Filee's custom accent swatches are optional in Donut ▸ Appearance |
| History limit | 200 | 50–2000; history off = no persistence |
| Engine priority | Filee's order: magick, pdfium, pdfsharp, rhwp, unhwp, markdown, spreadsheet, ooxml, hwpx-writer, docx-writer, pdf-text, pdf-slides, email, data, vector, icns, font, cad, model3d, geo, archive, ebook, subtitle, wic, ffmpeg, pandoc, ghostscript, calibre, libreoffice | Reorderable in Engines; written via `engines.setPriority` |
| LibreOffice routing: slides / documents / sheets / HWP | On / Off / Off / Off | Preserves Filee defaults; visible under Engines when LibreOffice is usable |
| Whisper extra arguments | Empty | Blocked flags for output/language/model as Filee |
| AI server | Ollama, empty OpenAI-compatible URL, preferred model empty, timeout 2 min | Loopback/private local addresses only; cloud models blocked |
| Browser downloads folder | Downloads | User-chosen folder; keep-only-converted off; allow local network off |
| Watch settle time | 5 s on macOS (Filee macOS default; CLI `--settle`) | Wait for size-stable/readable file; skip temp/output/link |
| Queue limits | 2 standard, 1 heavy, 16 GiB/job, 32 GiB total, 2 GiB free floor | Section 4.4; Advanced settings |
| Format fields | All 12 on | Deliberate change from Filee fresh install (11 off, Developer on) |
| `engines.json` distribution policy | bundled / managedDownload / detectOnly per section 3.7 | Controlled by manifest and legal sign-off |

### 6.7 Filee feature parity ledger

Every feature from section 2.6 maps to one of: helper conversion, native surface, or explicit omission in section 10.

| Filee feature area | Aster implementation | Control | Slice |
| --- | --- | --- | --- |
| Core format conversions (all 18 families) | Helper `convert.start` via Filee engines/routes | `enabled` + family toggles + field toggles | S2, S7, S9 |
| Built-in presets, groups and merge/split/compress/slideshow/ringtone/Live Photo/frames-to-video etc. | Helper preset payloads; snapshot lists them; native chooser/menus expose all; preset editor edits them | `family.*`, `batch.enabled`, `presets.custom` | S2, S5, S6, S9 |
| Preset editor (all option groups) | Native `PresetEditorView` driven by helper-returned schema + full JSON payload; validation via `presets.validate` | `presets.custom`, per-tool/family toggles | S5, S9, S11 |
| Preset gallery install/export/check | Native gallery client + helper validation; `/presets check` equivalent via `aster presets check` | `presets.gallery`, `presets.custom` | S12 |
| Donut, profiles, faces, groups, labels | Native `DonutRingView`/`DonutController` + `DonutGeometry` + helper/snapshot profile data | `entry.dragGesture`, `ui.flipFaces`, `ui.groups`, `ui.customProfiles`, `ui.appearance` | S3, S6 |
| Donut look/settings and live preview | Native Donut Editor and preview using real donut view | `ui.customProfiles`, `ui.appearance` | S6 |
| Fields filter | Native field toggles; snapshot field sets; CLI unaffected by field hiding | `ui.formatFields`, `ui.field.*` | S6 |
| Option/Ctrl drag, hold, chord, click, clipboard, excluded apps, any-app scope | In-app source gesture (Option default); menu shortcut; Finder Service; no global hook/clipboard hijack | `entry.dragGesture`, `entry.selectionShortcut`, `entry.finderService` | S3, S4 |
| Right-click / context menu | Aster pane "Convert to…" submenu; optional Finder Service | `entry.contextMenu`, `entry.finderService` | S2, S4 |
| Home, drop zone, recent conversions, staging list | Conversions window with drop zone, active jobs + history, retry, reveal, copy details; no separate Home/staging | `ui.history`, `ui.openConversionsOnFailure`, `browserDrops` | S4, S12 |
| Progress ring, cancel, toast/retry | Native ring panel + Conversions window + pane status; retry failed source subset | `ui.progressRing`, `ui.openConversionsOnFailure` | S3, S4 |
| Output location, naming, collisions, original handling, batch joins, safety | Helper `OutputPathResolver`/`FinalAllocator` + native UI and previews | `output.location`, `output.naming`, `output.collision`, `output.originalHandling`, `batch.enabled` | S5 |
| PDF Merge/Split/N-up/Compress/OCR/Clean scan/PDF-A/Flatten/finishing | Helper presets/engines; native prompt/studio sheets | `family.pdf`, `tools.pdfNup`, `tools.pdfFinishing`, `tools.ocr` | S2, S7, S9, S10 |
| Crop, Edit pictures, Hide, Annotate, Background, RAW Develop | Native canvases + helper `tool.*` preview/export | `tools.crop`, `tools.imageEdit`, `tools.hide`, `tools.annotate`, `tools.background`, `tools.rawDevelop` | S11 |
| Clean (PII detection/redaction/shrink targets) | Native UI + Vision/Tesseract boxes + helper apply; metadata strip | `tools.clean`, `tools.cleanPii`, `tools.ocr` | S11 |
| Metadata read/edit/remove | Native metadata table + helper/ExifTool backend | `tools.metadata` | S11 |
| PDF Sign, PDF page editor, PDF crop, PDF N-up studio, finishing | Native page grid/canvas + helper page/finishing operations | `tools.pdfSign`, `tools.pdfPages`, `tools.pdfNup`, `tools.pdfFinishing` | S10 |
| Spreadsheet Print Studio | Native sheet/region settings UI + helper layout/export | `tools.printStudio` | S10 |
| Clip, Crop video, split/cut, Merge order | Native AVPlayer preview/trim UI + helper FFmpeg export; sheet for merges | `tools.videoClip`, `tools.videoCrop`, `tools.mergeOrder` | S5, S10 |
| Trace, Live/Motion Photo, image sequences, slideshow, ringtone, MIDI, palettes, bio | Helper presets/options exposed in preset editor and chooser; no custom canvas | `family.*`, `tools.trace` where applicable | S9 |
| Engines page, first-run engine setup, status, install/update/remove, own copy, offline install, priority, LibreOffice/Whisper options | Native Settings ▸ Conversion ▸ Engines; helper `engines.*`; explicit-only downloads | `engines.optional`; AI policy blocks AI engines | S4, S7 |
| Watch folders | Native `WatchFolderService` + Settings rules + `aster watch` | `watchFolders` | S12 |
| Browser drag-in | Native Conversions drop zone + `BrowserDropService`; no background/global interception | `browserDrops` (+ local-network option off) | S12 |
| Filee Connect | Native `PhoneBridgeService` + window/web UI assets ported under MIT; explicit Start only | `phoneBridge` | S13 |
| Translate, Captions, Upscale | Helper backends + native settings/editors; local server/model handling explicit | `ai.enabled`, `ai.translate`, `ai.captions`, `ai.upscale` | S13 |
| What's New, onboarding, format request | Native conversion sheets/carousel; no growth feedback card | `ui.onboarding`, `ui.whatsNew`, `ui.requestFormat` | S4, S12 |
| Settings export/import, Reset, Off all | Native ConversionPreferences + `.asterconversion` bundle | `settings.exportImport`; reset/off actions always visible | S5 |
| Localization (24 languages), donut appearance/theme subset | Native conversion localization resources + donut look; Aster shell keeps its own design/language | `ui.localization`, `ui.appearance` | S6 |
| CLI | New `aster` executable using shared `AsterConversion`/helper | `entry.cli` | S8 |
| Update, tray, start-at-login, portable, global hook, Explorer/registry policy, Windows-only formats, Home/staging, feedback card, whole-app themes | Not ported or replaced; section 10 explains each | — | — |

---

## 7. Optional engine management

### 7.1 Manifest and discovery

`ConversionEngineDescriptor` comes from the generated snapshot (built from Filee's `engines.json` + `EngineDownloads.cs` at the pinned commit), with an Aster overlay for distribution policy, Homebrew guidance and display names. Each descriptor has: id, display name, description of what it enables, required converters, download size, installed-size estimate, version, minimum macOS, licence name + URL, source URLs, download kinds, SHA-256 pins (per component and platform), prerequisites (Perl for ExifTool, Vulkan/MoltenVK GPU for Upscayl, FFmpeg for Whisper captions, Java/H2Orestart absent on macOS), and `distribution: bundled | managedDownload | detectOnly`.

Discovery order (matching Filee, extended for UI):

1. **User-chosen copy** stored via `engines.setOwnCopy` (binary, app bundle, or folder such as ExifTool/Whisper). Validate it exists, is executable (or `.app`), reports a version where possible, and supports the needed converters. Show path and "Stop using my copy".
2. **Aster-managed copy** under `~/Library/Application Support/Aster/Conversion/filee/engines/<component>/`, installed from pinned upstream packages. This is the only copy Aster installs, updates or removes.
3. **Bundled copy** inside the helper (rhwp, 7zz, Magick, .NET libraries) — always `ready(bundled)`, never removable.
4. **System copy**: `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `/opt/local/bin`, `/Applications` and `~/Applications` for `LibreOffice.app` and `calibre.app`, plus optional `/opt/homebrew/opt/ffmpeg-full/bin`, `/opt/homebrew/opt/libreoffice/bin`, etc. GUI-launched apps do not inherit shell `PATH`, so probes use explicit absolute directories, never rely on `/usr/bin/env <tool>`. User-selected copies cover anything elsewhere. System copies are never modified or removed.
5. **Missing** — with an honest reason and next action.

Native `ConversionEngineService` performs fast filesystem/version probes at launch and after Settings closes, so the donut snapshot has usable availability without launching the helper. `engines.status` from the helper confirms real runnability (e.g. native dylib load, Perl, GPU, LibreOffice launch check) and is refreshed when the helper starts, after install/remove/own-copy changes, and on "Check Again". Probes never download and never run something that looks like an engine unless it is in the known locations or chosen by the user.

### 7.2 States and honest offline behaviour

| State | Meaning | Slice/row treatment |
| --- | --- | --- |
| `ready(bundled)` | Works offline out of the box | Enabled |
| `ready(managed)` | Aster-installed, verified | Enabled; card shows version/path/Remove |
| `ready(userCopy)` | User picked a valid copy | Enabled; card shows path/Stop using my copy |
| `ready(system)` | Found Homebrew/system/Applications copy | Enabled; card shows path and "Aster did not install this" |
| `outdated` | Version below the pinned/required version | Usable only if helper can work; card shows Update where allowed; slice reason says "Update <engine>" |
| `missing` | Not found, downloadable | Slice shown disabled with reason "Needs <engine>" and an info button opening Settings ▸ Engines to that card. Drop on a disabled slice never downloads; it shows the reason and stays open |
| `missing` | Not found, detect-only | Disabled; card shows the exact Homebrew command (e.g. `brew install ffmpeg`, `brew install ffmpeg-full` for HAP, `brew install ghostscript`, `brew install tesseract`, `brew install whisper-cpp`) with Copy, licence/source link and Check Again. Aster never runs the command |
| `needsPerl` | ExifTool present without Perl | Disabled metadata-write engine route; explicit "Install Perl or choose an ExifTool copy with Perl" message |
| `needsGPU` / `unsupportedGPU` | Upscayl binary present but Vulkan/MoltenVK path unavailable | Disabled upscale with reason; no fallback download |
| `unsupported` | Platform-specific component (e.g. H2Orestart/HWP via LibreOffice, WeasyPrint, Windows JXR/EMF/WMF) | Not listed as installable; format family notes the limitation |
| `installing(fraction)` | Explicit install running in engine helper | All slices requiring it stay disabled with "Installing <engine>…"; conversions using other engines continue |
| `failed(message)` | Install/probe failed; log path available | Retry / Remove partial files; slices show the failure reason |

**Never silent:** the app does not download an engine on launch, on first conversion attempt, on drop, from a watch rule, from the CLI, during onboarding, or in tests. The only install triggers are the user clicking Install/Update, choosing a preset package in first-run setup and clicking Continue, `aster engines install` typed by the user, or `aster engines download`. `engines.install` requires an explicit package id and, for managed downloads, the UI has already shown size, version, source and licence. No background auto-update of engines; updates happen when the user clicks Update, or when Aster's release pins a newer manifest and the card shows "Update available" (existing version keeps working until then unless the helper requires the new version).

Offline conversions continue with whatever is ready. If a required engine is missing, the result is a disabled item with a reason, never a failed partial output. The CLI uses the same state and prints e.g. `FFmpeg is not installed. Install it with Homebrew (brew install ffmpeg) or choose a copy in Aster Settings > Conversion > Engines. (exit 2)`.

### 7.3 Install, update, remove and offline import

- **Install (managedDownload):** engine helper asks the manifest for the exact upstream package, shows the licence and size in the confirmation, downloads to a staging folder with progress, verifies SHA-256 for every file against the pinned manifest, unpacks/accepted kinds (`zip`, `tar.gz`, `tar.xz`, `.dmg` via read-only `hdiutil attach -nobrowse`, `ditto` copy, detach), checks expected app/binary layout, verifies code signature for `.app` and Mach-O executables where the package is signed, sets executable bits, and atomically swaps into the managed folder. Failures leave the previous version intact. Never runs a package installer, never uses `sudo`, never edits PATH or shell profiles.
- **Own copy:** "Use my copy…" opens file/app picker; helper validates and stores the choice. This is the route for any detect-only tool.
- **Offline install:** "Install from Downloaded Files…" takes files/folder the user downloaded elsewhere. Each file is matched by expected name/size and SHA-256 before unpacking; unknown or modified files are rejected. "Save Download Files…" (or `aster engines download <id> -o <folder>`) fetches the pinned package plus a small manifest file on a connected machine; nothing is installed during download.
- **Remove:** only managed copies; refused while an engine lease is held or an active/queued job needs it; old version is kept if replacement fails. Never touches bundled, system, Homebrew or user copies. "Remove All Managed Engines…" lists sizes and removes each with the same guard. Turning `engines.optional` off never deletes files; it just makes optional engines unavailable.
- **Update:** pin bump comes with an Aster release; user clicks Update per engine. No silent engine update. Old version stays until new one verifies.
- **Security:** HTTPS plus SHA-256 for downloads/offline files; signature verification for signed packages; never strip `com.apple.quarantine`; downloaded executables live under Application Support, not inside the signed bundle; helper launches them by absolute path with a scrubbed environment (`PATH` set to standard system dirs, no user shell env) and no shell. Gatekeeper-blocked offline files must be approved by the user in System Settings; Aster does not bypass it. Logs record URL, version, hash and outcome, never credentials.

### 7.4 Engine card UI

Each card in Settings ▸ Conversion ▸ Engines (and in the compact "Optional Engines" area of conversion onboarding) shows: name, one-line what it enables, state dot + text (not colour only), version, source, installed size/download size, licence link, path (truncated middle), progress bar/detail when installing, and buttons valid for its state: Install / Update / Cancel / Remove / Use my copy… / Stop using my copy / Install from Files… / Save Download Files… / Homebrew command Copy / Check Again. The list is searchable/filterable by "Installed / Missing / All"; a summary line shows total managed disk use. AI engines (Whisper, Upscayl) disappear when `ai.enabled` or their AI toggle is off, and are blocked when managed policy disables AI. LibreOffice row expands to its route overrides. Engine priority is a separate reorderable list below (drag or Up/Down, keyboard accessible), persisted via `engines.setPriority`. The `engines.optional` off state replaces cards with a short note and keeps no install controls. Fresh engine status is never presented until a probe has completed; cards show "Checking…" rather than guessing.

### 7.5 macOS-specific engine notes

- **FFmpeg**: not downloadable by Filee on macOS. Detect `ffmpeg` on PATH/Homebrew/own copy. HAP and some pro formats need `ffmpeg-full`; standard Homebrew `ffmpeg` lacks tracker demuxers and HAP. The helper's FFmpeg route uses macOS VideoToolbox encoders when available. Missing FFmpeg disables video/audio/Live Photo/captions and HEIC writing as Filee does; images still convert.
- **Ghostscript**: not downloadable by Filee; AGPL-3.0. Needed for EPS/PS/AI, PDF/A, some PDF compression/greyscale routes. Detect-only in the initial policy.
- **Tesseract**: not downloadable by Filee; Apple Vision is preferred and covers supported OCR languages without any install. Tesseract only adds languages Vision lacks; detect-only.
- **Whisper**: no macOS package. Detect a user folder containing `whisper-cli` and a `ggml-*.bin` model; needs FFmpeg; treat as experimental and label it so. `ai.captions` off hides it entirely.
- **Upscayl**: Filee lists an `osx-arm64` zip, but it needs Vulkan/MoltenVK and is unverified. Keep it behind `ai.upscale`, label "Experimental on Apple Silicon", require explicit install, and do not bundle it. AGPL-3.0 requires legal review before a managed download button ships; default detect-only until then.
- **LibreOffice**: DMG installation is supported; H2Orestart and Java are not available in Filee's macOS package, so no HWP-through-LibreOffice route. "LibreOffice.app" can be user-copy or managed. TCC-protected source access must be hand-tested (section 4.6 / section 10).
- **calibre**: DMG with minimum macOS 14 is fine on Aster's macOS 15 baseline. GPL-3.0; initial distribution policy is detect-only.
- **Pandoc**: GPL-2.0+; detect-only initially. Works on macOS when present; no H2Orestart or WeasyPrint assumptions.
- **ExifTool**: Perl 5 script; macOS no longer ships Perl by default, so status must check for a Perl interpreter as well as `exiftool`. Managed download only if legal approves ExifTool packaging; detection and own-copy always available.
- **rhwp / 7zz / Unhwp / Magick**: bundled; no engine card install/remove, but a Diagnostics row may show their versions and licence notices.

---

## 8. `aster` command-line interface

Aster has no CLI today (`Package.swift` exposes only the app and `AsterCore`; `--ui-audit` is an app flag). Add a SwiftPM executable product `aster` from `Sources/AsterCLI`, linking `AsterCore` and `AsterConversion` only. It resolves the helper relative to its real executable path, so a symlink in `/usr/local/bin` points to the copy inside `Aster.app/Contents/Helpers/aster` and finds `../AsterConvert/AsterConvert` and `Contents/Resources/Licenses`. If run outside the bundle without a reachable helper, exit 2 with an install hint.

Installation: "Install Command-Line Tool…" in Aster's Settings/menu offers a symlink `/usr/local/bin/aster` (authorization prompt via macOS; no sudo in code) or a user bin folder already on PATH; it never edits shell profiles. `entry.cli` off makes conversion commands refuse even if a symlink exists; `help`/`version` still work. CLI reads effective settings from the `app.aster.files` defaults domain plus managed preferences. It must not bypass `enabled`, family/tool/AI toggles, `ai.enabled`, the output location/naming/collision/original-handling toggles, or engine policy. Tests inject an isolated defaults suite and data dir.

Commands mirror Filee where it makes sense:

| Command | Behaviour |
| --- | --- |
| `aster convert <paths…> (--to <format> \| --preset <id>)` | Convert files/folders/wildcards. Options: `--iso-filesystem joliet\|udf201`, `--iso-label`, `--password <pw\|->` (archive password; `-` reads stdin), `-o/--output <folder>` (relative to cwd or absolute; not limited to same-folder), `-r/--recursive`, `--sort name\|name-desc\|modified\|modified-desc\|created\|created-desc`, `-q/--quality 1-100`, `--merged-cells smart\|keep\|fill`, `--pages`, `--split-every`, `--split-parts`, `--overwrite`, `--skip`, `--keep-dates`, `--zip`, `--json`, `--quiet`. Interactive editor presets are refused unless they also exist as a headless export preset (`--preset` must be non-editor). |
| `aster watch <folder> (--to <format> \| --preset <id>)` | Foreground watch until SIGINT. Options: `-o`, `-r`, `--move-originals`, `--settle <seconds>`, `--keep-dates`, `--zip`, `--json`, `--quiet`. Uses native watcher + helper; respects `watchFolders`. Never prompts; encrypted archive fails with reason. |
| `aster formats [<format>] [--json]` | Registry from snapshot; for a format, includes `targets` now, `withEngines`, `needsEngines`, disabled reasons from current toggles/engine states. |
| `aster presets [list] [--json]`, `aster presets check <folder> [--json] [--quiet]` | Lists accessible presets; validates a preset/profile bundle using helper `presets.validate` (exit 0 valid, 1 problems, 2 folder missing). |
| `aster engines [--json]`, `aster engines install <id> [--from <path>…]`, `aster engines download <id> -o <folder>`, `aster engines remove <id>` | Status and explicit management; refuses when `engines.optional` or `entry.cli` is off, or managed policy forbids installs. Remove only managed copies. |
| `aster help [<command>]`, `aster version` | Usage and versions (Aster, helper, pinned Filee commit, protocol). |

Output contracts:

- `convert --json` emits progress/file events on stderr and one final JSON document on stdout: `{ok, jobId, outputs, items:[{source, state, error, errorKey, notices}], needsEngines, warnings}`. Human mode prints a concise progress line and final summary; `--quiet` prints errors only.
- Exit codes match Filee: 0 = nothing failed (skips count as success), 1 = some failed/cancelled, 2 = bad arguments/missing input/disabled feature/missing engine, 3 = nothing to convert (e.g. all inputs unknown/skipped as non-convertible before starting). SIGINT cancels the active job and cleans outputs, exit 1.
- Error keys are stable (`cli.usage`, `cli.not_found`, `cli.no_files`, `cli.unknown_format`, `cli.unknown_preset`, `cli.unknown_engine`, `cli.watch_failed`, `conversion.disabled`, `engine.missing:<id>`, `policy.managed_off`). Messages are plain English for scripts, not localized, like Filee's CLI.
- CLI never replaces/trashes originals. `Default` output means next-to-source; `-o` writes there. It does not open GUI windows, prompt for passwords, or install engines implicitly. Output flags follow their toggles: `-o` needs `output.location`, `--overwrite`/`--skip` need `output.collision`, and `--keep-dates`/`--zip` need `output.originalHandling`; when a toggle is off the CLI refuses that flag with exit 2 and `conversion.disabled`, never silently changing its meaning. With `output.collision` on, collision defaults to Rename.
- `aster watch --json` emits line events `{event: "started"|"file"|"stopped"|"error", …}` on stdout; SIGINT stops cleanly.

CLI tests (no network, no real helper) use a fake helper script/fixture executable and assert argument parsing, flags, JSON line framing, exit codes, settings/policy gates, and that read-only commands work with `entry.cli` off. macOS-only contract tests are skipped on Linux.

---

## 9. Delivery plan

### 9.0 Rules that apply to every slice

- Each slice ends with a buildable, runnable app. No slice leaves a toggle or menu item backed by nothing; a toggle appears only with the slice that makes it work.
- Tests never use the network, never download engines/models, and never require LibreOffice/FFmpeg/etc. installed on the test machine. `AsterCoreTests` (depends only on `AsterCore`) covers pure models, `ConversionSettingsStore`, `ConversionGestureTracker`, naming, geometry and queue math on Linux and macOS. `AsterConversionTests` (depends on `AsterCore` + `AsterConversion`, no app target) covers `ConversionPreferences`, `ConversionRunner`, `ConversionHistoryStore` and CLI contract tests on macOS with a **fake helper** executable written in shell/Swift that speaks the JSON-lines protocol and converts fixture files by copying/writing bytes. A separate opt-in `ASTER_REAL_HELPER_TESTS=1` job on macOS CI may run fixture conversions against the real bundled helper, but still no engine downloads.
- Tiny fixtures in `Tests/Fixtures/` (generated once, committed): 64×48 PNG, JPEG, GIF; 1×1 pixel PNG; 1-page text PDF and 2-page PDF with metadata; `hello.txt`, `notes.md`, `page.html`; small `table.csv`; minimal DOCX/XLSX/PPTX/HWPX; tiny SVG; ZIP with two text files; 1-second silent WAV; 1-second 160×120 H.264 MP4 (only for environments where it can be generated; skipped if absent); 3-line SRT; minimal TTF or a system-font copy is avoided — font fixture generated by a script; tiny GeoJSON; tiny STL. Fixtures contain no personal data.
- Every UI slice updates `UIAuditRunner` (screenshots/report) and the accessibility assertions for the surfaces it adds. CI budget is tight: audit work is incremental, not one giant pass at the end.
- Hand tests that need a clean Mac are marked **[Mac]**. "Clean Mac" means no Filee, no Homebrew FFmpeg/LibreOffice/etc., no Aster data folder.

### Slice 1 — Catalogue, core types, settings foundation

**Scope:** generated `conversion-catalogue.json` (formats, fields, engines, presets/profiles summary, route matrix); `AsterCore/Conversion` models, `ConversionSettingsKeys`, `ConversionSettingsStore` with default-true reads; `ConversionPreferences` wrapper with default-true reads; Settings ▸ Conversion shell with master switch, always-visible Turn Off All Conversion (master + every child off), Turn Off Master Only and Reset (no child toggle UI yet); placeholder-free master gate wired to nothing else. No helper launch.

**Files:** core types and tests; `Sources/AsterCore/Conversion/ConversionSettingsKeys.swift`, `ConversionSettingsStore.swift`; `Sources/AsterConversion/ConversionPreferences.swift`; `SettingsView.swift` third tab shell; `AppSettings.swift`, `AppCoordinator.swift`, `AppContext`; `scripts/check-catalogue.sh`; `Tests/Fixtures/` seed.

**Tests:** in `AsterCoreTests`: parse snapshot and assert counts (345 records, 200 writable, 20 profiles, 18 families, 12 fields, 190 built-in preset/group/editor IDs); defaults are all true for every declared toggle (85 rows); absent key reads true, stored false reads false; reset returns all true; `turnOffAll` clears master and every child; `turnOffMasterOnly` preserves children; managed policy merge. In `AsterConversionTests`: `ConversionPreferences` publishes changes on the main actor and forwards reset/off actions. Catalogue hash check. No network.

**Hand test [Mac]:** Settings opens, Conversion tab shows master on; turning it off/on changes nothing else in the app; Reset works; existing General/Storage settings unaffected.

### Slice 2 — Helper, first conversions (images, PDF, text) and accessible entry

**Scope:** build/bundle/sign `AsterConvert` and licence notices; JSON-lines client/process/worker pool/queue/engine leases/watchdog; helper engines for images/PDF/plain text/Markdown/HTML and HWPX output; snapshot availability; Conversions window minimal (active job, cancel, outputs, errors); pane context menu "Convert to…" with direct presets + accessible searchable chooser; result selection/reveal; pane status indicator; quit guard. Families live: images core, PDF core, text core, HWPX basic. Toggles that appear in this slice: master (from Slice 1), `entry.contextMenu`, `ui.revealResult`, `ui.openConversionsOnFailure`, the four family toggles; output location/naming/collision/original handling use fixed safe defaults until Slice 5. The Conversions window lists active and current-session jobs; persistent history, `ui.history` and its menu entry arrive in Slice 4. There is no ring yet (`ui.progressRing` appears in Slice 3); progress is shown in the window and pane status. The modifier gesture is not present yet, so Option-copy is unchanged.

**Files:** `helpers/aster-convert/*`, `scripts/build-helper.sh`, `scripts/sign-app.sh`, `Package.swift`, `AsterConversion/*`, core naming/plan tests, `ConversionCenter.swift`, `ConversionCoordinator.swift`, `ConversionChooserView.swift`, `ConversionsWindowController/View.swift`, pane/menu/workspace wiring, build scripts.

**Tests:** fake-helper protocol framing, request timeout, job events, cancel, worker crash/restart, lease scheduling, queue priority/heavy-alone, naming collisions (`a.png` → `a (2).png`), source-never-overwrite, temp cleanup, shared-defaults keys. Real-helper opt-in job on macOS CI (in the new pull-request test workflow, not the tag-only DMG workflow): PNG→JPG, TXT→PDF, PDF→PNG with fixtures, no downloads. Core geometry/catalogue still green.

**Hand tests [Mac]:** clean Mac: convert PNG, PDF and TXT via right-click and chooser; verify output next to original, selected in list/icons/columns/gallery; cancel a large fake job; quit guard; check app is notarised/stapled and helper launches under hardened runtime; TCC: convert a file in Documents/Desktop; inspect Application Support/Caches contain only Aster folders; no network activity on launch/drop.

### Slice 3 — Donut, Option-drag, progress ring

**Scope:** `ConversionGestureTracker`, source hooks in list/icons/columns/gallery, `DonutController/Panel/RingView/ProgressView`, `DonutGeometry` + multi-screen clamping, Option default modifier picker, hover/group sub-ring, Tab/wheel flip, Esc/Return/arrows, disabled slices with reasons, progress ring Cancel/Reveal and background handoff, VoiceOver announcements, Reduce Motion/contrast. Donut shows only profiles/families available after Slice 2 (images/PDF/text/office/HWPX/mixed), with all other families absent until later slices so no slice is dead.

**Files:** `Sources/AsterCore/Conversion/DonutGeometry.swift` + tests, `Sources/AsterCore/Conversion/ConversionGestureTracker.swift` (pure, custom point type), `DonutController/Panel/RingView/ProgressView.swift`, `FileViews.swift`, `ColumnBrowserView.swift`, `GalleryView.swift`, `FilePaneViewController.swift` gesture wiring, `ConversionPreferences` modifier binding, audit hooks + strings.

**Tests:** in `AsterCoreTests`: geometry grid over virtual screens/cursor positions for no-overflow; hit tests at slice centres/boundaries/hub/groups; 12-slice max; label fit; profile selection order; gesture state machine thresholds, modifier release, cancel, flip, group delay. In `AsterConversionTests` with fake helper: lease-backed progress monotonic. Fake-helper Option-drag audit flows in all four views; normal drag copy/move regression checks; the existing 390 pt layout row and drag matrix still pass.

**Hand tests [Mac]:** Option-drag single and multiple files in all views; near menu bar/Dock/all four screen corners; two screens with different scale, negative-origin screen; Tab flips faces; hover group and drop sub-slice; drop disabled slice; Esc/outside cancels; release Option cancels; Option+drag no longer copies while gesture on; set modifier to Command (or Shift) and verify Option-copy for normal drags returns while Control-click context menu and normal drag/drop still work; turn the gesture off and verify Option-copy and Command-move are fully restored; VoiceOver announcements; Reduce Motion.

### Slice 4 — Menu, toolbar, shortcut, Finder Service, onboarding, history, audit base

**Scope:** File ▸ Convert To / Convert Selection…, toolbar Convert item, ⌃⌥Space shortcut, Finder Service `NSServices` + handler, Conversions window menu items, first-use conversion onboarding (explains built-in vs optional engines, no silent install), history UI (persistent, limit, clear), failure auto-open, quit guard, Undo newly-created outputs, UI audit section for conversion. Toggles: `entry.menuAndToolbar`, `entry.selectionShortcut`, `entry.finderService`, `ui.history`, `ui.openConversionsOnFailure`, `ui.onboarding`.

**Files:** `MainMenuBuilder.swift`, `WorkspaceWindowController.swift`, `AppDelegate.swift`, `Info.plist`, `OnboardingView.swift`, history store/view, `UndoService` registration in coordinator, `UIAuditRunner.swift`.

**Tests:** menu validation with selection types (files, folders, virtual saved search, empty); shortcut conflict handling; history persistence/limit/corrupt file recovery (`*.broken`); undo registers only for newly created outputs and does nothing for overwrite/replace; Finder Service handler with fake pasteboard URLs; audit report schema. Hand test [Mac]: Finder Quick Action/Services in System Settings, cold launch via Service, shortcut, toolbar overflow at narrow width, first-use sheet on clean Mac, history across relaunch.

### Slice 5 — Output rules, batch joins, presets and editor

**Scope:** full `ConversionOutputRule` UI (same/subfolder/custom/ask, name pattern, rename steps with live preview, collision policies, keep dates, only-if-smaller, ZIP result, replace/trash original, move-instead-of-copy), batch selection and mix handling, merge PDF/images/archives and other join presets, Merge Order editor for joins, prompt sheets (password, compression, ISO label/filesystem, page split, etc.), built-in preset library, native Preset Editor for all option groups (schema-driven + validated payload), custom presets, preset import/export, conversion settings export/import, Reset Presets/clear history actions. Restriction: only families already present can be selected; editor shows options for available families.

**Files:** naming/rule code + output sheets, `PresetEditorView.swift`, preset library/inspector, `PresetGalleryService` import/export local, `ConversionPreferences` export/import, `MergeOrder` sheet, ask sheets; preset snapshot tests.

**Tests:** token/rename-step matrix, 255-byte names, sanitisation, batch reserved names, collision Rename/Overwrite/Skip, source protection, replace-original refused when fake helper reports Trash failure, output-only-if-smaller notice; preset round-trip equality, validation errors, export/import schema/diff; join-order logic. No real Trash in unit tests: inject trash closure.

**Hand tests [Mac]:** drag 3 mixed images, convert to PNG with custom suffix and subfolder; collisions against existing files; overwrite preserves pre-existing target on induced failure; replace original moves source to Trash only on success; cancel removes only job-created files; merge order keyboard/drag; Trash failure notice; preset editor for image/PDF joins; export/import settings on a second user account/fresh defaults.

### Slice 6 — Donut customization, fields, appearance, localization

**Scope:** Donut Editor (profiles, drag reorder, front/back, groups, max 12, icon picker, labels, live preview), custom profiles, flip faces/wheel setting, group toggles, all 12 field toggles + `ui.formatFields`, full 20 built-in profiles (using only currently available families; future families appear as slices land), donut look controls (radius/hole/opacity/captions/group scale/ring style/display time/Reduce Motion), conversion-UI localization for the 24 Filee languages with System default, language picker, RTL handling for conversion UI. Aster shell remains English/own design.

**Files:** `ConversionDonutEditorView.swift`, preview window, profile CRUD RPC, appearance views, localization resources, label layout code; profile tests.

**Tests:** profile selection/order/matching, max-slice validation, group cannot nest/max 6, label layout for long/RTL strings, field visibility rule (every field off → hidden from pickers but recognized), appearance clamping, localization key completeness across 24 locales for conversion strings, snapshot of each built-in profile face counts ≤ 8/12.

**Hand tests [Mac]:** edit profile by drag, add group and sub-slices, preview matches real donut; turn fields off and verify hidden formats while CLI still converts; switch each language and check clipped/wrapped labels; RTL layouts in chooser and settings; opacity/ticks/ring timing; invalid profile rejected.

### Slice 7 — Optional engine management and engine-backed routes

**Scope:** Settings ▸ Engines UI, status cards, priority reorder, own-copy picker, managed install/remove/update, offline install/save files, Homebrew guidance + Check Again, cancellation, install helper separation, licence display, errors/logs, managed `DisableEngineInstall` policy, option toggles, `engines.optional` off path. Detect, install and show status for every optional engine with a macOS package or user copy: LibreOffice, Pandoc, calibre, ExifTool (when Perl present), FFmpeg, Ghostscript, Tesseract. Wire engine-backed routes only inside families already live after Slice 6 (images, PDF, text, HWP, plus S6 additions), for example LibreOffice PDF→DOCX and Ghostscript PDF/A/EPS/PS. FFmpeg, calibre, subtitle and other engine routes stay hidden by their family gates until Slices 9–11 make those families live; detecting an engine never lights up a family before its slice. AI engines appear only as "managed by AI features" (not installed here; completed in Slice 13).

**Files:** `ConversionEngineService.swift`, `ConversionEngineSettingsView.swift`, engine cards, manifest overlay, own-copy UI, helper `engines.*`; localized guidance strings.

**Tests:** state-machine tests with temp directories and fake binaries; discovery order own → managed → bundled → system; never removes user/system copy; refuses remove during lease; SHA mismatch/offline wrong file rejected; DMG handling mocked (no hdiutil in unit tests); no download without explicit `install` call; policy gates; availability reasons include package name. Hand test [Mac]: clean Mac shows FFmpeg/Ghostscript/Tesseract as missing with Homebrew guidance; install LibreOffice from managed DMG (signature, progress, cancel, remove); own copy picker for FFmpeg; offline install with hash check; after install, PDF→DOCX (LibreOffice) and PDF/A or EPS (Ghostscript own copy) enable in the already-live PDF family, while video/audio slices stay absent until Slice 9 even when FFmpeg is detected; engine-helper crash during install leaves old state intact; TCC source read through LibreOffice `.app`.

### Slice 8 — `aster` CLI

**Scope:** new `AsterCLI` target and `aster` executable, install command, commands in section 8 (`convert`, `watch`, `formats`, `presets`, `presets check`, `engines`, `help`, `version`), JSON and human output, exit codes, settings/policy gates, bundled `Contents/Helpers/aster`, build/sign wiring. Toggles: `entry.cli`, `engines.optional`, AI/family gates.

**Files:** `Sources/AsterCLI/*`, `Package.swift`, `ConversionRunner` reuse, `scripts/build-app.sh`, packaging tests.

**Tests:** argument parser table (all flags, bad values, conflicting `--to`/`--preset`); JSON framing on stderr/stdout; exit code 0/1/2/3 with fake helper; SIGINT cancel; `entry.cli` off refusal; master/family/AI/policy off refusal; `engines install/remove` gate; `formats --json` targets/withEngines/needsEngines; `presets check`; wildcard/folder recursion. No network/downloads. **Hand test [Mac]:** install symlink, run from Terminal with zsh and a sanitized PATH; convert via preset with `--json`; pipe password via stdin; watch folder (macOS 15); install/remove engine via CLI after explicit consent; verify CLI cannot bypass toggles; symlinked binary still finds helper.

### Slice 9 — Remaining format families (headless)

**Scope:** enable all remaining built-in conversion families through helper: documents/office/email/backups, HWP/HWPX routes (rhwp/Unhwp), spreadsheets (incl. table extraction), presentations, full text/markup matrix, data/palettes/bio/MIDI/FCPXML, e-books (built-in + calibre), video/audio (FFmpeg required), subtitles incl. extraction and picture OCR, archives/disc/package readers + ZIP/7Z/TAR/ISO/GMA creators, vector/diagrams/embroidery/EPS-PS, CAD/Gerber/G-code, fonts, 3D models + image-to-3D, geospatial + raster maps, special inputs (P7M, WBK/BAK, EXE/DLL icons, DICOM, FITS, HGT, CAL, LIVP/INSP, textures, ANI/MNG, HLS, etc.). All 20 donut profiles now complete where engines are ready; disabled slices carry exact reasons. `tools.trace` presets, sequence-to-video, slideshow, Live/Motion Photo, ringtone, PDF compress/split/flatten/PDF-A/greyscale/OCR presets, clean scan, etc. are exposed as presets/groups here (their native editors come later). Add `presets`/schema UI for all options and CLI/chooser access.

**Files:** mostly generated snapshot + availability gating + chooser/menu grouping + preset editor sections + tests; no new editor windows. Helper-side capability wiring and snapshot regeneration; minor chooser search/category polish.

**Tests:** per-family availability matrix with fake engine states (bundled on/off, optional missing/ready); snapshot route matrix completeness; preset listing/editing for every built-in; no untranslated/missing preset key; fixture contract conversions on macOS real-helper CI for offline families (PNG/PDF/TXT/HWPX basics already; DOCX/XLSX/CSV/SVG/ZIP/SRT/GeoJSON/STL fixtures as available); engine-dependent families tested with fake helper and absence reasons only (do not require FFmpeg/LibreOffice in CI). **Hand test [Mac]:** run a representative file per family from each donut profile on a clean Mac; verify built-ins convert without FFmpeg/LibreOffice; verify missing engines grey out the right slices with package names; install FFmpeg own copy and run a 5-second MP4→GIF/MP3; HWP round-trip via rhwp; archive extraction/collision safety; geospatial warning notices.

### Slice 10 — Media and document editors

**Scope:** native editors with helper sessions: Merge Order (if not fully in S5, finish per-type options), Clip video (AVPlayer preview, trim range, exact vs fast, marked video frames with time/note/caption and export as one PDF or a PNG folder, default PDF) and Crop video (frame/ratio crop), PDF Sign (draw/type/photo signature, pages, ink, placement, warnings, `_signed`), PDF page editor + PDF crop overlay, PDF N-up/Print Studio and finishing UI, Spreadsheet Print Studio. Toggles: `tools.mergeOrder`, `tools.videoClip`, `tools.videoCrop`, `tools.pdfSign`, `tools.pdfPages`, `tools.pdfNup`, `tools.pdfFinishing`, `tools.printStudio`, `tools.ocr` where UI needs it. Missing FFmpeg disables clip/crop with reason; missing OCR engine disables searchable PDF OCR while Vision still works. Slice stills and marked-frame PDF export work without FFmpeg when the source frames are already extracted; Clip and Crop video require FFmpeg.

**Files:** `Editors/PDFSignView.swift`, `PDFPageEditorView.swift`, `SpreadsheetPrintStudioView.swift`, `VideoClipCropView.swift`, `MergeOrderView.swift`, related controllers and helper session methods; prompt sheets for DVD, pages, compression, ISO remain from S5. `ConversionToolSession.swift`.

**Tests:** pure edit models (page order/crop rects/N-up layout math, print studio page math, trim/crop rect clamping in source dimensions, signature placement transforms); helper session encoding and preview request coalescing; cancel closes session and cleans temp previews; no output until explicit Save; `_signed` naming; source never replaced. Fake helper returns proxy PNG/PDF. Hand tests [Mac]: real PDF with encrypted file, existing certificate signature warning; sign and verify output opens + original untouched; page reorder with multi-select; Print Studio preview matches exported PDF pages; crop video with AVPlayer preview and short 1-second MP4; exact vs fast cut audio sync; cancel mid-preview; PDF crop overlay.

### Slice 11 — Image, privacy and metadata editors

**Scope:** native Crop (incl. perspective for photos), Edit pictures, Hide (pixelate/blur/black box), Annotate, Add background, RAW Develop (sliders, before/split/after, same-for-all, save to preset), Clean (auto Vision/OCR + manual boxes, PII detectors, redaction, metadata strip, shrink targets), Metadata table (ExifTool read/edit/remove location/all; read-only/caveats), Trace options (from S9) polished. Toggles: `tools.crop`, `tools.imageEdit`, `tools.hide`, `tools.annotate`, `tools.background`, `tools.rawDevelop`, `tools.clean`, `tools.cleanPii`, `tools.metadata`, with `tools.clean`+`tools.cleanPii`+`tools.ocr` coupling; off states hide the matching Clean detectors or editor.

**Files:** `Editors/ImageCanvasView.swift` (shared crop/hide/annotate/sign primitives), Crop/Edit/Hide/Annotate/Background/RAWDevelop/Clean/Metadata views and models; Vision OCR adapter in AsterConversion (or helper returns boxes); ExifTool reads through helper. No custom ML models for Clean; only Vision/Tesseract and local pattern checks.

**Tests:** pure coordinate transforms for zoom/fit/crop/annotation boxes; redaction rectangles cover exactly the intended source pixels; PII detector pattern/Luhn tests with synthetic text; Clean never claims PDF text redaction (metadata-only notice); shrink target fallback notice; RAW slider state and preset round-trip; metadata read-only flag, remove-location mapping; helper errors. Hand test [Mac]: high-DPI and rotated photos; crop ratios/perspective; annotation undo/redo/save & next; Clean on screenshot with fake PII (never real data); PDF Clean notice; ExifTool missing state; RAW with bundled sample, before/after; verify outputs keep expected ICC/EXIF per options.

### Slice 12 — Automation and network-adjacent features

**Scope:** Watch folders (service, UI, FSEvents/DispatchSource, rule editor with pattern/rename preview, status, history tagging, originals keep/move, subfolders, loop guard, settle 5 s, retries, never prompt/replace/trash); browser drops (URLSession downloader with SSRF/local-network gate, limits, Conversions drop area, save-only-converted, Downloads default); Preset Gallery client + install/export/validate; Request this format link; What's New conversion carousel. Toggles: `watchFolders`, `browserDrops`, `presets.gallery`, `ui.requestFormat`, `ui.whatsNew`.

**Files:** `WatchFolderService.swift`, `WatchFoldersSettingsView.swift`, rule editor; `BrowserDropService.swift`, drop area; `PresetGalleryService/Views`, gallery export; `WhatsNewView.swift`, format request helper.

**Tests:** watch trigger/settle/skip temp/skip output/loop-guard/retry-once/include-exclude/relative subfolder logic with temp dirs and injectable clock; downloader URL validation against file/localhost/private IP/DNS-rebind/redirect/timeout/size, no cookies; gallery JSON validation and reject/disable unsafe presets (AI/engines/network instructions unknown fields), export round-trip; What's New once-per-version marker. No live network in tests (local in-process HTTP fixture on loopback only for downloader parsing, no external hosts). Hand tests [Mac]: watch folder with new images and subfolder; moving originals to `originals/`; disable rule stops; browser drag a small image URL from Safari into Conversions window; reject localhost URL with option off; preset export then import on clean defaults; gallery offline/unreachable error; What's New after version bump.

### Slice 13 — AI features, Phone Bridge and managed policy

**Scope:** AI settings and master/child toggles; Translate (local Ollama or local OpenAI-compatible server, Test Connection, model list, timeout, cloud model refusal, document/book/caption presets); Captions (Whisper own-copy folder + model, spoken language, translate/keep original, FFmpeg check); Upscale (NCNN models, custom model import checksum, scale/tile/format, on-demand model download only via explicit user action, experimental Apple Silicon label); AI engine rows in Engines; managed policies (`DisableConversion`, `DisableAiFeatures`, `DisableEngineInstall`) read via `ManagedPolicy`, enforced across UI/helper/CLI, policy banners. Phone Bridge (Filee Connect equivalent): native Network.framework HTTP/WebSocket server bound to private LAN only, QR + rotating PIN, per-IP rate limit, bearer device tokens, disconnect devices, quick notes + clipboard both ways, shared folder upload/browse/preview/ZIP streaming, live WebSocket sync, 2 GB quota / 500 MB per upload / 64 KB non-upload body, neutral storage names + quarantine on received files, ephemeral wipe on start/end, explicit Start only, ported mobile web assets with MIT attribution. `ui.whatsNew`/onboarding copy for these features updated. **Open legal gate:** managed-download buttons for GPL/AGPL engines (Pandoc, calibre, upscayl, FFmpeg/Ghostscript if added) stay `detectOnly` until sign-off; UI works with own copies.

**Files:** `TranslationSettingsView`, `CaptionOptionsView`, `UpscaleView`, `AIModelManager`, `PhoneBridgeService.swift`, `PhoneBridgeWindow/Views`, web assets under `Sources/Aster/Resources/PhoneBridge/`, `ManagedPolicy.swift`; helper AI/tool methods; tests.

**Tests:** policy merge/precedence and UI disable; local-address validation (only loopback/private/local, reject cloud/redirect-to-public); AI off also hides engine rows/CLI; caption/translation availability matrix; upscale model manifest checksum/custom model validation; Phone Bridge auth state machine with injected clock/random: QR single-use, PIN rotation/lockout after 5 attempts, token rejection in query, Host/Origin checks, quota reservation concurrency, body limits, path traversal/neutral storage, session wipe; ZIP streaming under quota with fixture; no external network in tests (bind loopback only for server tests). Hand tests [Mac]: Start Phone Bridge and pair from an iPhone/Android on same Wi-Fi, notes/clipboard both ways, upload/download/preview/ZIP, disconnect and verify token fails, verify no listener after toggle off/quit, firewall prompt handling; local Ollama translate small document; Whisper own copy on 1-second WAV; upscale tiny PNG if Vulkan available; managed policy via `defaults`/profile test account; clean-Mac AI engine empty states.

### Slice 14 — Hardening, parity sign-off and release

**Scope:** performance and memory tuning against section 4.4; large-file runs; crash/cancel stress; helper circuit breaker; TCC testing for every child engine; signing/notarisation/stapling automation; licence/notices audit; full UI audit matrix & VoiceOver pass; accessibility labels; localisation completeness; docs/README/roadmap updates; parity checklist against section 2.6 with every row verified or explicitly listed as omitted; cleanup of dead code/flags; release notes. No new feature scope unless needed for parity.

**Files:** build scripts/workflows, `UIAuditRunner`, tests, docs/README/roadmap, `Contents/Resources/Licenses`, `Packaging/Info.plist`, performance fixtures/scripts (large files generated locally, not committed).

**Tests:** full `AsterCoreTests` + `AsterConversionTests` with fake helper; opt-in real-helper macOS CI fixture matrix; UIAudit all layouts/drag rows plus conversion rows, zero constraint conflicts; catalogue check; signature/notarisation check; licence presence; no test accesses network or downloads engines. **Hand tests [Mac]:** clean Mac first launch; upgrade from previous Aster; Gatekeeper first launch of a quarantined download; notarised DMG on a second Mac; TCC prompts on Documents/Desktop/Downloads/removable/network volume for direct files and child engines; large 4K/long video cancellation and memory/disk limits; 390/600/1280/1600 frames; VoiceOver-only conversion flow via chooser; every toggle off/on; one-click off; Reset; managed policy; full parity checklist sign-off.

### 9.1 Definition of done for the programme

- Every toggle in section 6.3 exists, defaults on, is covered by a test, and its off state removes the corresponding UI/acceptance.
- Every format/family in Appendix A is either reachable when its required engines are ready, or shown disabled with a truthful reason. No format counted as supported if its only route is Windows-only.
- The donut works in all four views, on multi-screen and at screen edges, with keyboard and VoiceOver alternatives; normal drag/drop copy/move still passes all existing tests and hand checks.
- Nothing downloads silently. Tests run offline. Clean Mac gets built-in conversions and honest missing-engine states.
- Signing, notarisation, licences and TCC have been exercised on a Mac; this Linux review is not a substitute.

---

## 10. Risks, open questions, and what is not feasible or not worth it

### 10.1 Not feasible on macOS (as Filee does them)

| Filee item | Why it does not work on macOS | Aster response |
| --- | --- | --- |
| WIC JPEG XR (`jxr`, `wdp`, `hdp`) | Windows Imaging Component codec; bundled ImageMagick has no fallback | Show the input as unsupported on macOS; do not advertise JXR conversion. WIC engine row is absent |
| GDI+ EMF/WMF routes via ImageMagick | Filee's Magick path for EMF/WMF depends on Windows GDI+; LibreOffice may convert some EMF/WMF only when installed | Treat EMF/WMF as best-effort via LibreOffice if detected, otherwise unsupported with a truthful reason; no Windows-style promise |
| Windows OCR | `Windows.Media.Ocr` does not exist | Apple Vision first (already in Filee), Tesseract only if the user has it |
| HWP via LibreOffice (H2Orestart + Java) | Filee's macOS LibreOffice package excludes H2Orestart and JRE; the Windows package includes them | Built-in rhwp/Unhwp cover HWP/HWPX; do not offer LibreOffice HWP import on macOS |
| WeasyPrint engine | No macOS package in Filee; Windows-only self-contained build | Use built-in HTML/Markdown→PDF routes; no WeasyPrint row on macOS |
| Windows Explorer / Windows 11 context-menu DLLs, Send To, Windows Clean verb | Shell COM/WinRT extensions | Aster context menu + optional macOS Finder Service; Clean is inside Aster only |
| Windows registry admin policy | `HKLM/HKCU\Software\Policies\Filee` is Windows-only | macOS managed preferences in `app.aster.files`, plus in-app toggles |
| MSI/EXE installer, portable marker mode, Start-with-system cleanup | Windows/Linux install model; macOS releases are DMG/app bundles; portable app translocation is unreliable | Standard notarised DMG; data in Application Support; settings export/import replaces portable data import |
| Anywhere / global gestures (SharpHook), late modifier, clipboard cleaning from any app, excluded-app list, Pause triggers | Requires Accessibility/Input Monitoring and a system-wide event tap, fights Finder drag/drop and other apps' Tab/click handling, and is a large permission/security surface | In-app Option-drag, in-app shortcut, Finder Service, CLI. No global hook, no Accessibility prompt, no excluded-app/pause UI |
| Hard Windows Job Object memory caps | Windows Job Objects have no direct macOS equivalent | RSS watchdog + cancel + process-group kill + ImageMemoryGate; schedule limits in section 4.4 |
| Mark of the Web (`Zone.Identifier`) | Windows attachment manager semantics | macOS quarantine attribute for Phone Bridge/browser downloads; no Zone.Identifier claims |
| Filee's app self-update and update check (`CheckForUpdates`) | Tied to Filee's bundle, release pipeline and quarantine stripping; Aster v0.4.0 has no in-app update checker or updater | Not ported. Users update Aster by installing a newer DMG; helper and app then update together. An update checker for Aster is a separate app-wide feature, not part of conversion |

### 10.2 Not worth porting (and why)

- **Embedding Filee.app or its Avalonia views.** Duplicate window model, permissions, settings, tray and updater; cannot match Aster's AppKit UI or accessibility. Helper-only reuse is the pragmatic boundary.
- **Porting Filee's 50 converters to Swift.** Years of work and permanent parity gaps. Native Swift conversion code adds value only later as a measured fast path; even ImageIO/PDFKit/AVFoundation cover a small subset and would need a second preset/naming/safety implementation.
- **Aster Home, drop-zone staging list and feedback prompt.** Aster is already a file manager: selection + Conversions window + history replace a second Home. The after-three-conversions feedback card is growth UI, not conversion capability.
- **Filee tray/menu-bar-only mode, hide Dock, start-at-login, close-to-tray and Pause global triggers.** These belong to Filee's app shell and global-hook model; not conversion features.
- **Filee's whole-app themes (Soft/Material You), UI scale, and translating the entire Aster shell into 24 languages before Aster has a localization system.** Aster keeps its native design; the donut/conversion UI is localized and has donut look controls. Localizing the full Aster shell is a separate programme.
- **Filee's custom HTTP/SOCKS download proxy (`AppSettings.Proxy`).** It exists so Filee's own downloads can use a proxy when GitHub is blocked. Aster's engine/gallery/browser downloads are native URLSession requests and follow the macOS system proxy; storing proxy URLs with credentials in Aster settings adds a secret-handling burden for little gain. Own-copy and offline engine install remain available behind restrictive networks.
- **Filee's updater, update check, installer, uninstall cleanup and portable import.** Aster v0.4.0 has no in-app updater or update checker; users replace the app from a new DMG. An update checker is a separate app-wide feature, and two updaters would risk corrupting the bundle.
- **Finder context-menu injection via plug-ins.** Deprecated/unreliable and needs separate entitlements; the `NSServices` Service and Aster's own context menu cover the workflow.
- **H2Orestart/JRE bundling, GDAL, Blender, ODA, FontForge or a native CAD/3D rewrite.** Filee's bundled engines already cover the formats; adding large native dependencies is not worth size/licence/complexity.
- **Cloud translation providers.** Filee deliberately blocks non-local servers/cloud models; Aster keeps local-only for privacy and should not add cloud AI.

### 10.3 Feasible but high-effort or high-risk areas

| Area | Risk | Mitigation / decision needed |
| --- | --- | --- |
| Helper build, signing and notarisation | .NET 10 runtime/JIT, ImageMagick dylib, native libraries, nested signing; failure blocks all conversions | Early Slice 2 pipeline test on a clean Mac; inside-out signing; JIT entitlement on helper only; verify minOS 15; add 200 MB budget and measure |
| Helper size and startup | App growth; cold start on first conversion | Lazy prewarm after first request; single shared runtime; no Avalonia/SharpHook; measure helper-only size before committing to bundle vs. slim-down |
| Filee upstream drift | Schema/API changes, 50 converters evolving quickly | Pin commit + catalogue hash; contract tests; regeneration script; small patch upstreamed if possible; upgrade only in reviewed slices |
| Two sources of truth (snapshot vs helper) | Slice wrongly enabled/disabled | Build-time matrix from helper; plan correction before every job; tests for every toggle × engine-state combination; mismatch disables conversion |
| Interactive editors | 10+ bespoke UIs, proxy/preview latency, export fidelity | Shared canvas primitives; helper proxy/export sessions; land per Slice 10–11; keep simple first versions and test against fixtures |
| FFmpeg/Ghostscript/Tesseract/Whisper absence on clean Mac | "Default on" toggles cannot deliver those features without user setup | Honest disabled slices with package names + Homebrew guidance/own copy; never auto-download; caption/upscale experimental labels |
| Upscale/Captions on Apple Silicon | Upstream macOS support unverified (Vulkan/MoltenVK, whisper.cpp); models may fail | Hidden behind explicit AI toggles; own-copy/experimental labels; test on real M-series Macs before claiming parity; no bundled models |
| GPL/AGPL engine downloads | Distribution/source-offer obligations for Pandoc, calibre, Ghostscript, Upscayl, FFmpeg builds | Manifest `distribution` policy; default `detectOnly` for those until legal sign-off; licence/source links in UI; no bundling in Aster.app |
| TCC for child engines | LibreOffice/calibre `.app` might be attributed separately and denied Desktop/Documents/network paths | Hand-test each engine; fallback copy source into work folder (Aster has access), report permission error with System Settings link, never ask for Full Disk Access |
| Filee Connect / Phone Bridge | Security-sensitive LAN server, mobile web UI asset licensing, scope creep | Native server, explicit Start, loopback/LAN bind only, Filee's documented pairing/quotas, dedicated security tests; defer to Slice 13; omit only if schedule forces it (explicit deviation) |
| Preset gallery service | External `filee.sh` API/terms may change or be unavailable | Verify contract before Slice 12; graceful offline error; local import/export remains; never auto-install remote presets |
| Full parity test load | Many formats/engines cannot run in CI | Fixture matrix for offline families; fake-helper tests for engine-dependent paths; opt-in real-helper job; hand-test checklist for rare formats; no claims beyond what was run |
| App Sandbox / Mac App Store requirement | Architecture fundamentally incompatible (downloaded tools + helper execution) | Open question; if MAS is required, conversion would be a separate non-MAS download or reduced native feature set |

### 10.4 Open questions to confirm before implementation

1. **Mac App Store / App Sandbox:** Is a notarised direct DMG (unsandboxed) the only distribution target? If MAS is required, this design cannot ship as specified.
2. **Filee helper maintenance:** Is a small upstreamable JSON-lines mode acceptable, or should Aster maintain a fork `AsterConvert` pinned to Filee? Who owns re-pinning and security updates?
3. **GPL/AGPL engine distribution:** After legal review, may Aster offer one-click managed downloads for Pandoc, calibre, upscayl, and FFmpeg/Ghostscript if added, or should those stay detect-only with Homebrew guidance?
4. **Scope of "every feature":** Does Filee Connect (Phone Bridge), the preset gallery, and all 10+ interactive editors need to ship in the first conversion release, or is the 14-slice sequence acceptable as the public plan? This document includes them, with Slice 13 as the latest feature slice.
5. **Aster LICENSE and naming:** Which licence should the Aster repository get, and is "conversion engine based on Filee (MIT)" acceptable attribution in About/Acknowledgements?
6. **Default-on versus clean-Mac reality:** Confirm that default-on means UI capability defaults on while optional engines remain explicit installs; no silent downloads. If stakeholders expect FFmpeg/LibreOffice to work out of the box, Aster must bundle or auto-download them, which changes size/licence/security fundamentally.
7. **Risky defaults:** This design keeps Filee's safe defaults for overwrite/trash/metadata/local-network. Confirm that "all default on" applies to feature toggles, not destructive options.
8. **Preset gallery:** Is `filee.sh/presets` a stable public API with terms that allow Aster clients and MIT-licensed preset exports? If not, ship local import/export only and mark gallery omitted.
9. **Finder Service value:** Keep the `NSServices` "Convert with Aster" entry, or rely only on Aster's context menu, menus, shortcut and CLI? It adds system Settings state and cold-launch handling.
10. **`ui.formatFields` vs family toggles:** All 12 fields default on (so every family is visible by default). If Rahul wants Filee's quieter initial donut, flip the 11 field defaults to off; the family toggles remain the real disable switch.

### 10.5 Residual risks after mitigation

- The helper is a large third-party dependency with its own release cadence and security surface. Version-locking and signing contain drift, not the effort of re-pinning.
- "Works on my Mac" cannot be replaced by static analysis: notarisation, TCC, LibreOffice/calibre child access, FFmpeg HAP, Whisper and Upscayl on Apple Silicon all require real hardware hand tests.
- The 344-format catalogue is wider than the formats Filee's own CI proves. Reports to users must say "format registered" separately from "tested on this Mac with these engines".
- Option-drag is a behavioural change for users who used Option to force copy at drag start inside Aster. The modifier picker and toggle are the escape hatch; release notes and onboarding must call this out.
- Default-on toggles plus many missing optional engines can make the donut look cluttered with locked slices. Field toggles and preset visibility rules help; Slice 6 must validate the default look on a clean Mac.

---

## 11. Summary

**Full Filee feature picture:** a two-faced cursor donut with per-file-type profiles, groups, fields, keyboard flip, progress ring, history, presets and editor; Option/Ctrl-drag trigger (plus hold/chord/click triggers), browser drag-in, Finder/Explorer/Linux integration, watch folders, CLI, engine manager with optional downloads, Filee Connect phone bridge, interactive image/PDF/media editors, Clean/Metadata/RAW/Upscale/Translate/Captions, 24 languages, themes, updater, portable/admin modes. The registry has 345 records (344 format IDs + `folder`; 200 writable), 50 converters, 190 built-in preset/group/editor identifiers, and 20 donut profiles. README's "270 formats" is stale, and "downloaded only when needed" hides that several engines have no macOS download at all.

**Recommended reuse path:** native Swift/AppKit UI + `AsterCore` pure models + a pinned, signed, self-contained C#/.NET Filee helper (`AsterConvert`) bundled in `Aster.app/Contents/Helpers/AsterConvert/` for converter parity + native Swift front end for CLI, engines, watch/browser/Phone Bridge. Do not embed Filee.App, do not port converters to Swift, do not reuse Filee's updater/installer/global hook. Bundle only Filee's built-in engines; optional GPL/AGPL engines stay explicit and, initially, detect-only.

**Core types:** `ConversionFormat`, `ConversionFamily`, `ConversionField`, `ConversionPreset`, `ConversionProfile`, `ConversionAvailability`, `ConversionRequest`, `ConversionOutputRule`, `ConversionPlan`/`ConversionItemPlan`, `ConversionNaming`, `ConversionEngineDescriptor`/`ConversionEngineState`, `ConversionSettingsKeys`, `ConversionQueuePolicy`, `ConversionJob`/`ConversionHistoryEntry`, `ConversionWatchRule`, `DonutGeometry`/`DonutPresentation`; app side `ConversionPreferences`, `ConversionCenter`, `ConversionCoordinator`, `DonutController`, `ConversionGestureTracker`, `ConversionEngineService`, `ConversionRunner`, `HelperClient`.

**Slice order:** (1) catalogue/core/settings foundation → (2) helper + images/PDF/text + accessible menu/context + Conversions window → (3) donut + Option-drag + progress ring + reveal → (4) menu/toolbar/shortcut/Finder Service/onboarding/history/audit → (5) output rules/batch/presets/editor → (6) donut editor/fields/appearance/localization → (7) optional engines + engine routes → (8) `aster` CLI → (9) remaining 14 headless families → (10) PDF/video/spreadsheet editors → (11) image/privacy/metadata editors → (12) watch folders/browser drops/gallery/What's New → (13) AI/Phone Bridge/managed policy → (14) hardening, parity sign-off and release.

---

## Appendix A — Complete Filee format registry

Parsed from `FormatRegistry.Known` at Filee `47c7a5e`. "Writable" is Filee's `Writable` flag, not a guarantee that an engine is present. Extension aliases are omitted here for length (540 unique extensions in total, including `exe`, `dll`, `kepub.epub`, `tar.gz`, etc.; format entries with extension lists are at `FormatRegistry.cs:22-523`, lookup tables at `:526-536`).

| Family | Records | Writable | Format IDs (`*` = read-only/input-only in Filee) |
| --- | ---: | ---: | --- |
| Image | 48 | 33 | png, jpg, webp, tiff, bmp, gif, ico, avif, heic, jxl, jp2, psd, psb, tga, ppm, icns, apng, mng, qoi, dds, pcx, cur, ani*, xpm, xbm, wbmp, pam, pfm, sgi, ras, miff, dcm*, pcd*, exr*, hdr*, fits*, hgt*, cal*, jxr*, xcf, kra*, pdn, vtf, blp*, ilbm*, livp*, exe* (PE icon input), raw* |
| Vector | 20 | 7 | svg, svgz, eps, ps, ai*, emf, wmf, cdr*, cgm*, plt*, vsd*, dst*, jef*, pes*, odg, canvas*, mol*, xmind*, drawio*, fodg* |
| PDF | 1 | 1 | pdf |
| Document | 30 | 10 | docx, docm, dotx, dotm, doc, dot*, wbk*, odt, fodt, ott, rtf, wps*, ofd*, xps*, oxps*, wpd*, lwp*, abw*, pages*, sdw*, cwk*, mcw*, 602*, psw*, pub*, eml, msg*, pst*, p7m*, bak* |
| HWP | 2 | 2 | hwpx, hwp |
| Spreadsheet | 15 | 9 | xlsx, xlsm, xltx, xls, xlt, xlsb*, ods, ots, fods*, csv, tsv, et*, numbers*, sdc*, omv* |
| Presentation | 13 | 9 | pptx, pptm, potx, potm, ppsx, ppsm, ppt, odp, otp, fodp*, key*, dps*, sda* |
| Text | 15 | 14 | txt, md, html, mhtml*, rst, tex, org, adoc, typ, mediawiki, dbk, ipynb, textile, man, opml |
| Data | 21 | 14 | json, jsonl, yaml, toml, pal*, gpl, act, xml, vcf, har*, ics, plist*, mdb*, scel*, nex, fasta, phy, dna*, gb, fcpxml*, fcp7xml (writable target only) |
| E-book | 24 | 16 | epub, kepub, mobi, azw3, azw*, azw4*, prc*, fb2, cbz, cbr, cb7*, cbt*, cbc*, htmlz, txtz, chm*, lit, lrf, pdb, pml, rb, snb, tcr, oeb* |
| Video | 32 | 17 | mp4, m4v, mov, mkv, webm, avi, wmv, flv, mpg, ts, m2ts, 3gp, 3g2, ogv, vob, ifo*, mod*, dv, mxf, rm*, swf*, wtv*, cavs*, usm*, m4s*, m3u8*, dav*, nov*, bik*, flc*, h265*, h264* |
| Audio | 37 | 24 | mp3, m4a, m4b, m4r, aac, wav, flac, ogg, opus, wma, aiff, ac3, amr, au, caf, weba, mka, mp2, dss*, voc, wv, tta, w64, eac3, ape*, mpc*, tak*, dsf*, dff*, dts*, spx*, qta*, xm*, it*, s3m*, mid*, musicxml |
| Archive | 47 | 17 | zip, 7z, rar*, tar, tgz, tbz2, txz, tar7z*, tlz*, tz*, tzst*, gz, bz2, xz, lz*, lzma*, z*, zst*, jar*, zxp*, nupkg*, apks*, aab*, msix*, msi*, mcpack, mcaddon, mcworld, mctemplate, mrpack, gma, vpk*, bsp*, cab*, cpio*, deb*, rpm*, dmg*, iso, img*, cue*, lha*, arj*, alz*, egg*, split*, folder (pseudo-format) |
| CAD | 4 | 2 | dwg, dxf, gerber*, gcode* |
| Font | 6 | 5 | ttf, otf, woff, woff2, eot, fon* |
| Subtitle | 11 | 7 | srt, ass, ssa*, vtt, smi, lrc, krc*, ttml, sub, scc*, sup* |
| 3D model | 10 | 7 | glb, gltf, stl, obj, 3mf, ply, fbx*, 3ds*, mdl*, smd |
| Geospatial | 9 | 6 | geojson, kml, kmz, gpx, shp, fit*, osm*, gpkg*, rtz |
| **Total** | **345** | **200** | 344 format IDs + `folder`; 540 unique extensions |

Windows-only or platform-specific entries in this table are called out in sections 3.3 and 10.1 (notably `jxr` via WIC, GDI+ EMF/WMF routes, Windows OCR, and HWP-via-LibreOffice). `exe`/`dll` icon extraction is a PE reader and can be offered cross-platform if Filee's managed reader passes macOS fixture tests; otherwise mark it unsupported on macOS rather than counting it as a tested format.

---

## Appendix B — Source index for implementers

**Filee (`47c7a5e`)**

| Topic | Files |
| --- | --- |
| Formats, fields | `src/Filee.Core/Formats/FormatRegistry.cs`, `FormatFields.cs`, `FileFormat.cs` |
| Presets, profiles, built-ins | `src/Filee.Core/Presets/BuiltInData.cs`, `Preset.cs`, `OutputRule.cs`, `OutputPathResolver.cs`, `src/Filee.Core/Profiles/ToolbarProfile.cs` |
| Routing, queue, output allocation | `src/Filee.Core/Conversion/RoutePlanner.cs`, `JobQueue.cs` (contains `FinalAllocator`), `ConverterCatalog.cs`, `ConversionJob.cs`, `IConverter.cs`, `ImageMemoryGate.cs` |
| Engine registry and manifest | `src/Filee.Engines/EngineRegistry.cs`, `Infrastructure/engines.json`, `EngineDownloads.cs`, `EngineEnvironment.cs`, `EngineInstaller.cs`, `ProcessRunner.cs` |
| Mac platform | `src/Filee.Platform.MacOS/MacOSPlatformServices.cs`, `MacOSServicesProvider.cs`, `NativeMethods.cs`; `src/Filee.Core/Platform/WorkFolders.cs`, `AiPolicy.cs` |
| Donut and gestures | `src/Filee.App/Controls/DonutMenu*.cs`, `Services/RadialController.cs`, `RadialViewModel.cs`, `PresetAvailability.cs`, `src/Filee.Core/Settings/TriggerGesture.cs`, `src/Filee.App/Services/Triggers/TriggerService.cs`; `docs/ARCHITECTURE.md:150-216` |
| Editors | `src/Filee.App/Views/*Window.axaml` (CropOverlay, ImageEdit, Hide, Annotate, Background, Clean, Metadata, RawDevelop, PdfSign, PdfPageEditor, SpreadsheetPrintStudio, Clip, MergeOrder, Upscale, etc.); `docs/ARCHITECTURE.md:217-612` |
| Home, history, Connect | `src/Filee.App/Views/Pages/HomePage.axaml`, `ViewModels/Pages/HomePageViewModel.cs`, `src/Filee.Core/History/HistoryEntry.cs`, `Services/Connect/*`, `docs/FILEE-CONNECT.md` |
| CLI | `src/Filee.Cli/Help.cs`, `CliOptions.cs`, `Cli.cs`, `EnginesCommand.cs` |
| Settings and engines UI | `src/Filee.App/Views/Pages/*`, `src/Filee.Core/Settings/*`, `docs/PORTABLE.md`, `docs/FOR-IT-ADMINS.md` |
| Build, packaging, notices | `Directory.Build.props`, `global.json`, `build/build-portable.ps1`, `build/smoke-portable.ps1`, `installer/macos/*`, `LICENSE`, `THIRD-PARTY-NOTICES.md`, `.github/workflows/portable.yml` |

**Aster (`f42b10c`, v0.4.0)**

| Topic | Files and anchors |
| --- | --- |
| Targets and build | `Package.swift:5-32`, `scripts/build-app.sh`, `scripts/build-dmg.sh`, `Packaging/Info.plist`, `.github/workflows/build-macos-dmg.yml` |
| Settings and context | `Sources/Aster/App/AppSettings.swift:5-173`, `Sources/Aster/App/AppCoordinator.swift:6-241` |
| Menus and toolbar | `Sources/Aster/App/MainMenuBuilder.swift:9-185`, `Sources/Aster/Window/WorkspaceWindowController.swift:238-243, 461-588, 727-781, 928-1003` |
| Panes, modes, drag/drop | `Sources/Aster/Pane/FilePaneViewController.swift:226-356, 926-960, 1308-1345, 2068-2245, 2415-2510, 3026-3185`; `Sources/Aster/Views/FileViews.swift:63-190, 289-335`; `ColumnBrowserView.swift:7-110, 191-291, 386-475`; `GalleryView.swift:716-833` |
| Model and selection | `Sources/Aster/Pane/PaneModel.swift:32, 87, 112-119, 195-216, 325-342`; `Sources/AsterCore/Models/FileItem.swift`; `Sources/AsterCore/Services/LocalFileSystem.swift` |
| Settings UI | `Sources/Aster/Settings/SettingsView.swift:1-108`; `Sources/Aster/Window/AuxiliaryWindowControllers.swift:39-74` |
| Drag feedback and drop contract | `Sources/Aster/Services/DragFeedback.swift:40-90`; `Sources/AsterCore/Services/DropPlanner.swift:57-98`; `DropValidation.swift:25-36` |
| Workspace refresh hooks | `Sources/Aster/Views/WorkspaceViewController.swift:535-551, 572-579` |
| UI audit and tests | `Sources/Aster/Automation/UIAuditRunner.swift:93-238, 398-453, 455-720, 738-1266, 1330-1763, 2254`; `Tests/AsterCoreTests/*`; `docs/ui-audit.md`, `docs/ui-density.md` |
| Roadmap conflict | `docs/features-roadmap.md:646-648` ("What we will not build" mentions conversion tools) |

**External references checked**

- Filee releases and assets (v2.7.0 `osx-arm64` tar/DMG sizes, ad-hoc signing note).
- .NET 10 self-contained publish behavior, hardened-runtime JIT entitlement as used in Filee's `installer/macos/entitlements.plist`.
- macOS `NSScreen.visibleFrame`, `NSPanel` non-activating behavior, AppKit `NSServices`, `Security`/`codesign`, `notarytool`, `hdiutil`/`ditto`, Network.framework, Vision, and `proc_pid_rusage` are platform APIs named here for implementation; each needs the hand tests marked in section 9.


---

## Appendix C — Built-in presets, groups, editors and donut profiles

### C.1 Derivation of the counts

`BuiltInData.cs` builds the built-in library from helpers; counting the code, not one regex, gives **190 built-in preset/group/editor IDs** plus **20 donut profile IDs**:

| Part | Count | Source |
| --- | --- | --- |
| Conversion and copy presets | 171 | Sections C.4 list |
| Groups | 5 | `crop-video`, `flip`, `pdf-edit`, `pdf-nup`, `rotate` |
| Editor/tool presets | 14 | `tool-*` IDs in C.3 |
| **Preset/group/editor total** | **190** | 161 direct literal `Id` values + 13 constant-backed IDs + 6 `CropVideo(...)` calls + 5 `Tool(...)` rotate/flip calls + 5 `pdf-nup-{n}` from `PdfOptions.SheetLayouts` (2, 4, 6, 8, 9) |
| Donut profiles | 20 | 19 profiles in `ProfilesSchema58()` plus `folders`, inserted by `CreateProfiles()` after `archives` |

A plain regex over the whole file finds 181 `Id = "..."` literals, but 20 of these are profile IDs inside `ProfilesSchema58()`/the profile factories. Subtracting profiles gives 161 preset-side literals. The earlier `194` figure was a double count and is superseded by 190.

`ProfilesSchema58()` is kept for migrations and old bundles; it is not the new-install layout. `CreateProfiles()` starts from it and overwrites each face with the layouts in C.2, then inserts `folders`. Aster's snapshot should store **both** the built-in preset content from `CreatePresets()` and the new-install profile faces from `CreateProfiles()`, while tests assert the 190/20 counts above.

### C.2 Donut profiles — new-install faces (`CreateProfiles()`)

Front and back are ordered as on the donut; the hub stays the profile name. `archives` and `folders` have no back slices. Each face has at most 8 slices (`tool-crop`/`tool-pdf-crop` count as slices; a group counts as one slice that fans out into a sub-ring).

| Profile | Front face | Back face |
| --- | --- | --- |
| `images` | `to-png`, `to-jpg`, `to-webp`, `to-gif`, `to-pdf`, `merge-pdf`, `trace-svg` | `tool-crop`, `rotate`, `remove-background`, `merge-images`, `compress-image`, `half-size`, `tool-image-edit`, `zip-all` |
| `pdf` | `to-png`, `to-jpg`, `to-docx`, `to-xlsx`, `pdf-slides`, `to-txt`, `to-hwpx`, `to-hwp` | `pdf-edit`, `pdf-split`, `merge-pdf`, `compress-pdf`, `remove-metadata`, `to-tiff`, `to-html`, `zip-all` |
| `office` | `to-pdf`, `to-hwpx`, `to-hwp`, `to-docx`, `to-txt`, `to-png`, `merge-pdf` | `translate`, `to-md`, `pdf-long-image`, `zip-all` |
| `spreadsheets` | `to-pdf`, `to-xlsx`, `to-csv`, `to-hwpx`, `to-hwp`, `merge-pdf` | `tool-sheet-studio`, `to-docx`, `to-vcf`, `to-ics`, `zip-all` |
| `presentations` | `to-pdf`, `to-png`, `to-jpg`, `to-pptx`, `to-hwpx`, `to-hwp`, `merge-pdf` | `to-odp`, `pdf-long-image`, `to-docx`, `zip-all` |
| `hwp` | `to-pdf`, `to-docx`, `to-hwpx`, `to-hwp`, `to-png`, `to-txt`, `merge-pdf` | `to-html`, `to-odt`, `pdf-long-image`, `zip-all` |
| `text` | `to-pdf`, `to-hwpx`, `to-hwp`, `to-docx`, `to-html`, `to-txt` | `translate`, `to-md`, `to-odt`, `merge-pdf`, `zip-all` |
| `ebooks` | `to-pdf`, `to-epub`, `to-docx`, `to-txt`, `to-azw3`, `to-kepub` | `translate`, `to-md`, `zip-all` |
| `video` | `to-mp4`, `mp4-720`, `to-mov`, `to-gif`, `to-mp3`, `caption-video` | `tool-clip`, `crop-video`, `compress-video`, `merge-videos`, `remove-metadata`, `mp4-av1`, `extract-frames-png`, `zip-all` |
| `audio` | `to-mp3`, `mp3-128`, `to-m4a`, `to-wav`, `caption-video` | `compress-audio`, `merge-audio`, `remove-metadata`, `to-alac`, `zip-all` |
| `subtitles` | `to-srt`, `to-vtt` | `zip-all` |
| `vector` | `to-png`, `to-pdf`, `to-svg`, `to-jpg`, `to-webp` | `to-tiff`, `to-ico`, `to-icns`, `to-dxf`, `zip-all` |
| `archives` | `extract`, `zip-all`, `to-zip`, `to-7z` | — |
| `folders` | `to-iso`, `to-zip`, `zip-all` | — |
| `cad` | `to-pdf`, `to-png`, `to-svg`, `to-dxf`, `to-dwg` | `to-jpg`, `merge-pdf`, `zip-all` |
| `fonts` | `to-woff2`, `to-woff`, `to-ttf`, `to-otf` | `zip-all` |
| `data` | `to-json`, `to-yaml`, `to-xml`, `to-csv`, `to-xlsx` | `to-ods`, `to-html`, `to-md`, `zip-all` |
| `models` | `to-glb`, `to-stl`, `to-obj`, `to-3mf`, `to-png` | `zip-all` |
| `geo` | `to-geojson`, `to-shp`, `to-kml`, `to-csv`, `to-gpx` | `zip-all` |
| `mixed` | `to-pdf`, `merge-pdf`, `zip-all`, `to-png`, `to-txt` | `to-jpg`, `to-docx` |

### C.3 Groups and editor/tool presets

| Group ID | Members |
| --- | --- |
| `crop-video` | `crop-video-auto`, `crop-video-16-9`, `crop-video-9-16`, `crop-video-4-3`, `crop-video-1-1`, `crop-video-21-9` |
| `flip` | `flip-horizontal`, `flip-vertical` |
| `pdf-edit` | `tool-pdf-crop`, `pdf-rotate-left`, `pdf-rotate-right`, `tool-pdf-pages`, `pdf-split`, `tool-pdf-add` |
| `pdf-nup` | `pdf-nup-2`, `pdf-nup-4`, `pdf-nup-6`, `pdf-nup-8`, `pdf-nup-9` |
| `rotate` | `rotate-left`, `rotate-right`, `rotate-180` |

| Editor/tool ID | Filee surface |
| --- | --- |
| `tool-annotate` | Annotate editor |
| `tool-background` | Add Background editor |
| `tool-clean` | Clean editor |
| `tool-clip` | Clip editor |
| `tool-crop` | Crop editor / crop overlay |
| `tool-hide` | Hide editor |
| `tool-image-edit` | Edit pictures editor |
| `tool-metadata` | Metadata editor |
| `tool-pdf-add` | PDF page editor, add-pages mode |
| `tool-pdf-crop` | PDF crop overlay |
| `tool-pdf-pages` | PDF page editor |
| `tool-pdf-sign` | Sign PDF editor |
| `tool-sheet-studio` | Spreadsheet Print Studio |
| `tool-upscale` | Upscale editor |

### C.4 All 171 conversion and copy preset IDs

Alphabetical; each is a built-in preset in `CreatePresets()` (including library-only, palette-only and copy-to-folder presets such as `save-browser`, `for-email`, `for-discord`, `iphone-ringtone` and `decompile-mdl`).

`caption-video`, `clean-scan`, `compress-audio`, `compress-image`, `compress-pdf`, `compress-video`,
`crop-video-1-1`, `crop-video-16-9`, `crop-video-21-9`, `crop-video-4-3`, `crop-video-9-16`, `crop-video-auto`,
`decompile-mdl`, `double-size`, `extract`, `extract-audio`, `extract-frames-jpg`, `extract-frames-png`,
`extract-motion`, `extract-subtitles`, `flatten-pdf`, `flip-horizontal`, `flip-vertical`, `for-discord`,
`for-email`, `for-instagram`, `for-whatsapp`, `frames-to-video`, `geo-colours-terrain`, `geo-colours-viridis`,
`geo-split-bands`, `geo-stack-bands`, `grayscale`, `half-size`, `iphone-ringtone`, `jpg-70`,
`live-photo-iphone`, `merge-audio`, `merge-images`, `merge-pdf`, `merge-videos`, `motion-photo-android`,
`mp3-128`, `mp4-720`, `mp4-av1`, `mp4-hevc`, `pdf-a`, `pdf-long-image`, `pdf-nup-2`, `pdf-nup-4`, `pdf-nup-6`,
`pdf-nup-8`, `pdf-nup-9`, `pdf-rotate-left`, `pdf-rotate-right`, `pdf-slides`, `pdf-split`,
`remove-background`, `remove-metadata`, `rotate-180`, `rotate-left`, `rotate-right`, `save-browser`,
`searchable-pdf`, `tiff-300`, `to-3mf`, `to-7z`, `to-aac`, `to-alac`, `to-ass`, `to-avi`, `to-avif`, `to-azw3`,
`to-bmp`, `to-cbr`, `to-cbz`, `to-csv`, `to-docx`, `to-dwg`, `to-dxf`, `to-eml`, `to-eot`, `to-eps`, `to-epub`,
`to-fasta`, `to-fb2`, `to-fcp7xml`, `to-flac`, `to-gb`, `to-geojson`, `to-gif`, `to-glb`, `to-gltf`, `to-gma`,
`to-gpx`, `to-heic`, `to-html`, `to-hwp`, `to-hwpx`, `to-icns`, `to-ico`, `to-ics`, `to-iso`, `to-jpg`,
`to-json`, `to-jxl`, `to-kepub`, `to-kml`, `to-kmz`, `to-lrc`, `to-m4a`, `to-mcaddon`, `to-mcpack`,
`to-mctemplate`, `to-mcworld`, `to-md`, `to-mkv`, `to-mobi`, `to-mov`, `to-mp3`, `to-mp4`, `to-mrpack`,
`to-musicxml`, `to-nex`, `to-obj`, `to-odp`, `to-ods`, `to-odt`, `to-ogg`, `to-opus`, `to-otf`, `to-pdf`,
`to-phy`, `to-ply`, `to-png`, `to-pptx`, `to-psd`, `to-rtf`, `to-rtz`, `to-shp`, `to-smd`, `to-smi`, `to-srt`,
`to-stl`, `to-svg`, `to-tar`, `to-tga`, `to-tgz`, `to-tiff`, `to-toml`, `to-ttf`, `to-ttml`, `to-txt`,
`to-vcf`, `to-vtf`, `to-vtt`, `to-wav`, `to-webm`, `to-webp`, `to-woff`, `to-woff2`, `to-xlsx`, `to-xml`,
`to-yaml`, `to-zip`, `trace-line-art`, `trace-svg`, `translate`, `trim-transparent`, `video-from-images`,
`zip-all`

---

*End of design document.*
