import Foundation
import Testing
@testable import TidyPawsKit

/// Comparing versions as Sparkle does, so the Updater offers what an app's own updater would.
struct VersionOrderTests {
    static func older(_ a: String, _ b: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(VersionOrder.compare(a, b) == .orderedAscending, "\(a) < \(b)", sourceLocation: sourceLocation)
        #expect(VersionOrder.compare(b, a) == .orderedDescending, "\(b) > \(a)", sourceLocation: sourceLocation)
    }

    @Test("numbers are compared by value, part by part: catches 1.10 sorting before 1.9")
    func numbers() {
        Self.older("1.0", "1.1")
        Self.older("1.9", "1.10")
        Self.older("0.0.1", "0.1")
        Self.older("0.1", "0.1.2")
        Self.older("2.0.0.2429", "2.0.0.2430")
        Self.older("1.1.1.1818", "2.0.0.2430")
        Self.older("99999999999999999999", "100000000000000000000")
        #expect(VersionOrder.compare("1.01", "1.1") == .orderedSame)
    }

    @Test("letters come before the release they lead to: alpha, beta, release candidate, release")
    func prereleases() {
        Self.older("1.0a1", "1.0b1")
        Self.older("1.0b1", "1.0")
        Self.older("1.0b", "1.0b2")
        Self.older("1.0b9", "1.0b10")
        Self.older("1.0rc1", "1.0")
        Self.older("1.0pre1", "1.0")
        Self.older("0.9", "1.0a1")
        Self.older("1.0b5", "1.0.1b5")
        Self.older("1.0.1b5", "1.0.1b6")
    }

    @Test("builds in brackets and spaces are separators like full stops")
    func builds() {
        Self.older("1.0 (1234)", "1.0 (1235)")
        Self.older("1.0b1 (1234)", "1.0 (1234)")
        Self.older("1.0b5 (1234)", "1.0b5 (1235)")
        Self.older("3.3 (5847)", "3.3.1b1 (5902)")
    }

    @Test("trailing zeros don't count: catches an app offered the version it already has")
    func trailingZeros() {
        #expect(VersionOrder.compare("1.0", "1.0.0") == .orderedSame)
        #expect(VersionOrder.compare("14", "14.0.0") == .orderedSame)
        #expect(!VersionOrder.isNewer("2.4.0", than: "2.4"))
        Self.older("1.0", "1.0.1")
    }

    @Test("isNewer is strict")
    func newer() {
        #expect(VersionOrder.isNewer("2.0", than: "1.9"))
        #expect(!VersionOrder.isNewer("1.9", than: "1.9"))
        #expect(!VersionOrder.isNewer("1.8", than: "1.9"))
        #expect(VersionOrder.isNewer("1", than: ""))
    }
}
