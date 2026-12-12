import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Downloads")
struct DownloadsTests {
    static let day: TimeInterval = 24 * 60 * 60

    func scanner(_ fixture: Fixture, lastOpened: @escaping @Sendable (String) -> Date? = { _ in nil }) -> DownloadsScanner {
        DownloadsScanner(neverTouch: fixture.neverTouch, installedApps: ["Firefox", "Arc", "Google Chrome", "zoom.us", "X"],
                         dates: FileDates(lastOpened: lastOpened, added: { _ in nil }), largeSize: Clutter.megabyte)
    }

    func group(_ scan: DownloadsScan, _ name: String) -> DownloadItem.Group? {
        scan.items.first { $0.name == name }?.group
    }

    @Test("Each download is sorted into the first group that fits it, and only leftovers are suggested")
    func groups() throws {
        let fixture = try Fixture()
        let downloads = "Downloads/"
        try fixture.file(downloads + "Movie.mp4.crdownload", age: 2 * Self.day)
        try fixture.file(downloads + "Fresh.zip.crdownload")
        try fixture.file(downloads + "Safari.zip.download/Safari.zip", age: 3 * Self.day)
        try fixture.age(fixture.path(downloads + "Safari.zip.download"), 3 * Self.day)
        let report = try fixture.file(downloads + "Report.pdf", bytes: 200_000)
        try writeCopy(of: report, to: fixture.path(downloads + "Report (1).pdf"))
        try writeCopy(of: report, to: fixture.path(downloads + "Report-2.pdf"))
        let notes = try fixture.file(downloads + "Notes.pdf", bytes: 200_000)
        try writeCopy(of: notes, to: fixture.path(downloads + "Notes (1).pdf"), flippingByteAt: 100_000)
        try fixture.file(downloads + "Firefox 120.0.dmg")
        try fixture.file(downloads + "googlechrome.dmg")
        try fixture.file(downloads + "zoomusInstallerFull.pkg")
        try fixture.file(downloads + "Archive.zip")
        try fixture.file(downloads + "Tool.zip")
        try fixture.file(downloads + "Tool/README.md")
        try fixture.file(downloads + "Big.mov", bytes: 1_500_000)
        try fixture.file(downloads + "Recent big.mov", bytes: 1_500_000)
        try fixture.file(downloads + ".DS_Store")
        let big = fixture.path(downloads + "Big.mov")
        let scan = scanner(fixture, lastOpened: { $0 == big ? Date().addingTimeInterval(-100 * Self.day) : nil }).scan()

        #expect(scan.folder == fixture.path("Downloads"))
        #expect(group(scan, "Movie.mp4.crdownload") == .partialDownloads)
        #expect(group(scan, "Safari.zip.download") == .partialDownloads)
        #expect(group(scan, "Fresh.zip.crdownload") == nil)
        #expect(group(scan, "Report (1).pdf") == .duplicateDownloads)
        #expect(group(scan, "Report-2.pdf") == .duplicateDownloads)
        #expect(scan.items.first { $0.name == "Report (1).pdf" }?.relatedTo == report)
        #expect(group(scan, "Report.pdf") == .source(""))
        #expect(group(scan, "Notes (1).pdf") == .source(""))
        #expect(group(scan, "Firefox 120.0.dmg") == .installers)
        #expect(scan.items.first { $0.name == "Firefox 120.0.dmg" }?.relatedTo == "Firefox")
        #expect(scan.items.first { $0.name == "googlechrome.dmg" }?.relatedTo == "Google Chrome")
        #expect(scan.items.first { $0.name == "zoomusInstallerFull.pkg" }?.relatedTo == "zoom.us")
        #expect(group(scan, "Archive.zip") == .source(""))
        #expect(group(scan, "Tool.zip") == .unpackedArchives)
        #expect(scan.items.first { $0.name == "Tool.zip" }?.relatedTo == fixture.path(downloads + "Tool"))
        #expect(group(scan, "Tool") == .source(""))
        #expect(scan.items.first { $0.name == "Tool" }?.isFolder == true)
        #expect(group(scan, "Big.mov") == .oldAndLarge)
        #expect(group(scan, "Recent big.mov") == .source(""))
        #expect(group(scan, ".DS_Store") == nil)

        let suggested = Set(scan.items.filter(\.suggested).map(\.name))
        #expect(suggested == ["Movie.mp4.crdownload", "Safari.zip.download", "Report (1).pdf", "Report-2.pdf"])
        #expect(scan.items.first?.group == .partialDownloads)
        #expect(scan.suggestedBytes > 0)
        // What the Helper sends the window comes through unchanged.
        let sent = try JSONDecoder().decode(DownloadsScan.self, from: JSONEncoder().encode(scan))
        #expect(sent == scan)
    }

