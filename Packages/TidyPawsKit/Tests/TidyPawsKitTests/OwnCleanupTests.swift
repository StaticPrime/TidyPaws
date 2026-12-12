import Foundation
import Testing
@testable import TidyPawsKit

/// A stand-in for a developer tool: answers what it's asked from what it holds, and forgets what it's told to remove.
final class PretendTool: @unchecked Sendable {
    private let lock = NSLock()
    private var runtimes: [String: [String: Any]]
    private(set) var ran: [ToolCommand] = []
    /// What `brew cleanup` removes.
    var brewLeftovers: [String] = []
    var fails: String?

    init(runtimes: [String: [String: Any]] = [:]) {
        self.runtimes = runtimes
    }

    var runner: CommandRunner { CommandRunner { [self] in run($0) } }

    var commands: [[String]] { lock.withLock { ran.map(\.arguments) } }

    private func run(_ command: ToolCommand) -> CommandOutcome {
        lock.withLock {
            ran.append(command)
            switch command.arguments {
            case ["runtime", "list", "-j"]:
                let data = try! JSONSerialization.data(withJSONObject: runtimes)
                return CommandOutcome(status: 0, output: String(decoding: data, as: UTF8.self))
            case let arguments where arguments.count == 3 && arguments[0] == "runtime" && arguments[1] == "delete":
                if let fails { return CommandOutcome(status: 1, output: "Deleting…\n\(fails)\n") }
                runtimes[arguments[2]] = nil
                return CommandOutcome(status: 0)
            case ["cleanup", "--prune=all"]:
                for path in brewLeftovers { try? FileManager.default.removeItem(atPath: path) }
                return CommandOutcome(status: 0)
            default:
                return CommandOutcome(status: 64, output: "Unknown command.")
            }
        }
    }

    static func runtime(_ id: String, _ platform: String, _ version: String, build: String, gigabytes: Int64,
                        lastUsed: String? = nil, deletable: Bool = true) -> [String: Any] {
        var entry: [String: Any] = ["identifier": id, "platformIdentifier": "com.apple.platform.\(platform)",
                                    "version": version, "build": build, "deletable": deletable,
                                    "sizeBytes": gigabytes * 1_000_000_000,
                                    "path": "/Library/Developer/CoreSimulator/Images/\(id).dmg"]
        if let lastUsed { entry["lastUsedAt"] = lastUsed }
        return entry
    }
}

@Suite("Developer tools' own clean-ups")
struct OwnCleanupTests {
    static let old = "6C0E8F1A-0000-4000-8000-000000000017"
    static let older = "6C0E8F1A-0000-4000-8000-000000000016"
    static let newest = "6C0E8F1A-0000-4000-8000-000000000018"
    static let watch = "6C0E8F1A-0000-4000-8000-0000000000A1"
    static let kept = "6C0E8F1A-0000-4000-8000-0000000000B2"

    static func runtimes() -> [String: [String: Any]] {
        [old: PretendTool.runtime(old, "iphonesimulator", "18.2", build: "22C150", gigabytes: 8,
                                  lastUsed: "2026-05-18T15:20:50Z"),
         older: PretendTool.runtime(older, "iphonesimulator", "17.5", build: "21F79", gigabytes: 7),
         newest: PretendTool.runtime(newest, "iphonesimulator", "18.10", build: "22Z1", gigabytes: 9),
         watch: PretendTool.runtime(watch, "watchsimulator", "11.2", build: "22S99", gigabytes: 4),
         kept: PretendTool.runtime(kept, "iphonesimulator", "16.4", build: "20E247", gigabytes: 6, deletable: false)]
    }

