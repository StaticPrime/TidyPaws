import CoreServices
import Foundation
import Security

/// What an app's bundle says about itself: who it is, what's inside it, who signed it and what it runs on. Only read,
/// never run or opened.
public struct AppBundle: Sendable, Equatable {
    public var path: String
    public var bundleID: String
    /// What it calls itself: the name in its Info.plist, or else its file name. Its files can be named after it.
    public var name: String
    /// Its file name without `.app`, which can differ from its name ("Visual Studio Code" and "Code").
    public var fileName: String
    /// What Finder calls it, and so what TidyPaws shows: usually its file name.
    public var title: String
    public var version: String?
    /// The program inside it that runs, by name.
    public var executable: String?
    /// The bundle IDs of what it carries inside: helpers, extensions, XPC services, login items. Their files are the
    /// app's too.
    public var embeddedIDs: [String]

    public init(path: String, bundleID: String, name: String, fileName: String, title: String? = nil,
                version: String? = nil, executable: String? = nil, embeddedIDs: [String] = []) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.fileName = fileName
        self.title = title ?? fileName
        self.version = version
        self.executable = executable
        self.embeddedIDs = embeddedIDs
    }

    /// Every bundle ID that's the app's own.
    public var allIDs: [String] { [bundleID] + embeddedIDs.filter { $0 != bundleID } }

    /// The app at `path`, if it's an app bundle with a bundle ID.
    public static func read(_ path: String) -> AppBundle? {
        guard let info = infoDictionary(path), let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            return nil
        }
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let named = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
        let name = named.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? fileName
        var title = FileManager.default.displayName(atPath: path)
        if title.hasSuffix(".app") { title = String(title.dropLast(4)) }
        return AppBundle(path: path, bundleID: id, name: name, fileName: fileName, title: title.isEmpty ? nil : title,
                         version: (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String),
                         executable: info["CFBundleExecutable"] as? String, embeddedIDs: embedded(in: path))
    }

    static func infoDictionary(_ bundle: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: bundle + "/Contents/Info.plist") else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// Where apps keep the bundles they carry.
    static let embeddedFolders = ["Contents/Library/LoginItems", "Contents/PlugIns", "Contents/XPCServices",
                                  "Contents/Frameworks", "Contents/Library/SystemExtensions", "Contents/Helpers",
                                  "Contents/Library/Helpers", "Contents/Applications"]

    static func embedded(in bundle: String) -> [String] {
        var ids: [String] = []
        for folder in embeddedFolders {
            let base = bundle + "/" + folder
            for name in (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? [] {
                // Frameworks are libraries, not things with files of their own.
                guard !name.hasSuffix(".framework"), !name.hasSuffix(".dylib"), name.contains(".") else { continue }
                if let id = infoDictionary(base + "/" + name)?["CFBundleIdentifier"] as? String, !id.isEmpty,
                   !ids.contains(id) {
                    ids.append(id)
                }
            }
        }
        return ids
    }

    // MARK: Who signed it

    /// What the app's code signature says, without checking it: that's for whoever runs the app.
    public struct Signing: Sendable, Equatable {
        /// The developer's team, as Apple knows it.
        public var team: String?
        /// Who signed it, from the certificate: "Google LLC", or "Apple" for Apple's own apps.
        public var vendor: String?
        /// The app groups it shares files through, from its entitlements.
        public var appGroups: [String]

        public init(team: String? = nil, vendor: String? = nil, appGroups: [String] = []) {
            self.team = team
            self.vendor = vendor
            self.appGroups = appGroups
        }
    }

    public var signing: Signing { Self.signing(of: path) }

    public static func signing(of path: String) -> Signing {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return Signing() }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
            == errSecSuccess, let info = information as? [String: Any] else { return Signing() }
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        let summary = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        return Signing(team: info[kSecCodeInfoTeamIdentifier as String] as? String, vendor: summary.flatMap(vendor),
                       appGroups: groups)
    }

    /// The organisation in a signing certificate's name: "Developer ID Application: Google LLC (EQHXZ8M8AV)" is
    /// Google LLC. The App Store signs every app it sells itself, so that names no one.
    static func vendor(fromCertificate summary: String) -> String? {
        // What Apple signs its own software with.
        if summary == "Software Signing" { return "Apple" }
        guard let colon = summary.range(of: ": ") else { return nil }
        var name = String(summary[colon.upperBound...])
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) { name = String(name[..<open.lowerBound]) }
        return name.isEmpty ? nil : name
    }

    // MARK: What it runs on

    static let arm64: Int32 = 0x0100_000C
    static let x86_64: Int32 = 0x0100_0007

    /// The kinds of processor its program has code for, from the program's header; empty when it can't be read.
    public var architectures: Set<Int32> {
        guard let executable else { return [] }
        return Self.architectures(of: path + "/Contents/MacOS/" + executable)
    }

    /// Whether it only has code for Intel Macs: it runs through Rosetta, which macOS 28 is expected to drop.
    public var isIntelOnly: Bool {
        let found = architectures
        return !found.isEmpty && !found.contains(Self.arm64)
    }

    static func architectures(of program: String) -> Set<Int32> {
        guard let handle = FileHandle(forReadingAtPath: program),
              let header = try? handle.read(upToCount: 4096), header.count >= 8 else { return [] }
        try? handle.close()
        func big(_ at: Int) -> UInt32 {
            header.count >= at + 4 ? header[at ..< at + 4].reduce(0) { $0 << 8 | UInt32($1) } : 0
        }
        func little(_ at: Int) -> UInt32 { big(at).byteSwapped }
        switch big(0) {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            // A universal program: a list of the programs inside, 20 or 32 bytes each.
            let wide = big(0) == 0xCAFE_BABF
            let count = Int(min(big(4), 32))
            var found: Set<Int32> = []
            for index in 0 ..< count {
                let at = 8 + index * (wide ? 32 : 20)
                guard header.count >= at + 4 else { break }
                found.insert(Int32(bitPattern: big(at)))
            }
            return found
        case 0xCFFA_EDFE, 0xCEFA_EDFE:
            return [Int32(bitPattern: little(4))]
        default:
            return []
        }
    }

    // MARK: When it was last used

    /// When it was last opened, as macOS recorded it; nil when it never did.
    public var lastUsed: Date? { Self.lastUsed(path) }

    static func lastUsed(_ path: String) -> Date? {
        // Finder's record, kept with the app itself.
        var stamp = [Int64](repeating: 0, count: 2)
        let size = getxattr(path, "com.apple.lastuseddate#PS", &stamp, 16, 0, XATTR_NOFOLLOW)
        if size == 16, stamp[0] > 0 { return Date(timeIntervalSince1970: TimeInterval(stamp[0])) }
        // Spotlight's, which may know it when Finder's isn't there.
        guard let item = MDItemCreate(nil, path as CFString),
              let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { return nil }
        return date
    }
}
