import Foundation
import Testing
@testable import TidyPawsKit

/// Checking every app for updates without going online, and carrying out install plans on pretend apps.
struct AppUpdaterTests {
    @Test("A check reads Homebrew's list and each app's own feed, leaves App Store apps to it, and says whose feed failed")
    func check() async throws {
        let fixture = try Fixture()
        let catalog = PretendServer()
        catalog.answer(PretendServer.Answer(status: 200, body: CaskFixture.json, etag: "\"one\""))
        let feeds = PretendServer()
        feeds.answer(PretendServer.Answer(status: 200, body: AppcastTests.feed))
        feeds.answer(nil)
        let checker = UpdateChecker(catalogStore: CaskCatalogStore(folder: fixture.path("Caches"), fetcher: catalog),
                                    appcasts: AppcastFetcher(fetcher: feeds), system: "15.0.0", isAppleSilicon: true,
                                    caskPrefixes: [], width: 1)
        let broken = UpdatableApp(path: "/Applications/Broken.app", bundleID: "com.example.Broken", shortVersion: "1.0",
                                  bundleVersion: "100",
                                  feed: SparkleFeed(url: URL(string: "https://example.com/broken.xml")!, publicEDKey: nil))
        let store = UpdatableApp(path: "/Applications/Store.app", bundleID: "com.example.Store", shortVersion: "3.0",
                                 isFromAppStore: true)
        let apps = [UpdateCandidateTests.sparkleApp(), broken, UpdateCandidateTests.caskApp("Visual Studio Code.app", version: "1.140.0"), store]
        let found = await checker.check(apps)
        #expect(found.looked == 4)
        #expect(found.candidates.map(\.appName) == ["Pretend App", "Visual Studio Code"])
        #expect(found.candidates.first?.availableVersion == "2.0")
        #expect(found.candidates.last?.source == .updatesItself)
        #expect(found.appStoreApps == ["/Applications/Store.app"])
        #expect(found.problems.map(\.appName) == ["Broken"])
        #expect(found.catalogProblem == nil)
        // Only the apps' feeds and Homebrew's list were asked for, and nothing about the Mac went with them.
        #expect(feeds.requests.compactMap(\.url?.host) == ["example.com", "example.com"])
        #expect(catalog.requests.count == 1)
        // What TidyPaws installs itself: the release from the app's own feed, not the one that updates itself.
        #expect(found.installable.map(\.appName) == ["Pretend App"])
    }

    @Test("Without Homebrew's list, apps with a feed of their own are still checked, and the check says so")
    func noCatalog() async throws {
        let fixture = try Fixture()
        let feeds = PretendServer()
        feeds.answer(PretendServer.Answer(status: 200, body: AppcastTests.feed))
        let checker = UpdateChecker(catalogStore: CaskCatalogStore(folder: fixture.path("Caches"), fetcher: PretendServer()),
                                    appcasts: AppcastFetcher(fetcher: feeds), system: "15.0.0", isAppleSilicon: true,
                                    caskPrefixes: [])
        let found = await checker.check([UpdateCandidateTests.sparkleApp(),
                                         UpdateCandidateTests.caskApp("Visual Studio Code.app", version: "1.140.0")])
        #expect(found.candidates.map(\.appName) == ["Pretend App"])
        #expect(found.catalogProblem?.contains("Homebrew") == true)
    }

    /// A pretend installed app and a newer copy of it in a pretend download.
    struct Pretend {
        let fixture: Fixture
        let installed: String
        let download: String
        let staging: String

        init() throws {
            fixture = try Fixture()
            installed = try fixture.app("Applications/Pretend App.app", info: ["CFBundleIdentifier": "com.example.PretendApp",
                                                                               "CFBundleShortVersionString": "1.9"])
            try fixture.app("Downloads/unpacked/Pretend App.app", info: ["CFBundleIdentifier": "com.example.PretendApp",
                                                                         "CFBundleShortVersionString": "2.0"])
            download = fixture.path("Downloads")
            staging = try fixture.folder("Staging")
        }

