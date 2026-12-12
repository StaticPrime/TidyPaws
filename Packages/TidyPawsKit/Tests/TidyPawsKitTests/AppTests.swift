import Foundation
import Testing
@testable import TidyPawsKit

/// A pretend Mac with two apps, Paws and Other, and what Paws keeps around it.
final class AppFixture {
    let fixture: Fixture
    let system: String
    let paws: AppBundle
    let other: AppBundle
    let pawsCask = CaskBook.Cask(token: "paws", apps: ["Paws.app"],
                                 paths: ["~/Library/Application Support/PawsData", "~/Library/Caches/*",
                                         "~/Library/Preferences/com.apple.paws.plist", "~/Library/Application Support/Shared",
                                         "~/Library/Application Support/com.example.Paws/Inside"],
                                 jobs: ["org.paws.legacy"])
    let otherCask = CaskBook.Cask(token: "other", apps: ["Other.app"], paths: ["~/Library/Application Support/Shared"])
    let signing = AppBundle.Signing(team: "ABCDE12345", vendor: "Example Ltd", appGroups: ["group.com.example.paws"])

    var home: String { fixture.home }

    init() throws {
        fixture = try Fixture()
        system = fixture.root + "/system"
        let pawsPath = try Self.app(at: system + "/Applications/Paws.app", id: "com.example.Paws", name: "Paws",
                                    embedded: ["Contents/Library/LoginItems/PawsHelper.app": "com.example.Paws.Helper",
                                               "Contents/XPCServices/Installer.xpc": "org.sparkle-project.InstallerLauncher"])
        let otherPath = try Self.app(at: system + "/Applications/Tools/Other.app", id: "com.example.Other", name: "Other",
                                     embedded: ["Contents/XPCServices/Installer.xpc": "org.sparkle-project.InstallerLauncher"])
        paws = try #require(AppBundle.read(pawsPath))
        other = try #require(AppBundle.read(otherPath))

        for path in ["Library/Application Support/com.example.Paws/data", "Library/Application Support/com.example.Paws/Inside/x",
                     "Library/Application Support/Paws/notes", "Library/Application Support/PawsData/db",
                     "Library/Application Support/Shared/s", "Library/Caches/com.example.Paws/c",
                     "Library/Caches/com.example.Paws.Helper/c", "Library/Caches/org.sparkle-project.InstallerLauncher/c",
                     "Library/Caches/com.unrelated/c", "Library/Preferences/com.example.Paws.plist",
                     "Library/Preferences/ByHost/com.example.Paws.AE665D48-4A94-548C-8B64-2DBF18FA82A9.plist",
                     "Library/Preferences/com.apple.paws.plist", "Library/Containers/com.example.Paws/Data/x",
                     "Library/Group Containers/group.com.example.paws/x",
                     "Library/Logs/DiagnosticReports/Paws-2026-12-01-101010.ips",
                     "Library/Logs/DiagnosticReports/Paws Helper-2026-12-01-101010.ips"] {
            try fixture.file(path)
        }
        try write(["MCMMetadataIdentifier": "com.example.Paws"],
                  to: home + "/Library/Containers/com.example.Paws/.com.apple.containermanagerd.metadata.plist")
        try write(["Label": "com.example.Paws.agent", "Program": pawsPath + "/Contents/MacOS/Paws"],
                  to: home + "/Library/LaunchAgents/com.example.Paws.agent.plist")
        try write(["Label": "com.vendor.updater", "ProgramArguments": [pawsPath + "/Contents/Library/LoginItems/PawsHelper.app/x"]],
                  to: home + "/Library/LaunchAgents/com.vendor.updater.plist")
        try write(["Label": "org.paws.legacy", "Program": "/usr/bin/true"], to: home + "/Library/LaunchAgents/org.paws.legacy.plist")
        try write(["Label": "com.unrelated", "Program": "/usr/bin/true"], to: home + "/Library/LaunchAgents/com.unrelated.plist")
        let helper = try fixture.file(system + "/Library/PrivilegedHelperTools/com.example.Paws.helper")
        try write(["Label": "com.example.Paws.daemon", "Program": helper],
                  to: system + "/Library/LaunchDaemons/com.example.Paws.daemon.plist")
    }

