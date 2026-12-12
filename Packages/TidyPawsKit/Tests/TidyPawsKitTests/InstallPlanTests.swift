import Foundation
import Testing
@testable import TidyPawsKit

/// Working out how an update is installed, and the few pieces of it that touch the disk.
struct InstallPlanTests {
    static let work = "/private/var/folders/xx/T/TidyPaws-Update-1"
    static let staging = "/Applications/(A Document Being Saved By TidyPaws)"
    static let app = "/Applications/Pretend App.app"

    static func candidate(source: UpdateCandidate.Source = .sparkle(feed: URL(string: "https://example.com/a.xml")!),
                          url: String? = "https://example.com/PretendApp-2.0.dmg",
                          check: DownloadCheck = .edDSA(signature: "sig", publicKey: "key"),
                          homebrew: Bool = false, package: Bool = false, storeID: Int? = nil) -> UpdateCandidate {
        UpdateCandidate(appPath: app, bundleID: "com.example.PretendApp", installedVersion: "1.9",
                        availableVersion: "2.0", source: source, downloadURL: url.flatMap(URL.init(string:)),
                        check: check, isHomebrewInstalled: homebrew, installsPackage: package, appStoreID: storeID)
    }

    @Test("a download's kind is read from its name")
    func kindsByName() {
        #expect(ArchiveKind(fileName: "PretendApp-2.0.DMG") == .dmg)
        #expect(ArchiveKind(fileName: "a.zip") == .zip)
        for name in ["a.tar", "a.tar.gz", "a.tgz", "a.tar.bz2", "a.tbz", "a.tar.xz", "a.txz"] {
            #expect(ArchiveKind(fileName: name) == .tar, "\(name)")
        }
        #expect(ArchiveKind(fileName: "a.pkg") == .pkg && ArchiveKind(fileName: "a.mpkg") == .pkg)
        #expect(ArchiveKind(fileName: "Pretend App.app") == .app)
        #expect(ArchiveKind(fileName: "stable") == nil)
        #expect(ArchiveKind(fileName: "a.gz") == nil)
    }

    @Test("a download whose name doesn't say is known by its first and last bytes")
    func kindsByContents() throws {
        let fixture = try Fixture()
        func write(_ name: String, _ bytes: [UInt8], size: Int = 1024, tail: [UInt8]? = nil) throws -> String {
            var data = Data(count: size)
            data.replaceSubrange(0 ..< bytes.count, with: bytes)
            if let tail { data.replaceSubrange(size - 512 ..< size - 512 + tail.count, with: tail) }
            let path = fixture.path(name)
            try data.write(to: URL(fileURLWithPath: path))
            return path
        }
        #expect(ArchiveKind.sniff(try write("zip", [0x50, 0x4B, 0x03, 0x04])) == .zip)
        #expect(ArchiveKind.sniff(try write("pkg", Array("xar!".utf8))) == .pkg)
        #expect(ArchiveKind.sniff(try write("dmg", [0x78, 0x01], size: 4096, tail: Array("koly".utf8))) == .dmg)
        #expect(ArchiveKind.sniff(try write("gz", [0x1F, 0x8B, 0x08])) == .tar)
        #expect(ArchiveKind.sniff(try write("xz", [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) == .tar)
        var tar = [UInt8](repeating: 0, count: 262)
        tar.replaceSubrange(257 ..< 262, with: Array("ustar".utf8))
        #expect(ArchiveKind.sniff(try write("tar", tar)) == .tar)
        #expect(ArchiveKind.sniff(try write("text", Array("hello".utf8))) == nil)
        #expect(ArchiveKind.sniff(try fixture.app("Pretend App.app", info: ["CFBundleIdentifier": "a"])) == .app)
        #expect(ArchiveKind.sniff(fixture.path("missing")) == nil)
    }

