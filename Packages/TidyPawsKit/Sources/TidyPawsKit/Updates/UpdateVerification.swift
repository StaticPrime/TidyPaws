import CryptoKit
import Foundation
import Security

/// Checks a downloaded update against what its feed or cask promised, before anything in it is opened. It reads only
/// the file it's given and asks no one.
public enum DownloadVerifier {
    /// Whether `file` passes `check`. `.codeSignatureOnly` has nothing to check here and passes, as the new app's code
    /// signature is checked once it's unpacked, always; `.unverifiable` never passes.
    public static func verify(file: String, against check: DownloadCheck) -> Bool {
        switch check {
        case let .edDSA(signature, publicKey): verifyEdDSA(file: file, signature: signature, publicKey: publicKey)
        case let .sha256(expected): verifySHA256(file: file, expected: expected)
        case .codeSignatureOnly: true
        case .unverifiable: false
        }
    }

    /// Whether `file` was signed, as a whole, by the private half of `publicKey`: Sparkle's EdDSA (Ed25519) check, with
    /// the key the installed app carries as `SUPublicEDKey`. Both are base64. The file is mapped rather than read, as
    /// Ed25519 needs all of it at once.
    public static func verifyEdDSA(file: String, signature: String, publicKey: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey, options: .ignoreUnknownCharacters), keyData.count == 32,
              let signatureData = Data(base64Encoded: signature, options: .ignoreUnknownCharacters),
              signatureData.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let contents = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped) else {
            return false
        }
        return key.isValidSignature(signatureData, for: contents)
    }

    /// Whether `file`'s SHA-256 is `expected`, in hex, whatever its case.
    public static func verifySHA256(file: String, expected: String) -> Bool {
        let expected = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard expected.count == 64, expected.allSatisfy(\.isHexDigit), let found = try? sha256(of: file) else {
            return false
        }
        return found == expected
    }

    /// `file`'s SHA-256 in lowercase hex, read a megabyte at a time so a large download needn't fit in memory.
    public static func sha256(of file: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Who an app bundle says it is, from its code signature.
public struct SigningIdentity: Codable, Sendable, Equatable {
    /// The developer's team, as Apple knows it; nil for Apple's own apps and for apps signed only to run on one Mac.
    public var teamID: String?
    public var bundleID: String?

    public init(teamID: String?, bundleID: String?) {
        self.teamID = teamID
        self.bundleID = bundleID
    }
}

/// Why a new copy of an app mustn't replace the installed one.
public enum SigningProblem: Error, Equatable, CustomStringConvertible {
    /// One of them couldn't be read as signed code.
    case unreadable(path: String)
    case differentBundleID(installed: String?, new: String?)
    case differentTeam(installed: String?, new: String?)
    /// The new copy's signature is broken, or isn't what the installed copy requires of its updates.
    case requirementNotMet(String)
    /// Apple's notary service hasn't checked the new copy.
    case notNotarized

    public var description: String {
        switch self {
        case let .unreadable(path):
            "\((path as NSString).lastPathComponent) isn’t signed, or its signature couldn’t be read."
        case .differentBundleID:
            "The update is a different app from the one installed."
        case .differentTeam:
            "The update was signed by a different developer from the one who signed the installed app."
        case .requirementNotMet:
            "The update’s signature is broken, or isn’t one the installed app accepts."
        case .notNotarized:
            "Apple hasn’t checked the update for malicious software."
        }
    }
}

/// Checks that a downloaded app may replace the installed one, as Sparkle's code-signing check does: the new copy must
/// be the same app (bundle ID) from the same developer (Team ID), and satisfy the installed copy's designated
/// requirement, with every part of it and every architecture checked strictly. It must be notarized too.
public enum CodeSignatureCheck {
    /// Strict checking of everything inside, for every architecture.
    public static let validityFlags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode
                                                 | kSecCSCheckAllArchitectures)

    /// What a new copy must also satisfy: notarized, or signed by Apple itself, which doesn't notarize its own apps.
    public static let notarizedRequirement = "anchor apple or notarized"

    /// Why `new` mustn't replace `installed`, judged on who they say they are; nil when they're the same app from the
    /// same developer. An app without a team (Apple's own) can only be replaced by another without one, and its
    /// designated requirement is what pins it.
    public static func compare(installed: SigningIdentity, new: SigningIdentity) -> SigningProblem? {
        guard let installedID = installed.bundleID, !installedID.isEmpty, installedID == new.bundleID else {
            return .differentBundleID(installed: installed.bundleID, new: new.bundleID)
        }
        guard installed.teamID == new.teamID else {
            return .differentTeam(installed: installed.teamID, new: new.teamID)
        }
        return nil
    }

    /// Why the app at `newApp` mustn't replace the one at `installedApp`; nil when it may. `requireNotarized` is off
    /// only for tests, which mustn't ask anything that could reach Apple's notary service.
    public static func check(newApp: String, against installedApp: String, requireNotarized: Bool = true)
        -> SigningProblem? {
        guard let installedCode = staticCode(installedApp) else { return .unreadable(path: installedApp) }
        guard let newCode = staticCode(newApp) else { return .unreadable(path: newApp) }
        guard let installed = identity(of: installedCode, path: installedApp) else {
            return .unreadable(path: installedApp)
        }
        guard let new = identity(of: newCode, path: newApp) else { return .unreadable(path: newApp) }
        if let problem = compare(installed: installed, new: new) { return problem }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(installedCode, [], &requirement) == errSecSuccess, let requirement else {
            return .unreadable(path: installedApp)
        }
        var error: Unmanaged<CFError>?
        guard SecStaticCodeCheckValidityWithErrors(newCode, validityFlags, requirement, &error) == errSecSuccess else {
            let message = error.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? ""
            return .requirementNotMet(message)
        }
        if requireNotarized {
            // The code itself was checked above; this only asks whether its signature meets one more requirement.
            var notarized: SecRequirement?
            guard SecRequirementCreateWithString(notarizedRequirement as CFString, [], &notarized) == errSecSuccess,
                  let notarized,
                  SecStaticCodeCheckValidity(newCode, SecCSFlags(rawValue: kSecCSBasicValidateOnly), notarized)
                  == errSecSuccess else { return .notNotarized }
        }
        return nil
    }

    /// Who the app at `path` says it is, from its signature; nil when it can't be read as code.
    public static func identity(of path: String) -> SigningIdentity? {
        staticCode(path).flatMap { identity(of: $0, path: path) }
    }

    static func staticCode(_ path: String) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess else {
            return nil
        }
        return code
    }

    static func identity(of code: SecStaticCode, path: String) -> SigningIdentity? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
            == errSecSuccess, let info = information as? [String: Any] else { return nil }
        let plist = info[kSecCodeInfoPList as String] as? [String: Any] ?? UpdatableApp.infoDictionary(path)
        return SigningIdentity(teamID: info[kSecCodeInfoTeamIdentifier as String] as? String,
                               bundleID: plist?["CFBundleIdentifier"] as? String)
    }
}