    static func app(at path: String, id: String, name: String, embedded: [String: String] = [:]) throws -> String {
        try FileManager.default.createDirectory(atPath: path + "/Contents/MacOS", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name,
                                                             "CFBundleExecutable": name, "CFBundleShortVersionString": "1.0"],
                                           format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01] + [UInt8](repeating: 0, count: 24))
            .write(to: URL(fileURLWithPath: path + "/Contents/MacOS/" + name))
        for (inside, embeddedID) in embedded {
            try FileManager.default.createDirectory(atPath: path + "/" + inside + "/Contents", withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": embeddedID], format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: path + "/" + inside + "/Contents/Info.plist"))
        }
        return path
    }

    func write(_ list: Any, to path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: path))
    }

    /// Moves to the pretend Trash under a name of its own, as things of the same name go together here.
    func remover() -> Remover {
        let trash = fixture.trash
        return Remover(neverTouch: fixture.neverTouch, measuresClones: false) { url in
            let target = URL(fileURLWithPath: trash).appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    func finder(settings: TidySettings = TidySettings()) -> AppFileFinder {
        AppFileFinder(environment: fixture.environment, neverTouch: fixture.neverTouch, settings: settings,
                      casks: CaskBook(casks: [pawsCask, otherCask]), system: system, homebrew: [])
    }

    var claims: AppClaims {
        var claims = AppClaims()
        claims.add(paws, signing: signing, casks: [pawsCask])
        claims.add(other, signing: AppBundle.Signing(), casks: [otherCask])
        return claims
    }

    func files(settings: TidySettings = TidySettings()) -> [AppFile] {
        finder(settings: settings).files(of: paws, signing: signing, claims: claims)
    }

    func relative(_ path: String) -> String {
        path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path.replacingOccurrences(of: system, with: "")
    }
}

@Suite("The uninstaller")
struct AppTests {
    @Test("An app is shown by its Finder name, and one sharing its space with a clone takes more than removing it frees")
    func nameAndSharedSpace() throws {
        let apps = try AppFixture()
        #expect(apps.paws.title == "Paws")
        let program = apps.paws.path + "/Contents/MacOS/Paws"
        try Data(repeating: 7, count: 20_000_000).write(to: URL(fileURLWithPath: program))
        let removal = AppRemoval(finder: apps.finder(), remover: apps.remover())
        let alone = try #require(removal.results(for: apps.paws, files: [AppFile(path: apps.paws.path, kind: .app,
                                                                               evidence: .identity)]).groups.first?.items.first)
        #expect(alone.allocated == nil)
        #expect(alone.bytes >= 20_000_000)

        // A copy made as a clone shares the program's space, so removing the app frees none of it.
        #expect(clonefile(program, apps.fixture.path("clone"), 0) == 0)
        let shared = try #require(removal.results(for: apps.paws, files: [AppFile(path: apps.paws.path, kind: .app,
                                                                                evidence: .identity)]).groups.first?.items.first)
        let takes = try #require(shared.allocated)
        #expect(takes >= 20_000_000)
        #expect(shared.bytes < 100_000)
        let listed = InstalledApp(path: apps.paws.path, bundleID: apps.paws.bundleID, name: apps.paws.title,
                                  appBytes: shared.bytes, appSize: takes)
        #expect(listed.sharesSpace)
        #expect(listed.size > listed.bytes)
    }

    @Test("An app's bundle says who it is, what it carries and what it runs on")
    func bundle() throws {
        let apps = try AppFixture()
        #expect(apps.paws.bundleID == "com.example.Paws")
        #expect(apps.paws.name == "Paws")
        #expect(apps.paws.executable == "Paws")
        #expect(Set(apps.paws.embeddedIDs) == ["com.example.Paws.Helper", "org.sparkle-project.InstallerLauncher"])
        #expect(apps.paws.architectures == [AppBundle.arm64])
        #expect(!apps.paws.isIntelOnly)

        let program = apps.fixture.path("intel")
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01, 0, 0, 0, 0]).write(to: URL(fileURLWithPath: program))
        #expect(AppBundle.architectures(of: program) == [AppBundle.x86_64])
        // A universal program lists both.
        var universal: [UInt8] = [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2]
        universal += [0x01, 0, 0, 0x07] + [UInt8](repeating: 0, count: 16)
        universal += [0x01, 0, 0, 0x0C] + [UInt8](repeating: 0, count: 16)
        try Data(universal).write(to: URL(fileURLWithPath: program))
        #expect(AppBundle.architectures(of: program) == [AppBundle.x86_64, AppBundle.arm64])

        #expect(AppBundle.vendor(fromCertificate: "Developer ID Application: Google LLC (EQHXZ8M8AV)") == "Google LLC")
        #expect(AppBundle.vendor(fromCertificate: "Software Signing") == "Apple")
        #expect(AppBundle.vendor(fromCertificate: "Apple Mac OS Application Signing") == nil)
        #expect(AppBundle.vendor(fromCertificate: "Apple Development: Pat Pug (ABCDE12345)") == "Pat Pug")
    }

    @Test("Apps are found in Applications and the folders in it, never inside another app")
    func finding() throws {
        let apps = try AppFixture()
        try FileManager.default.createDirectory(atPath: apps.system + "/Applications/Paws.app/Contents/_MASReceipt",
                                                withIntermediateDirectories: true)
        try apps.fixture.file(apps.system + "/Applications/Paws.app/Contents/_MASReceipt/receipt")
        var unreadable: [String] = []
        let found = AppFinder(environment: apps.fixture.environment, system: apps.system).bundles(unreadable: &unreadable)
        #expect(found == [apps.paws.path, apps.other.path])
        #expect(unreadable.isEmpty)
        #expect(AppFinder.source(of: apps.paws.path, cask: nil) == .appStore)
        #expect(AppFinder.source(of: apps.other.path, cask: "other") == .homebrew)
        #expect(AppFinder.source(of: "/Applications/Setapp/X.app", cask: nil) == .setapp)
    }

    @Test("Homebrew's record of a cask names the apps it installed")
    func caskroom() throws {
        let json = Data(#"{"artifacts":[{"app":["Visual Studio Code.app"],"target":"/Applications/VS Code.app"},{"app":["Plain.app"]},{"zap":[]}]}"#.utf8)
        #expect(Caskroom.appNames(json: json) == ["VS Code.app", "Plain.app"])
        let ruby = """
            cask "thing" do
              app "Thing.app"
              app "Other.app", target: "Renamed.app"
            end
            """
        #expect(Caskroom.appNames(ruby: ruby) == ["Thing.app", "Renamed.app"])

        let fixture = try Fixture()
        let room = fixture.root + "/brew/Caskroom/thing/.metadata/1.0/20261201/Casks"
        try FileManager.default.createDirectory(atPath: room, withIntermediateDirectories: true)
        try json.write(to: URL(fileURLWithPath: room + "/thing.json"))
        #expect(Caskroom.apps(prefixes: [fixture.root + "/brew"]) == ["VS Code.app": "thing", "Plain.app": "thing"])
    }

    @Test("Only a cask's paths that name something specific, and aren't macOS's own, are used")
    func usableCaskPaths() {
        #expect(CaskBook.usable("~/Library/Caches/com.example.App"))
        #expect(CaskBook.usable("~/Library/Caches/com.example.App*"))
        #expect(CaskBook.usable("~/Library/Group Containers/*.com.example.app"))
        #expect(CaskBook.usable("/Library/Logs/DiagnosticReports/Slack_*"))
        #expect(!CaskBook.usable("~/Library/Caches/*"))
        #expect(!CaskBook.usable("~/Library/Preferences/*.plist"))
        #expect(!CaskBook.usable("~/Library/Preferences/com.apple.finder.plist"))
        #expect(!CaskBook.usable("~/Library/Application Support/com.apple.sharedfilelist/x/com.example.sfl*"))
        #expect(!CaskBook.usable("Library/Caches/x"))
        #expect(!CaskBook.usable("~/Library/../Documents/thing"))
        #expect(CaskBook.bundled.casks.count > 1000)
        #expect(!CaskBook.bundled.casks(forApp: "Visual Studio Code.app").isEmpty)
    }

    @Test("An app's files are found by what it is; what's only named like it is offered unticked; shared things stay")
    func files() throws {
        let apps = try AppFixture()
        let files = apps.files()
        let sure = Set(files.filter(\.sure).map { apps.relative($0.path) })
        let unsure = Set(files.filter { !$0.sure }.map { apps.relative($0.path) })
        #expect(sure == [
            "/Applications/Paws.app",
            "~/Library/Application Support/com.example.Paws", "~/Library/Application Support/PawsData",
            "~/Library/Caches/com.example.Paws", "~/Library/Caches/com.example.Paws.Helper",
            "~/Library/Preferences/com.example.Paws.plist",
            "~/Library/Preferences/ByHost/com.example.Paws.AE665D48-4A94-548C-8B64-2DBF18FA82A9.plist",
            "~/Library/Containers/com.example.Paws", "~/Library/Group Containers/group.com.example.paws",
            "~/Library/Logs/DiagnosticReports/Paws-2026-12-01-101010.ips",
            "~/Library/LaunchAgents/com.example.Paws.agent.plist", "~/Library/LaunchAgents/com.vendor.updater.plist",
            "~/Library/LaunchAgents/org.paws.legacy.plist",
            "/Library/LaunchDaemons/com.example.Paws.daemon.plist", "/Library/PrivilegedHelperTools/com.example.Paws.helper",
        ])
        #expect(unsure == ["~/Library/Application Support/Paws", "~/Library/Application Support/Shared"])
        #expect(files.first?.kind == .app)
        #expect(files.first { $0.path.hasSuffix("PawsData") }?.evidence == .cask)

        // A container macOS records as another app's isn't this one's.
        try apps.write(["MCMMetadataIdentifier": "com.someone.Else"],
                       to: apps.home + "/Library/Containers/com.example.Paws/.com.apple.containermanagerd.metadata.plist")
        #expect(!apps.files().contains { $0.path.hasSuffix("Containers/com.example.Paws") })

        // The Ignore List keeps what's on it.
        var settings = TidySettings()
        settings.ignored = [apps.home + "/Library/Caches/com.example.Paws"]
        #expect(!apps.files(settings: settings).contains { $0.path.hasSuffix("Caches/com.example.Paws") })
    }

    @Test("Uninstalling moves the app and what was ticked to the Trash, after the app; an administrator's go in one batch")
    func uninstall() throws {
        let apps = try AppFixture()
        // Folders for everyone aren't the person's to change.
        chmod(apps.system + "/Library/LaunchDaemons", 0o555)
        chmod(apps.system + "/Library/PrivilegedHelperTools", 0o555)
        let commands = Commands()
        let orders = Orders()
        let removal = AppRemoval(finder: apps.finder(), remover: apps.remover(),
                                 admin: { order in
                                     orders.add(order)
                                     var outcome = Remover.Outcome()
                                     outcome.freed = 4096 * Int64(order.requests.count)
                                     outcome.removedFiles = order.requests.count
                                     return outcome
                                 },
                                 runner: CommandRunner { commands.add($0); return CommandOutcome(status: 0) },
                                 measuresClones: false)
        let found = removal.results(for: apps.paws, files: apps.files())
        #expect(found.groups.first?.id == "app")
        let everyone = try #require(found.groups.first { $0.id == "loginItems-everyone" })
        #expect(everyone.needsAdmin && everyone.removal == .delete && everyone.items.count == 2)
        #expect(found.groups.flatMap(\.items).first { $0.path.hasSuffix("Application Support/Paws") }?.note != nil)

        let ledger = try Ledger(file: nil)
        let chosen = found.groups.flatMap(\.items).filter(\.selected).map(\.id)
        let report = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                        chosen: chosen, keepApp: false, isRunning: { _ in false }, ledger: ledger)
        #expect(report.skipped.isEmpty, "\(report.skipped)")
        #expect(report.trashedItems == chosen.count - 2)
        #expect(report.removedFiles == 2)
        #expect(Walker.Item.at(apps.paws.path) == nil)
        #expect(Walker.Item.at(apps.home + "/Library/Caches/com.example.Paws") == nil)
        #expect(Walker.Item.at(apps.home + "/Library/Application Support/Paws/notes") != nil)
        #expect(Walker.Item.at(apps.home + "/Library/Caches/org.sparkle-project.InstallerLauncher") != nil)
        let order = try #require(orders.all.first)
        #expect(orders.all.count == 1)
        #expect(order.stops == [apps.system + "/Library/LaunchDaemons/com.example.Paws.daemon.plist"])
        #expect(Set(order.requests.map(\.removal)) == [.delete])
        let ran = commands.all.map { ([$0.program] + $0.arguments).joined(separator: " ") }
        #expect(ran.contains("/bin/launchctl bootout gui/\(getuid()) \(apps.home)/Library/LaunchAgents/com.example.Paws.agent.plist"))
        #expect(ran.last == "/usr/bin/tccutil reset All com.example.Paws")
        let entries = try ledger.page().entries
        #expect(entries.count == 1 && entries[0].tool == .uninstaller)
    }

    @Test("Resetting keeps the app; an open app, or one that won't move, keeps everything")
    func resetAndRefusals() throws {
        let apps = try AppFixture()
        let removal = AppRemoval(finder: apps.finder(), remover: apps.remover(), measuresClones: false)
        let found = removal.results(for: apps.paws, files: apps.files())
        let chosen = found.groups.flatMap(\.items).filter(\.selected).map(\.id)

        let open = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                      chosen: chosen, keepApp: false, isRunning: { $0 == "com.example.Paws.Helper" },
                                      ledger: nil)
        #expect(open.trashedItems == 0 && open.skipped.count == chosen.count)
        #expect(open.skipped[0].reason == "Quit com.example.Paws.Helper first, then try again.")

        let stuck = AppRemoval(finder: apps.finder(),
                               remover: Remover(neverTouch: apps.fixture.neverTouch, measuresClones: false) { url in
                                   if url.path.hasSuffix(".app") { throw CocoaError(.fileWriteNoPermission) }
                                   return try Remover.moveToTrash(url)
                               }, measuresClones: false)
        let left = try stuck.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                    chosen: chosen, keepApp: false, isRunning: { _ in false }, ledger: nil)
        #expect(left.trashedItems == 0)
        #expect(left.skipped.filter { $0.reason == AppRemoval.appStayedReason }.count == chosen.count - 1)
        #expect(Walker.Item.at(apps.home + "/Library/Caches/com.example.Paws") != nil)

        let reset = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                       chosen: chosen, keepApp: true, isRunning: { _ in false }, ledger: nil)
        #expect(Walker.Item.at(apps.paws.path) != nil)
        #expect(Walker.Item.at(apps.home + "/Library/Preferences/com.example.Paws.plist") == nil)
        // Nothing here needed a password, so nothing stayed.
        #expect(reset.skipped.isEmpty, "\(reset.skipped)")

        // Gone since the review: said, not guessed at.
        let again = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                       chosen: [apps.home + "/Library/Preferences/com.example.Paws.plist"], keepApp: true,
                                       isRunning: { _ in false }, ledger: nil)
        #expect(again.skipped.map(\.reason) == [AppRemoval.goneReason])
    }

    @Test("Uninstalling's admin list takes an app's files for everyone, never Apple's, and never a rule's")
    func adminAppEntries() {
        func allowed(_ path: String) -> Bool {
            AdminAllowList.problem(with: Remover.Request(path: path, scope: .item, removal: .delete)) == nil
        }
        #expect(allowed("/Library/LaunchDaemons/com.example.helper.plist"))
        #expect(allowed("/Library/PrivilegedHelperTools/com.example.helper"))
        #expect(allowed("/Library/Application Support/Example"))
        #expect(!allowed("/Library/LaunchDaemons/com.apple.thing.plist"))
        #expect(!allowed("/Library/Application Support/Apple"))
        #expect(!allowed("/Library/Preferences/.GlobalPreferences.plist"))
        #expect(!allowed("/Library/LaunchDaemons"))
        #expect(!allowed("/System/Library/LaunchDaemons/com.example.plist"))
        let rule = Rule(id: "r", tool: .systemJunk, title: "T", description: "D", paths: ["/Library/LaunchDaemons/*.plist"],
                        regenerable: true, needsAdmin: true, removal: .delete)
        #expect(!AdminAllowList.covers(rule))
    }

    @Test("The admin tool stops a daemon only when its own file is going")
    func adminStops() throws {
        let commands = Commands()
        let runner = CommandRunner { commands.add($0); return CommandOutcome(status: 0) }
        let going = Remover.Request(path: "/Library/LaunchDaemons/com.example.TidyPawsNoSuch.plist", scope: .item,
                                    removal: .delete)
        _ = AdminWork.perform(AdminOrder(home: "/var/empty", requests: [going],
                                         stops: [going.path, "/Library/LaunchDaemons/com.example.notgoing.plist",
                                                 "/System/Library/LaunchDaemons/com.apple.x.plist"]),
                              runner: runner)
        #expect(commands.all.map(\.arguments) == [["bootout", "system", going.path]])
    }
}

/// Collects the commands a test's runner was given.
final class Commands: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [ToolCommand] = []
    func add(_ command: ToolCommand) { lock.withLock { commands.append(command) } }
    var all: [ToolCommand] { lock.withLock { commands } }
}
