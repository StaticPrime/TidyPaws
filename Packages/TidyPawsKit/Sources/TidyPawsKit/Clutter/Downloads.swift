import Foundation

/// Something in the Downloads folder, and why it's offered.
public struct DownloadItem: Codable, Sendable, Equatable, Identifiable {
    /// Why it's offered. Each item is in one group: the first of these that fits it.
    public enum Group: Codable, Sendable, Hashable {
        /// A download that never finished, left by a browser more than a day ago.
        case partialDownloads
        /// A second download of something already here, with the same bytes.
        case duplicateDownloads
        /// A disk image, installer or zip for an app that's already installed.
        case installers
        /// An archive that's already been opened into a folder beside it.
        case unpackedArchives
        /// Big, and not opened for months.
        case oldAndLarge
        /// Everything else, by the app that saved it (empty when that isn't known).
        case source(String)

        /// What the window calls it.
        public var id: String {
            switch self {
            case .partialDownloads: "downloads-partial"
            case .duplicateDownloads: "downloads-duplicates"
            case .installers: "downloads-installers"
            case .unpackedArchives: "downloads-unpacked-archives"
            case .oldAndLarge: "downloads-old-and-large"
            case .source(let app): app.isEmpty ? "downloads-from-elsewhere" : "downloads-from-\(app)"
            }
        }

        public var title: String {
            switch self {
            case .partialDownloads: "Unfinished Downloads"
            case .duplicateDownloads: "Downloaded Twice"
            case .installers: "Installers for Apps You Have"
            case .unpackedArchives: "Archives Already Opened"
            case .oldAndLarge: "Old and Large"
            case .source(let app): app.isEmpty ? "Other Downloads" : "From \(app)"
            }
        }

        public var description: String {
            switch self {
            case .partialDownloads:
                "Downloads that stopped part of the way and were left behind more than a day ago. They can’t be opened."
            case .duplicateDownloads:
                "Second downloads of files that are already here, byte for byte the same. The first download stays."
            case .installers:
                "Disk images, installers and zips for apps that are already installed. You can download them again if you "
                    + "need to."
            case .unpackedArchives:
                "Archives whose contents are already in a folder beside them."
            case .oldAndLarge:
                "Big downloads you haven’t opened for three months or more."
            case .source:
                "Everything else in Downloads, by the app that saved it. Nothing here is selected for you."
            }
        }

        public var symbol: String {
            switch self {
            case .partialDownloads: "arrow.down.circle.dotted"
            case .duplicateDownloads: "doc.on.doc"
            case .installers: "shippingbox"
            case .unpackedArchives: "archivebox"
            case .oldAndLarge: "clock.arrow.circlepath"
            case .source: "arrow.down.circle"
            }
        }

        /// Shown in this order.
        var rank: Int {
            switch self {
            case .partialDownloads: 0
            case .duplicateDownloads: 1
            case .installers: 2
            case .unpackedArchives: 3
            case .oldAndLarge: 4
            case .source: 5
            }
        }
    }

    public var path: String
    public var isFolder: Bool
    /// The space it takes on disk: all of a folder's files, each hard-linked file once.
    public var allocated: Int64
    /// What only it holds, by APFS's count; nil where the volume can't say.
    public var privateSize: Int64?
    public var files: Int
    public var group: Group
    /// Ticked to begin with: only unfinished downloads and second downloads, which are plainly leftovers.
    public var suggested: Bool
    /// The app that saved it and where from.
    public var origin: DownloadOrigin
    /// What it was matched with: the installed app, the folder it was opened into, or the first download.
    public var relatedTo: String?
    /// When it arrived in Downloads.
    public var added: Date?
    public var lastOpened: Date?
    /// Its last change: for a folder, the newest change to anything in it.
    public var modified: Date
    public var device: Int32
    public var inode: UInt64

    public init(path: String, isFolder: Bool, allocated: Int64, privateSize: Int64?, files: Int, group: Group,
                suggested: Bool, origin: DownloadOrigin = DownloadOrigin(), relatedTo: String? = nil, added: Date?,
                lastOpened: Date?, modified: Date, device: Int32, inode: UInt64) {
        self.path = path
        self.isFolder = isFolder
        self.allocated = allocated
        self.privateSize = privateSize
        self.files = files
        self.group = group
        self.suggested = suggested
        self.origin = origin
        self.relatedTo = relatedTo
        self.added = added
        self.lastOpened = lastOpened
        self.modified = modified
        self.device = device
        self.inode = inode
    }

