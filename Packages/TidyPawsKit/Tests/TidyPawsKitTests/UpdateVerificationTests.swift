import CryptoKit
import Foundation
import Testing
@testable import TidyPawsKit

/// Checking a download against its feed's signature or its cask's checksum, and a new app against the installed one.
struct UpdateVerificationTests {
    @Test("a download signed with the app's EdDSA key passes; changed, or checked with another key, it fails")
    func edDSA() throws {
        let fixture = try Fixture()
        let archive = try fixture.file("Downloads/Pretend App.zip", bytes: 300_000)
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let contents = try Data(contentsOf: URL(fileURLWithPath: archive))
        let signature = try key.signature(for: contents).base64EncodedString()

        #expect(DownloadVerifier.verifyEdDSA(file: archive, signature: signature, publicKey: publicKey))
        #expect(DownloadVerifier.verify(file: archive, against: .edDSA(signature: signature, publicKey: publicKey)))

        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        #expect(!DownloadVerifier.verifyEdDSA(file: archive, signature: signature, publicKey: other))

        var changed = contents
        changed[1000] ^= 0xFF
        try changed.write(to: URL(fileURLWithPath: archive))
        #expect(!DownloadVerifier.verifyEdDSA(file: archive, signature: signature, publicKey: publicKey))
    }

    @Test("a signature or key that isn't one, or a file that isn't there, fails rather than throwing")
    func edDSAJunk() throws {
        let fixture = try Fixture()
        let archive = try fixture.file("Downloads/a.zip", bytes: 100)
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let signature = try key.signature(for: Data("other".utf8)).base64EncodedString()
        #expect(!DownloadVerifier.verifyEdDSA(file: archive, signature: "not base64!", publicKey: publicKey))
        #expect(!DownloadVerifier.verifyEdDSA(file: archive, signature: signature, publicKey: "AAAA"))
        #expect(!DownloadVerifier.verifyEdDSA(file: archive + ".gone", signature: signature, publicKey: publicKey))
        #expect(!DownloadVerifier.verifyEdDSA(file: archive, signature: "", publicKey: ""))
    }

