#if DEBUG
import AppKit
import PuggleLink
import SwiftUI
import TidyPawsKit

/// `TidyPaws -TPSnapshots <folder>` draws the window's pages with made-up records to PNGs in the folder, light and
/// dark, then quits. It asks nothing of TidyPaws Helper and changes nothing on the Mac. `-TPShots landing,review` draws
/// only those, and `-TPLight YES` only the light ones. `-TPWidth 1440 -TPHeight 900` draws the window, not sheets or
/// Settings, at that size, as the website's screenshots are. Each window comes to the front while its picture is taken, so
/// open the app with `open -W -n TidyPaws.app --args …` for it to be the active one.
@MainActor
enum Snapshots {
    private static var folderPath: String? { UserDefaults.standard.string(forKey: "TPSnapshots") }
    static var isWanted: Bool { folderPath != nil }

    static func run() {
        guard let path = folderPath else { return }
        // Not slowed down while the Mac is idle or its screen is locked.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                             reason: "Drawing snapshots")
        Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSApp.windows.forEach { $0.orderOut(nil) }
            let wanted = UserDefaults.standard.string(forKey: "TPShots")?.split(separator: ",").map(String.init)
            let appearances = [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")]
            for (appearance, suffix) in appearances.prefix(UserDefaults.standard.bool(forKey: "TPLight") ? 1 : 2) {
                NSApp.appearance = NSAppearance(named: appearance)
                for shot in shots where wanted?.contains(shot.name) != false {
                    let model = AppModel()
                    model.show(sample: shot.snapshot, results: shot.results, activity: shot.activity, helper: shot.helper,
                               apps: shot.apps, files: shot.files)
                    model.page = shot.page
                    model.reviewing = shot.reviewing
                    model.selectedApp = shot.selectedApp
                    model.appsSection = shot.section
                    model.show(updates: shot.updates, outcomes: shot.outcomes)
                    for (tool, ids) in shot.chosen {
                        if let found = shot.results.first(where: { $0.tool == tool }) { model.show(sample: found, chosen: ids) }
                    }
                    model.show(spaceLevel: shot.spaceLevel, chosen: shot.spaceChosen, cloud: shot.cloud,
                               cloudChosen: shot.cloudChosen)
                    if let folder = shot.cloudFolder { model.cloudFolder = folder }
                    model.show(speed: shot.speed, part: shot.speedPart, tasks: shot.speedTasks,
                               snapshots: shot.speedSnapshots, outcomes: shot.speedOutcomes, heavy: shot.heavy)
                    model.show(tabs: shot.tabs)
                    model.toolsSearch = shot.toolsSearch
                    model.show(protection: shot.protection,
                               consent: shot.linked ? LinkConsent(isOn: true, date: Date()) : LinkConsent())
                    if let tab = shot.settings { model.settingsTab = tab }
                    ToolsView.sampleFavorites = shot.favorites
                    let tools = shot.results.map(\.tool)
                    if let stage = shot.splashUpdate { model.updater.showSample(stage) }
                    let view: AnyView = if shot.about {
                        AnyView(AboutView().background(Color.white).environment(\.colorScheme, .light))
                    } else if shot.splash {
                        AnyView(SplashView(updater: model.updater))
                    } else if shot.settings != nil {
                        AnyView(SettingsView(model: model))
                    } else if let action = shot.speedSheet {
                        AnyView(ConfirmSpeedSheet(model: model, action: action))
                    } else if shot.spaceSheet {
                        AnyView(ConfirmSpaceTrashSheet(model: model))
                    } else if let action = shot.cloudSheet {
                        AnyView(ConfirmCloudSheet(model: model, action: action))
                    } else if shot.confirm, shot.sharesSpace {
                        AnyView(ConfirmCleanSheet(model: model, cleanUp: AppModel.CleanUp(tools: [.duplicates], sharesSpace: true)))
                    } else if shot.confirm, shot.section == .updater, let updates = shot.updates {
                        AnyView(ConfirmUpdatesSheet(model: model, batch: AppModel.UpdateBatch(candidates: updates.installable)))
                    } else if let app = shot.apps?.app(shot.selectedApp ?? ""), shot.confirm {
                        AnyView(ConfirmAppRemovalSheet(model: model, choice: AppModel.AppRemovalChoice(app: app, keepApp: false)))
                    } else if shot.confirm {
                        AnyView(ConfirmCleanSheet(model: model, cleanUp: AppModel.CleanUp(tools: tools)))
                    } else {
                        AnyView(RootView(model: model))
                    }
                    let width = UserDefaults.standard.double(forKey: "TPWidth")
                    let height = UserDefaults.standard.double(forKey: "TPHeight")
                    let isWindow = !(shot.confirm || shot.spaceSheet || shot.cloudSheet != nil
                                     || shot.settings != nil || shot.splash)
                    let size = isWindow && width > 0 && height > 0 ? NSSize(width: width, height: height) : shot.size
                    await draw(view, size: size,
                               plain: shot.confirm || shot.spaceSheet || shot.cloudSheet != nil
                                   || shot.settings != nil || shot.splash,
                               to: folder.appendingPathComponent("\(shot.name)\(suffix).png"))
                }
            }
            NSApp.terminate(nil)
        }
    }

