#if DEBUG
import AppKit
import TidyPawsKit

/// Made-up records for Speed, for `-TPSnapshots`.
extension Snapshots {
    /// A look at Speed: Spotlight found slow, a VPN connected, a few things that start by themselves, and three
    /// snapshots.
    static func sampleSpeed(_ now: Date) -> SpeedReport {
        let home = NSHomeDirectory()
        let check = MaintenanceCheck(spotlightSearches: [4.2, 5.1], vpnConnected: true, mailIsOpen: false)
        func owner(_ name: String, _ id: String) -> BackgroundItem.Owner {
            BackgroundItem.Owner(name: name, bundleID: id, path: "/Applications/\(name).app")
        }
        let items = [
            BackgroundItem(label: "com.example.waypoint.updater", kind: .launchAgent, scope: .user,
                           path: home + "/Library/LaunchAgents/com.example.waypoint.updater.plist",
                           program: "/Applications/Waypoint Browser.app/Contents/Helpers/Updater", programExists: true,
                           owner: owner("Waypoint Browser", "com.example.waypoint"), isDisabled: false),
            BackgroundItem(label: "com.example.sketchpad.sync", kind: .launchAgent, scope: .user,
                           path: home + "/Library/LaunchAgents/com.example.sketchpad.sync.plist",
                           program: "/Applications/Sketchpad Pro.app/Contents/MacOS/SyncAgent", programExists: false,
                           isDisabled: false),
            BackgroundItem(label: "com.example.tunebox.mini", kind: .launchAgent, scope: .everyone,
                           path: "/Library/LaunchAgents/com.example.tunebox.mini.plist",
                           program: "/Applications/Tunebox.app/Contents/MacOS/Mini", programExists: true,
                           owner: owner("Tunebox", "com.example.tunebox"), isDisabled: true),
            BackgroundItem(label: "com.example.tunnel.helper", kind: .launchDaemon, scope: .systemDaemon,
                           path: "/Library/LaunchDaemons/com.example.tunnel.helper.plist",
                           program: "/Library/PrivilegedHelperTools/com.example.tunnel.helper", programExists: true,
                           helperTool: "/Library/PrivilegedHelperTools/com.example.tunnel.helper",
                           owner: owner("Tunnel VPN", "com.example.tunnel"), isDisabled: false),
            BackgroundItem(label: "com.example.oldapp.installer", kind: .helperTool, scope: .systemDaemon,
                           path: "/Library/PrivilegedHelperTools/com.example.oldapp.installer",
                           program: "/Library/PrivilegedHelperTools/com.example.oldapp.installer", programExists: true),
            BackgroundItem(label: "com.example.quill.LoginHelper", kind: .loginItem, scope: .insideApp,
                           path: "/Applications/Quill.app/Contents/Library/LoginItems/QuillHelper.app",
                           program: "/Applications/Quill.app/Contents/Library/LoginItems/QuillHelper.app/Contents/MacOS/QuillHelper",
                           programExists: true, owner: owner("Quill", "com.example.quill")),
        ]
        let hour: TimeInterval = 3600
        let snapshots = [now - 20 * hour, now - 9 * hour, now - 2 * hour].map { date in
            let stamp = Self.stamp(date)
            return LocalSnapshot(name: "com.apple.TimeMachine.\(stamp).local", stamp: stamp, date: date)
        }
        return SpeedReport(tasks: SpeedReport.tasks(check), items: items, snapshots: snapshots, lookedAt: now - 40)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }

    /// The apps using the most, as Heavy Apps reads them.
    static func sampleHeavy() -> [HeavyApp] {
        [HeavyApp(path: "/Applications/Waypoint Browser.app", name: "Waypoint Browser", pids: [401, 402, 403, 404, 405],
                  memory: 3_410_000_000, cpu: 0.42),
         HeavyApp(path: "/Applications/Xcode.app", name: "Xcode", pids: [510, 511], memory: 2_120_000_000, cpu: 1.38),
         HeavyApp(path: "/Applications/Sketchpad Pro.app", name: "Sketchpad Pro", pids: [620], memory: 1_060_000_000,
                  cpu: 0.03),
         HeavyApp(path: "/Applications/Tunebox.app", name: "Tunebox", pids: [730, 731], memory: 412_000_000, cpu: 0.06),
         HeavyApp(path: "/System/Applications/Mail.app", name: "Mail", pids: [840], memory: 298_000_000, cpu: 0.01)]
    }

