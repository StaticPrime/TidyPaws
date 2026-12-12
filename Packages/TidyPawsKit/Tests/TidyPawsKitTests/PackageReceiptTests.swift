import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Installer receipts")
struct PackageReceiptTests {
    /// A receipts folder holding Paws' package, as macOS keeps it, one of Apple's, and one installed on another disk,
    /// as pkgutil prints it.
    private func receipts(in fixture: Fixture) throws -> String {
        let folder = fixture.root + "/receipts"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func receipt(_ id: String, location: String, volume: String? = nil) throws {
            let plist: [String: Any] = volume.map { ["pkgid": id, "install-location": location, "volume": $0, "pkg-version": "2.1"] }
                ?? ["PackageIdentifier": id, "InstallPrefixPath": location, "PackageVersion": "2.1",
                    "PackageFileName": "Paws.pkg", "InstallProcessName": "installer"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: URL(fileURLWithPath: folder + "/" + id + ".plist"))
            try Data(repeating: 1, count: 3_000).write(to: URL(fileURLWithPath: folder + "/" + id + ".bom"))
        }
        try receipt("com.example.paws.pkg", location: "Applications")
        try receipt("com.apple.pkg.Safari", location: "Applications")
        try receipt("com.example.elsewhere", location: "Applications", volume: "/Volumes/Spare")
        return folder
    }

    private static let listing = "._Paws.app\nPaws.app\nPaws.app/Contents\nPaws.app/Contents/Info.plist\n"

    @Test("Only plain package IDs that aren't Apple's may be forgotten")
    func ids() {
        #expect(PackageReceipts.isForgettable("us.zoom.pkg.videomeeting"))
        #expect(PackageReceipts.isForgettable("org.python.Python.PythonFramework-3.12"))
        #expect(!PackageReceipts.isForgettable("com.apple.pkg.Safari"))
        #expect(!PackageReceipts.isForgettable("COM.APPLE.pkg.Thing"))
        #expect(!PackageReceipts.isForgettable("../../etc/passwd"))
        #expect(!PackageReceipts.isForgettable("-rf"))
        #expect(!PackageReceipts.isForgettable("a b"))
        #expect(!PackageReceipts.isForgettable(""))
    }

    @Test("Receipts are read from their property lists, Apple's and other disks' left out, and matched to the apps they installed")
    func reading() throws {
        let fixture = try Fixture()
        let folder = try receipts(in: fixture)
        #expect(PackageReceipts.all(folder: folder) == [PackageReceipt(id: "com.example.paws.pkg", version: "2.1",
                                                                       location: "/Applications")])
        #expect(PackageReceipts.topLevel(Self.listing) == ["Paws.app"])
        let index = ReceiptIndex(folder: folder) { $0 == "com.example.paws.pkg" ? Self.listing : nil }
        #expect(index.receipts(for: "/Applications/Paws.app").map(\.id) == ["com.example.paws.pkg"])
        #expect(index.receipts(for: "/Applications/Other.app").isEmpty)
        #expect(index.receipts(for: "/Users/someone/Applications/Paws.app").isEmpty)
    }

    @Test("The admin tool forgets a receipt only once what its package installed is gone, and never Apple's")
    func forgetting() throws {
        let fixture = try Fixture()
        let folder = try receipts(in: fixture)
        let root = fixture.root + "/disk"
        try FileManager.default.createDirectory(atPath: root + "/Applications/Paws.app", withIntermediateDirectories: true)
        let commands = Commands()
        let runner = CommandRunner { command in
            commands.add(command)
            return command.arguments.first == "--files" ? CommandOutcome(status: 0, output: Self.listing)
                : CommandOutcome(status: 0)
        }
        func forget(_ id: String) -> AdminCommandOutcome {
            let order = AdminOrder(home: fixture.home, requests: [], commands: [.forgetPackage(id)])
            return AdminWork.answer(order, now: Date(), runner: runner, library: root + "/Library", receipts: folder,
                                    root: root).ran[0]
        }

        let still = forget("com.example.paws.pkg")
        #expect(!still.succeeded)
        #expect(still.message == "Paws.app is still on the Mac, so the receipt for what installed it stays.")
        #expect(!commands.all.contains { $0.arguments.first == "--forget" })

        try FileManager.default.removeItem(atPath: root + "/Applications/Paws.app")
        #expect(forget("com.example.paws.pkg").succeeded)
        #expect(commands.all.last?.program == "/usr/sbin/pkgutil")
        #expect(commands.all.last?.arguments == ["--forget", "com.example.paws.pkg"])

        for id in ["com.apple.pkg.Safari", "com.example.elsewhere", "com.example.missing", "../receipts/x"] {
            let refused = forget(id)
            #expect(!refused.succeeded)
            #expect(refused.message == "macOS has no receipt TidyPaws may forget by that name.")
        }
        #expect(commands.all.filter { $0.arguments.first == "--forget" }.count == 1)
    }

    @Test("The uninstaller offers an app's receipts unticked, and forgets those chosen after the app has gone, in the admin batch")
    func uninstalling() throws {
        let apps = try AppFixture()
        var finder = apps.finder()
        finder.receipts = { $0.hasSuffix("/Paws.app") ? [PackageReceipt(id: "com.example.paws.pkg", location: "/Applications")] : [] }
        let orders = Orders()
        let removal = AppRemoval(finder: finder, remover: apps.remover(),
                                 admin: { order in
                                     orders.add(order)
                                     var outcome = Remover.Outcome()
                                     outcome.removedFiles = order.requests.count
                                     return outcome
                                 },
                                 runner: CommandRunner { _ in CommandOutcome(status: 0) }, measuresClones: false)
        let files = finder.files(of: apps.paws, signing: apps.signing, claims: apps.claims)
        let receipt = try #require(files.first { $0.kind == .receipts })
        #expect(receipt.path == "/private/var/db/receipts/com.example.paws.pkg.plist")
        #expect(!receipt.sure)

        let found = removal.results(for: apps.paws, files: files)
        let group = try #require(found.groups.first { $0.id == "receipts" })
        #expect(group.needsAdmin && group.removal == .delete && group.title == "Installer Receipts")
        #expect(group.items.map(\.name) == ["com.example.paws.pkg"])
        #expect(group.items.allSatisfy { !$0.selected })

        // Reset keeps the app, so the receipt stays.
        let reset = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                       chosen: [receipt.path], keepApp: true, isRunning: { _ in false }, ledger: nil)
        #expect(reset.skipped.map(\.reason) == [AppRemoval.receiptStaysReason])
        #expect(orders.all.isEmpty)

        let chosen = [apps.paws.path, receipt.path]
        let report = try removal.remove(apps.paws, signing: apps.signing, cask: nil, claims: apps.claims, found: found,
                                        chosen: chosen, keepApp: false, isRunning: { _ in false }, ledger: nil)
        #expect(report.trashedItems == 1)
        #expect(report.skipped.isEmpty)
        #expect(orders.all.count == 1)
        #expect(orders.all.first?.commands == [.forgetPackage("com.example.paws.pkg")])
        #expect(orders.all.first?.requests.isEmpty == true)
    }
}
