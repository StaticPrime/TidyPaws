import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Cloud Folders")
struct CloudFoldersTests {
    /// Remembers what it was asked to send back to the cloud, and does nothing.
    final class Evictions: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []

        func record(_ url: URL) {
            lock.lock()
            paths.append(url.path)
            lock.unlock()
        }

        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return paths
        }
    }

    /// A pretend home with iCloud Drive and four other services, and cloud folders that never touch the real cloud.
    func cloudHome(_ fixture: Fixture, evictions: Evictions = Evictions()) throws -> CloudFolders {
        try fixture.folder("Library/Mobile Documents/com~apple~CloudDocs")
        for folder in ["GoogleDrive-me@example.com", "Dropbox", "OneDrive-Personal", "Box-Box", ".hidden"] {
            try fixture.folder("Library/CloudStorage/\(folder)")
        }
        try fixture.file("Library/CloudStorage/stray.txt")
        return CloudFolders(home: fixture.home, isPinned: { $0.contains("pinned") }, evictor: { evictions.record($0) })
    }

    @Test("A CloudStorage folder's name gives the service and the account")
    func names() {
        #expect(CloudProvider.displayName(folder: "GoogleDrive-me@example.com") == "Google Drive (me@example.com)")
        #expect(CloudProvider.displayName(folder: "Dropbox") == "Dropbox")
        #expect(CloudProvider.displayName(folder: "Dropbox-Personal") == "Dropbox (Personal)")
        #expect(CloudProvider.displayName(folder: "OneDrive-Personal") == "OneDrive (Personal)")
        #expect(CloudProvider.displayName(folder: "OneDrive-Contoso Ltd") == "OneDrive (Contoso Ltd)")
        #expect(CloudProvider.displayName(folder: "OneDrive-SharedLibraries-Contoso") == "OneDrive Shared Libraries (Contoso)")
        // What macOS keeps when an account is signed out or reset is no longer synced.
        let kept = CloudProvider.kept(folder: "iCloudDrive-iCloudDrive (11-19-26 12:34 PM)")
        #expect(kept.folder == "iCloudDrive-iCloudDrive")
        #expect(kept.since == "11-19-26 12:34 PM")
        #expect(CloudProvider.kept(folder: "OneDrive-Contoso (Ltd)").since == nil)
        #expect(CloudProvider.kept(folder: "Dropbox").since == nil)
        let provider = CloudProvider(path: "/x", service: .iCloudDrive, name: "iCloud Drive", removesDownloads: true,
                                     keptSince: kept.since)
        #expect(!provider.removesDownloads)
        #expect(!provider.syncs)
        #expect(CloudProvider.displayName(folder: "Box-Box") == "Box")
        #expect(CloudProvider.displayName(folder: "ProtonDrive-me@proton.me-folder") == "Proton Drive (me@proton.me)")
        #expect(CloudProvider.displayName(folder: "SomeCloud-team") == "Some Cloud (team)")
        #expect(CloudProvider.displayName(folder: "-odd") == "-odd")
        #expect(CloudProvider.naming(folder: "GoogleDrive-me@example.com").service == .googleDrive)
        #expect(CloudProvider.naming(folder: "GoogleDrive-me@example.com").account == "me@example.com")
        #expect(CloudProvider.naming(folder: "OneDrive-Personal").service == .oneDrive)
        #expect(CloudProvider.naming(folder: "Box-Box").service == .box)
        #expect(CloudProvider.naming(folder: "Box-Box").account == nil)
        #expect(CloudProvider.naming(folder: "pCloudDrive").name == "pCloud Drive")
    }

    @Test("iCloud Drive comes first, then each CloudStorage folder by name")
    func providers() throws {
        let fixture = try Fixture()
        let providers = try cloudHome(fixture).providers()
        #expect(providers.map(\.displayName) == ["iCloud Drive", "Box", "Dropbox", "Google Drive (me@example.com)",
                                                 "OneDrive (Personal)"])
        #expect(providers.map(\.service) == [.iCloudDrive, .box, .dropbox, .googleDrive, .oneDrive])
        #expect(providers[0].path == fixture.path("Library/Mobile Documents"))
        #expect(providers[3].path == fixture.path("Library/CloudStorage/GoogleDrive-me@example.com"))
        #expect(providers.map(\.removesDownloads) == [true, false, false, false, false])
        #expect(CloudFolders(home: fixture.root).providers().isEmpty)
    }

    @Test("How much is on this Mac, and the large files kept here")
    func measuring() throws {
        let fixture = try Fixture()
        let folders = try cloudHome(fixture)
        let drive = "Library/Mobile Documents/com~apple~CloudDocs"
        try fixture.file("\(drive)/Films/holiday.mov", bytes: 3 * 1024 * 1024)
        try fixture.file("\(drive)/pinned talk.mov", bytes: 2 * 1024 * 1024)
        try fixture.file("\(drive)/Slides.key/Index.zip", bytes: 2 * 1024 * 1024)
        try fixture.file("\(drive)/notes.txt", bytes: 4096)
        let iCloud = try #require(folders.providers().first)

        let report = folders.measure(iCloud, largeFilesFrom: 1024 * 1024)
        #expect(report.provider == iCloud)
        #expect(report.onThisMac >= 7 * 1024 * 1024)
        #expect(report.inCloud == 0)
        #expect(report.items == 4)
        #expect(report.largeFiles.map(\.name) == ["holiday.mov", "Slides.key", "pinned talk.mov"]
            || report.largeFiles.map(\.name) == ["holiday.mov", "pinned talk.mov", "Slides.key"])
        let holiday = try #require(report.largeFiles.first)
        #expect(holiday.path == fixture.path("\(drive)/Films/holiday.mov"))
        #expect(holiday.bytes >= 3 * 1024 * 1024)
        #expect(holiday.modified != nil)
        #expect(!holiday.isPinned)
        #expect(report.largeFiles.first { $0.name == "pinned talk.mov" }?.isPinned == true)
        #expect(report.largeFiles.first { $0.name == "Slides.key" }?.isPackage == true)
        #expect(folders.measure(iCloud, largeFilesFrom: 1024 * 1024, limit: 1).largeFiles.map(\.name) == ["holiday.mov"])

        let all = folders.measureAll(largeFilesFrom: 1024 * 1024)
        #expect(all.count == 5)
        #expect(all.dropFirst().allSatisfy { $0.onThisMac == 0 && $0.largeFiles.isEmpty })
    }

    @Test("What's only in the cloud counts apart, by its own length, and is never a large local file")
    func inCloud() throws {
        let disk = FakeDisk()
        let root = "/home/Library/Mobile Documents"
        disk.folder(root, [FakeDisk.folder("com~apple~CloudDocs")])
        disk.folder(root + "/com~apple~CloudDocs", [FakeDisk.file("here.mov", 500), FakeDisk.inCloud("away.mov", 9000),
                                                    FakeDisk.folder("Never Opened", flags: Walker.datalessFlag)])
        let folders = CloudFolders(home: "/home", walker: disk.walker(), isPinned: { _ in false }, evictor: { _ in })
        let provider = CloudProvider(path: root, service: .iCloudDrive, name: "iCloud Drive", removesDownloads: true)
        let report = folders.measure(provider, largeFilesFrom: 100)
        #expect(report.onThisMac == 500)
        #expect(report.inCloud == 9000)
        #expect(report.items == 2)
        #expect(report.largeFiles.map(\.path) == [root + "/com~apple~CloudDocs/here.mov"])
        #expect(!disk.read.contains(root + "/com~apple~CloudDocs/Never Opened"))
    }

    @Test("Remove Download goes only through the seam, and only for what may go")
    func evicting() throws {
        let fixture = try Fixture()
        let evictions = Evictions()
        let folders = try cloudHome(fixture, evictions: evictions)
        let drive = "Library/Mobile Documents/com~apple~CloudDocs"
        let movie = try fixture.file("\(drive)/holiday.mov", bytes: 256 * 1024)
        try fixture.file("\(drive)/Album/one.jpg", bytes: 64 * 1024)
        try fixture.file("\(drive)/Album/two.jpg", bytes: 64 * 1024)
        try fixture.file("\(drive)/Kept/pinned.jpg", bytes: 64 * 1024)
        try fixture.file("Library/CloudStorage/Dropbox/big.zip", bytes: 64 * 1024)
        try fixture.file("Documents/report.pdf")
        symlink(movie, fixture.path("\(drive)/shortcut"))

        let freed = try folders.evict(movie)
        #expect(freed >= 256 * 1024)
        let album = try folders.evict(fixture.path("\(drive)/Album") + "/")
        #expect(album >= 128 * 1024)
        #expect(evictions.all == [movie, fixture.path("\(drive)/Album")])

        func refusal(_ path: String) -> CloudEvictionError? {
            do {
                try folders.evict(path)
                return nil
            } catch {
                return error as? CloudEvictionError
            }
        }
        #expect(refusal(fixture.path("\(drive)/Kept")) == .keptDownloaded)
        #expect(refusal(fixture.path("\(drive)/Kept/pinned.jpg")) == .keptDownloaded)
        #expect(refusal(fixture.path("Documents/report.pdf")) == .notInCloudFolder)
        #expect(refusal(fixture.path("Library/Mobile Documents")) == .wholeCloudFolder)
        #expect(refusal(fixture.path("Library/CloudStorage/Dropbox/big.zip")) == .notSupported(service: "Dropbox"))
        #expect(refusal(fixture.path("\(drive)/gone.mov")) == .notFound)
        #expect(refusal(fixture.path("\(drive)/shortcut")) == .isLink)
        #expect(refusal(fixture.path("\(drive)/../../../Documents/report.pdf")) == .notInCloudFolder)
        #expect(refusal("relative/path") == .notInCloudFolder)
        // Nothing refused reached the seam.
        #expect(evictions.all.count == 2)
    }

    @Test("What's said about a refusal names the service, never the account, with curly apostrophes")
    func refusalWords() throws {
        let fixture = try Fixture()
        let folders = try cloudHome(fixture)
        try fixture.file("Library/CloudStorage/GoogleDrive-me@example.com/big.zip")
        do {
            try folders.evict(fixture.path("Library/CloudStorage/GoogleDrive-me@example.com/big.zip"))
            Issue.record("Google Drive's download was removed")
        } catch {
            let words = error.localizedDescription
            #expect(words.contains("Google Drive"))
            #expect(!words.contains("me@example.com"))
            #expect(words.contains("’"))
            #expect(!words.contains("'"))
        }
        let all: [CloudEvictionError] = [.notInCloudFolder, .wholeCloudFolder, .notFound, .isLink, .alreadyInCloud,
                                         .keptDownloaded, .notSupported(service: "Box")]
        for error in all {
            #expect(!(error.errorDescription ?? "").isEmpty)
            #expect(!(error.errorDescription ?? "").contains("'"))
        }
    }

    @Test("Keep Downloaded is read from the File Provider's mark, by name only")
    func keepDownloaded() throws {
        let fixture = try Fixture()
        let plain = try fixture.file("plain.jpg")
        let kept = try fixture.file("kept.jpg")
        let mark = CloudFolders.pinnedAttributes[0]
        var value: UInt8 = 1
        let set = mark.withCString { name in setxattr(kept, name, &value, 1, 0, XATTR_NOFOLLOW) }
        try #require(set == 0)
        #expect(CloudFolders.keepsDownloaded(kept))
        #expect(!CloudFolders.keepsDownloaded(plain))
        #expect(!CloudFolders.keepsDownloaded(fixture.path("missing.jpg")))
    }

    @Test("A file's place reads as Finder shows it, without iCloud's own folder names")
    func place() {
        let iCloud = CloudProvider(path: "/Users/a/Library/Mobile Documents", service: .iCloudDrive, name: "iCloud Drive",
                                   removesDownloads: true)
        let root = "/Users/a/Library/Mobile Documents/"
        #expect(iCloud.place(of: root + "com~apple~CloudDocs/Video Projects/Trip.mov") == "iCloud Drive › Video Projects")
        #expect(iCloud.place(of: root + "com~apple~CloudDocs/Trip.mov") == "iCloud Drive")
        #expect(iCloud.place(of: root + "iCloud~com~apple~Pages/Documents/Plan.pages") == "iCloud Drive › Pages")
        #expect(iCloud.place(of: root + "ABCDE12345~com~maker~sketcher/Documents/Art/Big.sketch")
                == "iCloud Drive › Sketcher › Art")
        let dropbox = CloudProvider(path: "/Users/a/Library/CloudStorage/Dropbox", service: .dropbox, name: "Dropbox",
                                    removesDownloads: false)
        #expect(dropbox.place(of: "/Users/a/Library/CloudStorage/Dropbox/Work/Documents/Plan.key")
                == "Dropbox › Work › Documents")
        #expect(dropbox.place(of: "/Users/a/Elsewhere/Plan.key") == "/Users/a/Elsewhere")
    }
}