    public var id: String { path }
    public var name: String { Clutter.name(path) }

    /// About what moving it to the Trash and emptying the Trash would free.
    public var frees: Int64 { privateSize.map { min($0, allocated) } ?? allocated }

    public var trashRequest: Remover.Request {
        Remover.Request(path: path, scope: .item, removal: .trash, modified: modified, device: device, inode: inode)
    }
}

/// What a Downloads scan found.
public struct DownloadsScan: Codable, Sendable, Equatable {
    public var folder: String
    public var scannedAt: Date
    /// By group, then biggest first.
    public var items: [DownloadItem]
    /// Folders that couldn't be looked in.
    public var unreadable: [String]
    /// Set when the scan was stopped before it was through.
    public var isPartial: Bool

    public init(folder: String, scannedAt: Date, items: [DownloadItem], unreadable: [String] = [], isPartial: Bool = false) {
        self.folder = folder
        self.scannedAt = scannedAt
        self.items = items
        self.unreadable = unreadable
        self.isPartial = isPartial
    }

    public var bytes: Int64 { items.reduce(0) { $0 + $1.frees } }
    public var suggestedBytes: Int64 { items.filter(\.suggested).reduce(0) { $0 + $1.frees } }
}

/// Sorts what's in the Downloads folder into what's plainly left over (downloads that never finished, and second
/// downloads of the same file), what's likely done with (installers for apps already installed, archives already
/// opened, big downloads not opened for months) and everything else, by the app that saved it. Each thing in Downloads
/// is one item, folders included. It only looks; only the leftovers are ticked, as the rest is the person's own.
public struct DownloadsScanner: Sendable {
    public static let partialExtensions: Set<String> = ["crdownload", "download", "part", "opdownload"]
    public static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "zip"]
    /// Archives, by what follows the name: compound ones first, so "a.tar.gz" is "a".
    public static let archiveExtensions = [".tar.gz", ".tar.bz2", ".tar.xz", ".zip", ".tgz", ".tar", ".rar", ".7z", ".xip"]

    /// The Downloads folder: the person's own unless given.
    public var folder: String
    public var neverTouch: NeverTouch
    /// The names of the apps installed, such as "Google Chrome" or "zoom.us".
    public var installedApps: [String]
    public var dates: FileDates
    /// A download that stopped is left over once it's been this long since anything was written to it.
    public var partialAfter: TimeInterval
    /// What hasn't been opened for this long is old.
    public var oldAfter: TimeInterval
    /// What takes this much space is large.
    public var largeSize: Int64
    /// Asks APFS what each item shares with clones, so what's offered is what removing it frees.
    public var measuresClones: Bool
    /// What the person told TidyPaws to leave out.
    public var isIgnored: @Sendable (String) -> Bool

    public init(folder: String? = nil, neverTouch: NeverTouch, installedApps: [String] = [], dates: FileDates = FileDates(),
                partialAfter: TimeInterval = 24 * 60 * 60, oldAfter: TimeInterval = 90 * 24 * 60 * 60,
                largeSize: Int64 = 100 * Clutter.megabyte, measuresClones: Bool = true,
                isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.folder = NeverTouch.canonical(folder ?? Clutter.downloads(home: neverTouch.home))
        self.neverTouch = neverTouch
        self.installedApps = installedApps
        self.dates = dates
        self.partialAfter = partialAfter
        self.oldAfter = oldAfter
        self.largeSize = largeSize
        self.measuresClones = measuresClones
        self.isIgnored = isIgnored
    }

    /// One thing in Downloads, before it's sorted.
    struct Entry {
        let top: Walker.Item
        let allocated: Int64
        let privateSize: Int64?
        let files: Int
        let newest: Date
        var name: String { Clutter.name(top.path) }
    }

    public func scan(now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                     shouldStop: () -> Bool = { false }) -> DownloadsScan {
        var entries: [Entry] = []
        var unreadable: [String] = []
        var stopped = false
        var total: Int64 = 0
        Walker().walk(folder, unreadable: { unreadable.append($0) }) { item in
            if shouldStop() {
                stopped = true
                return .stop
            }
            guard item.depth == 1 else { return item.depth == 0 ? .goOn : .skipInside }
            let name = Clutter.name(item.path)
            guard !name.hasPrefix("."), item.kind == .file || item.kind == .folder, !item.isDataless, !item.isProtected,
                  neverTouch.reason(for: item.path) == nil, !isIgnored(item.path) else { return .skipInside }
            let entry = measure(item, unreadable: &unreadable)
            total += entry.privateSize.map { min($0, entry.allocated) } ?? entry.allocated
            progress(item.path, total)
            entries.append(entry)
            return .skipInside
        }
        // Names on APFS and HFS+ don't usually differ by case alone, so neither do these.
        let byName = Dictionary(entries.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let apps = installedApps.compactMap(InstalledApp.init)
        var items: [DownloadItem] = []
        for entry in entries {
            if shouldStop() {
                stopped = true
                break
            }
            let name = entry.name
            let ext = (name as NSString).pathExtension.lowercased()
            var group: DownloadItem.Group?
            var related: String?
            if Self.partialExtensions.contains(ext) {
                // One still being written to is a download under way: it isn't offered at all.
                guard now.timeIntervalSince(entry.newest) >= partialAfter else { continue }
                group = .partialDownloads
            } else if entry.top.kind == .file, let original = Self.original(of: name),
                      let first = byName[original.lowercased()], first.top.kind == .file, isSameDownload(entry, as: first) {
                group = .duplicateDownloads
                related = first.top.path
            } else if Self.installerExtensions.contains(ext), let app = Self.installedApp(for: name, among: apps) {
                group = .installers
                related = app
            } else if entry.top.kind == .file, let base = Self.archiveBase(name), let unpacked = byName[base.lowercased()],
                      unpacked.top.kind == .folder {
                group = .unpackedArchives
                related = unpacked.top.path
            }
            let added = dates.added(entry.top.path)
            let lastOpened = dates.lastOpened(entry.top.path)
            let origin = DownloadOrigin.of(entry.top.path)
            if group == nil, entry.allocated >= largeSize,
               now.timeIntervalSince(lastOpened ?? added ?? entry.newest) >= oldAfter {
                group = .oldAndLarge
            }
            let found = group ?? .source(origin.app ?? origin.website ?? "")
            items.append(DownloadItem(path: entry.top.path, isFolder: entry.top.kind == .folder, allocated: entry.allocated,
                                      privateSize: entry.privateSize, files: entry.files, group: found,
                                      suggested: found == .partialDownloads || found == .duplicateDownloads,
                                      origin: origin, relatedTo: related, added: added, lastOpened: lastOpened,
                                      modified: entry.newest, device: entry.top.device, inode: entry.top.inode))
        }
        items.sort { ($0.group.rank, $0.group.title, $1.frees, $0.path) < ($1.group.rank, $1.group.title, $0.frees, $1.path) }
        return DownloadsScan(folder: folder, scannedAt: now, items: items, unreadable: Array(Set(unreadable)).sorted(),
                             isPartial: stopped)
    }

    /// One thing at the top of Downloads, measured whole.
    func measure(_ top: Walker.Item, unreadable: inout [String]) -> Entry {
        guard top.kind == .folder else {
            let unshared = measuresClones && top.allocated > 0 ? Sizes.privateSize(of: top.path) : nil
            return Entry(top: top, allocated: top.allocated, privateSize: unshared, files: 1, newest: top.modified)
        }
        var plain = SpaceTally(), measured = SpaceTally()
        var closed: [String] = []
        Walker().walk(top.path, unreadable: { closed.append($0) }) { item in
            if item.kind != .folder {
                plain.add(item)
                if measuresClones { measured.addMeasuring(item) }
            }
            return .goOn
        }
        unreadable += closed
        return Entry(top: top, allocated: plain.bytes, privateSize: measuresClones ? measured.bytes : nil,
                     files: plain.files, newest: max(plain.newest ?? top.modified, top.modified))
    }

    /// Whether a second download holds the same bytes as the first: the same length, then the same SHA-256.
    func isSameDownload(_ copy: Entry, as first: Entry) -> Bool {
        guard let one = FileStatus.of(copy.top.path), let other = FileStatus.of(first.top.path), one.size == other.size,
              one.device != other.device || one.inode != other.inode else { return false }
        guard let mine = ContentHash.sha256(of: copy.top.path) else { return false }
        return ContentHash.sha256(of: first.top.path) == mine
    }

    /// The name a browser's second download of something was given its own from: "file.pdf" for "file (1).pdf",
    /// "file(1).pdf", "file-1.pdf" or "file 2.pdf". Nil if it doesn't look like a second download.
    static func original(of name: String) -> String? {
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var stem = Substring(base)
        if stem.hasSuffix(")"), let open = stem.lastIndex(of: "(") {
            let number = stem[stem.index(after: open)..<stem.index(before: stem.endIndex)]
            guard !number.isEmpty, number.count <= 3, number.allSatisfy(\.isASCIIDigit) else { return nil }
            stem = stem[..<open]
            if stem.hasSuffix(" ") { stem = stem.dropLast() }
        } else if let mark = stem.lastIndex(where: { $0 == " " || $0 == "-" }) {
            let number = stem[stem.index(after: mark)...]
            guard !number.isEmpty, number.count <= 3, number.allSatisfy(\.isASCIIDigit) else { return nil }
            stem = stem[..<mark]
        } else {
            return nil
        }
        guard !stem.isEmpty else { return nil }
        return ext.isEmpty ? String(stem) : "\(stem).\(ext)"
    }

    /// The name of an archive without what makes it one: "Tool" for "Tool.zip" or "Tool.tar.gz". Nil if it isn't one.
    static func archiveBase(_ name: String) -> String? {
        let lower = name.lowercased()
        guard let ext = archiveExtensions.first(where: { lower.hasSuffix($0) && lower.count > $0.count }) else { return nil }
        return String(name.dropLast(ext.count))
    }

    /// An installed app's name, and the same with only its letters and digits, in lower case.
    struct InstalledApp {
        let name: String
        let compact: String

        /// Nil for names too short to tell apart from ordinary words.
        init?(_ name: String) {
            guard let compact = DownloadsScanner.compact(name), compact.count >= 3 else { return nil }
            self.name = name
            self.compact = compact
        }
    }

    /// Words that follow an app's name in its installers' names.
    static let installerWords = ["installer", "install", "setup", "universal", "arm64", "aarch64", "x64", "x86", "intel",
                                 "apple", "mac", "macos", "osx", "darwin", "latest", "release", "full", "app"]

    /// The installed app a download installs, by its name: "Firefox 120.0.dmg", "googlechrome.dmg" and
    /// "zoomusInstallerFull.pkg" are for Firefox, Google Chrome and zoom.us. The app's name has to end where a word
    /// does, so "Archive.zip" isn't taken for Arc. The longest name that fits wins.
    static func installedApp(for name: String, among apps: [InstalledApp]) -> String? {
        let base = (name as NSString).deletingPathExtension
        guard let download = compact(base) else { return nil }
        let fits = apps.filter { app in
            guard download.hasPrefix(app.compact) else { return false }
            let rest = download.dropFirst(app.compact.count)
            guard let next = rest.first else { return true }
            if next.isASCIIDigit || installerWords.contains(where: rest.hasPrefix) { return true }
            // "Arc-1.2" and "Arc Browser" end the name with a word; "Archive" doesn't.
            return nextCharacter(in: base, afterAlphanumerics: app.compact.count).map { !$0.isLetter && !$0.isNumber } ?? true
        }
        return fits.max { $0.compact.count < $1.compact.count }?.name
    }

    /// The character after the first `count` letters and digits of `text`, skipping what isn't one.
    static func nextCharacter(in text: String, afterAlphanumerics count: Int) -> Character? {
        var seen = 0
        for character in text {
            if seen == count { return character }
            if character.isLetter || character.isNumber { seen += 1 }
        }
        return nil
    }

    /// A name with only its letters and digits, in lower case: "Google Chrome" is "googlechrome". Nil if nothing's left.
    static func compact(_ name: String) -> String? {
        var name = name
        if name.lowercased().hasSuffix(".app") { name.removeLast(4) }
        let compact = String(name.lowercased().filter { $0.isLetter || $0.isNumber })
        return compact.isEmpty ? nil : compact
    }
}