    struct Shot {
        var name: String
        var snapshot: HelperSnapshot
        var results: [ToolResults] = []
        var activity = ActivityPage()
        var helper = HelperRegistration.State.enabled
        var page = AppModel.Page.tidyUp
        var reviewing: Tool?
        var apps: AppInventory?
        var files: [String: ToolResults] = [:]
        var selectedApp: String?
        var section = AppModel.AppsSection.uninstaller
        var updates: AppUpdates?
        var outcomes: [UpdateOutcome] = []
        var confirm = false
        var size = NSSize(width: 1200, height: 760)
        /// What's ticked, by tool, instead of what the finds tick themselves.
        var chosen: [Tool: Set<String>] = [:]
        var sharesSpace = false
        var spaceLevel: SpaceMapLevel?
        var spaceChosen: [SpaceMapEntry] = []
        var cloud: [CloudFolderReport]?
        var cloudFolder: String?
        var cloudChosen: Set<String> = []
        /// A sheet of Space Map's or Cloud Folders' to draw instead of the window.
        var spaceSheet = false
        var cloudSheet: CloudAction?
        var speed: SpeedReport?
        var speedPart = Tool.maintenance
        var speedTasks: Set<MaintenanceTask> = []
        var speedSnapshots: Set<String> = []
        var speedOutcomes: [MaintenanceOutcome] = []
        var heavy: [HeavyApp]?
        /// A sheet of Speed's to draw instead of the window.
        var speedSheet: SpeedAction?
        /// Browser Tabs' look at the browsers.
        var tabs: [BrowserTabsLook]?
        /// Tools' search, and the tools starred.
        var toolsSearch = ""
        var favorites: String?
        /// The About window's contents, which stay light in Dark Mode.
        var about = false
        /// The splash screen, and the update under way as TidyPaws opens that it shows, if any.
        var splash = false
        var splashUpdate: AppUpdater.Stage?
        /// HealthyPaws as Deep Clean shows it, and whether the two work together.
        var protection: Protection?
        var linked = false
        /// A tab of Settings to draw instead of the window.
        var settings: AppModel.SettingsTab?
    }

