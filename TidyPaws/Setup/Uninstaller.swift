import AppKit
import os
import TidyPawsKit

/// Help ▸ Uninstall TidyPaws…: closes TidyPaws Helper, taking the broom out of the menu bar, and takes it out of the
/// login items, and, if the person asks, deletes TidyPaws' settings, Ignore List, Activity record and downloads. Then the
/// Finder shows TidyPaws for the person to move to the Trash. Deleting the app alone closes the Helper (see
/// `AppRemovalWatch`) but leaves its login item behind. Nothing here is root's, so no password is asked for.
@MainActor
struct Uninstaller {
    let model: AppModel
    private let log = Logger(subsystem: TidyIdentifiers.app, category: "Setup")

    /// Set once the person chose to delete everything: the window saves a little as TidyPaws quits, which goes again.
    static var erasing = false

    /// Asks first, with a choice to delete the settings and the Activity record too.
    func confirm(in window: NSWindow?) {
        guard model.snapshot?.work == nil else {
            model.problem = "TidyPaws is busy with something else. Try again once it’s done."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Uninstall TidyPaws?"
        alert.informativeText = "TidyPaws closes TidyPaws Helper and takes it out of your login items. Then the Finder shows TidyPaws for you to move it to the Trash. Anything TidyPaws moved to the Trash stays there."
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Also delete TidyPaws’ settings, Ignore List and Activity record"
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let erasing = alert.suppressionButton?.state == .on
            Task {
                let problems = await run(erasing: erasing)
                finish(problems, erased: erasing, in: window)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }

    /// Removes it all, step by step, going on past what fails, and says what couldn't be removed.
    func run(erasing: Bool) async -> [String] {
        var problems: [String] = []
        model.letHelperGo()
        do {
            try await Task.detached { try HelperRegistration.unregisterAll() }.value
        } catch {
            problems.append("TidyPaws Helper is still in your login items (\(error.localizedDescription)). Remove it in System Settings ▸ General ▸ Login Items & Extensions.")
        }
        if await !Self.closeHelpers() {
            problems.append("TidyPaws Helper couldn’t be closed.")
        }
        if erasing {
            Self.erasing = true
            problems += Self.erase()
        }
        log.info("Uninstalled, with \(problems.count) problems\(erasing ? ", data deleted" : "", privacy: .public)")
        return problems
    }

    /// Closes any TidyPaws Helper still open, whichever copy of TidyPaws it came from, so the broom leaves the menu bar.
    /// Taking the launch agent out of macOS closes the one it opened; a Helper from a copy registered elsewhere can stay.
    /// Asked to quit first, then made to. Says whether none is left.
    private static func closeHelpers() async -> Bool {
        func open() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: TidyIdentifiers.helper).filter { !$0.isTerminated }
        }
        for helper in open() { helper.terminate() }
        for _ in 0 ..< 6 where !open().isEmpty {
            try? await Task.sleep(for: .milliseconds(500))
        }
        for helper in open() { helper.forceTerminate() }
        for _ in 0 ..< 4 where !open().isEmpty {
            try? await Task.sleep(for: .milliseconds(500))
        }
        return open().isEmpty
    }

    /// Deletes what TidyPaws and its Helper keep in the home folder, and says what couldn't be deleted.
    @discardableResult
    static func erase() -> [String] {
        let library = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        var places = [TidyIdentifiers.supportFolder()]
        for id in [TidyIdentifiers.app, TidyIdentifiers.helper] {
            places.append(library.appendingPathComponent("Caches/\(id)"))
            places.append(library.appendingPathComponent("HTTPStorages/\(id)"))
            places.append(library.appendingPathComponent("Saved Application State/\(id).savedState"))
        }
        var problems: [String] = []
        for place in places where FileManager.default.fileExists(atPath: place.path) {
            do {
                try FileManager.default.removeItem(at: place)
            } catch {
                problems.append("\((place.path as NSString).abbreviatingWithTildeInPath) wasn’t deleted: \(error.localizedDescription)")
            }
        }
        for id in [TidyIdentifiers.app, TidyIdentifiers.helper] {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        return problems
    }

    /// Says how it went, then shows TidyPaws in the Finder and quits.
    private func finish(_ problems: [String], erased: Bool, in window: NSWindow?) {
        let alert = NSAlert()
        var lines: [String] = []
        if problems.isEmpty {
            alert.messageText = "TidyPaws is almost gone"
            lines.append("To finish, move TidyPaws to the Trash. The Finder shows it when you click Show in Finder.")
        } else {
            alert.alertStyle = .warning
            alert.messageText = "Some of TidyPaws couldn’t be removed"
            lines += problems
        }
        lines.append(erased ? "Its settings, Ignore List and Activity record are deleted."
            : "Its settings, Ignore List and Activity record are kept, in case you install TidyPaws again.")
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Quit")
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            NSApp.terminate(nil)
        }
        if let window, window.isVisible { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }
}
