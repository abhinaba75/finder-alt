import AppKit
import Foundation
import AsterCore

private var auditExceptionDirectory: URL?

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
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
        NSApp.servicesProvider = self
        MainMenuBuilder.applyConversionShortcut()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(conversionSettingsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    @objc private func conversionSettingsChanged() {
        if Thread.isMainThread {
            MainMenuBuilder.applyConversionShortcut()
        } else {
            DispatchQueue.main.async { MainMenuBuilder.applyConversionShortcut() }
        }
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
        let activeTransfers = coordinator.context.transfers.activeJobCount
        let activeConversions = coordinator.context.conversion.activeJobCount
        if waitingToTerminate || (activeTransfers == 0 && activeConversions == 0) {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if activeTransfers > 0, activeConversions == 0 {
            alert.messageText = activeTransfers == 1 ? "A Transfer Is Still Running" : "\(activeTransfers) Transfers Are Still Running"
            alert.informativeText = "Stop active transfers and quit? Files already copied stay in place. Unfinished temporary files are removed and each source is kept."
            alert.addButton(withTitle: "Stop Transfers and Quit")
        } else if activeConversions > 0, activeTransfers == 0 {
            alert.messageText = activeConversions == 1 ? "A Conversion Is Still Running" : "\(activeConversions) Conversions Are Still Running"
            alert.informativeText = "Stop active conversions and quit? Outputs already written stay in place, and each source is kept."
            alert.addButton(withTitle: "Stop Conversions and Quit")
        } else {
            alert.messageText = "Transfers and Conversions Are Still Running"
            alert.informativeText = "Stop active transfers and conversions and quit? Files already copied and outputs already written stay in place. Unfinished temporary files are removed and each source is kept."
            alert.addButton(withTitle: "Stop and Quit")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            return .terminateCancel
        }

        waitingToTerminate = true
        Task { @MainActor in
            await coordinator.context.transfers.cancelAllAndWait()
            await coordinator.context.conversion.cancelAllAndWait()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Finder Service

    /// Handles the "Convert with Aster" Finder Service. Queues the files and
    /// shows the Convert to menu once the coordinator and a window are ready.
    @objc func convertWithAster(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL])?.map { $0 as URL } ?? []
        guard let coordinator else {
            error.pointee = "Aster is not ready yet." as NSString
            return
        }
        if let message = coordinator.handleFinderService(filenames: urls.map(\.path)) {
            error.pointee = message as NSString
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let conversion = coordinator?.context.conversion else { return false }
        switch menuItem.action {
        case #selector(showConversions(_:)):
            return conversion.isSwitchOn("enabled")
        case #selector(conversionCancelAll(_:)):
            return conversion.hasActiveJobs
        case #selector(conversionClearFinished(_:)):
            return !conversion.finishedJobs.isEmpty
        case #selector(conversionRevealOutput(_:)), #selector(conversionOpenOutput(_:)):
            return conversion.lastSucceededJob != nil
        default:
            return true
        }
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

    @objc func showConversions(_ sender: Any?) {
        coordinator?.showConversions()
    }

    @objc func conversionCancelAll(_ sender: Any?) {
        coordinator?.cancelAllConversions()
    }

    @objc func conversionClearFinished(_ sender: Any?) {
        coordinator?.clearFinishedConversions()
    }

    @objc func conversionRevealOutput(_ sender: Any?) {
        coordinator?.revealLastConversionOutput()
    }

    @objc func conversionOpenOutput(_ sender: Any?) {
        coordinator?.openLastConversionOutput()
    }
}