    /// Draws a view in a window like TidyPaws' own (no title bar, the backdrop up to the top), or a plain one for a sheet.
    private static func draw(_ view: AnyView, size: NSSize, plain: Bool, to file: URL) async {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        if !plain { style.insert(.fullSizeContentView) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if !plain {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        window.contentViewController = NSHostingController(rootView: view)
        window.setContentSize(size)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(900))
        try? picture(of: window)?.representation(using: .png, properties: [:])?.write(to: file)
        window.close()
    }

    /// The window as the window server draws it (through `CGWindowListCreateImage`, looked up at run time: it's
    /// deprecated, but a debug build may still use it), else drawn by its views.
    private static func picture(of window: NSWindow) -> NSBitmapImageRep? {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // While the screen is locked the window server hands back a blank picture, so the views draw themselves.
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        if !locked, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: Create.self)
            // Just this window (kCGWindowListOptionIncludingWindow), unframed, at full resolution.
            if let image = create(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() {
                return NSBitmapImageRep(cgImage: image)
            }
        }
        guard let frame = window.contentView?.superview,
              let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: image)
        return image
    }

    private static var shots: [Shot] {
        let now = Date()
        let ready = HelperSnapshot(version: AppModel.version, access: AccessState(fullDiskAccess: true))
        var noAccess = ready
        noAccess.access = AccessState(fullDiskAccess: false, blocked: [NSHomeDirectory() + "/Library/Containers"])
        var update = ready
        update.updateAvailable = "0.2.0"
        var scanning = ready
        scanning.work = WorkProgress(tool: .developerJunk, tools: Tool.tidyUp, kind: .scanning,
                                     current: NSHomeDirectory() + "/Library/Developer/Xcode/DerivedData/TidyPaws-fbqzkxjm/Index.noindex",
                                     bytes: 3_182_000_000, startedAt: now - 4)
        let everything = sampleFinds(now)
        var found = ready
        found.summaries = everything.map(\.summary)
        var partial = everything
        partial[0].unreadable = [NSHomeDirectory() + "/Library/Containers/com.example.notes/Data/Library/Caches"]
        partial[1].isPartial = true
        // Everything ticked, the Trash too, to show each way of removing.
        var ticked = everything
        for index in ticked.indices {
            for group in ticked[index].groups.indices {
                for item in ticked[index].groups[group].items.indices where ticked[index].groups[group].items[item].blockedBy == nil {
                    ticked[index].groups[group].items[item].selected = true
                }
            }
        }
        var tidy = ready
        let nothing = Tool.tidyUp.map { ToolResults(tool: $0, scannedAt: now) }
        tidy.summaries = nothing.map(\.summary)
        var cleaned = ready
        cleaned.cleaned = CleanReport(tools: [.systemJunk, .developerJunk, .aiClutter], freed: 9_612_000_000,
                                      trashedBytes: 7_400_000_000, removedFiles: 48_204, trashedItems: 1,
                                      skipped: [Skip(path: NSHomeDirectory() + "/Library/Caches/com.apple.Safari",
                                                     reason: "Safari opened after the scan, so its cache was left.")])
        var problem = ready
        problem.rulesProblem = "Its list of what’s safe to clean couldn’t be read, so nothing will be removed. Reinstalling TidyPaws puts it back."

        var all: [Shot] = []
        all.append(Shot(name: "landing", snapshot: ready))
        all.append(Shot(name: "landing-no-access", snapshot: noAccess))
        all.append(Shot(name: "landing-helper-off", snapshot: ready, helper: .needsApproval))
        all.append(Shot(name: "landing-update", snapshot: update))
        all.append(Shot(name: "landing-small", snapshot: ready, size: NSSize(width: 1040, height: 640)))
        all.append(Shot(name: "scanning", snapshot: scanning))
        all.append(Shot(name: "found", snapshot: found, results: everything))
        all.append(Shot(name: "found-partial", snapshot: found, results: partial))
        all.append(Shot(name: "found-small", snapshot: found, results: everything, size: NSSize(width: 1040, height: 640)))
        all.append(Shot(name: "review", snapshot: found, results: everything, reviewing: .systemJunk))
        all.append(Shot(name: "review-ai", snapshot: found, results: everything, reviewing: .aiClutter))
        all.append(Shot(name: "review-trash", snapshot: found, results: everything, reviewing: .trashBins))
        all.append(Shot(name: "review-partial", snapshot: found, results: partial, reviewing: .developerJunk))
        all.append(Shot(name: "review-small", snapshot: found, results: everything, reviewing: .developerJunk,
                        size: NSSize(width: 1040, height: 640)))
        all.append(Shot(name: "confirm", snapshot: found, results: ticked, confirm: true, size: NSSize(width: 480, height: 300)))
        all.append(Shot(name: "tidy", snapshot: tidy, results: nothing))
        all.append(Shot(name: "cleaned", snapshot: cleaned))
        all.append(Shot(name: "problem", snapshot: problem))
        let apps = sampleApps(now)
        var looked = ready
        looked.appsScannedAt = apps.scannedAt
        var lookingAtApps = ready
        lookingAtApps.work = WorkProgress(tool: .uninstaller, tools: [.uninstaller], kind: .scanning,
                                          current: "/Applications/Sketchpad Pro.app", bytes: 41_300_000_000, startedAt: now - 9)
        var uninstalled = looked
        uninstalled.cleaned = CleanReport(tools: [.uninstaller], trashedBytes: 3_550_000_000, trashedItems: 9)
        let sketchpad = apps.apps[0].path
        let files = [sketchpad: sampleAppFiles(apps.apps[0], now)]
        all.append(Shot(name: "apps-landing", snapshot: ready, page: .applications))
        all.append(Shot(name: "apps-scanning", snapshot: lookingAtApps, page: .applications))
        all.append(Shot(name: "apps", snapshot: looked, page: .applications, apps: apps, files: files, selectedApp: sketchpad))
        all.append(Shot(name: "apps-small", snapshot: looked, page: .applications, apps: apps, files: files,
                        selectedApp: sketchpad, size: NSSize(width: 1040, height: 640)))
        all.append(Shot(name: "apps-shared", snapshot: looked, page: .applications, apps: apps,
                        files: [apps.apps[2].path: ToolResults(tool: .uninstaller, scannedAt: now)], selectedApp: apps.apps[2].path))
        all.append(Shot(name: "apps-refused", snapshot: looked, page: .applications, apps: apps,
                        files: [apps.apps[5].path: ToolResults(tool: .uninstaller, scannedAt: now)], selectedApp: apps.apps[5].path))
        all.append(Shot(name: "apps-confirm", snapshot: looked, page: .applications, apps: apps, files: files,
                        selectedApp: sketchpad, confirm: true, size: NSSize(width: 480, height: 360)))
        all.append(Shot(name: "apps-uninstalled", snapshot: uninstalled, page: .applications, apps: apps))
        let leftovers = sampleLeftovers(now)
        all.append(Shot(name: "apps-leftovers", snapshot: looked, results: [leftovers], page: .applications, apps: apps,
                        files: files, selectedApp: sketchpad))
        all.append(Shot(name: "leftovers", snapshot: looked, results: [leftovers], page: .applications,
                        reviewing: .leftovers, apps: apps))
        all.append(Shot(name: "leftovers-small", snapshot: looked, results: [leftovers], page: .applications,
                        reviewing: .leftovers, apps: apps, size: NSSize(width: 1040, height: 640)))
        let updates = sampleUpdates(now)
        var checked = looked
        checked.appUpdatesAt = updates.checkedAt
        checked.appUpdateCount = updates.candidates.count
        var checking = checked
        checking.work = WorkProgress(tool: .updater, kind: .scanning, current: "/Applications/Tunebox.app", bytes: 12,
                                     startedAt: now - 4)
        var updating = checked
        updating.work = WorkProgress(tool: .updater, kind: .cleaning, current: "Sketchpad Pro: Checking who signed the app",
                                     startedAt: now - 20)
        let outcomes = [UpdateOutcome(appPath: "/Applications/Tunebox.app", version: "2.1")]
        all.append(Shot(name: "updater", snapshot: checked, page: .applications, apps: apps, section: .updater,
                        updates: updates, outcomes: outcomes))
        all.append(Shot(name: "updater-checking", snapshot: checking, page: .applications, apps: apps, section: .updater,
                        updates: nil))
        all.append(Shot(name: "updater-updating", snapshot: updating, page: .applications, apps: apps, section: .updater,
                        updates: updates))
        all.append(Shot(name: "updater-none", snapshot: checked, page: .applications, apps: apps, section: .updater,
                        updates: AppUpdates(checkedAt: now - 60, looked: 48)))
        all.append(Shot(name: "updater-small", snapshot: checked, page: .applications, apps: apps, section: .updater,
                        updates: updates, size: NSSize(width: 1040, height: 640)))
        all.append(Shot(name: "updater-confirm", snapshot: checked, page: .applications, apps: apps, section: .updater,
                        updates: updates, confirm: true, size: NSSize(width: 440, height: 330)))
        let clutter = sampleClutter(now)
        var clutterFound = ready
        clutterFound.summaries = clutter.map(\.summary)
        let copies = clutter[1]
        var copiesTicked: Set<String> = []
        for group in copies.groups.prefix(2) { copiesTicked.formUnion(group.items.dropFirst().map(\.id)) }
        let picturesTicked = Set(clutter[2].groups[0].items.dropFirst().map(\.id))
        let small = NSSize(width: 1040, height: 640)
        all.append(Shot(name: "clutter-landing", snapshot: ready, page: .clutter))
        all.append(Shot(name: "clutter-found", snapshot: clutterFound, results: clutter, page: .clutter))
        all.append(Shot(name: "clutter-small", snapshot: clutterFound, results: clutter, page: .clutter, size: small))
        all.append(Shot(name: "clutter-large", snapshot: clutterFound, results: clutter, page: .clutter, reviewing: .largeFiles))
        all.append(Shot(name: "clutter-duplicates", snapshot: clutterFound, results: clutter, page: .clutter,
                        reviewing: .duplicates, chosen: [.duplicates: copiesTicked]))
        all.append(Shot(name: "clutter-duplicates-small", snapshot: clutterFound, results: clutter, page: .clutter,
                        reviewing: .duplicates, size: small, chosen: [.duplicates: copiesTicked]))
        all.append(Shot(name: "clutter-downloads", snapshot: clutterFound, results: clutter, page: .clutter, reviewing: .downloads))
        all.append(Shot(name: "clutter-similar", snapshot: clutterFound, results: clutter, page: .clutter,
                        reviewing: .similarImages, chosen: [.similarImages: picturesTicked]))
        all.append(Shot(name: "clutter-keep-both", snapshot: clutterFound, results: clutter, page: .clutter, confirm: true,
                        size: NSSize(width: 480, height: 360), chosen: [.duplicates: copiesTicked], sharesSpace: true))
        all.append(Shot(name: "clutter-confirm", snapshot: clutterFound, results: clutter, page: .clutter, confirm: true,
                        size: NSSize(width: 480, height: 300), chosen: [.duplicates: copiesTicked]))
        let space = sampleSpace(now)
        var mapped = ready
        mapped.spaceMap = space.summary
        var measuring = ready
        measuring.work = WorkProgress(tool: .spaceMap, tools: [.spaceMap], kind: .scanning,
                                      current: NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices", bytes: 212_400_000_000,
                                      startedAt: now - 14)
        let spaceTicked = space.level.children.filter { ["Movies", "Old Laptop.dmg"].contains($0.name) }
        all.append(Shot(name: "spacemap-landing", snapshot: ready, page: .spaceMap))
        all.append(Shot(name: "spacemap-measuring", snapshot: measuring, page: .spaceMap))
        all.append(Shot(name: "spacemap", snapshot: mapped, page: .spaceMap, spaceLevel: space.level, spaceChosen: spaceTicked))
        all.append(Shot(name: "spacemap-small", snapshot: mapped, page: .spaceMap, size: small, spaceLevel: space.level,
                        spaceChosen: spaceTicked))
        all.append(Shot(name: "spacemap-confirm", snapshot: mapped, page: .spaceMap, size: NSSize(width: 480, height: 330),
                        spaceLevel: space.level, spaceChosen: spaceTicked, spaceSheet: true))
        let cloud = sampleCloud(now)
        var measured = ready
        measured.cloudMeasuredAt = now - 20
        let cloudTicked: Set<String> = Set(cloud[0].largeFiles.prefix(2).map(\.path))
        all.append(Shot(name: "cloud-landing", snapshot: ready, page: .cloudFolders))
        all.append(Shot(name: "cloud", snapshot: measured, page: .cloudFolders, cloud: cloud, cloudChosen: cloudTicked))
        all.append(Shot(name: "cloud-small", snapshot: measured, page: .cloudFolders, size: small, cloud: cloud,
                        cloudChosen: cloudTicked))
        all.append(Shot(name: "cloud-dropbox", snapshot: measured, page: .cloudFolders, cloud: cloud, cloudFolder: cloud[1].id))
        all.append(Shot(name: "cloud-kept", snapshot: measured, page: .cloudFolders, cloud: cloud, cloudFolder: cloud[2].id))
        all.append(Shot(name: "cloud-confirm", snapshot: measured, page: .cloudFolders, size: NSSize(width: 480, height: 260),
                        cloud: cloud, cloudChosen: cloudTicked, cloudSheet: .removeDownloads))
        all.append(Shot(name: "cloud-trash-confirm", snapshot: measured, page: .cloudFolders, size: NSSize(width: 480, height: 260),
                        cloud: cloud, cloudChosen: cloudTicked, cloudSheet: .moveToTrash))
        all += speedShots(ready: ready, now: now, small: small)
        // Deep Clean: Tidy Up's finds and Downloads', with Speed's look and the apps.
        let downloads = clutter.filter { $0.tool == .downloads }
        var tidied = ready
        tidied.summaries = (everything + downloads).map(\.summary)
        tidied.appsScannedAt = now - 10
        tidied.appUpdateCount = 3
        tidied.speedAt = now - 20
        tidied.health = sampleHealth(now)
        var waiting = ready
        waiting.health = sampleHealth(now)
        var full = ready
        full.health = sampleHealth(now, full: true)
        all.append(Shot(name: "deepclean-landing", snapshot: waiting, page: .deepClean))
        all.append(Shot(name: "deepclean-landing-full", snapshot: full, page: .deepClean))
        all.append(Shot(name: "deepclean-landing-small", snapshot: full, page: .deepClean, size: small))
        all.append(Shot(name: "deepclean", snapshot: tidied, results: everything + downloads, page: .deepClean, apps: apps,
                        speed: sampleSpeed(now), protection: .answered(sampleProtection(now)), linked: true))
        all.append(Shot(name: "deepclean-small", snapshot: tidied, results: everything + downloads, page: .deepClean,
                        apps: apps, size: small, speed: sampleSpeed(now)))
        var allTidy = tidied
        let none = AppModel.Page.deepClean.tools.map { ToolResults(tool: $0, scannedAt: now) }
        allTidy.summaries = none.map(\.summary)
        allTidy.health = sampleHealth(now, tidied: true)
        all.append(Shot(name: "deepclean-tidy", snapshot: allTidy, results: none, page: .deepClean, apps: apps,
                        speed: sampleSpeed(now), protection: .answered(sampleProtection(now)), linked: true))
        all += protectionShots(tidied: allTidy, results: none, apps: apps, now: now)
        all += toolsShots(ready: ready, scanned: tidied, results: everything + clutter, apps: apps, now: now, small: small)
        all += privacyShots(ready: ready, now: now, small: small)
        all.append(Shot(name: "activity", snapshot: ready, activity: sampleActivity(now), page: .activity))
        all.append(Shot(name: "activity-empty", snapshot: ready, page: .activity))
        return all
    }

    /// Made-up finds for every Tidy Up tool: Mail Attachments finds nothing.
    private static func sampleFinds(_ now: Date) -> [ToolResults] {
        let home = NSHomeDirectory()
        var inode: UInt64 = 1000
        func item(_ rule: String, _ path: String, _ name: String, _ bytes: Int64, files: Int, days: Double,
                  selected: Bool = true, blockedBy: String? = nil, app: String? = nil) -> ResultItem {
            inode += 1
            let full = path.hasPrefix("/") ? path : home + "/" + path
            return ResultItem(id: "\(rule):\(full)", path: full, name: name, bytes: bytes, files: files,
                              modified: now - days * 86400, selected: selected && blockedBy == nil, blockedBy: blockedBy,
                              app: app, device: 16_777_230, inode: inode)
        }
        func group(_ id: String, _ title: String, _ symbol: String, _ removal: Rule.Removal, _ description: String,
                   _ items: [ResultItem], command: String? = nil) -> ResultGroup {
            ResultGroup(id: id, title: title, description: description, removal: removal, needsAdmin: false,
                        items: items, symbol: symbol, command: command)
        }
        func system(_ path: String, _ name: String, _ bytes: Int64, files: Int, days: Double) -> ResultItem {
            inode += 1
            return ResultItem(id: "system-caches:\(path)", path: path, name: name, bytes: bytes, files: files,
                              modified: now - days * 86400, selected: false, device: 16_777_230, inode: inode)
        }
        func runtime(_ name: String, _ image: String, _ bytes: Int64, usedDaysAgo: Double) -> ResultItem {
            let path = "/Library/Developer/CoreSimulator/Cryptex/Images/bundle/\(image)/Restore/044-05093-123.dmg"
            return ResultItem(id: "simulator-runtimes:\(path)", path: path, name: name, bytes: bytes, files: 1,
                              modified: nil, selected: false, app: "com.apple.iphonesimulator", device: 16_777_230,
                              inode: 0, lastUsed: now - usedDaysAgo * 86400)
        }
        let system = ToolResults(tool: .systemJunk, scannedAt: now - 30, groups: [
            group("user-caches", "App caches", "shippingbox.fill", .delete,
                  "Copies apps keep of things they’ve already downloaded or worked out, so they open faster. Apps make them again when they need them, so removing them loses nothing, though an app may be a little slower the first time.",
                  [item("user-caches", "Library/Caches/com.apple.Music", "Music", 640_000_000, files: 815, days: 6),
                   item("user-caches", "Library/Caches/com.spotify.installer", "Spotify Installer", 312_000_000, files: 2_011, days: 40),
                   item("user-caches", "Library/Caches/com.apple.Safari", "Safari", 188_000_000, files: 1_440, days: 0),
                   item("user-caches", "Library/Caches/com.tinyspeck.slackmacgap", "Slack", 120_000_000, files: 3_104, days: 0,
                        blockedBy: "Slack")]),
            group("user-logs", "App logs", "doc.text.fill", .delete,
                  "Records apps keep of what they did, for tracking down problems. Only logs nothing has written to for 30 days are offered; apps start new ones as they need them.",
                  [item("user-logs", "Library/Logs/zoom.us", "zoom.us", 48_000_000, files: 31, days: 62)]),
            group("updater-leftovers", "Updaters’ leftovers", "arrow.down.app.fill", .delete,
                  "Updates some apps downloaded and installed, and the files their updaters kept afterwards. The apps download the next update when it comes. Only what’s been untouched for a week is offered, so an update that’s under way is left.",
                  [item("updater-leftovers", "Library/Caches/com.microsoft.VSCode.ShipIt", "com.microsoft.VSCode.ShipIt",
                        296_000_000, files: 3, days: 21)]),
            ResultGroup(id: "system-caches", title: "Caches for every account",
                        description: "Copies that apps and their helpers keep for everyone who uses this Mac, of things they already downloaded or worked out. They make them again when they need them. Removing them needs an administrator’s password, so they’re not ticked to begin with.",
                        removal: .delete, needsAdmin: true,
                        items: [system("/Library/Caches/com.microsoft.autoupdate.fba", "com.microsoft.autoupdate.fba", 86_000_000, files: 12, days: 20)],
                        symbol: "shippingbox.circle.fill"),
            group("ios-backups", "iPhone and iPad backups", "iphone", .trash,
                  "Backups Finder made of an iPhone or iPad. One may be the only copy of what was on the device, unless it also backs up to iCloud, so make sure you don’t need it. They go to the Trash, and are never ticked to begin with.",
                  [item("ios-backups", "Library/Application Support/MobileSync/Backup/00008110-001A2B3C4D5E6F70",
                        "Sam’s iPhone", 7_400_000_000, files: 41_022, days: 210, selected: false)]),
        ])
        let xcode = "com.apple.dt.Xcode"
        let developer = ToolResults(tool: .developerJunk, scannedAt: now - 30, groups: [
            group("xcode-derived-data", "Xcode build files", "hammer.fill", .delete,
                  "What Xcode made while building your projects: built apps, indexes and logs, one folder per project. Xcode builds them again the next time you build, which takes longer that once.",
                  [item("xcode-derived-data", "Library/Developer/Xcode/DerivedData/TidyPaws-fbqzkxjm", "Xcode · TidyPaws-fbqzkxjm",
                        2_810_000_000, files: 22_410, days: 1, app: xcode),
                   item("xcode-derived-data", "Library/Developer/Xcode/DerivedData/HealthyPaws-acxtrwqp", "Xcode · HealthyPaws-acxtrwqp",
                        1_920_000_000, files: 18_002, days: 12, app: xcode)]),
            group("simulator-caches", "Simulator caches", "ipad.and.iphone", .delete,
                  "Copies the Simulator keeps of what it worked out for each kind of device and system version. It makes them again when you next start a simulator. The simulators and the apps on them are left alone.",
                  [item("simulator-caches", "Library/Developer/CoreSimulator/Caches", "Caches", 1_204_000_000, files: 3_220, days: 3)]),
            group("simulator-runtimes", "Older simulator systems", "square.stack.3d.up.fill", .command,
                  "Older versions of iOS and Apple’s other systems that Xcode downloaded to run apps in the Simulator, often 8 GB or more each. The newest version of each is kept. They’re removed with Xcode’s own simctl, and Xcode ▸ Settings ▸ Components downloads one again if you need it, so none are ticked to begin with.",
                  [runtime("iOS 18.4 (22E238)", "SimRuntimeBundle-4C1D", 8_830_000_000, usedDaysAgo: 492),
                   runtime("iOS 18.1 (22B81)", "SimRuntimeBundle-FF7E", 8_558_000_000, usedDaysAgo: 9)],
                  command: "simctl runtime delete"),
            group("npm-cache", "npm cache", "shippingbox.fill", .delete,
                  "Copies of the packages npm downloaded, kept so installing them again is quicker. npm downloads what a project needs again the next time it installs. This is what “npm cache clean” removes.",
                  [item("npm-cache", ".npm/_cacache", "npm", 2_140_000_000, files: 41_870, days: 2)]),
            group("vscode-caches", "Visual Studio Code caches", "chevron.left.forwardslash.chevron.right", .delete,
                  "Copies Visual Studio Code keeps of extensions it downloaded and of what it worked out, so it opens faster. It makes them again when it needs them. Your settings, extensions and unsaved work are left alone.",
                  [item("vscode-caches", "Library/Application Support/Code/CachedExtensionVSIXs", "Visual Studio Code · CachedExtensionVSIXs",
                        412_000_000, files: 38, days: 9, app: "com.microsoft.VSCode")]),
            group("xcode-archives", "Xcode archives", "archivebox.fill", .trash,
                  "Builds of your apps you archived to send to the App Store or to testers. Each holds the symbols that turn crash reports from that build into something readable, so keep the ones for versions people still use. They go to the Trash, and are never ticked to begin with.",
                  [item("xcode-archives", "Library/Developer/Xcode/Archives/2026-03-02/TidyPaws 2026-03-02 10.14.xcarchive",
                        "Xcode · TidyPaws 2026-03-02 10.14.xcarchive", 380_000_000, files: 412, days: 284, selected: false, app: xcode)]),
        ])
        let claude = "com.anthropic.claudefordesktop"
        let ai = ToolResults(tool: .aiClutter, scannedAt: now - 30, groups: [
            group("claude-app-caches", "Claude caches", "sparkles", .delete,
                  "Copies the Claude app keeps of pages, pictures and code it already loaded, so it opens faster. It makes them again when it needs them. Your chats, settings and sign-in are left alone.",
                  [item("claude-app-caches", "Library/Application Support/Claude/Cache.noindex", "Claude · Cache.noindex",
                        402_000_000, files: 1_822, days: 0, blockedBy: "Claude", app: claude),
                   item("claude-app-caches", "Library/Application Support/Claude/Code Cache", "Claude · Code Cache",
                        96_000_000, files: 310, days: 0, blockedBy: "Claude", app: claude)]),
            group("ai-tool-logs", "AI tools’ logs", "doc.text.fill", .delete,
                  "Debug logs, snapshots of your shell and pasted text that AI coding tools such as Claude Code, Codex and Copilot keep while they work. Only what nothing has written to for a week is offered. Your conversations, plans, settings and sign-in are left alone.",
                  [item("ai-tool-logs", ".claude/debug", "debug", 214_000_000, files: 1_204, days: 8),
                   item("ai-tool-logs", ".claude/shell-snapshots", "shell-snapshots", 12_000_000, files: 640, days: 8)]),
            group("local-models", "Local AI models", "cpu.fill", .trash,
                  "AI models you downloaded to run on this Mac, often several gigabytes each. Remove only the ones you no longer use: downloading one again takes a while. They go to the Trash, and are never ticked to begin with.",
                  [item("local-models", ".lmstudio/models/lmstudio-community/Qwen3-14B-GGUF", "Qwen3-14B-GGUF", 9_100_000_000,
                        files: 2, days: 96, selected: false)]),
        ])
        let mail = ToolResults(tool: .mailAttachments, scannedAt: now - 30)
        let trash = ToolResults(tool: .trashBins, scannedAt: now - 30, groups: [
            group("trash", "Trash", "trash.fill", .erase,
                  "What you moved to the Trash on this Mac. Emptying it deletes it for good: it can’t be put back.",
                  [item("trash", ".Trash/Old Installer Logs", "Old Installer Logs", 64_000_000, files: 12, days: 9, selected: false),
                   item("trash", ".Trash/Screen Recording 2026-11-02.mov", "Screen Recording 2026-11-02.mov", 1_420_000_000,
                        files: 1, days: 39, selected: false)]),
        ])
        return [system, developer, ai, mail, trash]
    }

    /// Made-up apps: one unused, one open, one sharing its space with copies, one for Intel only, a game and a
    /// password manager TidyPaws leaves alone.
    private static func sampleApps(_ now: Date) -> AppInventory {
        let day: TimeInterval = 86400
        return AppInventory(apps: [
            InstalledApp(path: "/Applications/Sketchpad Pro.app", bundleID: "com.example.sketchpad", name: "Sketchpad Pro",
                         version: "4.2.1", vendor: "Example Studio Ltd", lastUsed: now - 290 * day,
                         appBytes: 1_240_000_000, filesBytes: 2_310_000_000),
            InstalledApp(path: "/Applications/Tunebox.app", bundleID: "com.example.tunebox", name: "Tunebox", version: "1.8",
                         source: .appStore, lastUsed: now - 3 * day, isRunning: true, appBytes: 412_000_000,
                         filesBytes: 96_000_000),
            InstalledApp(path: "/Applications/Waypoint Browser.app", bundleID: "com.example.waypoint", name: "Waypoint Browser",
                         version: "142.0", vendor: "Waypoint Software Inc.", lastUsed: now - 3600,
                         appBytes: 38_000_000, appSize: 1_410_000_000, filesBytes: 2_120_000_000),
            InstalledApp(path: "/Applications/Quill.app", bundleID: "com.example.quill", name: "Quill", version: "2.0.3",
                         vendor: "Quill Labs Inc.", source: .homebrew, cask: "quill", lastUsed: now - 20 * day,
                         appBytes: 286_000_000, filesBytes: 40_000_000),
            InstalledApp(path: "/Applications/Scan Utility.app", bundleID: "com.example.scanutility", name: "Scan Utility",
                         version: "3.1", vendor: "Example Imaging Co.", isIntelOnly: true, appBytes: 96_000_000,
                         filesBytes: 4_000_000),
            InstalledApp(path: "/Applications/Vaultkeeper.app", bundleID: "com.example.vaultkeeper", name: "Vaultkeeper",
                         version: "8.4", vendor: "Vaultkeeper AG", lastUsed: now - 1 * day, appBytes: 0, appSize: 310_000_000,
                         refusal: "TidyPaws leaves this app alone. It holds passwords, keys or other credentials. To remove it, use its own uninstaller, or drag it to the Trash in Finder."),
            InstalledApp(path: NSHomeDirectory() + "/Library/Application Support/Steam/steamapps/common/Starlane Racers/Starlane Racers.app",
                         bundleID: "com.example.starlane", name: "Starlane Racers", version: "1.0.12", vendor: "Example Games",
                         source: .steam, lastUsed: now - 400 * day, appBytes: 18_400_000_000, filesBytes: 12_000_000),
            InstalledApp(path: "/Applications/Sketchpad Lite.app", bundleID: "com.example.sketchpad.lite", name: "Sketchpad Lite",
                         version: "2.9", vendor: "Example Studio Ltd", source: .appStore, lastUsed: now - 60 * day,
                         appBytes: 188_000_000, filesBytes: 9_000_000),
        ], scannedAt: now - 300)
    }

    /// What the unused app keeps, in each kind TidyPaws groups by, some for every account.
    /// Updates from a developer's feed (one an installer inside a zip), from Homebrew, from the App Store, one that
    /// updates itself and one only its app can install.
    private static func sampleUpdates(_ now: Date) -> AppUpdates {
        let notes = "<h2>New</h2><ul><li>Layers can be grouped and locked</li><li>Export is twice as fast</li></ul><p>Fixes a crash when opening very large files.</p>"
        return AppUpdates(checkedAt: now - 3 * 60, looked: 48, candidates: [
            UpdateCandidate(appPath: "/Applications/Notes Pro.app", bundleID: "com.example.notespro", installedVersion: "3.1",
                            availableVersion: "3.2", source: .appStore,
                            releaseNotes: .text("Folders can be shared with your family.\nSyncing on slow networks no longer stalls.",
                                                format: .plain),
                            appStoreID: 1_234_567_890),
            UpdateCandidate(appPath: "/Applications/Quill.app", bundleID: "com.example.quill", installedVersion: "1.4",
                            availableVersion: "1.5", source: .sparkle(feed: URL(string: "https://example.com/quill.xml")!),
                            downloadURL: URL(string: "https://example.com/Quill-1.5.zip"), check: .unverifiable),
            UpdateCandidate(appPath: "/Applications/Shieldline VPN.app", bundleID: "com.example.shieldline",
                            installedVersion: "10.14.1", availableVersion: "10.17.1",
                            source: .sparkle(feed: URL(string: "https://example.com/shieldline.xml")!),
                            downloadURL: URL(string: "https://example.com/Shieldline-10.17.1.zip"), expectedSize: 262_000_000,
                            check: .edDSA(signature: "x", publicKey: "y"), installsPackage: true),
            UpdateCandidate(appPath: "/Applications/Sketchpad Pro.app", bundleID: "com.example.sketchpad",
                            installedVersion: "4.2.1", availableVersion: "4.3",
                            source: .sparkle(feed: URL(string: "https://example.com/sketchpad.xml")!),
                            downloadURL: URL(string: "https://example.com/Sketchpad-4.3.dmg"), expectedSize: 412_000_000,
                            check: .edDSA(signature: "x", publicKey: "y"), releaseNotes: .text(notes, format: .html)),
            UpdateCandidate(appPath: "/Applications/Tunebox.app", bundleID: "com.example.tunebox", installedVersion: "2.0",
                            availableVersion: "2.1", source: .cask(token: "tunebox"),
                            downloadURL: URL(string: "https://example.com/Tunebox-2.1.dmg"), check: .sha256("00"),
                            summary: "Plays and tags your music collection", isHomebrewInstalled: true),
            UpdateCandidate(appPath: "/Applications/Waypoint Browser.app", bundleID: "com.example.waypoint",
                            installedVersion: "120.0", availableVersion: "121.0", source: .updatesItself,
                            summary: "Web browser"),
        ], appStoreApps: ["/Applications/Notes Pro.app", "/Applications/Weatherly.app"],
        appStore: AppStoreAnswer(unanswered: ["/Applications/Weatherly.app"]),
        problems: [AppUpdates.Problem(appPath: "/Applications/Scan Utility.app", reason: "its server couldn’t be found")])
    }

    /// What a removed app just left, what others left a while ago, and installers for apps that are here.
    private static func sampleLeftovers(_ now: Date) -> ToolResults {
        let home = NSHomeDirectory()
        var inode: UInt64 = 7000
        func file(_ path: String, _ bytes: Int64, files: Int = 1, days: Double = 120, sure: Bool = true,
                  note: String? = nil) -> ResultItem {
            inode += 1
            let full = path.hasPrefix("/") ? path : home + "/" + path
            return ResultItem(id: full, path: full, name: (full as NSString).lastPathComponent, bytes: bytes, files: files,
                              modified: now - days * 86400, selected: sure, device: 16_777_230, inode: inode, note: note)
        }
        let symbol = "puzzlepiece.extension.fill"
        let gone = LeftoverFinder.goneGroup + "pixel tracer"
        let caskNote = "Homebrew’s list for Linear names it, but TidyPaws can’t tell more than that."
        return ToolResults(tool: .leftovers, scannedAt: now - 120, groups: [
            ResultGroup(id: gone, title: "Pixel Tracer",
                        description: "What Pixel Tracer left behind when it was removed. They go to the Trash.",
                        removal: .trash, needsAdmin: false, items: [
                            file("Library/Application Support/Pixel Tracer", 640_000_000, files: 1_240, days: 1),
                            file("Library/Caches/com.example.pixeltracer", 88_000_000, files: 410, days: 1),
                            file("Library/Preferences/com.example.pixeltracer.plist", 12_000, days: 1),
                        ], symbol: symbol),
            ResultGroup(id: "leftovers:linear", title: "Linear",
                        description: "What Linear left behind. It isn’t on this Mac any more, and nothing here has changed for a month. They go to the Trash.",
                        removal: .trash, needsAdmin: false, items: [
                            file("Library/Application Support/Linear", 1_870_000_000, files: 16_700, sure: false, note: caskNote),
                            file("Library/HTTPStorages/com.linear", 180_000, files: 3),
                        ], symbol: symbol),
            ResultGroup(id: "leftovers:spotify", title: "Spotify",
                        description: "What Spotify left behind. It isn’t on this Mac any more, and nothing here has changed for a month. They go to the Trash.",
                        removal: .trash, needsAdmin: false, items: [
                            file("Library/Caches/com.spotify.client", 412_000_000, files: 2_300, days: 200),
                            file("Library/Saved Application State/com.spotify.client.savedState", 40_000, files: 3, days: 200),
                        ], symbol: symbol),
            ResultGroup(id: "leftovers:acme vpn-everyone", title: "Acme VPN for Every Account",
                        description: "What Acme VPN left behind. It isn’t on this Mac any more, and nothing here has changed for a month. They’re kept for everyone who uses this Mac, so they’re deleted, after macOS asks for an administrator’s password.",
                        removal: .delete, needsAdmin: true, items: [
                            file("/Library/PrivilegedHelperTools/com.example.acmevpn.helper", 2_100_000),
                            file("/Library/LaunchDaemons/com.example.acmevpn.helper.plist", 4_000),
                        ], symbol: AppFileKind.loginItems.symbol),
            ResultGroup(id: LeftoverRemoval.installersID, title: "Installers",
                        description: "Disk images, packages and archives you downloaded to install apps that are on this Mac now. Once an app is installed, its installer isn’t needed: the app updates itself or you can download it again. They go to the Trash.",
                        removal: .trash, needsAdmin: false, items: [
                            file("Downloads/Sketchpad-Pro-4.2.dmg", 310_000_000, days: 30, note: "Sketchpad Pro is installed already."),
                            file("Downloads/Zoom.pkg", 55_700_000, days: 60, note: "Zoom is installed already."),
                        ], symbol: "shippingbox.and.arrow.backward.fill"),
        ])
    }

    private static func sampleAppFiles(_ app: InstalledApp, _ now: Date) -> ToolResults {
        let home = NSHomeDirectory()
        var inode: UInt64 = 5000
        func file(_ path: String, _ bytes: Int64, files: Int = 1, days: Double = 290, sure: Bool = true,
                  note: String? = nil) -> ResultItem {
            inode += 1
            let full = path.hasPrefix("/") ? path : home + "/" + path
            return ResultItem(id: full, path: full, name: (full as NSString).lastPathComponent, bytes: bytes, files: files,
                              modified: now - days * 86400, selected: sure, app: app.bundleID, device: 16_777_230,
                              inode: inode, note: note)
        }
        func group(_ kind: AppFileKind, _ items: [ResultItem], everyone: Bool = false) -> ResultGroup {
            ResultGroup(id: kind.rawValue + (everyone ? "-everyone" : ""), title: kind.title + (everyone ? " for Every Account" : ""),
                        description: kind.description + (everyone ? " They’re kept for everyone who uses this Mac, so they’re deleted, after macOS asks for an administrator’s password." : ""),
                        removal: everyone ? .delete : .trash, needsAdmin: everyone, items: items, symbol: kind.symbol)
        }
        var appItem = file(app.path, app.appBytes, files: 2_400)
        appItem.name = app.name
        return ToolResults(tool: .uninstaller, scannedAt: now - 300, groups: [
            group(.app, [appItem]),
            group(.supportFiles, [file("Library/Application Support/Sketchpad Pro", 1_820_000_000, files: 3_100),
                                  file("Library/Application Support/Sketchpad", 44_000_000, files: 12, sure: false,
                                       note: "It’s named like the app, but that’s all TidyPaws can tell."),
                                  file("Library/Saved Application State/com.example.sketchpad.savedState", 120_000, files: 4)]),
            group(.containers, [file("Library/Group Containers/ABCDE12345.com.example.sketchpad", 212_000_000, files: 802)]),
            group(.caches, [file("Library/Caches/com.example.sketchpad", 230_000_000, files: 1_900),
                            file("Library/HTTPStorages/com.example.sketchpad", 1_200_000, files: 3)]),
            group(.preferences, [file("Library/Preferences/com.example.sketchpad.plist", 8_000)]),
            group(.logs, [file("Library/Logs/Sketchpad Pro", 2_400_000, files: 40)]),
            group(.loginItems, [file("Library/LaunchAgents/com.example.sketchpad.updater.plist", 4_000)]),
            group(.loginItems, [file("/Library/LaunchDaemons/com.example.sketchpad.helper.plist", 4_000),
                                file("/Library/PrivilegedHelperTools/com.example.sketchpad.helper", 1_800_000)], everyone: true),
            ResultGroup(id: AppFileKind.receipts.rawValue, title: AppFileKind.receipts.title,
                        description: AppFileKind.receipts.description, removal: .delete, needsAdmin: true, items: [
                            {
                                var receipt = file(PackageReceipts.paths(of: "com.example.sketchpad.pkg")[0], 412_000, files: 2,
                                                   sure: false, note: "The receipt for version 4.1.2 of the installer.")
                                receipt.name = "com.example.sketchpad.pkg"
                                return receipt
                            }(),
                        ], symbol: AppFileKind.receipts.symbol),
        ])
    }

    private static func sampleActivity(_ now: Date) -> ActivityPage {
        let home = NSHomeDirectory()
        let day: TimeInterval = 86400
        let entries = [
            ActivityEntry(id: 3, tool: .systemJunk, started: now - 2 * 3600, finished: now - 2 * 3600 + 8, planned: 9,
                          freed: 4_812_000_000, trashedBytes: 0, removedFiles: 18_204,
                          skipped: [Skip(path: home + "/Library/Caches/com.apple.Safari", reason: "Safari opened after the scan.")],
                          trashed: []),
            ActivityEntry(id: 6, tool: .updater, started: now - 3 * day, finished: now - 3 * day + 95, planned: 3,
                          freed: 0, trashedBytes: 0, removedFiles: 0,
                          skipped: [Skip(path: "Quill", reason: "The App Store installs it.")], trashed: []),
            ActivityEntry(id: 2, tool: .systemJunk, started: now - 9 * day, finished: now - 9 * day + 5, planned: 4,
                          freed: 1_204_000_000, trashedBytes: 7_464_000_000, removedFiles: 6_310, skipped: [],
                          trashed: [TrashedEntry(id: 1, original: home + "/Library/Logs/Old Installer Logs",
                                                 location: home + "/.Trash/Old Installer Logs", bytes: 64_000_000),
                                    TrashedEntry(id: 2, original: home + "/Library/Application Support/MobileSync/Backup/00008110",
                                                 location: home + "/.Trash/00008110", bytes: 7_400_000_000, gone: true)]),
            ActivityEntry(id: 1, tool: .systemJunk, started: now - 40 * day, finished: nil, planned: 6, freed: 310_000_000,
                          trashedBytes: 0, removedFiles: 1_022, skipped: [], trashed: []),
        ]
        return ActivityPage(entries: entries, totals: ActivityTotals(freed: 6_326_000_000, freedThisMonth: 4_812_000_000,
                                                                     inTrash: 64_000_000, cleanups: 3))
    }
}
#endif
