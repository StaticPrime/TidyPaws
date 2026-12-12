import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Browser Tabs: listing tabs, finding pages open twice, and the scripts that do it")
struct BrowserTabsTests {
    private func tab(_ window: String, _ order: Int, _ id: String, _ index: Int, _ url: String, active: Bool = false,
                     browser: String = "com.google.Chrome") -> BrowserTab {
        BrowserTab(browser: browser, window: window, windowOrder: order, tab: id, index: index, isActive: active, url: url,
                   title: url)
    }

    @Test("What a list script prints is read back, a title with the separator in it whole")
    func parsing() {
        let f = TabScript.field, r = TabScript.row
        let output = ["1001\(f)1\(f)7\(f)1\(f)1\(f)https://example.com/\(f)Example",
                      "1001\(f)1\(f)8\(f)2\(f)0\(f)https://news.example/a\(f)News\(f)more",
                      "broken"].joined(separator: r) + "\n"
        let tabs = TabScript.parse(output, browser: "com.google.Chrome")
        #expect(tabs.count == 2)
        #expect(tabs[0] == tab("1001", 1, "7", 1, "https://example.com/", active: true).with(title: "Example"))
        #expect(tabs[1].title == "News\(f)more" && !tabs[1].isActive && tabs[1].index == 2)
        #expect(tabs[1].key == "1001\(f)8\(f)https://news.example/a")
        #expect(TabScript.parse("", browser: "com.apple.Safari").isEmpty)
        #expect(TabScript.closed("3\n") == 3 && TabScript.closed("") == 0)
    }

    @Test("Addresses are compared without case in the host, a default port or what follows #, and only web pages")
    func pages() {
        #expect(DuplicateTabs.page("HTTPS://Example.COM:443/Path?q=1#top") == "https://example.com/Path?q=1")
        #expect(DuplicateTabs.page("http://example.com") == "http://example.com/")
        #expect(DuplicateTabs.page("https://example.com/a?q=1") != DuplicateTabs.page("https://example.com/a?q=2"))
        #expect(DuplicateTabs.page("chrome://newtab/") == nil)
        #expect(DuplicateTabs.page("favorites://") == nil)
        #expect(DuplicateTabs.page("") == nil)
    }

    @Test("In Chrome, a page open twice anywhere keeps the tab showing, and never offers a tab that's showing")
    func chromium() {
        let tabs = [
            tab("1", 1, "a", 1, "https://example.com/"),
            tab("1", 1, "b", 2, "https://example.com/#x"),
            tab("2", 2, "c", 1, "https://example.com/", active: true),
            tab("1", 1, "d", 3, "https://other.example/", active: true),
            tab("2", 2, "e", 2, "https://other.example/", active: false),
            tab("1", 1, "f", 4, "https://alone.example/"),
            tab("1", 1, "g", 5, "chrome://newtab/"),
            tab("2", 2, "h", 3, "chrome://newtab/"),
        ]
        let found = DuplicateTabs.find(tabs, kind: .chromium)
        #expect(found.map(\.page) == ["https://example.com/", "https://other.example/"])
        #expect(found[0].kept?.tab == "c")
        #expect(found[0].extra.map(\.tab) == ["a", "b"])
        #expect(found[1].kept?.tab == "d" && found[1].extra.map(\.tab) == ["e"])
        #expect(found.allSatisfy { $0.extra.allSatisfy { !$0.isActive } })
    }

    @Test("Showing in two windows, both stay, and with none showing the front window's leftmost stays")
    func keeping() {
        let both = DuplicateTabs.find([tab("1", 1, "a", 1, "https://example.com/", active: true),
                                       tab("2", 2, "b", 1, "https://example.com/", active: true)], kind: .chromium)
        #expect(both.isEmpty)
        let none = DuplicateTabs.find([tab("2", 2, "a", 1, "https://example.com/"),
                                       tab("1", 1, "b", 4, "https://example.com/"),
                                       tab("1", 1, "c", 2, "https://example.com/")], kind: .chromium)
        #expect(none.first?.kept?.tab == "c" && none.first?.extra.map(\.tab) == ["b", "a"])
    }

    @Test("In Safari, only tabs in the same window count, since a pinned tab shows in every window")
    func safari() {
        let safari = "com.apple.Safari"
        let tabs = [
            tab("10", 1, "1", 1, "https://pinned.example/", browser: safari),
            tab("20", 2, "1", 1, "https://pinned.example/", browser: safari),
            tab("10", 1, "2", 2, "https://twice.example/", active: true, browser: safari),
            tab("10", 1, "3", 3, "https://twice.example/", browser: safari),
        ]
        let found = DuplicateTabs.find(tabs, kind: .safari)
        #expect(found.count == 1)
        #expect(found[0].kept?.index == 2 && found[0].extra.map(\.index) == [3])
    }

    @Test("The scripts never run anything in a page, never start a browser, and compile without any dictionary")
    func scripts() throws {
        for kind in [TabBrowser.Kind.chromium, .safari] {
            for script in [TabScript.list(kind), TabScript.close(kind)] {
                #expect(!script.localizedCaseInsensitiveContains("javascript"))
                #expect(!script.contains("CrSuExJa") && !script.contains("dojs"))
                #expect(script.contains("if application id target is not running then return"))
                // The incognito windows Chrome says it has are left alone.
                if kind == .chromium { #expect(script.contains("is not \"incognito\"")) }
                // Compiled only, with the browser unnamed until it runs: no event goes anywhere.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let source = folder.appendingPathComponent("tabs.applescript")
                try script.write(to: source, atomically: true, encoding: .utf8)
                let compile = Process()
                compile.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
                compile.arguments = ["-o", folder.appendingPathComponent("tabs.scpt").path, source.path]
                compile.standardError = FileHandle.nullDevice
                try compile.run()
                compile.waitUntilExit()
                #expect(compile.terminationStatus == 0, "\(kind)")
            }
        }
        // Closing never touches the tab showing in a window.
        #expect(TabScript.close(.chromium).contains("if k is not shown then"))
        #expect(TabScript.close(.safari).contains("if k is not shown then"))
    }

    @Test("macOS's refusal is told apart, and every browser offered is one with a dictionary for tabs")
    func browsers() {
        #expect(TabScript.isNotAllowed("execution error: Not authorized to send Apple events to Google Chrome. (-1743)"))
        #expect(!TabScript.isNotAllowed("execution error: Google Chrome got an error: Can’t get window 1. (-1728)"))
        #expect(TabBrowser.named("com.google.Chrome")?.kind == .chromium)
        #expect(TabBrowser.named("org.mozilla.firefox") == nil)
        #expect(TabBrowser.named("company.thebrowser.Browser") == nil)
        #expect(Set(TabBrowser.all.map(\.bundleID)).count == TabBrowser.all.count)
    }
}

private extension BrowserTab {
    func with(title: String) -> BrowserTab {
        var tab = self
        tab.title = title
        return tab
    }
}