    @Test("Where a download came from: the app that saved it, or else the website")
    func origins() throws {
        let fixture = try Fixture()
        let photo = try fixture.file("Downloads/Photo.jpg")
        let paper = try fixture.file("Downloads/Paper.pdf")
        try fixture.file("Downloads/Plain.txt")
        #expect(ExtendedAttributes.set("com.apple.quarantine", Data("0083;5f3a1b2c;Safari;F1E2D3C4-0000-0000-0000-000000000000".utf8),
                                       on: photo))
        let whereFrom = try PropertyListSerialization.data(fromPropertyList: ["https://example.org/paper.pdf",
                                                                              "https://example.org/papers"],
                                                           format: .binary, options: 0)
        #expect(ExtendedAttributes.set("com.apple.metadata:kMDItemWhereFroms", whereFrom, on: paper))
        let scan = scanner(fixture).scan()
        #expect(group(scan, "Photo.jpg") == .source("Safari"))
        #expect(group(scan, "Paper.pdf") == .source("example.org"))
        #expect(group(scan, "Plain.txt") == .source(""))
        #expect(scan.items.first { $0.name == "Photo.jpg" }?.origin.app == "Safari")
        #expect(scan.items.first { $0.name == "Paper.pdf" }?.origin.whereFrom.count == 2)
        #expect(DownloadOrigin.quarantineAgent(Data("0081;5f3a1b2c;;".utf8)) == nil)
        #expect(DownloadOrigin.whereFroms(Data("not a list".utf8)).isEmpty)
    }

    @Test("Names of second downloads, archives and installers")
    func names() {
        #expect(DownloadsScanner.original(of: "file (1).pdf") == "file.pdf")
        #expect(DownloadsScanner.original(of: "file(2).pdf") == "file.pdf")
        #expect(DownloadsScanner.original(of: "file-3.pdf") == "file.pdf")
        #expect(DownloadsScanner.original(of: "file 2.pdf") == "file.pdf")
        #expect(DownloadsScanner.original(of: "file (1)") == "file")
        #expect(DownloadsScanner.original(of: "file.pdf") == nil)
        #expect(DownloadsScanner.original(of: "file (draft).pdf") == nil)
        #expect(DownloadsScanner.original(of: "report 2024.pdf") == nil)
        #expect(DownloadsScanner.original(of: "(1).pdf") == nil)

        #expect(DownloadsScanner.archiveBase("Tool.zip") == "Tool")
        #expect(DownloadsScanner.archiveBase("Tool.tar.gz") == "Tool")
        #expect(DownloadsScanner.archiveBase("Tool.dmg") == nil)
        #expect(DownloadsScanner.archiveBase(".zip") == nil)

        let apps = ["Arc", "Firefox", "Google Chrome", "Visual Studio Code", "X", "Notes"]
            .compactMap(DownloadsScanner.InstalledApp.init)
        #expect(apps.count == 5)
        #expect(DownloadsScanner.installedApp(for: "Arc-1.2.dmg", among: apps) == "Arc")
        #expect(DownloadsScanner.installedApp(for: "Arc Browser.dmg", among: apps) == "Arc")
        #expect(DownloadsScanner.installedApp(for: "ArcInstaller.dmg", among: apps) == "Arc")
        #expect(DownloadsScanner.installedApp(for: "Archive.zip", among: apps) == nil)
        #expect(DownloadsScanner.installedApp(for: "Firefox.dmg", among: apps) == "Firefox")
        #expect(DownloadsScanner.installedApp(for: "Firefox%20Setup.dmg", among: apps) == "Firefox")
        #expect(DownloadsScanner.installedApp(for: "VisualStudioCode-darwin-universal.zip", among: apps) == "Visual Studio Code")
        #expect(DownloadsScanner.installedApp(for: "Notesworthy.zip", among: apps) == nil)
        #expect(DownloadsScanner.installedApp(for: "Xcode.xip", among: apps) == nil)
    }

    @Test("Shown in groups with only leftovers ticked, and each goes to the Trash whole")
    func review() throws {
        let fixture = try Fixture()
        try fixture.file("Downloads/Movie.mp4.crdownload", age: 2 * Self.day)
        try fixture.file("Downloads/Firefox 120.0.dmg")
        try fixture.file("Downloads/Plain.txt")
        let scan = scanner(fixture).scan()
        let groups = scan.resultGroups()
        #expect(groups.map(\.id) == ["downloads-partial", "downloads-installers", "downloads-from-elsewhere"])
        #expect(groups.allSatisfy { $0.removal == .trash && !$0.needsAdmin })
        #expect(groups.flatMap(\.items).filter(\.selected).map(\.name) == ["Movie.mp4.crdownload"])
        #expect(groups.first?.items.first?.id == "downloads-partial:\(fixture.path("Downloads/Movie.mp4.crdownload"))")

        let partial = try #require(scan.items.first)
        let outcome = fixture.remover().remove(partial.trashRequest)
        #expect(outcome.skipped.isEmpty)
        #expect(outcome.trashed.count == 1)
        #expect(!fixture.exists("Downloads/Movie.mp4.crdownload"))
    }
}
