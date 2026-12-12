import AppKit
import TidyPawsKit

/// One browser's tabs, as Browser Tabs last looked: what it uses, and the pages open in it more than once.
struct BrowserTabsLook: Identifiable, Equatable {
    enum Problem: Equatable {
        /// macOS didn't let TidyPaws ask it: the person said no, or hasn't been asked here.
        case notAllowed
        case failed(String)
    }

    var browser: TabBrowser
    /// The app, for its icon and what it uses.
    var path: String
    var tabs: [BrowserTab] = []
    var duplicates: [DuplicateTabs] = []
    /// What the browser and its helpers use together.
    var memory: UInt64?
    var problem: Problem?

    var id: String { browser.bundleID }
}

/// Browser Tabs: asks each browser that's open for its tabs, through osascript, and closes the copies of pages
/// chosen. The first time for each browser, macOS asks whether TidyPaws may; a browser that isn't open is never asked,
/// which would start it.
extension AppModel {
    static let automationSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    /// The browsers open now that can be asked, each once, with where each is.
    static func openTabBrowsers() -> [(browser: TabBrowser, path: String)] {
        var found: [(browser: TabBrowser, path: String)] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, let browser = TabBrowser.named(id),
                  !found.contains(where: { $0.browser == browser }) else { continue }
            found.append((browser, app.bundleURL?.path ?? ""))
        }
        return TabBrowser.all.compactMap { browser in found.first { $0.browser == browser } }
    }

    /// Asks each browser that's open for its tabs, one after another, since macOS may ask about each, and ticks every
    /// extra copy of a page to begin with.
    func lookAtTabs() {
        #if DEBUG
        if Snapshots.isWanted { return }
        #endif
        guard !lookingAtTabs else { return }
        lookingAtTabs = true
        let browsers = Self.openTabBrowsers()
        let runner = CommandRunner.system(environment: .current())
        let leaving: Set<String> = [Bundle.main.bundlePath]
        Task {
            let looks = await Task.detached(priority: .userInitiated) {
                var reader = ProcessReader()
                let heavy = HeavyApp.group(reader.read(), leaving: leaving)
                return browsers.map { browser, path in
                    var look = BrowserTabsLook(browser: browser, path: path)
                    look.memory = heavy.first { $0.path == path }?.memory
                    // Long enough for the person to answer macOS's question the first time.
                    let result = runner.run(ToolCommand(program: "/usr/bin/osascript",
                                                        arguments: ["-e", TabScript.list(browser.kind), browser.bundleID],
                                                        timeout: 180))
                    if result.succeeded {
                        look.tabs = TabScript.parse(result.output, browser: browser.bundleID)
                        look.duplicates = DuplicateTabs.find(look.tabs, kind: browser.kind)
                    } else if TabScript.isNotAllowed(result.output) {
                        look.problem = .notAllowed
                    } else {
                        look.problem = .failed(result.timedOut ? "\(browser.name) didn’t answer."
                            : result.lastLine ?? "\(browser.name) couldn’t be asked.")
                    }
                    return look
                }
            }.value
            browserTabs = looks
            tabsChosen = Set(looks.flatMap { $0.duplicates.flatMap(\.extra) }.map(\.id))
            lookingAtTabs = false
        }
    }

    /// The extra copies of pages ticked to close.
    var chosenTabs: [BrowserTab] {
        (browserTabs ?? []).flatMap { $0.duplicates.flatMap(\.extra) }.filter { tabsChosen.contains($0.id) }
    }

    /// Ticks or unticks every extra copy of a page.
    func choose(_ duplicates: DuplicateTabs, _ on: Bool) {
        let ids = duplicates.extra.map(\.id)
        if on { tabsChosen.formUnion(ids) } else { tabsChosen.subtract(ids) }
    }

    /// Closes what's ticked, a browser at a time, then looks again. Each tab closes only while it still shows the page
    /// it did, and never the one showing in its window.
    func closeChosenTabs() {
        confirmingSpeed = nil
        let chosen = chosenTabs
        guard !chosen.isEmpty else { return }
        let runner = CommandRunner.system(environment: .current())
        let byBrowser = Dictionary(grouping: chosen, by: \.browser)
        lookingAtTabs = true
        Task {
            let left = await Task.detached(priority: .userInitiated) {
                var left = 0
                for (bundleID, tabs) in byBrowser {
                    guard let browser = TabBrowser.named(bundleID) else { continue }
                    let result = runner.run(ToolCommand(program: "/usr/bin/osascript",
                                                        arguments: ["-e", TabScript.close(browser.kind), bundleID]
                                                            + tabs.map(\.key),
                                                        timeout: 120))
                    left += tabs.count - (result.succeeded ? TabScript.closed(result.output) : 0)
                }
                return left
            }.value
            lookingAtTabs = false
            if left > 0 {
                problem = left == 1 ? "1 tab was left open: it had moved to another page, or its browser didn’t answer."
                    : "\(left) tabs were left open: they had moved to other pages, or their browser didn’t answer."
            }
            lookAtTabs()
        }
    }

    #if DEBUG
    /// For `-TPSnapshots`: shows a made-up look at the browsers' tabs.
    func show(tabs looks: [BrowserTabsLook]?) {
        browserTabs = looks
        tabsChosen = Set((looks ?? []).flatMap { $0.duplicates.flatMap(\.extra) }.map(\.id))
    }
    #endif
}
