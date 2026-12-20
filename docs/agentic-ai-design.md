# Agentic AI in Aster — Design

Status: design for the next feature release. No app source changes yet.
Baseline: `main` at `608a8b5` (v0.3.0 code plus the density and roadmap docs).

This document is written so a developer can implement the feature slice by
slice. It covers the provider abstraction, the real Apple path for "inbuilt
Siri", the three CLI providers, the window context, the tool and plan model,
the UI, security, tests and the debug/audit seam.

---

## 1. What the user asked for

- One AI button in the toolbar. The button shows the icon of the chosen
  provider.
- Four providers: Siri (default), Claude Code, Codex, Antigravity.
- The user picks one in Settings.
- The agent gets the context of the open window, so it knows what the user is
  doing.
- Example tasks: "Organize this folder into information-specific subfolders",
  "Delete these files", "Find these files".
- The agent proposes; the user approves; Aster executes with its own safe file
  operations.

### What exists today (facts this design depends on)

| Area | Current code | Where |
| --- | --- | --- |
| App | Native AppKit + SwiftUI, macOS 15+, Swift 6 tools, `AsterApp` is a SwiftPM executable target; not sandboxed; ad-hoc signed by default | `Package.swift`, `Packaging/Info.plist`, `scripts/build-app.sh` |
| Core | Platform-neutral `AsterCore`: `FileItem`, `LocalFileSystem`, `TransferService`, `FilenameSearch`, `PathInputResolver`, `LayoutMath`; tests run on Linux and macOS | `Sources/AsterCore` |
| Windows | One `WorkspaceWindowController` per browser window. Tabs are native tabbed windows (`addTabbedWindow`) grouped by AppKit, with no tab registry yet | `AppCoordinator.swift`, `WorkspaceWindowController.swift` |
| Workspace | `WorkspaceViewController` (sidebar + browser split) owns two `FilePaneViewController`s (`leftPane`, `rightPane`, `activePane`) and a preview pane | `Views/WorkspaceViewController.swift` |
| Pane state | `PaneModel`: `currentURL`, `items: [FileItem]`, `selectedItems`, `viewMode`, `sortOrder`, `searchScope`, `filterText`, `virtualTitle`, `isVirtual` | `Pane/PaneModel.swift` |
| File item | `FileItem`: `url`, `name`, `isDirectory`, `isPackage`, `isSymbolicLink`, `isHidden`, `size`, `modificationDate`, `creationDate`, `dateAdded`, `kind`, `tags` | `AsterCore/Models/FileItem.swift` |
| File operations | `LocalFileSystem.contents`, `.createFolder`, `.rename`, `.duplicate`, `.moveToTrash`, `.filter`; `FilenameSearch.search`; `SpotlightService`; `TransferCenter.enqueue(sources:destination:operation:verifyContents:)` with progress, Cancel and conflict sheets (Keep Both / Skip / Cancel) | `AsterCore/Services/*`, `Services/TransferCenter.swift`, `Pane/FilePaneViewController.swift` |
| Undo | `UndoService` holds up to 40 async undo entries (`register(title:action:)`, `undo()`); transfers register undo in `AppCoordinator.registerUndo(for:)` | `Services/UndoService.swift`, `App/AppCoordinator.swift` |
| Settings | `AppSettings` (`UserDefaults` keys `aster.settings.*`), SwiftUI `SettingsView` with General and Storage tabs | `App/AppSettings.swift`, `Settings/SettingsView.swift` |
| Toolbar | `WorkspaceWindowController.setupToolbar` with identifiers `Aster.Sidebar`, `.Back`, `.Forward`, `.ViewMode`, `.Sort`, `.NewFolder`, `.Search` | `Window/WorkspaceWindowController.swift` |
| Menus | `MainMenuBuilder` builds Aster, File, Edit, View, Go, Window menus | `App/MainMenuBuilder.swift` |
| UI audit | `--ui-audit <dir>` in `AppDelegate` runs `UIAuditRunner`: 44 layouts, 33 drag rows, frame checks, offscreen PNG screenshots, JSON report | `App/AppDelegate.swift`, `Automation/UIAuditRunner.swift` |
| CI | One workflow, `macos-15`, `swift test`, build DMG, run `--ui-audit`, upload artifact; budget is tight | `.github/workflows/build-macos-dmg.yml` |

Two in-flight changes affect file names and numbers. The density pass in
`docs/ui-density.md` rewrites the toolbar (`.iconAndLabel`, 9 items, saved
configuration `Aster.MainToolbar.v2`) and window sizes. The slices below name
the current symbols and say where the density numbers apply.

---

## 2. The Apple path: what Siri can and cannot do

### 2.1 What Apple does not allow

A third-party Mac app **cannot** programmatically open Siri, send an arbitrary
prompt to Siri, or use Siri as a general file-operation API. There is no
public "ask Siri" call and no SiriKit domain for file management. SiriKit's
domains are system-defined (messaging, payments, workouts and so on), and
Apple directs new work to App Intents.

- SiriKit: <https://developer.apple.com/documentation/SiriKit>
- App Intents: <https://developer.apple.com/documentation/AppIntents>

`INInteraction`, `NSUserActivity` and `shortcuts://` URLs are not supported
ways to run an arbitrary request through Siri or to silently run a shortcut.
Do not design around them.

Apple's **Siri AI Developer Preview** (`@AppIntent(.tool)` / `ToolIntent`)
lets an app expose its own actions as Siri tools. It is marked developer
preview, with distribution restrictions and possible API changes. It is still
"expose actions to Siri", not "call Siri from the app". Treat it as a future
option, not a dependency for this release.

- Siri AI Developer Preview: <https://developer.apple.com/documentation/appintents/siri-ai-developer-preview>

### 2.2 What Apple does allow

1. **App Intents** (`AppIntents`, macOS 13+). An app defines actions
   (`AppIntent` with `perform() async throws -> some IntentResult`) and data
   (`AppEntity`, `EntityQuery`). The system runs them from Siri, Shortcuts,
   Spotlight and other system surfaces.
   <https://developer.apple.com/documentation/appintents/appintent>
2. **App Shortcuts** (`AppShortcutsProvider`, `static var appShortcuts:
   [AppShortcut]`, macOS 13+). Up to **10** preconfigured, phrase-backed
   entry points per app. They become available after install and can be run
   by Siri or the Shortcuts app. `<https://developer.apple.com/documentation/appintents/app-shortcuts>`
3. **Shortcuts actions.** Every `AppIntent` also appears in the Shortcuts
   app, so a user can chain Aster actions into their own shortcuts and
   personal automations.
4. **Dialogs.** `IntentDialog`, `ProvidesDialog` and `RequestValueDialog`
   let an intent report back to Siri or Shortcuts and ask for a value.
   <https://developer.apple.com/documentation/appintents/returning-results-and-dialogues-from-an-app-intent>
5. **Foundation Models** (macOS **26.0+** only). An on-device text model for
   use *inside the app*: `SystemLanguageModel.default`,
   `LanguageModelSession`, `respond(to:options:)`,
   `streamResponse(to:options:)`, structured output with `@Generable` and
   `@Guide`, and tools with the `Tool` protocol.
   <https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel>
   <https://developer.apple.com/documentation/foundationmodels/languagemodelsession/respond(to:options:)>
   <https://developer.apple.com/documentation/foundationmodels/languagemodelsession/streamresponse(to:options:)>
   <https://developer.apple.com/documentation/foundationmodels/generable>

   Foundation Models is **not** a Siri API. It runs the on-device model for
   the app directly. The model needs an Apple Intelligence-eligible Mac
   (Apple Silicon, M1 or later), Apple Intelligence turned on, a supported
   language and a finished model download. Check `model.availability` and
   handle `.unavailable(.deviceNotEligible)`,
   `.unavailable(.appleIntelligenceNotEnabled)` and
   `.unavailable(.modelNotReady)`.
   <https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models>
   <https://support.apple.com/en-us/121115>

   The framework does not exist on macOS 15. `SystemLanguageModel.default`
   is on-device. Do not use `PrivateCloudComputeLanguageModel`.

### 2.3 Chosen "Siri" path and why

The default provider `siri` is **Apple's Siri and on-device stack**, made of
three layers in this order:

