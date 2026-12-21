# System design standards for Aster (Swift/AppKit desktop app)

## Shape

- `AsterCore` holds pure logic with no AppKit: models, format catalogue, conversion protocol, queue, engine detection, donut geometry, settings keys. It must compile and test on Linux.
- The app target is a thin shell: window controllers, views, menus, and adapters that call core types. No file IO or business rules in a view controller beyond wiring.
- Helpers are separate executables with a line protocol (JSON lines), bundled and signed with the app. The app talks to them through a client in core with restart, cancel and per-job errors.
- One settings model, one storage domain, typed keys. Features read switches through it; a switch off means no entry point, no work started.

## Change discipline

1. One goal per change. Small commits with clear messages, authored as the repo owner, no assistant or tool names.
2. New behavior gets a test in core first when it can be pure. UI gets an audit row that calls the same method the UI calls, because synthetic events are unreliable.
3. Never loosen a threshold to make a check pass. Fix the work, or explain in the PR why the measurement was wrong.
4. Every family, provider or feature ships with: a switch, a default, a description, a disabled reason when it cannot run, and tests with fakes. No network, no downloads, no system changes in tests.
5. Keep dependency injection at the seams: file system, clock, engine locator, helper runner, settings store. Tests substitute them. No singletons reached from deep code.
6. Concurrency: UI on the main actor only. Reads, decoding and sorting on background tasks with cancellation when the folder changes. State that crosses threads is `Sendable`; progress and results come back in order.
7. Error handling: every boundary returns a typed error with a user sentence and a machine code. No silent `try?` around user actions.
8. Performance budget: main thread block under 50 ms per interaction, first frame under 50 ms for a new pane or tab, no unbounded memory growth for thumbnails. Measure on the real Mac runner.
9. Build and test on the self-hosted Mac runner (tests, app, DMG, UI audit). One dispatch per verification, tag-only releases.
10. Docs live with the code: design doc names the slices, each slice updates the doc when reality differs.

## Review questions

- Can this logic be tested without launching the app? If not, move it.
- What happens at 10,000 files, a slow network share, a denied folder, a missing engine, a dead helper process, a cancel mid job?
- Which switch turns this off, and does turning it off leave no trace in the UI?
- What is the cost on the main thread, and where is the number?
- Is every user-facing sentence in the app language, with no internal names?