        var candidate: UpdateCandidate {
            UpdateCandidate(appPath: installed, bundleID: "com.example.PretendApp", installedVersion: "1.9",
                            availableVersion: "2.0", source: .cask(token: "pretend"),
                            downloadURL: URL(string: "https://example.com/Pretend.zip"), check: .codeSignatureOnly)
        }

        /// The steps for an app that came unpacked: found, checked, staged, swapped in, and the old copy trashed.
        var plan: InstallPlan {
            let staged = staging + "/Pretend App.app"
            return InstallPlan(steps: [.checkDownload(file: download, check: .codeSignatureOnly),
                                       .findApp(folder: download + "/unpacked", bundleID: "com.example.PretendApp",
                                                name: "Pretend App.app"),
                                       .checkSigning(installed: installed), .stage(path: staged),
                                       .quit(bundleID: "com.example.PretendApp"), .swap(staged: staged, installed: installed),
                                       .trash(path: staged)],
                               cleanup: [.removeFolder(path: staging)])
        }

        func runner(signing: SigningProblem? = nil, quits: Bool = true) -> UpdateRunner {
            let trash = fixture.trash
            return UpdateRunner(runner: Self.processes, quit: { _ in quits }, trash: { url in
                let target = URL(fileURLWithPath: trash).appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: target)
                return target
            }, checkSigning: { _, _ in signing }, team: { _ in "ABCDE12345" })
        }

        /// Runs commands for real: only ditto, here, inside the pretend Mac.
        static let processes = CommandRunner { command in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.program)
            process.arguments = command.arguments
            do { try process.run() } catch { return CommandOutcome(status: -1, output: error.localizedDescription) }
            process.waitUntilExit()
            return CommandOutcome(status: process.terminationStatus)
        }

        var installedVersion: String? { UpdatableApp.read(installed)?.shortVersion }
    }

    @Test("A plan swaps the new copy in where the old one was, moves the old one to the Trash, and tidies up")
    func installs() async throws {
        let pretend = try Pretend()
        let steps = Steps()
        try await pretend.runner().run(pretend.plan, progress: { steps.add($0) })
        #expect(pretend.installedVersion == "2.0")
        #expect(UpdatableApp.read(pretend.fixture.trash + "/Pretend App.app")?.shortVersion == "1.9")
        #expect(!FileManager.default.fileExists(atPath: pretend.staging))
        #expect(steps.all.first == "Checking the download" && steps.all.last == "Moving the old copy to the Trash")
    }

    @Test("A copy signed by someone else, or an app that won't quit, leaves the installed app as it was")
    func refuses() async throws {
        var pretend = try Pretend()
        await #expect(throws: UpdateRunner.Failure.self) {
            try await pretend.runner(signing: .differentTeam(installed: "ABCDE12345", new: "ZZZZZ99999")).run(pretend.plan)
        }
        #expect(pretend.installedVersion == "1.9")
        #expect(!FileManager.default.fileExists(atPath: pretend.staging))

        pretend = try Pretend()
        do {
            try await pretend.runner(quits: false).run(pretend.plan)
            Issue.record("An app that's still open was replaced")
        } catch let failure as UpdateRunner.Failure {
            #expect(failure.step == "Quitting the app")
        }
        #expect(pretend.installedVersion == "1.9")
    }

    @Test("A download that isn't what its developer published is never opened")
    func badDownload() async throws {
        let pretend = try Pretend()
        let archive = try pretend.fixture.file("Downloads/Pretend.zip", bytes: 100)
        let plan = InstallPlan(steps: [.checkDownload(file: archive, check: .sha256(String(repeating: "0", count: 64))),
                                       .unpack(UpdateInstall.unzip(archive, into: pretend.download + "/x"),
                                               folder: pretend.download + "/x")])
        do {
            try await pretend.runner().run(plan)
            Issue.record("A download that didn't match was opened")
        } catch let failure as UpdateRunner.Failure {
            #expect(failure.step == "Checking the download")
        }
        #expect(!FileManager.default.fileExists(atPath: pretend.download + "/x"))
    }
}