    @Test("a file's SHA-256 is read a piece at a time and matches CryptoKit's for the whole, in any case")
    func sha256() throws {
        let fixture = try Fixture()
        let abc = fixture.path("abc.txt")
        try Data("abc".utf8).write(to: URL(fileURLWithPath: abc))
        #expect(try DownloadVerifier.sha256(of: abc) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        let large = try fixture.file("Downloads/large.dmg", bytes: 3 * (1 << 20) + 17)
        let whole = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: large)))
            .map { String(format: "%02x", $0) }.joined()
        #expect(try DownloadVerifier.sha256(of: large) == whole)
        #expect(DownloadVerifier.verifySHA256(file: large, expected: whole.uppercased()))
        #expect(DownloadVerifier.verify(file: large, against: .sha256(whole)))
        // The fixture's bytes are random, so its digest may already end in 0.
        #expect(!DownloadVerifier.verifySHA256(file: large, expected: String(whole.dropLast()) + (whole.hasSuffix("0") ? "1" : "0")))
        #expect(!DownloadVerifier.verifySHA256(file: large, expected: "no_check"))
        #expect(!DownloadVerifier.verifySHA256(file: large + ".gone", expected: whole))
    }

    @Test("a download with nothing to check passes only when its code signature is still to be checked")
    func nothingToCheck() throws {
        let fixture = try Fixture()
        let archive = try fixture.file("Downloads/a.dmg", bytes: 10)
        #expect(DownloadVerifier.verify(file: archive, against: .codeSignatureOnly))
        #expect(!DownloadVerifier.verify(file: archive, against: .unverifiable))
    }

    @Test("a new copy must be the same app, from the same team")
    func identities() {
        let installed = SigningIdentity(teamID: "ABCDE12345", bundleID: "com.example.App")
        #expect(CodeSignatureCheck.compare(installed: installed, new: installed) == nil)
        #expect(CodeSignatureCheck.compare(installed: installed,
                                           new: SigningIdentity(teamID: "ZZZZZ99999", bundleID: "com.example.App"))
            == .differentTeam(installed: "ABCDE12345", new: "ZZZZZ99999"))
        #expect(CodeSignatureCheck.compare(installed: installed,
                                           new: SigningIdentity(teamID: nil, bundleID: "com.example.App"))
            == .differentTeam(installed: "ABCDE12345", new: nil))
        #expect(CodeSignatureCheck.compare(installed: installed,
                                           new: SigningIdentity(teamID: "ABCDE12345", bundleID: "com.example.Other"))
            == .differentBundleID(installed: "com.example.App", new: "com.example.Other"))
        // Apple's own apps have no team: only another without one will do, and the designated requirement pins it.
        let apple = SigningIdentity(teamID: nil, bundleID: "com.apple.calculator")
        #expect(CodeSignatureCheck.compare(installed: apple, new: apple) == nil)
        #expect(CodeSignatureCheck.compare(installed: SigningIdentity(teamID: nil, bundleID: nil),
                                           new: SigningIdentity(teamID: nil, bundleID: nil)) != nil)
    }

    @Test("the strict flags and the notarized requirement are what Sparkle's check uses")
    func flags() {
        let flags = CodeSignatureCheck.validityFlags.rawValue
        #expect(flags & kSecCSStrictValidate != 0)
        #expect(flags & kSecCSCheckNestedCode != 0)
        #expect(flags & kSecCSCheckAllArchitectures != 0)
        var requirement: SecRequirement?
        #expect(SecRequirementCreateWithString(CodeSignatureCheck.notarizedRequirement as CFString, [], &requirement)
            == errSecSuccess)
    }

    static let calculator = "/System/Applications/Calculator.app"
    static let chess = "/System/Applications/Chess.app"
    static let haveApps = FileManager.default.fileExists(atPath: calculator) && FileManager.default.fileExists(atPath: chess)

    @Test("a signed app satisfies its own requirement; another app, or something unsigned, doesn't",
          .enabled(if: haveApps, "Calculator and Chess aren't on this Mac"))
    func realApps() throws {
        #expect(CodeSignatureCheck.identity(of: Self.calculator) == SigningIdentity(teamID: nil, bundleID: "com.apple.calculator"))
        // Not notarized checks: they could ask Apple's notary service, and tests mustn't go online.
        #expect(CodeSignatureCheck.check(newApp: Self.calculator, against: Self.calculator, requireNotarized: false) == nil)
        #expect(CodeSignatureCheck.check(newApp: Self.chess, against: Self.calculator, requireNotarized: false)
            == .differentBundleID(installed: "com.apple.calculator", new: "com.apple.Chess"))

        let fixture = try Fixture()
        let fake = try fixture.app("Applications/Calculator.app", info: ["CFBundleIdentifier": "com.apple.calculator",
                                                                       "CFBundleExecutable": "Calculator"])
        try fixture.file(fake + "/Contents/MacOS/Calculator", bytes: 64)
        let problem = CodeSignatureCheck.check(newApp: fake, against: Self.calculator, requireNotarized: false)
        #expect(problem != nil, "an unsigned copy calling itself Calculator mustn't pass")
        #expect(CodeSignatureCheck.check(newApp: Self.calculator, against: fixture.root + "/missing.app",
                                         requireNotarized: false) == .unreadable(path: fixture.root + "/missing.app"))
    }

    @Test("problems are told in plain words")
    func words() {
        #expect(SigningProblem.differentTeam(installed: "A", new: "B").description.contains("different developer"))
        #expect(SigningProblem.unreadable(path: "/Applications/X.app").description.hasPrefix("X.app isn’t signed"))
    }
}