    static func speedShots(ready: HelperSnapshot, now: Date, small: NSSize) -> [Shot] {
        let speed = sampleSpeed(now)
        var looked = ready
        looked.speedAt = now - 40
        var looking = ready
        looking.work = WorkProgress(tool: .backgroundItems, tools: [.maintenance, .backgroundItems, .localSnapshots],
                                    kind: .scanning, current: "Looking at what starts by itself", startedAt: now - 3)
        let ran = [MaintenanceOutcome(task: .clearQuickLook, status: .done,
                                      message: Maintenance.doneMessage(.clearQuickLook))]
        let sheet = NSSize(width: 480, height: 280)
        var shots = [
            Shot(name: "speed-landing", snapshot: ready, page: .speed),
            Shot(name: "speed-looking", snapshot: looking, page: .speed),
            Shot(name: "speed", snapshot: looked, page: .speed, speed: speed,
                 speedTasks: [.reindexSpotlight], speedOutcomes: ran),
            Shot(name: "speed-small", snapshot: looked, page: .speed, size: small, speed: speed,
                 speedTasks: [.reindexSpotlight], speedOutcomes: ran),
            Shot(name: "speed-items", snapshot: looked, page: .speed, speed: speed, speedPart: .backgroundItems),
            Shot(name: "speed-heavy", snapshot: looked, page: .speed, speed: speed, speedPart: .heavyApps,
                 heavy: sampleHeavy()),
            Shot(name: "speed-snapshots", snapshot: looked, page: .speed, speed: speed, speedPart: .localSnapshots,
                 speedSnapshots: [speed.snapshots![0].stamp]),
            Shot(name: "speed-confirm", snapshot: looked, page: .speed, confirm: true, size: sheet, speed: speed,
                 speedTasks: [.flushDNS, .reindexSpotlight], speedSheet: .runMaintenance),
            Shot(name: "speed-remove-confirm", snapshot: looked, page: .speed, confirm: true, size: sheet, speed: speed,
                 speedSheet: .removeItem(speed.items[3])),
            Shot(name: "speed-snapshots-confirm", snapshot: looked, page: .speed, confirm: true, size: sheet, speed: speed,
                 speedSnapshots: [speed.snapshots![0].stamp], speedSheet: .deleteSnapshots),
        ]
        shots.append(Shot(name: "speed-user-remove-confirm", snapshot: looked, page: .speed, confirm: true, size: sheet,
                          speed: speed, speedSheet: .removeItem(speed.items[0])))
        let tabs = sampleTabs()
        shots += [
            Shot(name: "speed-tabs-start", snapshot: looked, page: .speed, speed: speed, speedPart: .browserTabs),
            Shot(name: "speed-tabs", snapshot: looked, page: .speed, speed: speed, speedPart: .browserTabs, tabs: tabs),
            Shot(name: "speed-tabs-small", snapshot: looked, page: .speed, size: small, speed: speed,
                 speedPart: .browserTabs, tabs: tabs),
            Shot(name: "speed-tabs-confirm", snapshot: looked, page: .speed, confirm: true,
                 size: NSSize(width: 480, height: 330), speed: speed, speedSheet: .closeTabs, tabs: tabs),
        ]
        return shots
    }
}
#endif

#if DEBUG
extension Snapshots {
    /// Safari and Chrome with pages open more than once, and Brave TidyPaws wasn't let ask.
    static func sampleTabs() -> [BrowserTabsLook] {
        func tabs(_ browser: String, _ pages: [(window: String, url: String, title: String, active: Bool)]) -> [BrowserTab] {
            var index: [String: Int] = [:]
            return pages.enumerated().map { number, page in
                index[page.window, default: 0] += 1
                return BrowserTab(browser: browser, window: page.window, windowOrder: page.window == "1" ? 1 : 2,
                                  tab: String(number + 100), index: index[page.window]!, isActive: page.active,
                                  url: page.url, title: page.title)
            }
        }
        let chrome = tabs("com.google.Chrome", [
            ("1", "https://docs.example/swift/concurrency", "Concurrency — The Swift Guide", true),
            ("1", "https://docs.example/swift/concurrency#tasks", "Concurrency — The Swift Guide", false),
            ("1", "https://mail.example/inbox", "Inbox (3)", false),
            ("2", "https://mail.example/inbox", "Inbox (3)", false),
            ("2", "https://code.example/tidypaws/pull/214", "Add Browser Tabs · Pull Request #214", true),
            ("1", "https://code.example/tidypaws/pull/214", "Add Browser Tabs · Pull Request #214", false),
            ("1", "https://code.example/tidypaws/pull/214", "Add Browser Tabs · Pull Request #214", false),
            ("2", "https://weather.example/forecast", "5-Day Forecast", false),
        ] + (1...55).map { ("1", "https://news.example/story/\($0)", "Story \($0)", false) })
        let safari = tabs("com.apple.Safari", [
            ("1", "https://recipes.example/pancakes", "Fluffy Pancakes", true),
            ("1", "https://recipes.example/pancakes", "Fluffy Pancakes", false),
        ] + (1...12).map { ("1", "https://shop.example/item/\($0)", "Item \($0)", false) })
        return [
            BrowserTabsLook(browser: TabBrowser.named("com.apple.Safari")!, path: "/System/Cryptexes/App/System/Applications/Safari.app", tabs: safari,
                            duplicates: DuplicateTabs.find(safari, kind: .safari), memory: 1_920_000_000),
            BrowserTabsLook(browser: TabBrowser.named("com.google.Chrome")!, path: "/Applications/Google Chrome.app",
                            tabs: chrome, duplicates: DuplicateTabs.find(chrome, kind: .chromium), memory: 6_110_000_000),
            BrowserTabsLook(browser: TabBrowser.named("com.brave.Browser")!, path: "/Applications/Brave Browser.app",
                            memory: 812_000_000, problem: .notAllowed),
        ]
    }
}
#endif
