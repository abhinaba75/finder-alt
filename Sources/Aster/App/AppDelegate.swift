import AppKit
import Foundation
import AsterCore

private var auditExceptionDirectory: URL?

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?
    private var waitingToTerminate = false
    private var auditRunner: UIAuditRunner?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Explicit tabs only: ⌘N opens a separate window, ⌘T and the tab-bar
        // plus button add tabs through addTabbedWindow(_:ordered:).
        NSWindow.allowsAutomaticWindowTabbing = false
        let coordinator = AppCoordinator()
        self.coordinator = coordinator
        _ = NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = MainMenuBuilder.build(appDelegate: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator?.showInitialWindow()
        NSApp.activate()

        if let index = CommandLine.arguments.firstIndex(of: "--ui-audit"), let coordinator {
            let next = CommandLine.arguments.indices.contains(index + 1) ? CommandLine.arguments[index + 1] : nil
            let directory = next ?? NSTemporaryDirectory() + "/aster-ui-audit"
            let auditDirectory = URL(fileURLWithPath: directory, isDirectory: true)
            auditExceptionDirectory = auditDirectory
            NSSetUncaughtExceptionHandler { exception in
                let text = "\(exception.name.rawValue): \(exception.reason ?? "")\n\(exception.callStackSymbols.joined(separator: "\n"))\n"
                NSLog("AsterUIAudit exception: %@", text)
                if let target = auditExceptionDirectory?.appendingPathComponent("audit-exception.log") {
                    try? text.write(to: target, atomically: true, encoding: .utf8)
                }
            }
            let runner = UIAuditRunner(
                coordinator: coordinator,
                outputDirectory: auditDirectory
            )
            auditRunner = runner
            Task { @MainActor in
                let passed = await runner.run()
                exit(passed ? 0 : 1)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Utility panels (Settings, Transfers) can keep hasVisibleWindows true
        // after the last browser window closes. Reopen a browser window then.
        if !flag || coordinator?.windowControllers.isEmpty == true {
            coordinator?.showInitialWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        coordinator?.handleOpenFiles(urls)
        application.reply(toOpenOrPrint: .success)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.context.conversion.shutdown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator else { return .terminateNow }
        if waitingToTerminate || !coordinator.context.transfers.hasActiveJobs {
            return .terminateNow
        }

        let active = coordinator.context.transfers.activeJobCount
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = active == 1 ? "A Transfer Is Still Running" : "\(active) Transfers Are Still Running"
        alert.informativeText = "Stop active transfers and quit? Files already copied stay in place. Unfinished temporary files are removed and each source is kept."
        alert.addButton(withTitle: "Stop Transfers and Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            return .terminateCancel
        }

        waitingToTerminate = true
        Task { @MainActor in
            await coordinator.context.transfers.cancelAllAndWait()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Menu actions

    @objc func newWindow(_ sender: Any?) {
        coordinator?.openNewWindow()
    }

    @objc func newTab(_ sender: Any?) {
        coordinator?.openNewTab()
    }

    @objc func showSettings(_ sender: Any?) {
        coordinator?.showSettings()
    }
}
