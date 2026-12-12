import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Updates in Activity")
struct UpdateActivityTests {
    private func candidate(_ name: String, _ source: UpdateCandidate.Source) -> UpdateCandidate {
        UpdateCandidate(appPath: "/Applications/\(name).app", bundleID: "com.example.\(name)", installedVersion: "1",
                        availableVersion: "2", source: source)
    }

    @Test("Each app updated counts as done; one that failed, was handed on or was never reached says why")
    func report() {
        let sketchpad = candidate("Sketchpad", .sparkle(feed: URL(string: "https://example.com/appcast.xml")!))
        let tunebox = candidate("Tunebox", .cask(token: "tunebox"))
        let quill = candidate("Quill", .appStore)
        let waypoint = candidate("Waypoint", .updatesItself)
        let vault = candidate("Vault", .sparkle(feed: URL(string: "https://example.com/vault.xml")!))
        let late = candidate("Late", .cask(token: "late"))
        let report = UpdateActivity.report(chosen: [sketchpad, tunebox, quill, waypoint, vault, late], done: [
            UpdateOutcome(appPath: sketchpad.appPath, version: "2"),
            UpdateOutcome(appPath: tunebox.appPath, problem: "Downloading didn’t work: the server said 404"),
            UpdateOutcome(appPath: quill.appPath),
            UpdateOutcome(appPath: waypoint.appPath),
            UpdateOutcome(appPath: vault.appPath),
        ])
        #expect(report.tools == [.updater])
        #expect(report.freed == 0 && report.trashedItems == 0)
        #expect(report.skipped == [
            Skip(path: "Tunebox", reason: "Downloading didn’t work: the server said 404"),
            Skip(path: "Quill", reason: UpdateActivity.appStoreReason),
            Skip(path: "Waypoint", reason: UpdateActivity.itselfReason),
            Skip(path: "Vault", reason: UpdateActivity.installerReason),
            Skip(path: "Late", reason: UpdateActivity.stoppedReason),
        ])
    }
}
