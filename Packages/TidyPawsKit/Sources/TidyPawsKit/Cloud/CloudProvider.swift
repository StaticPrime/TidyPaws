import Foundation

/// A cloud service's folder on this Mac: iCloud Drive, or one of the folders macOS keeps in ~/Library/CloudStorage for
/// Dropbox, Google Drive, OneDrive, Box and the like. TidyPaws only looks at what's already here; it never signs in.
///
/// The name of a CloudStorage folder carries the account it's for, such as an email address. It's kept in this model,
/// for the person to see which folder is which, and goes nowhere else: it's never logged, and never part of a message.
public struct CloudProvider: Codable, Sendable, Equatable, Identifiable {
    public enum Service: String, Codable, Sendable {
        case iCloudDrive, dropbox, googleDrive, oneDrive, box, other
    }

    /// Its folder.
    public var path: String
    public var service: Service
    /// The service, as people call it: "Google Drive".
    public var name: String
    /// The account, from the folder's name: "me@example.com". Nil when there isn't one.
    public var account: String?
    /// Whether TidyPaws can remove its downloads, so they're only in the cloud. iCloud Drive answers
    /// `evictUbiquitousItem`; other services are left to Finder's Remove Download until they're known to.
    public var removesDownloads: Bool
    /// Set for a folder macOS kept when the account was signed out or reset, which the service no longer syncs: what
    /// was in it when it was kept, such as "11-19-26 12:34 PM". Its files are only on this Mac now.
    public var keptSince: String?

    public var id: String { path }

    /// Whether the service still syncs it: removing a file from it removes it from the cloud too.
    public var syncs: Bool { keptSince == nil }

    /// "Google Drive (me@example.com)".
    public var displayName: String { account.map { "\(name) (\($0))" } ?? name }

    public init(path: String, service: Service, name: String, account: String? = nil, removesDownloads: Bool,
                keptSince: String? = nil) {
        self.path = path
        self.service = service
        self.name = name
        self.account = account
        self.removesDownloads = removesDownloads && keptSince == nil
        self.keptSince = keptSince
    }

    /// Where a file in this folder is, as Finder shows it: "iCloud Drive › Video Projects" for
    /// ".../Mobile Documents/com~apple~CloudDocs/Video Projects/Trip.mov", "iCloud Drive › Pages" for a file an app
    /// keeps in its own iCloud folder, "Dropbox › Work" for ".../CloudStorage/Dropbox/Work/Plan.key".
    public func place(of file: String) -> String {
        let folder = path.hasSuffix("/") ? path : path + "/"
        guard file.hasPrefix(folder) else { return (file as NSString).deletingLastPathComponent }
        var parts = file.dropFirst(folder.count).split(separator: "/").map(String.init).dropLast()
        if service == .iCloudDrive, let container = parts.first {
            parts.removeFirst()
            if container != "com~apple~CloudDocs" {
                // An app's own folder, "iCloud~com~apple~Pages" or "TEAMID~com~maker~App": its name is the last part,
                // and what's in it shows in Finder without the "Documents" folder it sits in.
                let app = container.split(separator: "~").last.map(String.init) ?? container
                if parts.first == "Documents" { parts.removeFirst() }
                parts.insert(app.prefix(1).uppercased() + app.dropFirst(), at: parts.startIndex)
            }
        }
        return ([name] + parts).joined(separator: " › ")
    }

    /// A CloudStorage folder's name without what macOS adds when it keeps a folder the service no longer syncs, and
    /// what that was: "iCloudDrive-iCloudDrive (11-19-26 12:34 PM)" is "iCloudDrive-iCloudDrive", kept since
    /// "11-19-26 12:34 PM". A name ending in brackets without a number in them, such as "OneDrive-Contoso (Ltd)", is
    /// left as it is.
    public static func kept(folder: String) -> (folder: String, since: String?) {
        guard folder.hasSuffix(")"), let open = folder.range(of: " (", options: .backwards) else { return (folder, nil) }
        let inside = folder[open.upperBound..<folder.index(before: folder.endIndex)]
        guard inside.contains(where: \.isNumber), !folder[..<open.lowerBound].isEmpty else { return (folder, nil) }
        return (String(folder[..<open.lowerBound]), String(inside))
    }

    /// What a CloudStorage folder's name says: the service, how people call it, and the account. "GoogleDrive-
    /// me@example.com" is Google Drive for me@example.com; "OneDrive-Personal" is OneDrive's personal account; "Box-Box"
    /// is just Box.
    public static func naming(folder: String) -> (service: Service, name: String, account: String?) {
        let parts = folder.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let vendor = String(parts[0])
        var account = parts.count > 1 ? String(parts[1]) : nil
        let (service, called) = known[vendor.lowercased()] ?? (.other, spacedOut(vendor))
        var name = called
        if service == .oneDrive, let rest = account, rest.hasPrefix("SharedLibraries-") {
            name = "OneDrive Shared Libraries"
            account = String(rest.dropFirst("SharedLibraries-".count))
        }
        // Proton Drive adds "-folder" after the address.
        if vendor.lowercased() == "protondrive", let rest = account, rest.hasSuffix("-folder") {
            account = String(rest.dropLast("-folder".count))
        }
        if let rest = account, rest.isEmpty || rest.caseInsensitiveCompare(vendor) == .orderedSame { account = nil }
        if vendor.isEmpty {
            name = folder
            account = nil
        }
        return (service, name, account)
    }

