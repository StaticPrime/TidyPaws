import AppKit
import SwiftUI
import TidyPawsKit

@main
struct TidyPawsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("TidyPaws", id: "main") {
            RootView(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About TidyPaws") { AboutWindowController.show() }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { delegate.model.perform(.checkForUpdates) }
            }
            CommandGroup(replacing: .appSettings) { SettingsMenuItem() }
            CommandMenu("Tidy Up") {
                Button("Scan") { delegate.model.scan(.tidyUp) }
                    .keyboardShortcut("1", modifiers: [.command, .shift])
                    .disabled(delegate.model.snapshot?.work != nil)
            }
            CommandGroup(replacing: .help) {
                Button("Uninstall TidyPaws…") {
                    Uninstaller(model: delegate.model).confirm(in: NSApp.keyWindow ?? NSApp.mainWindow)
                }
            }
        }

        Settings {
            SettingsView(model: delegate.model)
        }
        // Its menu item is the one above.
        .commandsRemoved()
    }
}

/// TidyPaws ▸ Settings…, in place of the one the Settings scene brings, which macOS draws a gear beside.
private struct SettingsMenuItem: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") { openSettings() }
            .keyboardShortcut(",")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var opening: Opening?

    func applicationWillFinishLaunching(_: Notification) {
        if HelperRegistration.refreshIfAsked() { exit(0) }
        #if DEBUG
        if HelperRegistration.unregisterIfAsked() { exit(0) }
        if Snapshots.isWanted { return }
        #endif
        // The splash screen and the update check come first; the window waits for them (see Opening).
        model.beginOpening()
        model.start()
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
        Snapshots.run()
        if Snapshots.isWanted { return }
        #endif
        let opening = Opening(model: model)
        self.opening = opening
        opening.start()
    }

    /// The Dock icon brings the window forward, but not while TidyPaws is still opening (or updating as it opens): the
    /// window comes once it has.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        model.hasOpened
    }

    func application(_: NSApplication, open urls: [URL]) {
        model.open(urls)
    }

    func applicationDidBecomeActive(_: Notification) {
        model.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    /// After Uninstall with everything deleted, what the window saved as it closed goes too.
    func applicationWillTerminate(_: Notification) {
        if Uninstaller.erasing { Uninstaller.erase() }
    }

    /// Never while macOS's installer is replacing the app.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        model.updater.isInstalling ? .terminateCancel : .terminateNow
    }
}