extension AppUpdaterTests {
    /// What pkgutil says of a package signed for distribution by the pretend app's team.
    static let signedPackage = """
    Package "Pretend App.pkg":
       Status: signed by a developer certificate issued by Apple for distribution
       Notarization: trusted by the Apple notary service
       Certificate Chain:
        1. Developer ID Installer: Example Ltd (ABCDE12345)
           Expires: 2031-01-01 00:00:00 +0000
        2. Developer ID Certification Authority
    """

    /// A zip packed as Sparkle's tools pack one, with what's in `names` at its top, and the plan for installing from it.
    static func packageUpdate(_ pretend: Pretend, names: [String]) throws -> (plan: InstallPlan, work: String) {
        for name in names { try pretend.fixture.file("Built/" + name, bytes: 2048) }
        let work = try pretend.fixture.folder("Work")
        let archive = work + "/Pretend.zip"
        let packed = Pretend.processes.run(ToolCommand(program: "/usr/bin/ditto",
                                                       arguments: ["-c", "-k", pretend.fixture.path("Built"), archive],
                                                       timeout: 60))
        #expect(packed.succeeded)
        let candidate = UpdateCandidate(appPath: pretend.installed, bundleID: "com.example.PretendApp",
                                        installedVersion: "1.9", availableVersion: "2.0",
                                        source: .sparkle(feed: URL(string: "https://example.com/a.xml")!),
                                        downloadURL: URL(string: "https://example.com/Pretend.zip"),
                                        check: .codeSignatureOnly, installsPackage: true)
        let plan = try InstallPlan.make(for: candidate, archive: archive, kind: .zip, workFolder: work,
                                        stagingFolder: pretend.staging)
        return (plan, work)
    }

    /// Runs ditto for real; answers for pkgutil, and notes what Installer would have been opened with, without opening it.
    static func packageRunner(opened: Steps) -> UpdateRunner {
        let commands = CommandRunner { command in
            switch command.program {
            case "/usr/sbin/pkgutil": return CommandOutcome(status: 0, output: signedPackage)
            case "/usr/bin/open":
                opened.add(command.arguments.joined(separator: " "))
                return CommandOutcome(status: 0)
            default: return Pretend.processes.run(command)
            }
        }
        return UpdateRunner(runner: commands, quit: { _ in false }, checkSigning: { _, _ in nil },
                            team: { _ in "ABCDE12345" })
    }

    @Test("An installer inside a zip is unpacked, copied out, checked and handed to Installer, and the rest tidied away")
    func packageInZip() async throws {
        // At the top, and as NordVPN's ZIP holds it: exports/NordVPN_Sideload.pkg.
        for names in [["Pretend App Installer.pkg", "ReadMe.txt"], ["exports/Pretend_Sideload.pkg"]] {
            let pretend = try Pretend()
            let (plan, work) = try Self.packageUpdate(pretend, names: names)
            let opened = Steps()
            try await Self.packageRunner(opened: opened).run(plan)
            let package = work + "/Pretend App.pkg"
            #expect(FileManager.default.fileExists(atPath: package))
            #expect(opened.all == ["-b com.apple.installer " + package])
            #expect(!FileManager.default.fileExists(atPath: work + "/unpacked"))
            #expect(!FileManager.default.fileExists(atPath: work + "/Pretend.zip"))
            // Installer puts the new version in, not TidyPaws: the app wasn't quit or touched.
            #expect(pretend.installedVersion == "1.9")
        }
    }

    @Test("A zip with no installer, or two, opens nothing")
    func packageMissing() async throws {
        for names in [["ReadMe.txt"], ["A.pkg", "B.pkg"]] {
            let pretend = try Pretend()
            let (plan, work) = try Self.packageUpdate(pretend, names: names)
            let opened = Steps()
            do {
                try await Self.packageRunner(opened: opened).run(plan)
                Issue.record("A zip holding \(names) was installed")
            } catch let failure as UpdateRunner.Failure {
                #expect(failure.step == "Finding the installer")
            }
            #expect(opened.all.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: work + "/unpacked"))
        }
    }
}

/// The steps a plan said it was on, in order.
final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [String] = []
    func add(_ step: String) { lock.withLock { steps.append(step) } }
    var all: [String] { lock.withLock { steps } }
}