    /// "Google Drive (me@example.com)", from "GoogleDrive-me@example.com".
    public static func displayName(folder: String) -> String {
        let naming = naming(folder: folder)
        return naming.account.map { "\(naming.name) (\($0))" } ?? naming.name
    }

    private static let known: [String: (Service, String)] = [
        "icloud": (.iCloudDrive, "iCloud Drive"),
        "iclouddrive": (.iCloudDrive, "iCloud Drive"),
        "dropbox": (.dropbox, "Dropbox"),
        "googledrive": (.googleDrive, "Google Drive"),
        "onedrive": (.oneDrive, "OneDrive"),
        "box": (.box, "Box"),
        "protondrive": (.other, "Proton Drive"),
        "synologydrive": (.other, "Synology Drive"),
        "pclouddrive": (.other, "pCloud Drive"),
        "nextcloud": (.other, "Nextcloud"),
        "mega": (.other, "MEGA"),
        "egnyte": (.other, "Egnyte"),
        "sharefile": (.other, "ShareFile"),
    ]

    /// "SomeCloud" as "Some Cloud", for services it doesn't know.
    static func spacedOut(_ word: String) -> String {
        var result = ""
        var previous: Character?
        for character in word {
            if let previous, character.isUppercase, previous.isLowercase { result.append(" ") }
            result.append(character)
            previous = character
        }
        return result
    }
}

/// A large file kept on this Mac in a cloud folder: removing its download frees its space, and it stays in the cloud.
public struct CloudFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var name: String
    /// Bytes it takes on this Mac.
    public var bytes: Int64
    public var modified: Date?
    /// Kept downloaded on purpose ("Keep Downloaded" in Finder), so TidyPaws leaves it be.
    public var isPinned: Bool
    /// A package, such as a Keynote document or a photo library, shown as one file.
    public var isPackage: Bool

    public var id: String { path }

    public init(path: String, name: String, bytes: Int64, modified: Date?, isPinned: Bool, isPackage: Bool = false) {
        self.path = path
        self.name = name
        self.bytes = bytes
        self.modified = modified
        self.isPinned = isPinned
        self.isPackage = isPackage
    }
}

/// How much of one cloud folder is on this Mac, and how much only in the cloud.
public struct CloudFolderReport: Codable, Sendable, Equatable, Identifiable {
    public var provider: CloudProvider
    /// Bytes its files take on this Mac.
    public var onThisMac: Int64
    /// Bytes of its files that are only in the cloud, by their own lengths. They take no space here.
    public var inCloud: Int64
    /// Files, downloaded or not.
    public var items: Int
    /// The largest files kept on this Mac, largest first.
    public var largeFiles: [CloudFile]
    /// Folders it couldn't look inside.
    public var unreadable: [String]
    /// Set when it was stopped before it was through.
    public var isPartial: Bool

    public var id: String { provider.id }

    public init(provider: CloudProvider, onThisMac: Int64, inCloud: Int64, items: Int, largeFiles: [CloudFile],
                unreadable: [String] = [], isPartial: Bool = false) {
        self.provider = provider
        self.onThisMac = onThisMac
        self.inCloud = inCloud
        self.items = items
        self.largeFiles = largeFiles
        self.unreadable = unreadable
        self.isPartial = isPartial
    }
}

/// Why a download wasn't removed, in words to show.
public enum CloudEvictionError: Error, Equatable, LocalizedError {
    case notInCloudFolder
    case wholeCloudFolder
    case notFound
    case isLink
    case alreadyInCloud
    case keptDownloaded
    case notSupported(service: String)

    public var errorDescription: String? {
        switch self {
        case .notInCloudFolder: "It isn’t in iCloud Drive or another cloud folder, so there’s no download to remove."
        case .wholeCloudFolder: "TidyPaws removes downloads from what’s in a cloud folder, not from the whole folder at once."
        case .notFound: "It isn’t there any more."
        case .isLink: "It’s an alias or link, not the file itself."
        case .alreadyInCloud: "It’s already only in the cloud."
        case .keptDownloaded: "It’s set to Keep Downloaded, so it stays on this Mac."
        case .notSupported(let service): "\(service) doesn’t let TidyPaws remove downloads. Use Remove Download in Finder instead."
        }
    }
}