    @Test("a disk image is checked and mounted read-only and unseen; its app is checked, staged, swapped in once the app quits, and the old one trashed")
    func diskImage() throws {
        let archive = Self.work + "/PretendApp-2.0.dmg"
        let plan = try InstallPlan.make(for: Self.candidate(), archive: archive, kind: .dmg, workFolder: Self.work,
                                        stagingFolder: Self.staging)
        let mount = Self.work + "/mount"
        let staged = Self.staging + "/Pretend App.app"
        #expect(plan.steps == [
            .checkDownload(file: archive, check: .edDSA(signature: "sig", publicKey: "key")),
            .mount(ToolCommand(program: "/usr/bin/hdiutil",
                               arguments: ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, archive],
                               timeout: 300), mountPoint: mount),
            .findApp(folder: mount, bundleID: "com.example.PretendApp", name: "Pretend App.app"),
            .checkSigning(installed: Self.app),
            .stage(path: staged),
            .quit(bundleID: "com.example.PretendApp"),
            .swap(staged: staged, installed: Self.app),
            .trash(path: staged),
        ])
        #expect(plan.cleanup == [
            .detach(ToolCommand(program: "/usr/bin/hdiutil", arguments: ["detach", mount], timeout: 60)),
            .removeFolder(path: Self.staging),
            .removeFolder(path: Self.work),
        ])
        #expect(plan.steps.allSatisfy { !$0.title.isEmpty })
    }

    @Test("a zip is unpacked with ditto, a tarball with tar, into the work folder")
    func archives() throws {
        let unpacked = Self.work + "/unpacked"
        let zip = try InstallPlan.make(for: Self.candidate(), archive: Self.work + "/a.zip", kind: .zip,
                                       workFolder: Self.work, stagingFolder: Self.staging)
        #expect(zip.steps[1] == .unpack(ToolCommand(program: "/usr/bin/ditto",
                                                    arguments: ["-x", "-k", Self.work + "/a.zip", unpacked],
                                                    timeout: 600), folder: unpacked))
        #expect(zip.steps[2] == .findApp(folder: unpacked, bundleID: "com.example.PretendApp", name: "Pretend App.app"))
        #expect(zip.cleanup == [.removeFolder(path: Self.staging), .removeFolder(path: Self.work)])
        let tar = try InstallPlan.make(for: Self.candidate(), archive: Self.work + "/a.tar.xz", kind: .tar,
                                       workFolder: Self.work, stagingFolder: Self.staging)
        #expect(tar.steps[1] == .unpack(ToolCommand(program: "/usr/bin/tar",
                                                    arguments: ["-x", "-f", Self.work + "/a.tar.xz", "-C", unpacked],
                                                    timeout: 600), folder: unpacked))
    }

    @Test("a package is checked, its signer must be the app's team, and Installer opens it; it's kept for Installer")
    func package() throws {
        let archive = Self.work + "/Pretend.pkg"
        let candidate = Self.candidate(source: .cask(token: "pretend"), url: "https://example.com/Pretend.pkg",
                                       check: .sha256("ab"), package: true)
        let plan = try InstallPlan.make(for: candidate, archive: archive, kind: .pkg, workFolder: Self.work,
                                        stagingFolder: Self.staging)
        #expect(plan.steps == [
            .checkDownload(file: archive, check: .sha256("ab")),
            .checkPackage(ToolCommand(program: "/usr/sbin/pkgutil", arguments: ["--check-signature", archive],
                                      timeout: 60), sameTeamAs: Self.app),
            .open(ToolCommand(program: "/usr/bin/open", arguments: ["-b", "com.apple.installer", archive], timeout: 30)),
        ])
        #expect(plan.cleanup.isEmpty)
    }

    @Test("a package inside a zip or disk image is copied out, checked and opened in Installer; the rest is tidied away")
    func packageInside() throws {
        let candidate = Self.candidate(url: "https://example.com/Pretend.zip", package: true)
        let zip = try InstallPlan.make(for: candidate, archive: Self.work + "/Pretend.zip", kind: .zip,
                                       workFolder: Self.work, stagingFolder: Self.staging)
        let package = Self.work + "/Pretend App.pkg"
        #expect(zip.steps == [
            .checkDownload(file: Self.work + "/Pretend.zip", check: .edDSA(signature: "sig", publicKey: "key")),
            .unpack(ToolCommand(program: "/usr/bin/ditto", arguments: ["-x", "-k", Self.work + "/Pretend.zip",
                                                                        Self.work + "/unpacked"], timeout: 600),
                    folder: Self.work + "/unpacked"),
            .findPackage(folder: Self.work + "/unpacked", copyTo: package),
            .checkPackage(ToolCommand(program: "/usr/sbin/pkgutil", arguments: ["--check-signature", package], timeout: 60),
                          sameTeamAs: Self.app),
            .open(ToolCommand(program: "/usr/bin/open", arguments: ["-b", "com.apple.installer", package], timeout: 30)),
        ])
        // The package itself is kept, for Installer; nothing is staged, as nothing is swapped.
        #expect(zip.cleanup == [.removeFolder(path: Self.work + "/unpacked"), .removeFolder(path: Self.work + "/Pretend.zip")])
        #expect(InstallPlan.opensInstaller(candidate, kind: .zip))
        #expect(!InstallPlan.opensInstaller(Self.candidate(), kind: .zip))

        let dmg = try InstallPlan.make(for: candidate, archive: Self.work + "/Pretend.dmg", kind: .dmg,
                                       workFolder: Self.work, stagingFolder: Self.staging)
        #expect(dmg.steps[1] == .mount(UpdateInstall.attach(Self.work + "/Pretend.dmg", at: Self.work + "/mount"),
                                       mountPoint: Self.work + "/mount"))
        #expect(dmg.steps[2] == .findPackage(folder: Self.work + "/mount", copyTo: package))
        #expect(dmg.cleanup.first == .detach(UpdateInstall.detach(Self.work + "/mount")))
        #expect(!dmg.steps.contains { if case .swap = $0 { true } else { false } })
    }

    @Test("the one installer package in what was unpacked is found, in a folder or two as NordVPN's is, never two of them, one in a bundle, Finder's __MACOSX copies, or one through a link")
    func findPackage() throws {
        let fixture = try Fixture()
        let one = try fixture.folder("one")
        let package = try fixture.file("one/NordVPN.pkg", bytes: 10)
        try fixture.file("one/ReadMe.txt", bytes: 10)
        #expect(UpdateInstall.findPackage(in: one) == package)

        let two = try fixture.folder("two")
        try fixture.file("two/A.pkg", bytes: 10)
        try fixture.file("two/B.mpkg", bytes: 10)
        #expect(UpdateInstall.findPackage(in: two) == nil, "which to open would be a guess")
        try fixture.file("two-apart/A.pkg", bytes: 10)
        try fixture.file("two-apart/More/B.pkg", bytes: 10)
        #expect(UpdateInstall.findPackage(in: fixture.path("two-apart")) == nil, "one at the top and one further in")

        // NordVPN's ZIP holds exports/NordVPN_Sideload.pkg, with Finder's copy of its resource fork beside it.
        let nord = try fixture.file("nord/exports/NordVPN_Sideload.pkg", bytes: 10)
        try fixture.file("nord/__MACOSX/exports/._NordVPN_Sideload.pkg", bytes: 10)
        try fixture.file("nord/exports/.hidden.pkg", bytes: 10)
        #expect(UpdateInstall.findPackage(in: fixture.path("nord")) == nord)
        let twoIn = try fixture.file("two-in/Release/Installer/A.pkg", bytes: 10)
        #expect(UpdateInstall.findPackage(in: fixture.path("two-in")) == twoIn)
        try fixture.file("too-deep/a/b/c/A.pkg", bytes: 10)
        #expect(UpdateInstall.findPackage(in: fixture.path("too-deep")) == nil)

        let bundled = try fixture.folder("bundled")
        try fixture.file("bundled/Pretend.app/Contents/Resources/Helper.pkg", bytes: 10)
        try fixture.file("bundled/Old.pkg/Contents/Archive.pax", bytes: 10)
        #expect(UpdateInstall.findPackage(in: bundled) == nil, "a bundle's insides, and an old folder-style package, aren't it")

        let linked = try fixture.folder("linked")
        try FileManager.default.createSymbolicLink(atPath: linked + "/A.pkg", withDestinationPath: package)
        #expect(UpdateInstall.findPackage(in: linked) == nil)
        #expect(UpdateInstall.findPackage(in: fixture.path("missing")) == nil)
    }

    @Test("pkgutil's answer passes only for a Developer ID Installer of the installed app's team")
    func packageSigner() {
        let signed = """
        Package "Pretend.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Signed with a trusted timestamp on: 2026-11-21 01:27:55 +0000
           Certificate Chain:
            1. Developer ID Installer: Example Ltd (ABCDE12345)
               Expires: 2031-01-01 00:00:00 +0000
            2. Developer ID Certification Authority
        """
        #expect(UpdateInstall.packageIsFromTeam(pkgutilOutput: signed, team: "ABCDE12345"))
        #expect(!UpdateInstall.packageIsFromTeam(pkgutilOutput: signed, team: "ZZZZZ99999"))
        #expect(!UpdateInstall.packageIsFromTeam(pkgutilOutput: signed, team: nil))
        let application = signed.replacingOccurrences(of: "Developer ID Installer", with: "Developer ID Application")
        #expect(!UpdateInstall.packageIsFromTeam(pkgutilOutput: application, team: "ABCDE12345"))
        let unsigned = "Package \"Pretend.pkg\":\n   Status: no signature\n"
        #expect(!UpdateInstall.packageIsFromTeam(pkgutilOutput: unsigned, team: "ABCDE12345"))
    }

    @Test("an app folder can only be checked by its code signature")
    func appFolder() throws {
        let candidate = Self.candidate(source: .cask(token: "pretend"), check: .codeSignatureOnly)
        let plan = try InstallPlan.make(for: candidate, archive: Self.work + "/unpacked/Pretend App.app", kind: .app,
                                        workFolder: Self.work, stagingFolder: Self.staging)
        #expect(plan.steps.first == .findApp(folder: Self.work + "/unpacked", bundleID: "com.example.PretendApp",
                                             name: "Pretend App.app"))
        #expect(throws: InstallPlan.Problem.folderNotCheckable) {
            try InstallPlan.make(for: Self.candidate(), archive: Self.work + "/Pretend App.app", kind: .app,
                                 workFolder: Self.work, stagingFolder: Self.staging)
        }
    }

    @Test("what TidyPaws can't check or download is refused, saying to update from inside the app")
    func refused() {
        #expect(InstallPlan.problem(for: Self.candidate(check: .unverifiable)) == .notCheckable)
        #expect(InstallPlan.problem(for: Self.candidate(url: "http://example.com/a.dmg")) == .nothingToDownload)
        #expect(InstallPlan.problem(for: Self.candidate(url: nil)) == .nothingToDownload)
        #expect(InstallPlan.problem(for: Self.candidate(url: "https://example.com/a.zip", package: true)) == nil)
        #expect(InstallPlan.problem(for: Self.candidate(url: "https://example.com/a.pkg", package: true)) == nil)
        #expect(throws: InstallPlan.Problem.notCheckable) {
            try InstallPlan.make(for: Self.candidate(check: .unverifiable), archive: Self.work + "/a.dmg", kind: .dmg,
                                 workFolder: Self.work, stagingFolder: Self.staging)
        }
        #expect(throws: InstallPlan.Problem.folderNotCheckable, "a package update that came as a folder") {
            try InstallPlan.make(for: Self.candidate(url: "https://example.com/a", package: true),
                                 archive: Self.work + "/a", kind: .app, workFolder: Self.work, stagingFolder: Self.staging)
        }
        #expect(throws: InstallPlan.Problem.notFullPath("work")) {
            try InstallPlan.make(for: Self.candidate(), archive: Self.work + "/a.dmg", kind: .dmg, workFolder: "work",
                                 stagingFolder: Self.staging)
        }
        #expect(InstallPlan.Problem.notCheckable.description.contains("from inside the app"))
    }

    @Test("the App Store's, an app that updates itself, and Homebrew's own installs need nothing downloaded")
    func withoutDownload() throws {
        let store = try InstallPlan.withoutDownload(for: Self.candidate(source: .appStore))
        #expect(store?.steps == [.open(ToolCommand(program: "/usr/bin/open", arguments: ["macappstore://showUpdatesPage"],
                                                   timeout: 30))])
        // With its number from Apple, the app's own page, where its Update button is.
        let page = try InstallPlan.withoutDownload(for: Self.candidate(source: .appStore, storeID: 497_799_835))
        #expect(page?.steps == [.open(ToolCommand(program: "/usr/bin/open",
                                                  arguments: ["macappstore://apps.apple.com/app/id497799835"], timeout: 30))])
        let itself = try InstallPlan.withoutDownload(for: Self.candidate(source: .updatesItself))
        #expect(itself?.steps == [.open(ToolCommand(program: "/usr/bin/open", arguments: [Self.app], timeout: 30))])
        let brew = try InstallPlan.withoutDownload(for: Self.candidate(source: .cask(token: "pretend-app"), homebrew: true),
                                                   brew: "/opt/homebrew/bin/brew")
        #expect(brew?.steps == [.run(ToolCommand(
            program: "/opt/homebrew/bin/brew", arguments: ["upgrade", "--cask", "pretend-app"],
            environment: ["HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1"],
            timeout: 1800))])
        #expect(throws: InstallPlan.Problem.noHomebrew) {
            try InstallPlan.withoutDownload(for: Self.candidate(source: .cask(token: "pretend-app"), homebrew: true))
        }
        #expect(try InstallPlan.withoutDownload(for: Self.candidate()) == nil)
        #expect(throws: InstallPlan.Problem.nothingToDownload, "these have no download plan") {
            try InstallPlan.make(for: Self.candidate(source: .updatesItself), archive: Self.work + "/a.dmg", kind: .dmg,
                                 workFolder: Self.work, stagingFolder: Self.staging)
        }
        #expect(try InstallPlan.withoutDownload(for: Self.candidate(source: .cask(token: "pretend-app"))) == nil)
    }

    @Test("the app is found by bundle ID at the top or one folder down, never through a link to /Applications")
    func findApp() throws {
        let fixture = try Fixture()
        let mount = try fixture.folder(fixture.root + "/mount")
        let elsewhere = try fixture.folder(fixture.root + "/Applications")
        try fixture.app(elsewhere + "/Pretend App.app", info: ["CFBundleIdentifier": "com.example.PretendApp"])
        try FileManager.default.createSymbolicLink(atPath: mount + "/Applications", withDestinationPath: elsewhere)
        #expect(UpdateInstall.findApp(in: mount, bundleID: "com.example.PretendApp") == nil)

        try fixture.app(mount + "/Pretend App 2.app", info: ["CFBundleIdentifier": "com.example.PretendApp"])
        try fixture.app(mount + "/Other.app", info: ["CFBundleIdentifier": "com.example.Other"])
        let nested = try fixture.app(mount + "/Pretend/Pretend App.app", info: ["CFBundleIdentifier": "com.example.PretendApp"])
        try fixture.app(mount + "/a/b/Deep.app", info: ["CFBundleIdentifier": "com.example.PretendApp"])
        #expect(UpdateInstall.findApp(in: mount, bundleID: "com.example.PretendApp", name: "Pretend App.app") == nested)
        #expect(UpdateInstall.findApp(in: mount, bundleID: "com.example.PretendApp") == mount + "/Pretend App 2.app")
        #expect(UpdateInstall.findApp(in: mount, bundleID: "com.example.Missing") == nil)
    }

    @Test("swapping two folders exchanges them in one step, and fails when one isn't there")
    func swap() throws {
        let fixture = try Fixture()
        let installed = try fixture.folder(fixture.root + "/Applications/Pretend App.app")
        let staged = try fixture.folder(fixture.root + "/staging/Pretend App.app")
        try Data("old".utf8).write(to: URL(fileURLWithPath: installed + "/version"))
        try Data("new".utf8).write(to: URL(fileURLWithPath: staged + "/version"))
        #expect(UpdateInstall.isSameVolume(installed, staged))

        try UpdateInstall.swap(staged, installed)
        #expect(FileManager.default.contents(atPath: installed + "/version") == Data("new".utf8))
        #expect(FileManager.default.contents(atPath: staged + "/version") == Data("old".utf8))

        #expect(throws: POSIXError.self) { try UpdateInstall.swap(fixture.root + "/missing", installed) }
        #expect(FileManager.default.contents(atPath: installed + "/version") == Data("new".utf8))
        #expect(!UpdateInstall.isSameVolume(installed, fixture.root + "/missing"))
    }

    @Test("a plan survives being sent between TidyPaws' programs")
    func codable() throws {
        let plan = try InstallPlan.make(for: Self.candidate(), archive: Self.work + "/a.dmg", kind: .dmg,
                                        workFolder: Self.work, stagingFolder: Self.staging)
        #expect(try JSONDecoder().decode(InstallPlan.self, from: JSONEncoder().encode(plan)) == plan)
    }
}