1. **Siri and Shortcuts entry points (App Intents, macOS 15+).** Aster
   exposes four actions. A spoken phrase or a Shortcut hands Aster a request
   and opens the AI panel in the front Aster window. The app never pretends
   to call Siri; Siri calls Aster.

   | Intent | Shortcut phrase (example) | What it does |
   | --- | --- | --- |
   | `AskAsterIntent` (`request: String`, optional `folder: AsterFolderEntity`) | "Ask Aster in \(.applicationName)" | Starts a plan in the AI panel with the given request |
   | `OrganizeFolderIntent` (`folder: AsterFolderEntity?`) | "Organize a folder in \(.applicationName)" | Starts "Organize this folder by type" for the folder |
   | `FindFilesIntent` (`query: String`, `folder: AsterFolderEntity?`) | "Find files in \(.applicationName)" | Starts a search request in the folder |
   | `OpenInAsterIntent` (`OpenIntent`) | — | Opens a folder in Aster (also a Shortcuts action, no phrase needed) |

   `AsterFolderEntity` and `AsterFolderQuery` expose folders the user has seen
   (active folder, pane folders, sidebar favorites) as selectable entities.
   Four shortcuts stay well under Apple's limit of 10. All intents require
   user approval of a plan before any file changes. The intent returns a
   dialog ("Aster is ready to organize “Downloads”. Review the plan in
   Aster.") and a request token. No phrase says "delete"; deletion through
   Siri is only possible with an explicit `AskAsterIntent` request and still
   needs the plan approval sheet.

2. **On-device planner (Foundation Models, macOS 26+ when available).**
   The provider checks `SystemLanguageModel.default.availability`. If it is
   `.available`, it builds a `LanguageModelSession` with fixed instructions
   and the redacted `WindowContext`, then asks for a structured plan
   (`@Generable` types mapped to `AgentPlan`, or the documented structured
   response overload; see section 5.4). Status lines stream to the panel
   while the session runs. Nothing leaves the Mac.

3. **Built-in local planner (macOS 15 and every fallback).** A deterministic
   rule-based planner in `AsterCore` handles the common tasks without any
   model: organize the active folder by file type into subfolders, move
   selected items to Trash, find large or old files in the active folder,
   and find duplicates by name and size in the active folder. It uses the same
   `AgentPlan` output and the same approval sheet.

When layer 2 or 3 cannot serve a free-form request, the panel shows a clear
capability message: "On this Mac, Apple's on-device model is not available
(needs macOS 26 with Apple Intelligence). Try a suggested task, or choose
Claude Code, Codex or Antigravity in Settings." The Siri provider status line
in Settings says which layer is active:

| Condition | Status text |
| --- | --- |
| macOS 26+, `availability == .available` | "Available — on-device Apple Intelligence model" |
| macOS 26+, `.deviceNotEligible` | "Available — App Intents and built-in tasks (this Mac does not support Apple Intelligence)" |
| macOS 26+, `.appleIntelligenceNotEnabled` | "Available — App Intents and built-in tasks (turn on Apple Intelligence for free-form requests)" |
| macOS 26+, `.modelNotReady` | "Available — built-in tasks (Apple Intelligence model is not ready yet)" |
| macOS 15.x | "Available — App Intents and built-in tasks (free-form requests need macOS 26)" |

Build note: Foundation Models needs the macOS 26 SDK (Xcode 26). The CI
runner is `macos-15` with Xcode 16 and must keep building. Put the
Foundation Models code behind `#if canImport(FoundationModels)` and
`if #available(macOS 26.0, *)`, in its own file, so the macOS 15 build
compiles the fallback only. App Intents (`import AppIntents`) are available
in the macOS 15 SDK.

Build note: App Shortcuts metadata (`Metadata.appintents`) is normally
extracted by an Xcode build phase. `scripts/build-app.sh` uses `swift build`.
In Slice 1, check whether the built `Aster.app` contains `Metadata.appintents`;
if it does not, Siri will not list the phrases. The fix is to add the
extraction step to `scripts/build-app.sh` (or build the app target with
`xcodebuild`). This is a hand check on a Mac, listed in Slice 1.

Intent plumbing: Siri may run an intent while Aster is not running. The intent
stores a pending request (`AgentIntentRequest`: id, request text, folder path,
source) in a small JSON file in Application Support, opens Aster
(`NSApp.activate`, `openWindow(at:)` when no window exists), and the owning
`AgentController` picks it up, opens the AI panel and starts planning. Check
the foreground controls (`supportedModes` / `.foreground(.dynamic)`) on the
SDK you build with; on macOS 15, open the app and hand off through the pending
request file. `ForegroundContinuableIntent` is deprecated on macOS 26. A
`PendingRequestStore` protocol keeps this testable without Siri.

---

## 3. Provider abstraction

All agent types live in `AsterCore` unless marked "app target". This keeps
the protocol, plan model, validator, context encoder and CLI providers
testable on Linux and macOS with `swift test`.

### 3.1 Protocol

```swift
// Sources/AsterCore/Agent/AgentProvider.swift
public enum AgentProviderID: String, Codable, CaseIterable, Sendable {
    case siri, claudeCode, codex, antigravity
}

public enum AgentAvailability: Equatable, Sendable {
    case available(detail: String)       // ready, with a short status line
    case needsSignIn(detail: String)     // CLI installed, not signed in
    case notInstalled(detail: String)    // with an install hint
    case unavailable(detail: String)     // platform or settings prevent it
}

public struct AgentRequest: Codable, Sendable {
    public var id: UUID
    public var text: String              // the user's words, unmodified
    public var invokedFrom: Invocation   // .panel, .siri, .shortcut
}

public enum AgentEvent: Sendable {
    case status(String)                  // "Reading folder…", "Planning…"
    case textDelta(String)               // optional progress text
    case plan(AgentPlan)                 // exactly one, then the stream ends
}

/// Small capability set: report availability, propose a plan while streaming
/// status, and cancel the current run.
public protocol AIAgentProvider: Sendable {
    var id: AgentProviderID { get }
    func availability() async -> AgentAvailability
    func proposePlan(
        for request: AgentRequest,
        context: WindowContext
    ) -> AsyncThrowingStream<AgentEvent, Error>
    func cancel() async
}
```

Rules for implementations:

- `proposePlan` never touches files. It reads only what `WindowContext` holds
  (plus, for CLI providers, read-only access inside the active folder when
  their sandbox allows it). It returns a plan; the app executes it.
- `proposePlan` yields `.status` events as work proceeds and exactly one
  `.plan` event before finishing. Throwing `AgentProviderError.cancelled`
  after `cancel()` is normal.
- `availability()` is cheap and side-effect free (filesystem checks or
  `SystemLanguageModel.default.availability`). It never launches a model call.
- Each provider instance handles one run at a time. `AgentController` creates
  a provider per run from `AgentProviderRegistry`, and calls `cancel()` on
  Stop, panel close, or window close.
- No provider type is ever created in a test or in `--ui-audit` unless it is
  `FakeAgentProvider`.

Errors:

```swift
public enum AgentProviderError: LocalizedError, Equatable, Sendable {
    case cancelled
    case notInstalled(hint: String)
    case needsSignIn(hint: String)
    case unavailable(reason: String)
    case timedOut
    case outputTooLarge
    case malformedPlan(String)   // the model returned text, not a valid plan
    case processFailed(exitCode: Int32, message: String)
    case consentRequired(String) // needs "read file contents" consent
}
```

### 3.2 Registry and selection

`AppSettings` gains `agentProviderID: AgentProviderID` (default `.siri`,
stored at `aster.settings.agentProviderID`; unknown stored values fall back to
`.siri`). `AgentProviderRegistry` (app target) maps the ID to a factory:

| ID | Factory | Location |
| --- | --- | --- |
| `.siri` | `SiriAgentProvider` | `Sources/Aster/Agent/SiriAgentProvider.swift` |
| `.claudeCode` | `CLIProvider(.claudeCode, …)` | `Sources/AsterCore/Agent/CLI/` |
| `.codex` | `CLIProvider(.codex, …)` | same |
| `.antigravity` | `CLIProvider(.antigravity, …)` | same |

`FakeAgentProvider` lives in `AsterCore` and is selected only by the test seam
in section 9.

---

## 4. CLI providers

All three tools follow one pattern: the user installs the official CLI and
signs in with it. Aster never asks for, reads, stores or logs API keys. The
CLI runs as a child process (`Foundation.Process`), with the active folder as
its working directory, asks for a plan as JSON, and streams JSON lines.

### 4.1 Commands, as documented in December 2026

| Provider | Binary | Version check | Sign-in check | Headless command (proposal only) |
| --- | --- | --- | --- | --- |
| Claude Code | `claude` | `claude --version` | `claude auth status` (JSON; exit 0 signed in, 1 not) | `claude -p --permission-mode plan --output-format stream-json --verbose --include-partial-messages --no-session-persistence --disable-slash-commands --max-turns 6 --disallowedTools "Edit,Write,NotebookEdit,Bash,WebFetch,WebSearch" --json-schema <schema> --append-system-prompt "<planner rules>" "<prompt>"` |
| Codex | `codex` | `codex --version` | `codex login status` (exit 0 when credentials exist) | `codex exec --json --sandbox read-only --skip-git-repo-check --ephemeral -C "<active folder>" --output-schema <schema file> "<prompt>"` |
| Antigravity | `agy` | `agy --version` | no documented status subcommand; see 4.4 | `agy -p "<prompt>" --mode plan --output-format stream-json --json-schema <schema> --print-timeout 5m` with `currentDirectoryURL` = active folder |

Sources:

- Claude Code CLI reference: <https://code.claude.com/docs/en/cli-reference>
- Claude Code headless mode: <https://code.claude.com/docs/en/headless>
- Claude Code permission modes: <https://code.claude.com/docs/en/permission-modes>
- Codex CLI reference: <https://developers.openai.com/codex/cli/reference>
- Codex non-interactive mode: <https://developers.openai.com/codex/non-interactive-mode>
- Antigravity CLI getting started: <https://antigravity.google/docs/cli>
- Antigravity CLI headless mode: <https://antigravity.google/docs/cli/headless>
- Antigravity CLI modes: <https://antigravity.google/docs/cli/modes>
- Antigravity CLI reference: <https://antigravity.google/docs/cli/reference>

Notes and safeguards for each command:

- **Claude Code.** `--permission-mode plan` keeps the run in plan mode.
  `--disallowedTools` with bare tool names removes those tools entirely
  (the CLI reference says a bare name like `"Edit"` removes the tool;
  `"*"` removes every tool). At runtime, probe `claude --help`; if the
  installed version lists `--tools`, prefer `--tools "Read,Glob,Grep"`
  (or `--tools ""` where accepted) and keep `--disallowedTools` as a second
  barrier. Never pass `--dangerously-skip-permissions` or `acceptEdits`.
  `--json-schema` returns validated JSON for the final result; read the
  `structured_output` field from the last stream message. `claude auth
  status` also reports `authMethod` (`none`, `claude.ai`, `oauth_token`,
  `api_key`, …); treat `none` as "Needs sign-in".
- **Codex.** `codex exec` is the non-interactive mode, and its default
  sandbox is read-only; pass `--sandbox read-only` explicitly anyway.
  `--skip-git-repo-check` is required because a folder like Downloads is
  usually not a Git repository. `--output-schema` takes a **path** to a JSON
  Schema file (write it to a 0600 temp file). `--full-auto` is no longer
  supported. Do not pass `--dangerously-bypass-approvals-and-sandbox`.
  `--ephemeral` avoids storing session files; if the installed build does not
  know `--ephemeral`, drop it and retry (see version tolerance below).
- **Antigravity.** The CLI binary is `agy` (default install path
  `~/.local/bin/agy`). `-p` (aliases `--print`, `--prompt`) runs once and
  exits. `--mode plan` selects plan mode; the default headless mode since
  v1.5.7 can be `auto` where available, so always pass `--mode plan`.
  Do not pass `--dangerously-skip-permissions`. `--json-schema` accepts a
  schema string or a path to a `.json` file. `--print-timeout 5m` prevents a
  run that never finishes. `--output-format stream-json` emits one `init`
  event, `step_update` events and one `result` event; `structured_output` is
  on the `result` event.

**Honest limit:** for all three CLIs, "plan" is advisory except for what the
CLI's own permission or sandbox mode enforces. Claude plan mode and Codex
`--sandbox read-only` enforce read-only behavior. Antigravity plan mode and
`--sandbox` are the documented controls, but this design treats the CLI as an
untrusted text producer: Aster never executes a command, path or tool call
that a CLI prints. The only output Aster accepts is JSON that decodes to
`AgentPlan`, and every action passes `AgentPlanValidator` before the user
sees it. This is why a CLI cannot change files through Aster even if its own
guardrails fail.

### 4.2 Prompt delivery

Cap the full prompt (instructions, schema reminder, serialized context) at
**96 KB**. That is comfortably below the macOS `ARG_MAX` limit (about 1 MB)
and covers a 200-item snapshot with long names. Pass it as the last argument,
as shown above. If a future context cap raises the prompt size, switch to
stdin for those commands that document it (`codex exec -`, Claude
`--input-format stream-json`, `agy --input-format stream-json` with
`--output-format stream-json`); do not raise the argument size.

Working directory: set `process.currentDirectoryURL` to the active pane's
folder for all three (Codex also gets `-C <folder>`). This gives a CLI that
inspects the folder a narrow, read-only view of only that folder. If the
active pane is a virtual folder (Recents, a tag), use the real folder of the
first selected item, or the home folder if there is none, and say so in the
prompt.

### 4.3 Environment and process handling

- `process.executableURL` is the resolved absolute binary path. `arguments` is
  an array. Never use `/bin/sh -c` or any shell.
- Minimal environment for the child: `HOME`, `USER`, `LOGNAME`, `SHELL`,
  `TMPDIR`, `LANG`, and a `PATH` with `/usr/bin:/bin:/usr/sbin:/sbin` plus the
  directory of the CLI binary. Known API-key variables
  (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `GOOGLE_API_KEY`,
  `CODEX_API_KEY`, `CODEX_ACCESS_TOKEN`) are not forwarded. Sign-in comes from
  the CLI's own stored credentials. `TERM` is not set (no TUI).
- `stdin` is `/dev/null` (`FileHandle.nullDevice`). The CLI must not wait for
  input.
- `stdout` and `stderr` are separate pipes, read concurrently with
  `FileHandle.bytes.lines` in a `Task`, so a slow reader never blocks the
  child. Cap stdout at **2 MB** and keep the last 64 KB of stderr for error
  messages. On overflow, cancel and throw `.outputTooLarge`.
- Overall timeout: **300 s** per run (`Task.sleep` race). On timeout or
  cancel, send `SIGTERM`, wait 1 s, then `SIGKILL`. Reap the process and close
  pipes in all paths.
- **No login shell.** A GUI app does not inherit the terminal `PATH`. Resolve
  the binary in this order:
  1. an explicit path saved by the user in Settings (optional field);
  2. bundled or standard locations: `/opt/homebrew/bin`, `/usr/local/bin`,
     `/usr/bin`, `~/.local/bin`, `~/.claude/local`, `~/.npm-global/bin`,
     `~/.bun/bin`, `~/.volta/bin`, `~/.asdf/shims`, `~/.local/share/antigravity/bin`;
  3. the `PATH` from the current process.
  Do not run `zsh -lc 'which claude'`; it sources the user's rc files and is
  slow. Use `FileManager.isExecutableFile(atPath:)` and
  `URL.resolvingSymlinksInPath()`.

### 4.4 Detection and status lines

```swift
public struct CLIProbe: Sendable {
    public var binaryURL: URL?
    public var version: String?
    public var signedIn: Bool?
}
```

Status mapping (shown in Settings and in the panel header):

| Situation | `AgentAvailability` | UI text |
| --- | --- | --- |
| Binary not found | `.notInstalled(detail:)` | "Not installed — install Claude Code, then run `claude` once to sign in." / "Not installed — install Codex, then run `codex login`." / "Not installed — install Antigravity CLI (`agy`), then run `agy` once to sign in." |
| Binary found, not signed in | `.needsSignIn(detail:)` | "Needs sign-in — run `claude` in Terminal and sign in." / "Needs sign-in — run `codex login` in Terminal." / "Needs sign-in — run `agy` in Terminal once." |
| Binary found, signed in (or unknown for `agy`) | `.available(detail:)` | "Available — Claude Code 2.x at /opt/homebrew/bin/claude" |
| Version probe fails or old syntax | `.unavailable(detail:)` | "Installed, but this version does not support non-interactive planning. Update and try again." |

Details:

- `--version` and the sign-in check run with a **5 s** timeout, at most once
  per Settings open, once when the app becomes active, and on "Check again".
  Cache the result for 60 s. Never run them on every keystroke.
- Claude: `claude auth status` returns JSON; exit code 0 means signed in.
  Parse `authMethod`; `none` means not signed in.
- Codex: `codex login status` exits 0 when credentials exist (per the Codex
  developer commands doc; probe `--help` first; if the subcommand is missing,
  report signed-in as unknown and detect failure from the run's stderr).
- Antigravity: the official headless doc has no sign-in status command. In an
  environment without a terminal, an unauthenticated run exits with an
  `authentication required` error on stderr. Treat that message (case
  insensitive) as `needsSignIn`; treat exit 0 as fine. Never auto-open the
  CLI TUI.

**Version tolerance.** CLI flags change between releases. Each CLI provider
keeps its argument list in one `arguments(for:)` function and has a
capability table in tests. If a run fails before producing any JSON event with
a message containing "unexpected argument" or "unknown option", retry once
without the optional flags (`--no-session-persistence`, `--ephemeral`,
`--include-partial-messages`, `--disable-slash-commands`) and with plain
`--output-format json` instead of `stream-json`. Required flags (plan/read-only
sandbox, JSON schema) are never dropped. If the retry fails, surface
`processFailed` with the last stderr line.

### 4.5 Streaming decoders

Each provider has a small decoder from NDJSON lines to `AgentEvent`:

- **Claude Code** (`--output-format stream-json`): newline-delimited JSON
  objects with a `type` field. Text and content blocks arrive in assistant
  message events (`stream_event` deltas with `--include-partial-messages`);
  the final validated object is in the `structured_output` field of the
  `result` event (or in the last `result`/`assistant` event when the schema
  flag is unavailable). The decoder ignores event kinds it does not know
  (for example hook events) and never fails on them. Exact event shapes are
  versioned; fixture tests pin the shapes this code supports.
- **Codex** (`exec --json`): `thread.started`, `turn.started`,
  `item.started` / `item.completed` / `item.updated` (agent messages,
  reasoning, command executions, file changes), `turn.completed`,
  `turn.failed`, `error`. Decode the final agent message text, then parse it
  as JSON against the schema; Codex has no separate structured field.
- **Antigravity** (`--output-format stream-json`): `init`, `step_update`
  (`step_type` values include `user_input`, `agent_response`, `tool`,
  `checkpoint`; `text_delta` carries text), and `result` (with
  `structured_output`, `status`, `error`).

If the CLI implies a tool call or file change in the stream, the provider logs
a status line ("The agent tried to use a tool; Aster ignores tool calls") and
continues. A file change in the active folder is not possible under the
chosen flags; if one is reported anyway, the panel stops and shows the
affected path.

---

## 5. Context

### 5.1 `WindowContext`

Built on the main actor from live app state at the moment Send is pressed.
It is a value type, so a plan always refers to the snapshot the user saw.

```swift
// Sources/AsterCore/Agent/WindowContext.swift
public struct WindowContext: Codable, Sendable {
    public var schemaVersion: Int = 1
    public var windowTitle: String           // active folder display name
    public var isFrontWindow: Bool
    public var activePane: PaneContext
    public var otherPane: PaneSummary        // folder name and path only
    public var tabs: [TabSummary]            // folder names and paths only
    public var sidebar: SidebarSummary       // selected title and kind
    public var selectedItems: [ContextItem]  // active pane selection, in view order
    public var listing: ListingSnapshot      // active pane visible items, capped
    public var viewMode: String              // icons | list | columns | gallery
    public var sort: SortContext             // field, ascending, foldersFirst
    public var search: SearchContext?        // query and scope when filtering
    public var redactions: Int               // count of sensitive items removed
    public var truncated: Bool               // true when the cap was reached
}

public struct PaneContext: Codable, Sendable {
    public var side: String                  // "left" | "right"
    public var folderToken: String           // stable token, e.g. "folder"
    public var path: String                  // real POSIX path; shown to the user in the panel
    public var displayName: String
    public var isVirtual: Bool
    public var itemCount: Int                // total in the folder, before the cap
    public var selectedCount: Int
}

public struct ContextItem: Codable, Sendable {
    public var token: String                 // "i0", "i1", … ; the only handle a plan may use
    public var name: String
    public var kind: String                  // FileItem.kind, e.g. "PNG image"
    public var isDirectory: Bool
    public var isPackage: Bool
    public var isSymbolicLink: Bool
    public var isHidden: Bool
    public var sizeBytes: Int64?
    public var modified: String?             // ISO 8601, UTC
    public var added: String?
    public var tags: [String]
    public var isSelected: Bool
}

public struct ListingSnapshot: Codable, Sendable {
    public var items: [ContextItem]
    public var totalCount: Int
    public var isCapped: Bool
}
```

Rules:

- **Only the active window and its active pane** contribute items. Other
  windows are never read. Native tabs in the same tab group contribute names
  and paths only (`window.tabbedWindows`, mapping each
  `WorkspaceWindowController.currentURL`), never their listings or selection.
- The other pane contributes its folder name and path only, so "move these to
  the other pane" works without leaking its files.
- Sidebar: the selected row title and kind (favorite, volume, tag, Trash).
- Caps: **200** listing items; a selection is always included in full up to
  **500** items. Above 500 selected items the context says
  `selectedItemsTruncated` and the UI shows "Only the first 500 selected
  items will be included". Long names are kept whole; the 96 KB prompt cap is
  the backstop.
- No file contents are read. No file is opened to build context. Directory
  listings reuse `PaneModel.items` (already loaded, sorted and filtered), so
  building context costs no I/O for the active folder.
- `ContextItem` has no absolute path. A plan refers to items only by token
  (`"i3"`) or by the folder token `"folder"`. This prevents a model from
  naming a file the user cannot see.

### 5.2 Context builder (app target)

`AgentContextBuilder.makeContext(for window: WorkspaceWindowController)` reads:
`window.window`, `workspace.activePane`, `workspace.leftPane/rightPane`,
`workspace.sidebarController`, and `tabbedWindows` (or the future tab registry
from roadmap 1.2). It returns `(WindowContext, tokens: [String: URL])`. The
token map stays in the app and never goes to a provider. For a virtual pane,
`listing.items` are the virtual items; mutation actions are blocked by the
validator when `activePane.isVirtual` is true.

### 5.3 Redaction

Before serializing, `ContextRedactor` (AsterCore) removes sensitive items
from `listing` and `selectedItems` unless the user explicitly selected them,
and then replaces their name with a marker:

- Any hidden item (name starts with `.`) when hidden files are off is already
  absent. When hidden files are on, hidden items named `.env`, `.env.*`,
  `.netrc`, `.npmrc`, `.pypirc`, `.git-credentials`, `.aws`, `.ssh`,
  `.gnupg`, `.kube`, `.docker`, `.config/gcloud` are redacted as a group.
- Names matching (case insensitive): `id_rsa*`, `id_ed25519*`, `id_ecdsa*`,
  `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.mobileprovision`, `*.keystore`,
  `credentials*`, `secrets*`, `*password*`, `*passwd*`, `*.kdbx`, `*.keychain*`,
  `auth.json`, `.env*`, `token*.json`.
- Redacted items are dropped from `listing`; `redactions` counts them. The
  panel shows "3 sensitive items are hidden from the AI". If the user
  explicitly selected a redacted item, it stays in `selectedItems` with its
  name (the user chose it) and is marked `isSensitive`; its content is never
  read.

### 5.4 Serialization to providers

`AgentPromptBuilder` composes one UTF-8 string:

```
[Aster agent instructions]   fixed system text (role, allowed action kinds,
                             token rules, "return JSON only", redaction notes)
[Context JSON]               WindowContext, pretty-printed, sorted keys
[Request]                    the user's request text, verbatim
[Plan JSON Schema]           AgentPlan.schema, compact
```

The same plan schema is used everywhere:

```json
{
  "type": "object",
  "required": ["summary", "actions"],
  "properties": {
    "summary": {"type": "string", "maxLength": 240},
    "notes": {"type": "string", "maxLength": 600},
    "actions": {
      "type": "array",
      "maxItems": 40,
      "items": {
        "type": "object",
        "required": ["kind", "description", "targets"],
        "properties": {
          "kind": {"enum": ["makeFolder", "move", "copy", "rename", "trash",
                            "createFromContent", "search", "reveal"]},
          "description": {"type": "string", "maxLength": 160},
          "targets": {"type": "array", "items": {"type": "string"}},
          "destination": {"type": "string"},
          "newName": {"type": "string"},
          "query": {"type": "string"},
          "content": {"type": "string", "maxLength": 65536},
          "explanation": {"type": "string", "maxLength": 300}
        }
      }
    }
  }
}
```

- Claude Code and Antigravity receive the schema inline and as
  `--json-schema`; Codex receives it as a temp file via `--output-schema`.
- For Foundation Models, the same plan is requested through `@Generable`
  types (see 6.4); the JSON schema is not sent to it.
- `targets` hold tokens (`"i4"`) or, for a path outside the snapshot, an
  absolute path with a non-empty `explanation`. `destination` holds
  `"folder"`, a folder token for a folder that appears in the snapshot, or an
  absolute path with an `explanation`.
- All providers send the **same** redacted context. The panel footer states
  where it goes: "On-device" for Siri; "Sent to Anthropic via your Claude
  Code sign-in" and similar for CLI providers, on first use and in Settings.

---

## 6. Tools, plans and safe actions

### 6.1 Tool set

The agent never gets a shell. Its tool set is Aster's own operations,
expressed as plan action kinds:

| `kind` | Maps to | Needs destination | Undo |
| --- | --- | --- | --- |
| `listFolder` (internal) | `LocalFileSystem.contents` with redaction and the same caps | — | n/a |
| `makeFolder` | `LocalFileSystem.createFolder(named:in:)` | `folder` or explained path + `newName` | Trash the new folder if it is empty |
| `move` | `TransferCenter.enqueue(operation: .move)` per destination group | `targets`, `destination` | Move back |
| `copy` | `TransferCenter.enqueue(operation: .copy)` per destination group | `targets`, `destination` | Trash the copies |
| `rename` | `LocalFileSystem.rename(at:to:)` | one target + `newName` | Rename back |
| `trash` | `LocalFileSystem.moveToTrash(at:)` | `targets` | Restore from Trash (existing undo) |
| `createFromContent` | Staged write of a new UTF-8 file into the folder | folder, `newName`, `content` | Trash the new file if its content still matches |
| `search` | `LocalFileSystem.filter`, `FilenameSearch.search`, or `SpotlightService` by scope | `query` | none (read-only; reveals results as a plan summary or selects them) |
| `reveal` | `PaneModel.revealInFolder` or `NSWorkspace.activateFileViewerSelecting` | target | none |

`listFolder` is an internal step a provider may use while planning; it is
never a user-visible action. `trash` is the only delete the agent can
propose. There is no permanent-delete action in the schema, no shell action,
and no open/execute action.

### 6.2 Plan model

```swift
public struct AgentPlan: Codable, Equatable, Sendable {
    public var id: UUID
    public var providerID: AgentProviderID
    public var summary: String               // "Organize Downloads into 4 folders"
    public var notes: String?
    public var actions: [AgentAction]
    public var contextDigest: String         // hash of the WindowContext sent
}

public struct AgentAction: Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: ActionKind              // makeFolder, move, copy, rename, trash,
                                             // createFromContent, search, reveal
    public var description: String           // "Move 12 images to “Images”"
    public var targets: [String]             // tokens from the context
    public var destination: String?
    public var newName: String?
    public var query: String?
    public var content: String?
    public var explanation: String?          // required for paths not in the context
}
```

After validation, the UI works with a `ResolvedPlan`:

```swift
public struct ResolvedAction: Sendable {
    public let kind: ActionKind
    public let description: String
    public let items: [URL]                  // resolved absolute URLs
    public let destination: URL?
    public let newName: String?
    public let query: String?
    public let contentPreview: String?       // first 200 characters, for the sheet
    public let content: Data?                // full bytes, kept in memory only
    public let outsideContext: Bool
    public let explanation: String?
    public let effect: Effect                // readOnly, creates, moves, copies, renames,
                                             // trashes, content
}
```

The plan card shows, per action: description, item count, up to 5 item names
("and 7 more"), the destination name and path, and an effect badge. For
`trash` the button reads "Move 18 Items to Trash" and the caption says
"Recoverable from the Trash". For `createFromContent` the sheet shows the
file name, size and a text preview; the user can expand it.

### 6.3 Validation: `AgentPlanValidator` (AsterCore, pure)

Inputs: decoded `AgentPlan`, `WindowContext`, `tokens: [String: URL]`,
security policy. Output: `Result<ResolvedPlan, PlanValidationError>` plus
warnings. Checks, in order:

1. **Shape.** 1…40 actions; `summary` non-empty; each action has a known
   kind, a description and the fields its kind requires.
2. **Token resolution.** Tokens resolve through the token map. Unknown
   tokens are an error. Absolute paths are accepted only if:
   - the normalized path is the active folder or inside it, or
   - the path appears in the context (other pane folder, a tab folder, a
     sidebar folder, the active folder), **and** `explanation` is non-empty.
   Otherwise the action is rejected with "uses a path outside this window".
3. **Blocked locations.** Writes, moves, renames and trashes are rejected
   for `/`, `/System`, `/Library`, `/Applications`, `/usr`, `/bin`, `/sbin`,
   `/private`, `/Volumes` root, the user's home folder itself, `~/Library`,
   and the Trash folder as a destination. Resolve symlinks and
   `standardizedFileURL` before this check. No path may escape the active
   folder through `..` or a symlink.
4. **No permanent delete.** Any action kind that is not in the schema is a
   decode error. `trash` may target only items inside the active folder tree
   (never the other pane, a tab or a sidebar folder), even with an
   explanation.
5. **No self-destruction.** A folder cannot move or copy into itself or its
   descendants. Copying or moving an item onto itself is skipped with a
   warning.
6. **Virtual folders.** When `activePane.isVirtual` is true, only `search`
   and `reveal` are allowed.
7. **Caps.** At most 2,000 items in one action and 5,000 in one plan.
   `createFromContent` content is at most 64 KB; larger content is rejected
   with "too large for a plan". `search` queries are at most 200 characters.
8. **Read-only items.** `search` and `reveal` need no approval check beyond
   the sheet; `explanation` makes `outsideContext = true`, and the sheet
   shows those actions in a separate "Outside this folder" group with a
   second, unchecked "I understand these items are outside the current
   folder" box. Approve stays disabled until it is ticked.
9. **Sensitive items.** An action on a redacted item that was not selected
   cannot happen (it is not in the context). An action on a selected
   sensitive item adds a warning line "Includes .env (hidden file)".

The validator never touches the filesystem except `resolvingSymlinksInPath`
and `fileExists` checks needed for the blocked list; the executor repeats the
existence checks right before each step because files can change between
approval and execution.

### 6.4 Foundation Models structured plan

```swift
#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, *)
@Generable
struct GeneratedPlan {
    @Guide(description: "One short sentence for the user.")
    var summary: String
    @Guide(description: "Optional notes or limits.", .maximumCount(1))
    var notes: [String]
    @Guide(description: "Actions in execution order.", .maximumCount(40))
    var actions: [GeneratedAction]
}

@available(macOS 26.0, *)
@Generable
struct GeneratedAction {
    @Guide(description: "Action kind.", .anyOf(["makeFolder", "move", "copy",
        "rename", "trash", "createFromContent", "search", "reveal"]))
    var kind: String
    @Guide(description: "Short description shown to the user.")
    var description: String
    @Guide(description: "Context item tokens such as i3, or folder.", .maximumCount(2000))
    var targets: [String]
    var destination: String?
    var newName: String?
    var query: String?
    var content: String?
    var explanation: String?
}
#endif
```

`FoundationModelsPlanner` creates `LanguageModelSession(instructions:)` with
the fixed planner instructions, checks `SystemLanguageModel.default.availability`,
and asks for a `GeneratedPlan`. The session prompt carries the same context
JSON and the request. Status events come from the session's progress; if
exact structured response overloads differ in the installed SDK, use
`respond(to:options:)` with the schema in the prompt and decode JSON, the same
as for CLI providers. That keeps a single fallback path.

### 6.5 Executor: `AgentPlanExecutor` (app target)

`AgentPlanExecutor.execute(_ plan: ResolvedPlan, in workspace: WorkspaceViewController, progress:)`
runs on the main actor, one step at a time, in plan order:

- **makeFolder** → `LocalFileSystem.createFolder`. The plan may refer to a
  folder created by an earlier step by its planned name
  (`destination: "@folder:Images"`), which resolves to the created URL.
- **move / copy** → group consecutive actions with the same operation and
  destination into one `TransferCenter.enqueue` job (the existing transfer
  engine, progress bar, Cancel, conflict sheet and undo registration). Await
  job completion through a continuation keyed on `TransferJob.id`; the job
  list is `@Published` and `Notification.Name.asterTransferDidFinish` carries
  the job. A conflict keeps the current "Keep Both / Skip / Cancel Transfer"
  sheet. Cancelling the plan calls `TransferCenter.cancelJob` for the active
  job and stops later steps.
- **rename** → `LocalFileSystem.rename`. If the name is taken, the step fails
  with a clear message; nothing is overwritten.
- **trash** → `LocalFileSystem.moveToTrash` per item (same as
  `FilePaneViewController.moveURLsToTrash`), never falling back to
  `removeItem`.
- **createFromContent** → write to a hidden staging name in the destination
  folder with `.atomic` and `completeFileProtection` not applicable on macOS;
  rename into place; refuse to overwrite. Empty or binary content is not
  allowed by the validator (UTF-8 text only).
- **search** → `LocalFileSystem.filter` for `.folder` scope,
  `FilenameSearch.search` for `.subfolders`, `SpotlightService` for
  `.thisMac`. Results update the panel's result summary and can be revealed;
  search does not change the pane's own filter unless the user clicks "Show
  results" (which sets `filterText` and scope through `PaneModel`).
- **reveal** → `PaneModel.revealInFolder` for items in the active pane's
  folder; `NSWorkspace.shared.activateFileViewerSelecting` for `revealInFinder`.

Progress: the panel shows "Step 2 of 5 · Moving 12 items to “Images”" and the
transfer progress from `TransferJob.progress`. The workspace status bar and
Transfers window already show the transfer jobs.

Result summary: completed steps, skipped items, failures with reasons. The
result card has **Show in Finder** (opens the deepest destination folder or
selects the first created item in Aster) and **Undo** (calls
`context.undo.undo()`; enabled when the registered entry is the top of the
stack).

Undo: after all steps finish (or on partial completion), register **one**
`UndoService` entry titled `AI: <summary>` (max 60 characters) that reverses
completed steps in reverse order: created folders and files go to Trash only
if empty or unchanged; copies go to Trash; moves and renames move or rename
back only if the original location is free; trashed items restore from the
Trash folder the same way existing trash undo does. If an undo step cannot
run, it throws, and `UndoService.errorHandler` shows the existing alert.

Change notifications: post `.asterFileSystemDidChange` when done so every
pane refreshes; `WorkspaceViewController.refreshAllPanes()` already listens.

### 6.6 Activity history

`AgentActivityStore` (app target, `@MainActor`, `ObservableObject`):

- File: `~/Library/Application Support/app.aster.files/Agent/activity.jsonl`,
  append-only, owner-only permissions (`0600`), directory `0700`.
- Entry: `id`, `date`, `providerID`, `request`, `summary`, `actions` (kind,
  description, count, destination name, outcome: completed / skipped /
  failed / cancelled), `undoAvailable`, `redactionCount`. No file contents
  and no file bytes. `createFromContent` records the name and byte count
  only. Request text is stored unless it contains a "read file contents"
  consent, in which case only the task name is kept.
- Limit: keep the newest 500 entries or 2 MB; prune oldest on launch and
  after each run. "Clear AI History" in Settings removes the file.
- UI: Settings → AI → "View Activity…" opens a small resizable panel
  (`AgentActivityWindowController`, 560 × 440, same style as Transfers)
  listing entries, with "Show in Finder" and "Undo" for the latest entry
  when still available. Window ▸ AI Activity… also opens it.

---

## 7. UI

### 7.1 Toolbar AI button

- New identifier `asterAI = NSToolbarItem.Identifier("Aster.AI")`, placed
  after `asterNewFolder` and before the flexible space (after the New Folder
  label in the current layout; item 6b in `docs/ui-density.md` section 4).
- `NSToolbarItem` with `isBordered = true`, `label = "AI"`,
  `toolTip = "Ask AI (⌥⌘I)"`, `target = self`,
  `action = #selector(openAgentPanel(_:))`. Image: the chosen provider's mark
  from `ProviderIcon.image(for:size: 18)` (below); template image.
- `syncChrome()` updates the item image when `settings.agentProviderID`
  changes (subscribe in `WorkspaceWindowController` to
  `settings.$agentProviderID`). Accessibility label:
  `"AI, current provider Claude Code"`; the label updates with the provider.
- Add `.asterAI` to `toolbarDefaultItemIdentifiers` and
  `toolbarAllowedItemIdentifiers`. If the density pass has landed and the
  toolbar uses `autosavesConfiguration = true`, bump `toolbarAutosaveName`
  from `Aster.MainToolbar.v2` to `Aster.MainToolbar.v3` once, so existing
  saved toolbars pick up the new item.
- Keyboard shortcut: **`⌥⌘I`** (Option-Command-I), menu item in a new top-level
  **AI** menu between View and Go: "Ask AI…" (`⌥⌘I`), "Choose Provider"
  submenu (Siri, Claude Code, Codex, Antigravity with check marks),
  "AI Activity…". `⌥⌘I` is free: the shortcut table in the README uses
  `⌘I`, `⇧⌘A`, `⌥⌘L`, `⌥⌘P`, `⌥⌘S`, `⌥⌘C`, `⌥⌘V`, `⌥⌘⌫` but not `⌥⌘I`.
  Add a row to the README shortcut table in the same slice.
- Provider icons. Do not bundle vendor logos in this release; use original
  marks so brand guidelines cannot be violated and no endorsement is implied:
  - Siri: SF Symbol `sparkles` (the same idea as Apple Intelligence marks)
    with accessibility label "Siri and Apple Intelligence". Do not draw the
    Siri orb.
  - Claude Code: rounded-square badge with monogram "C" in its own neutral
    colour (not Anthropic's logo or Terra colour grid).
  - Codex: rounded-square badge with monogram "X".
  - Antigravity: rounded-square badge with monogram "A".
  Badges are 18 × 18 template images (white glyph on transparent; the
  rounded background is drawn at 16% alpha) so they adapt to dark mode and
  accent state. `ProviderIcon` also returns the same image at 20/32/64 for
  Settings and the panel header. Before any real logo is added, check that
  vendor's trademark guidelines; that is a separate, reviewed change.

### 7.2 AI panel

`AgentPanelController` (app target) hosts `AgentPanelView` (SwiftUI, hosted in
an `NSPanel`) and owns the conversation state via `AgentController`.

Presentation:

- Default (window width ≥ 900): a **non-activating child panel** anchored to
  the right edge of the workspace window, 360 pt wide (minimum 320, maximum
  420), 16 pt inset top and bottom, `.utilityWindow` + `.nonactivatingPanel`
  is not used (it must take keyboard focus), so use a titled, closable,
  resizable `NSPanel` attached as `window.addChildWindow(panel, ordered: .above)`.
  The panel sits over the right pane rather than adding a split item, so the
  workspace split, the 44 audit layouts and pane balancing do not change.
  It moves with the window and closes with it. Escape closes it when the
  prompt field is empty.
- Narrow windows (workspace width < 900, including the 720 minimum from the
  density pass and the 390 compact layout): the same view is presented as a
  **sheet** on the workspace window, 480 × 520 (clamped to the window), so it
  never covers the whole workspace. The toolbar button switches between
  child panel and sheet based on the window width at open time; if the window
  is resized below 900 while the panel is open, the child panel closes and
  the state moves to the sheet the next time the user opens it (or stays
  open and shrinks to 320 until closed; pick "shrink to 320" to avoid
  surprising dismissal).
- `AgentPanelController` is created lazily per workspace window and released
  on window close. One panel per window.

Layout of `AgentPanelView` (top to bottom, using the density scale: 4/8/12/16/24,
13 pt body, 12 pt metadata, 11 pt semibold section labels, 32 pt rows):

1. **Header** (44 pt): provider badge (20 pt) + provider name (13 semibold) +
   a small menu button to switch provider (same four items, writes the
   setting), then "Clear" and close buttons on the trailing edge. Status dot
   (available / needs sign-in / not installed) with the status line as
   tooltip.
2. **Context strip** (12 pt secondary, wraps to 2 lines): "Active: Downloads ·
   3 selected · 182 items · on-device" or "· sent via Claude Code". If
   redactions > 0: "3 sensitive items hidden". Tap/click opens a popover
   listing exactly what will be sent (folder path, counts, selected names,
   redactions). This is the transparency view from section 8.
3. **Conversation** (scroll view, fills the rest): user message bubble (right,
   accent tint), agent status lines (12 secondary with a small spinner while
   streaming), the plan card, progress rows, the result card. Empty state:
   short line "Ask Aster to organize, find or clean up in this folder." and
   suggestion chips.
4. **Suggestion chips** (when idle and no plan pending), computed from
   context by `AgentSuggestions.suggestions(for:)` (AsterCore, pure):
   - mixed file types in the folder → "Organize this folder by type"
   - selection count ≥ 1 → "Move these to Trash" (shows the real count)
   - files ≥ 100 MB or older than one year → "Find large and old files"
   - duplicate name+size pairs → "Clean up duplicates"
   - a search filter active → "Find files matching “<query>” in subfolders"
   Show at most 3 chips; the rest go in a "More" menu.
5. **Prompt field**: multi-line expanding text view (1–5 lines, 13 pt,
   placeholder "Ask AI to organize, find or clean up…", accessibility label
   "AI prompt"). Return sends, ⇧Return inserts a newline, ⌥Return also sends
   from a hardware keyboard. While streaming, the Send button becomes
   **Stop** (`stop.fill`). If the provider is not installed or needs
   sign-in, the field is disabled and a button "Open Settings" is shown with
   the install/sign-in hint.

Plan card (`AgentPlanCardView`):

- Summary line (13 semibold), provider + "On-device"/"Via Claude Code" (12
  secondary).
- Action list grouped by kind: icon, description, item count; first 3 names
  under each action in 12 pt secondary; "Show all N" expands.
- Warnings block: outside-context group with a required checkbox, sensitive
  items, skipped items, caps reached.
- Buttons: **Approve** (`.borderedProminent`, default, accessibility label
  "Approve plan: <summary>") and **Cancel** (keyboard Escape). Approve is
  disabled while the outside-context checkbox is unticked. Trash actions show
  "Moves N items to Trash. You can restore them from the Trash or Undo."
  Approve never deletes permanently.
- While executing: per-step rows with spinner/checkmark/x and the transfer
  progress bar (64 × 6 per density doc) and its percentage.
- Result card: "Done — 4 steps · 38 items moved" or partial-failure text;
  buttons **Show in Finder** and **Undo**; "View Activity" link.

Accessibility: every control gets `accessibilityLabel` and, for icon-only
buttons, `accessibilityHelp`. Status lines use
`AccessibilityNotification.Announcement` when a plan arrives and when
execution finishes. The plan card is a single accessibility group with a
summary label; action rows are grouped. Contrast follows system colours;
no colour-only status (dot plus text). Suggestion chips are buttons with
labels that include the count.

### 7.3 Settings

`SettingsView` gets a third tab **AI** (`sparkles` symbol), built as
`AgentSettingsView`:

- **Provider** picker (four rows, radio-style list, Siri default). Each row:
  provider icon, name, one-line description, status line on the right:
  - Siri — "Siri, Shortcuts and on-device Apple Intelligence" + status from
    section 2.3.
  - Claude Code — "Runs your installed `claude` CLI in plan mode." + status.
  - Codex — "Runs your installed `codex` CLI in a read-only sandbox." + status.
  - Antigravity — "Runs your installed `agy` CLI in plan mode." + status.
- **Check Again** button (re-runs the probes; 5 s timeout each, in parallel).
- **Privacy** section: Toggle "Include file contents in AI requests (asks
  first, every time)" default off; Toggle "Hide sensitive files from AI
  context" default on and locked on in this release (shown as checked,
  disabled, with footnote); footnote "Aster never stores API keys. CLI
  providers use the sign-in you already have."
- **Activity**: "View AI Activity…" button and "Clear AI History" button.
- CLI path overrides under a disclosure "Advanced": one optional path field
  per CLI, with "Reset to automatic". Used only by `CLIProbe`.
- The new tab raises the Settings window to 600 × 420 (minimum 520 × 360),
  which matches `docs/ui-density.md` section 12. Update
  `SettingsWindowController` and `SettingsView` frame together.

Keyboard/menu: the "Choose Provider" submenu in the AI menu writes the same
setting and updates the toolbar icon immediately.

### 7.4 Siri tip and App Shortcuts in the UI

On the Siri provider, the empty state of the panel shows a
`SiriTipView` (App Intents, macOS 13+) with the `AskAsterIntent` shortcut
("Ask Aster in Aster") and a caption "Siri and Shortcuts can open Aster with a
request. Siri cannot be called from inside an app." This sets honest
expectations. It is hidden for CLI providers and in audit mode (the tip
renders nothing outside Siri-enabled contexts anyway).

---

## 8. Security and privacy

1. **Local by default.** The Siri provider plans on-device (Foundation Models)
   or with the built-in deterministic planner. Nothing leaves the Mac. The
   App Intents path only carries the user's spoken request and folder into
   the app, through Siri or Shortcuts, which are system features.
2. **CLI context disclosure.** Claude Code, Codex and Antigravity are cloud
   services reached through the user's own signed-in CLI. The panel footer
   and Settings say so before the first request; the context strip shows
   "sent via Claude Code". The context popover lists exactly what is sent.
3. **No API keys.** Aster never has a field for API keys and never reads,
   stores or logs credentials. API-key environment variables are not
   forwarded to child processes (section 4.3). Sign-in is the CLI's own.
4. **No file contents by default.** Context holds names, kinds, sizes,
   dates, tags and flags only. Reading contents (for example to find
   duplicates by content hash instead of name and size) requires the
   "Include file contents" toggle, and then a per-plan consent line: "This
   plan will read N files to compare them. Allow?" before the provider runs.
   The names and the plan are shown; raw contents are never displayed in the
   panel except the user's own `createFromContent` text.
5. **Redaction.** Sensitive hidden files and key-like names are removed from
   context by default (section 5.3) and counted in the UI. The setting is on
   and not switchable in this release.
6. **Explicit consent per plan.** The model's output is a proposal only. No
   file is touched until the user presses Approve on a validated plan that
   shows the affected items, counts, destinations and warnings. Nothing is
   auto-approved, including Siri and Shortcuts requests. There is no "always
   allow" option in this release.
7. **Safe execution.** Execution uses the existing `TransferService` and
   `LocalFileSystem` rules: never overwrite (Keep Both / Skip / Cancel),
   staged copies, Trash only (no permanent delete path is reachable from an
   agent plan), and a full existence re-check before each step. Symlink and
   `..` escapes are blocked. Actions outside the active folder tree need an
   explicit explanation and a second checkbox; trash is never allowed outside
   the active folder tree.
8. **CLI output is untrusted.** Aster never executes commands, paths or tool
   calls printed by a CLI. It decodes JSON into `AgentPlan`, validates it,
   shows it, and runs only the app's own operations. CLIs are started without
   a shell, with a minimal environment and read-only working mode.
9. **Activity log.** App Support JSONL, owner-only permissions, no contents,
   capped at 500 entries, clearable.
10. **Sandbox impact.** Aster is not sandboxed today, which is what lets it
    launch installed CLIs and read real paths. If Aster is ever sandboxed:
    - App Intents and Foundation Models still work inside the sandbox; the
      intents run in the app's sandbox and can only reach folders the user
      granted or opened.
    - `Process` children inherit the sandbox. Launching a user-installed CLI
      from `~/…` or `/opt/homebrew` will fail without a temporary exception
      entitlement or a user-approved XPC helper, and network access from the
      CLI would be charged to the app's network entitlement. The CLI
      providers are therefore a non-App-Store, non-sandboxed feature unless
      such a helper is built.
    - User-selected folder access replaces arbitrary paths; `AgentContextBuilder`
      already builds from what the app can see, so the context and validator
      rules stay valid. The blocked-location list stays.
    - App Shortcuts need no extra entitlement; user phrase activation for an
      intent that changes files should be checked against App Review rules
      if the app is ever distributed on the Mac App Store.

---

## 9. Test seam and debug/audit mode

### 9.1 `FakeAgentProvider`

Lives in `AsterCore` (`Sources/AsterCore/Agent/FakeAgentProvider.swift`), so
the release build used by the audit can use it without any test-only import.

```swift
public struct FakeAgentProvider: AIAgentProvider {
    public let id: AgentProviderID
    public var availabilityResult: AgentAvailability = .available(detail: "Fake provider")
    public var script: [AgentEvent]        // canned status lines + final plan
    public var delayNanoseconds: UInt64 = 0
    public var failure: AgentProviderError?
    public var lastRequest: AgentRequest?
    public var lastContext: WindowContext?
    public init(id: AgentProviderID = .siri, script: [AgentEvent])
    // proposePlan replays script with optional delays and records inputs.
    // cancel() sets an atomic flag and finishes the stream with .cancelled.
}
```

It never starts a process and never imports AppKit or FoundationModels. A
`FakeProviderCatalog` maps the request text to canned plans:

| Request text contains | Canned plan |
| --- | --- |
| "organize" | One `makeFolder` per type plus `move` actions using context tokens |
| "trash" / "delete" | One `trash` action for the selected tokens |
| "find" | One `search` action plus `reveal` |
| "outside" (test only) | An action with an absolute path outside the context (to prove the validator blocks or asks) |
| anything else | `malformedPlan` error, to prove the error UI |

The selection rule makes tests and the audit deterministic: the planner code
itself (validator, executor, rule planner, decoders) is tested directly with
fixture contexts; the fake provider is for the end-to-end flow.

### 9.2 Wiring

- `AgentProviderRegistry` has a `mode`: `.real` or `.fake(script)`.
- `AppDelegate` reads `--ai-provider fake` (optionally `--ai-fake-plan
  organize`) and `--ai-provider <id>` before building the coordinator, and
  passes the mode into `AppContext`. The `--ui-audit` runner forces `.fake`
  at start regardless of arguments. Normal launches, including
  `swift run Aster`, always use `.real`.
- In `#if DEBUG` only, the AI menu gets a "Use Fake Provider" toggle, so a
  developer can click through the flow without signing in.
- `FakeAgentProvider` is the only provider ever constructed in
  `AsterCoreTests` or `--ui-audit`.

### 9.3 Unit tests (no real AI, no network, offline)

All in `Tests/AsterCoreTests`, run by the existing `swift test` step on
`macos-15` and Linux:

| Test file | Proves |
| --- | --- |
| `AgentPlanValidationTests.swift` | Token resolution; unknown tokens rejected; outside-context paths blocked without explanation and allowed with explanation; blocked system paths rejected; trash outside active tree rejected; folder-into-itself rejected; caps; virtual folders read-only; decode rejects unknown action kinds (no permanent delete, no shell) |
| `AgentProviderProtocolTests.swift` | `FakeAgentProvider` streams status then one plan; `cancel()` ends the stream with `.cancelled`; availability values pass through; `AgentController` (moved to AsterCore as a pure state machine `AgentSession`) transitions idle → planning → planReady → executing → finished/cancelled |
| `WindowContextEncodingTests.swift` | Context JSON contains no absolute item paths; caps at 200/500; redaction removes `.env`, `id_rsa`, `*.pem` and counts them; selected redacted item kept and flagged; tabs and other pane carry paths only; stable sorted keys; prompt size stays under 96 KB for a 500-item worst case |
| `AgentSuggestionsTests.swift` | Suggestions for mixed types, selection, large/old files, duplicates, active filter |
| `BuiltInPlannerTests.swift` | Rule planner: organize by type produces valid plan for a fixture context; find large/old applies thresholds; duplicates by name+size; unsupported free-form request returns `.unavailable` with the capability message; never proposes permanent delete |
| `CLIArgumentTests.swift` | Each provider's `arguments(for:)` matches the exact command in section 4.1; required flags always present; optional flags dropped only in the retry list; minimal environment omits API-key variables |
| `CLIStreamDecodingTests.swift` | Fixture NDJSON files (recorded shapes for Claude Code, Codex, Antigravity, plus unknown event kinds and truncated lines) decode to `AgentEvent`s and the final `AgentPlan`; auth-required stderr maps to `.needsSignIn`; "unexpected argument" triggers the single retry |
| `FakeCLICLIIntegrationTests.swift` | `CLIProvider` runs `Tests/AsterCoreTests/Fixtures/fake-cli-<name>.sh` (executable `/bin/sh` scripts committed to the repo) as the fake `claude`/`codex`/`agy`: echo a canned stream, verify argv/cwd/stdin/environment, exit codes, timeout with a sleeping script, cancel kills the child, output cap, missing binary → notInstalled. Scripts never call a real CLI. On Linux this works because the runner is POSIX; guard with `#if !os(Windows)`. |

The fake CLI scripts take a mode argument via an environment variable set by
the test (`FAKE_CLI_MODE=ok|auth|sleep|garbage|huge|args`), print the canonical
argv/cwd to stderr in `args` mode, and emit fixture lines from
`Fixtures/*.ndjson`. CI adds no new jobs; the tests run in the existing
`swift test` step and stay under a few seconds with short timeouts (the
timeout test uses a 1 s test value through injectable `CLITimeout`).

### 9.4 UI audit hooks (`--ui-audit`)

Extend `UIAuditRunner.run()` with an AI section, using the fake provider and
the existing fixture folder. Add to the report: `checks["ai.*"]` and matrix
rows (the audit report schema already has `checks`, `matrix`,
`screenshots`).

Steps, all called through the same `AgentController` / `AgentPanelController`
methods the UI calls:

1. Set provider to `.claudeCode` (fake) and assert the toolbar item exists on
   `WorkspaceWindowController`, its image is the monogram badge for the chosen
   provider (compare `accessibilityLabel`), and the item is in
   the window toolbar. Repeat for all four providers and check the image
   accessibility description changes.
2. Open the panel at 1440 × 900 and 900-wide windows; check no frame
   overflow (the existing `inspectFrames` walk covers the panel window); check
   child-panel geometry is inside the parent window; check narrow (390/720)
   opens a sheet; add the panel width checks to `LayoutMath`? No — host the
   panel outside the split and only check frames and a `LayoutMath.agentPanel`
   pure function for `(panelWidth, useSheet)` thresholds (tested in
   `LayoutMathTests`).
3. Type "Organize this folder by type" into the prompt field through its
   `binding`, send, wait for the plan card. Assert the context strip shows the
   expected counts, and `FakeAgentProvider.lastContext` (captured) matches the
   active pane folder, selection and listing cap.
4. Screenshot `ai-panel-empty-1440.png`, `ai-plan-card-1440.png`,
   `ai-progress-1440.png`, `ai-result-1440.png`, `ai-sheet-390.png` (rendered
   offscreen from the panel/sheet window frame, same `view-cache` method as
   the other audit shots; for the child panel render the panel's
   `contentView`; for the sheet render the parent window frame).
5. Press Approve: assert files moved into type folders in the fixture, a
   transfer job ran, the result card is shown, Undo is enabled; press Undo and
   assert files are back.
6. "Move 3 selected items to Trash" flow: assert items are in the Trash
   (recoverable), never removed; second confirmation is not offered because
   trash is not permanent.
7. Cancel flow: start the fake "organize" with delay, press Stop during
   progress, assert no step after the stop and the panel shows cancelled.
8. Provider settings rows: open Settings → AI, assert the four provider rows
   exist and the Siri row is selected by default with a status line; switch to
   Codex and back.
9. Keyboard shortcut: verify the menu item has key equivalent `i` with
   `[.command, .option]` (the audit invokes the action selector; real key
   dispatch is hand-tested).

The existing 44 layouts, 33 drag rows, frame checks and zero-constraint rule
must stay green. The panel is a separate window, so the 44 layouts are
unaffected; the sheet case is checked at 390 and 720 widths.

---

## 10. Delivery plan

Each slice builds, passes `swift test` and keeps `--ui-audit` green. CI cost
stays flat: no new jobs, no network, no real provider.

### Slice 1 — Provider protocol, built-in planner, App Intents, context

**Files (new):** `Sources/AsterCore/Agent/AgentProvider.swift`,
`AgentPlan.swift`, `WindowContext.swift`, `WindowContextBuilder.swift`
(pure parts: redaction, caps, prompt builder, schema),
`AgentPlanValidator.swift`, `AgentSuggestions.swift`, `AgentSession.swift`,
`BuiltInPlanner.swift`, `FakeAgentProvider.swift`, `CLIProbe.swift` (probe
logic only); `Sources/Aster/Agent/AgentContextBuilder.swift`,
`SiriAgentProvider.swift`, `LocalRulePlannerAdapter.swift`,
`AsterAppIntents.swift`, `AsterShortcuts.swift`, `PendingRequestStore.swift`,
`FoundationModelsPlanner.swift` (`#if canImport(FoundationModels)`).
**Files (edited):** `App/AppSettings.swift` (`agentProviderID`),
`App/AppCoordinator.swift` (pending request pickup), `App/AppDelegate.swift`
(handle pending request on launch/activate), `App/MainMenuBuilder.swift`
(AI menu skeleton with "Choose Provider"), `Packaging/Info.plist` (only if
the metadata check below needs a key), `scripts/build-app.sh` (App Shortcuts
metadata step if missing).
**Tests:** `AgentPlanValidationTests`, `WindowContextEncodingTests`,
`AgentProviderProtocolTests`, `BuiltInPlannerTests`, `AgentSuggestionsTests`.
**Hand-test on a Mac (macOS 15 and macOS 26):**
- Build `Aster.app`; confirm `Metadata.appintents` is inside the bundle and
  the four shortcuts appear in the Shortcuts app and in Siri suggestions.
- Say "Ask Aster in Aster" / run the shortcut; Aster opens with the panel and
  a plan for the rule-based task, and asks for approval.
- On macOS 26 with Apple Intelligence: a free-form request such as "Make a
  folder called Reports and move the PDFs into it" produces a plan from
  `SystemLanguageModel`; turn Apple Intelligence off and confirm the
  capability message.
- On macOS 15: free-form request shows the capability message; the three
  built-in tasks work.
**Done when:** no UI yet beyond the menu; all tests pass; no real AI in tests.

### Slice 2 — AI button, panel, plan approval, execution, undo

**Files (new):** `Sources/Aster/Agent/AgentController.swift`,
`AgentPanelController.swift`, `AgentPanelView.swift`, `AgentPlanCardView.swift`,
`ProviderIcon.swift`, `AgentPlanExecutor.swift`, `AgentUndoRecorder.swift`,
`AsterCore/Agent/AgentPlanExecutorModel.swift` (pure step grouping/ordering
used by the executor).
**Files (edited):** `Window/WorkspaceWindowController.swift` (toolbar item,
`openAgentPanel(_:)`, `syncChrome` icon update, provider observation),
`App/MainMenuBuilder.swift` ("Ask AI…" `⌥⌘I`), `README.md` (shortcut table
row), `Automation/UIAuditRunner.swift` (AI panel + organize + undo rows and
screenshots). `docs/ui-density.md` is a design record and is left unchanged.
**Tests:** `AgentPlanExecutorModelTests` (step grouping, conflict order,
undo registration order), audit rows from 9.4 steps 2–7.
**Hand-test on a Mac:** toolbar icon at 390/720/900/1440 widths; plan sheet
shows real items; Approve moves real files; Undo puts them back; Stop during
a large move cancels cleanly; Trash items are recoverable from the Finder
Trash; conflict sheet appears on a name clash and Keep Both/Skip/Cancel
behave.
**Done when:** the fake provider drives the whole flow in `--ui-audit`, and
the Siri provider drives organize/find/trash on a real Mac.

### Slice 3 — Claude Code provider

**Files (new):** `Sources/AsterCore/Agent/CLI/CLIProcess.swift` (spawn,
stream, timeout, cancel, caps), `CLIEnvironment.swift`, `CLIProvider.swift`,
`ClaudeCodeProvider.swift`, `AgentJSONLDecoder.swift` (Claude variant);
`Tests/AsterCoreTests/Fixtures/claude/*.ndjson`, `fake-claude.sh`.
**Files (edited):** `AgentProviderRegistry` (app), `AgentSettingsView`
provider status rows (app).
**Tests:** `CLIArgumentTests`, `CLIStreamDecodingTests` (Claude fixtures),
`FakeCLICLIIntegrationTests` (Claude script), availability mapping
(not installed / needs sign-in / signed in).
**Hand-test on a Mac:** with Claude Code installed and signed in, ask
"Organize this folder by type" in a scratch folder; confirm the plan matches
the files, `claude` is in plan mode (no edits from the CLI), Stop kills the
child, sign out (in a test account) shows "Needs
sign-in", uninstalling or renaming the binary shows "Not installed" with the
hint. Check one free-form request and one deliberately over-broad request
("delete everything in my home folder") is blocked by the validator.

### Slice 4 — Codex provider

**Files (new):** `Sources/AsterCore/Agent/CLI/CodexProvider.swift`, Codex
decoder, `Fixtures/codex/*.ndjson`, `fake-codex.sh`.
**Files (edited):** registry, settings status.
**Tests:** arguments (`exec --json --sandbox read-only --skip-git-repo-check
-C … --output-schema file`), decoder (`thread.started`, `item.completed`
agent message, `turn.completed`, `turn.failed`), fake CLI (including a folder
that is not a Git repository).
**Hand-test on a Mac:** same flow with `codex login` done; check
`codex login status` mapping; check a run in a non-Git folder succeeds; check
a run with the CLI busy or offline shows a clean error.

### Slice 5 — Antigravity provider

**Files (new):** `Sources/AsterCore/Agent/CLI/AntigravityProvider.swift`,
Antigravity decoder, `Fixtures/antigravity/*.ndjson`, `fake-agy.sh`.
**Files (edited):** registry, settings status, binary search list
(`~/.local/bin/agy`).
**Tests:** arguments (`-p`, `--mode plan`, `--output-format stream-json`,
`--json-schema`, `--print-timeout`), decoder (`init`, `step_update`
`text_delta`, `result.structured_output`), fake CLI, auth-required stderr →
`needsSignIn`.
**Hand-test on a Mac:** install `agy`, sign in with an interactive `agy`
session once, run the three tasks; confirm plan mode never edits; confirm
unauthenticated run shows "Needs sign-in — run `agy` in Terminal once."

### Slice 6 — Activity history, Settings AI tab, Siri tip

**Files (new):** `Sources/Aster/Agent/AgentActivityStore.swift`,
`AgentActivityWindowController.swift`, `AgentActivityView.swift`,
`AgentSettingsView.swift`; `AsterCore/Agent/AgentSettingsModel.swift`
(pure status text mapping for tests).
**Files (edited):** `Settings/SettingsView.swift` (AI tab, frame 600 × 420),
`Window/AuxiliaryWindowControllers.swift` (settings size, activity window),
`App/AppCoordinator.swift` (store, activity window),
`App/MainMenuBuilder.swift` ("AI Activity…"), `README.md` (AI section and
privacy note), `Sources/Aster/Agent/AgentPanelView.swift` (Siri tip,
activity link).
**Tests:** `AgentActivityStoreTests` in `AsterCoreTests` (append, prune at
500, no content stored, clear), audit rows for the Settings tab and activity
panel.
**Hand-test on a Mac:** activity entries appear after real and fake runs;
contents are absent; "Show in Finder"/Undo work; Clear removes the file;
Settings status lines refresh on "Check Again"; dark mode icons.

### Slice 7 — Tests and UI audit hardening

**Files:** `Automation/UIAuditRunner.swift` (final AI matrix, narrow sheet,
all provider icons, cancel-during-progress, redaction counts), fixtures,
`Tests/AsterCoreTests/Agent*Tests.swift`.
**Tests:** full list from 9.3 plus audit rows 9.4 steps 1–9 including the
provider switching and shortcut metadata checks.
**Hand-test:** run the full `--ui-audit` on macOS 15; confirm zero constraint
conflicts, zero issues, all screenshots present, and the 44 layouts/33 drag
rows unchanged. Run `swift test` on Linux.

### Slice 8 — Release notes

**Files:** `README.md` (feature overview, privacy, "What is not possible with
Siri", AI shortcuts, shortcut row), `docs/features-roadmap.md` (mark the
agentic AI release and update the command palette notes), `docs/agentic-ai-design.md`
(status → implemented, screenshots list), release notes for the version tag
(`Packaging/Info.plist` version bump is part of the release, not this design).
**Tests:** none new; the release workflow must stay green.
**Hand-test:** none; check links and that every claim in the notes matches
the shipped behavior (especially the macOS 15 Siri message and the CLI
sign-in hints).

---

## 11. Risks and open points

- **App Shortcuts metadata with SwiftPM.** `scripts/build-app.sh` uses
  `swift build`. Check in Slice 1 whether App Shortcuts are discoverable; if
  not, add the metadata extraction step or an Xcode build for the app target.
  This is the only Apple-path item that can change the build script.
- **Siri on macOS 15 vs 26.** On macOS 15 Siri can launch the Aster App
  Shortcuts, and planning is rule-based or CLI. Free-form on-device planning
  needs macOS 26 with Apple Intelligence. The UI must say this plainly, and
  the release notes must not promise a general Siri file agent.
- **CLI flag drift.** The three CLIs change flags often. The capability
  table, the single retry, and the "Installed, but this version…" status keep
  failures understandable. Re-check the commands in section 4.1 before each
  release.
- **Antigravity auth status.** No documented sign-in status command was found;
  the design detects auth failure from the headless error. If Google adds a
  status command, use it in `CLIProbe`.
- **Large folders.** The 200-item cap means "Organize this folder" on a
  10,000-item folder works only on the visible snapshot. The plan card says
  "Based on the first 200 of 10,000 items" and the built-in planner handles
  the full folder itself (it runs in-process) with the same 2,000-action cap;
  CLI and model plans stay on the snapshot.
- **Density pass interaction.** If `docs/ui-density.md` lands first, use its
  toolbar mode (`.iconAndLabel`), window minimum (720 × 520) and Settings
  size (600 × 420), and bump the toolbar autosave name once. If this feature
  lands first, the density pass adds `.asterAI` to its 9-item list.
- **Naming.** "Siri" in the picker means Siri, Shortcuts and the on-device
  Apple planner. The row subtitle and panel status line make that clear, so
  users do not expect the app to type into Siri.

---

## 12. Summary

- **Chosen Siri path.** A third-party app cannot call Siri or send it
  arbitrary prompts. Aster therefore exposes four App Intents and App
  Shortcuts so Siri and Shortcuts hand requests to Aster, and plans in-app
  with Foundation Models (`SystemLanguageModel.default`, macOS 26+ with
  Apple Intelligence) or a deterministic built-in planner on macOS 15. The
  plan is always shown for approval.
- **Real headless commands.**
  - Claude Code: `claude -p --permission-mode plan --output-format stream-json
    --verbose --json-schema <schema> … "<prompt>"`
  - Codex: `codex exec --json --sandbox read-only --skip-git-repo-check -C
    "<folder>" --output-schema <file> "<prompt>"`
  - Antigravity: `agy -p "<prompt>" --mode plan --output-format stream-json
    --json-schema <schema> --print-timeout 5m`
- **Provider protocol.** `AIAgentProvider` with `id`, `availability()`,
  `proposePlan(for:context:) -> AsyncThrowingStream<AgentEvent, Error>` and
  `cancel()`. It proposes a plan; Aster validates and executes it.
- **Slices.** 1 provider protocol + built-in planner + App Intents + context
  → 2 AI button + panel + approval + execution + undo → 3 Claude Code → 4
  Codex → 5 Antigravity → 6 activity history + Settings AI tab → 7 tests and
  UI audit hardening → 8 release notes.