    @Test("A rule names one of TidyPaws' own clean-ups, never a program, and only with the command removal")
    func rules() throws {
        let fixture = try Fixture()
        func allowed(_ rule: Rule) -> Bool {
            (try? RuleBook(rules: [rule], environment: fixture.environment, neverTouch: fixture.neverTouch)) != nil
        }
        let rule = Rule(id: "runtimes", tool: .developerJunk, title: "T", description: "D",
                        paths: ["/Library/Developer/CoreSimulator/*"], regenerable: true, removal: .command,
                        command: .simulatorRuntimes)
        #expect(allowed(rule))
        var other = rule
        other.command = nil
        #expect(!allowed(other))
        other = rule
        other.removal = .delete
        #expect(!allowed(other))
        other = rule
        other.scope = .contents
        #expect(!allowed(other))
        other = rule
        other.olderThanDays = 30
        #expect(!allowed(other))
        // What isn't regenerable may be removed by its tool, but never ticked to begin with.
        other = rule
        other.regenerable = false
        #expect(allowed(other))
        other.autoSelect = true
        #expect(!allowed(other))

        let folder = try fixture.folder(fixture.root + "/rules")
        let made = #"{"rules":[{"id":"x","tool":"developerJunk","title":"T","description":"D","paths":["~/x"],"removal":"command","command":"rm -rf ~"}]}"#
        try made.write(toFile: folder + "/made-up.json", atomically: true, encoding: .utf8)
        #expect(throws: RuleBook.Problem.self) {
            try RuleBook.load(folder: URL(fileURLWithPath: folder), environment: fixture.environment,
                              neverTouch: fixture.neverTouch)
        }
    }

    @Test("Older simulator systems are offered, never the newest of each platform or one Xcode won't let go")
    func runtimesListed() throws {
        let json = try JSONSerialization.data(withJSONObject: Self.runtimes())
        let found = DeveloperTools.runtimes(from: json)
        #expect(found.map(\.key) == [Self.old, Self.older])
        #expect(found.map(\.name) == ["iOS 18.2 (22C150)", "iOS 17.5 (21F79)"])
        #expect(found[0].bytes == 8_000_000_000)
        #expect(found[0].lastUsed == ISO8601DateFormatter().date(from: "2026-05-18T15:20:50Z"))
        #expect(found[1].lastUsed == nil)
        #expect(DeveloperTools.runtimes(from: Data("not json".utf8)).isEmpty)
        #expect(DeveloperTools.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2")
        #expect(DeveloperTools.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-2") == "watchOS 11.2")
    }

    @Test("Simulators that can't start are offered from their own folder, and ones that can never are")
    func unavailableListed() throws {
        let fixture = try Fixture()
        let gone = "0A1B2C3D-0000-4000-8000-000000000001"
        let fine = "0A1B2C3D-0000-4000-8000-000000000002"
        let devices = fixture.path("Library/Developer/CoreSimulator/Devices")
        try fixture.file("\(devices)/\(gone)/data/Containers/app.bin", bytes: 16 * 1024)
        try fixture.file("\(devices)/\(gone)/device.plist")
        let list: [String: Any] = ["devices": [
            "com.apple.CoreSimulator.SimRuntime.iOS-17-2": [
                ["udid": gone, "name": "iPhone 15", "isAvailable": false, "dataPath": "\(devices)/\(gone)/data",
                 "lastBootedAt": "2025-03-01T10:00:00Z"],
                // Its folder isn't named after it, so it isn't what it says it is.
                ["udid": "0A1B2C3D-0000-4000-8000-000000000003", "name": "iPhone 14", "isAvailable": false,
                 "dataPath": "\(devices)/\(gone)/data"],
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-18-6": [
                ["udid": fine, "name": "iPhone 16", "isAvailable": true, "dataPath": "\(devices)/\(fine)/data"],
            ],
        ]]
        let json = try JSONSerialization.data(withJSONObject: list)
        let listed = DeveloperTools.unavailableDevices(from: json)
        #expect(listed.map(\.key) == [gone])
        #expect(listed[0].name == "iPhone 15 · iOS 17.2")
        #expect(listed[0].path == "\(devices)/\(gone)")

        let tool = PretendTool()
        let tools = DeveloperTools(runner: CommandRunner { command in
            command.arguments == ["list", "devices", "-j"]
                ? CommandOutcome(status: 0, output: String(decoding: json, as: UTF8.self))
                : tool.runner.run(command)
        }, simctl: "/pretend/simctl")
        let found = tools.find(.unavailableSimulators, measuresClones: false)
        #expect(found.count == 1)
        #expect(found[0].files == 2)
        #expect(found[0].bytes >= 20 * 1024)
        #expect(tools.commands(.unavailableSimulators, for: found).map(\.command.arguments) == [["delete", gone]])
    }

    @Test("Removing a simulator system runs simctl for that one only, and counts what it no longer lists")
    func removeRuntime() throws {
        let fixture = try Fixture()
        let tool = PretendTool(runtimes: Self.runtimes())
        let tools = DeveloperTools(runner: tool.runner, simctl: "/pretend/simctl", developerFolder: "/pretend/Xcode")
        let book = try fixture.bundledRules()
        let scanner = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  appName: { $0 == "com.apple.iphonesimulator" ? "Simulator" : nil },
                                  measuresClones: false, tools: tools)
        let results = scanner.scan(.developerJunk)
        let group = try #require(results.groups.first { $0.id == "simulator-runtimes" })
        #expect(group.removal == .command)
        #expect(group.command == "simctl runtime delete")
        #expect(group.items.map(\.name) == ["iOS 18.2 (22C150)", "iOS 17.5 (21F79)"])
        #expect(!group.items.contains { $0.selected })
        #expect(group.items[0].app == "com.apple.iphonesimulator")
        #expect(group.items[0].lastUsed != nil)

        let ledger = try Ledger(file: nil)
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: [group.items[0].id], ledger: ledger)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == 8_000_000_000)
        #expect(report.trashedItems == 0)
        let deletes = tool.ran.filter { $0.arguments.first == "runtime" && $0.arguments.dropFirst().first == "delete" }
        #expect(deletes.map(\.arguments) == [["runtime", "delete", Self.old]])
        #expect(deletes[0].program == "/pretend/simctl")
        #expect(deletes[0].environment["DEVELOPER_DIR"] == "/pretend/Xcode")
        let entry = try #require(ledger.page().entries.first)
        #expect(entry.planned == 1)
        #expect(entry.freed == 8_000_000_000)

        // While the Simulator is open, nothing is run at all.
        let open = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                               isRunning: { $0 == "com.apple.iphonesimulator" },
                               appName: { $0 == "com.apple.iphonesimulator" ? "Simulator" : nil },
                               measuresClones: false, tools: tools)
        let later = open.scan(.developerJunk)
        let blocked = try #require(later.groups.first { $0.id == "simulator-runtimes" }?.items.first)
        #expect(blocked.blockedBy == "Simulator")
        let before = tool.ran.count
        let refused = try RuleCleaner(scanner: open, remover: fixture.remover()).clean(later, chosen: [blocked.id],
                                                                                      ledger: nil)
        #expect(refused.skipped.map(\.reason) == ["Quit Simulator first, then clean again."])
        #expect(tool.ran.count == before)
    }

    @Test("When the tool won't remove something, that's said, and nothing is counted as freed")
    func refusal() throws {
        let fixture = try Fixture()
        let tool = PretendTool(runtimes: Self.runtimes())
        tool.fails = "Permission denied"
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false,
                                      tools: DeveloperTools(runner: tool.runner, simctl: "/pretend/simctl"))
        let results = scanner.scan(.developerJunk)
        let item = try #require(results.groups.first { $0.id == "simulator-runtimes" }?.items.last)
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.freed == 0)
        #expect(report.skipped.map(\.reason) == ["“simctl runtime delete \(Self.older)” didn’t finish: Permission denied."])
    }

    @Test("Homebrew's leftovers are measured by TidyPaws, offered as one, and removed with brew cleanup")
    func homebrew() throws {
        let fixture = try Fixture()
        let prefix = fixture.root + "/homebrew"
        let cache = fixture.path("Library/Caches/Homebrew")
        let oldKeg = try fixture.file("\(prefix)/Cellar/pug/1.0/bin/pug")
        try fixture.file("\(prefix)/Cellar/pug/2.0/bin/pug")
        try fixture.folder("\(prefix)/opt")
        try FileManager.default.createSymbolicLink(atPath: "\(prefix)/opt/pug", withDestinationPath: "../Cellar/pug/2.0")
        // Pinned, so every version stays; and one with no link, whose version in use isn't known.
        try fixture.file("\(prefix)/Cellar/paws/1.0/bin/paws")
        try fixture.file("\(prefix)/Cellar/paws/2.0/bin/paws")
        try FileManager.default.createSymbolicLink(atPath: "\(prefix)/opt/paws", withDestinationPath: "../Cellar/paws/2.0")
        try fixture.file("\(prefix)/var/homebrew/pinned/paws", bytes: 0)
        try fixture.file("\(prefix)/Cellar/loose/1.0/bin/loose")
        try fixture.file("\(prefix)/Cellar/loose/2.0/bin/loose")
        let rubies = "\(prefix)/Library/Homebrew/vendor/portable-ruby"
        let oldRuby = try fixture.file("\(rubies)/3.3.0/bin/ruby")
        try fixture.file("\(rubies)/3.4.0/bin/ruby")
        try FileManager.default.createSymbolicLink(atPath: "\(rubies)/current", withDestinationPath: "3.4.0")
        let download = try fixture.file("\(cache)/downloads/abc--pug-1.0.tar.gz", bytes: 8192)

        let tool = PretendTool()
        let keg = ((oldKeg as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        tool.brewLeftovers = [keg, oldRuby, download]
        let tools = DeveloperTools(runner: tool.runner, homebrew: prefix, homebrewCache: cache)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false, tools: tools)
        let results = scanner.scan(.developerJunk)
        let group = try #require(results.groups.first { $0.id == "homebrew-cleanup" })
        #expect(group.items.count == 1)
        let item = group.items[0]
        #expect(item.name == "Homebrew")
        #expect(item.files == 3)
        #expect(item.bytes >= 16 * 1024)
        #expect(item.selected)

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == item.bytes)
        let brew = try #require(tool.ran.first)
        #expect(brew.program == prefix + "/bin/brew")
        #expect(brew.arguments == ["cleanup", "--prune=all"])
        #expect(brew.environment["HOMEBREW_NO_ANALYTICS"] == "1")
        #expect(brew.environment["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        #expect(fixture.exists("\(prefix)/Cellar/paws/1.0"))

        // Homebrew that this person can't change, as when another account installed it, isn't offered.
        try fixture.file("\(prefix)/Cellar/pug/1.5/bin/pug")
        chmod(prefix + "/Cellar", 0o555)
        #expect(tools.find(.homebrew, measuresClones: false).isEmpty)
    }

    @Test("Commands run without a shell, with a short environment, and are stopped when they take too long")
    func runner() throws {
        let fixture = try Fixture()
        let runner = CommandRunner.system(environment: fixture.environment, user: "pug")
        let echo = runner.run(ToolCommand(program: "/bin/echo", arguments: ["hello", "$HOME", ";", "ls"], timeout: 10))
        #expect(echo.succeeded)
        #expect(echo.output == "hello $HOME ; ls\n")

        let env = runner.run(ToolCommand(program: "/usr/bin/env", arguments: [], environment: ["EXTRA": "1"], timeout: 10))
        let names = Set(env.output.split(separator: "\n").compactMap { $0.split(separator: "=").first.map(String.init) })
        #expect(names.subtracting(["__CF_USER_TEXT_ENCODING"]) == ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH",
                                                                    "EXTRA"])
        #expect(env.output.contains("HOME=\(fixture.home)\n"))

        let started = Date()
        let slow = runner.run(ToolCommand(program: "/bin/sleep", arguments: ["30"], timeout: 0.5))
        #expect(slow.timedOut)
        #expect(!slow.succeeded)
        #expect(Date().timeIntervalSince(started) < 10)

        let missing = runner.run(ToolCommand(program: fixture.root + "/no-such-tool", arguments: [], timeout: 5))
        #expect(missing.status == -1)
        let relative = runner.run(ToolCommand(program: "echo", arguments: [], timeout: 5))
        #expect(relative.status == -1)
    }
}
