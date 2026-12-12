import Foundation
import UniformTypeIdentifiers

/// What Clutter's three tools (Large & Old Files, Duplicates and Downloads) share: which folders they never look in,
/// which folders count as single items, and how sizes are told apart. Everything they find is the person's own, so
/// nothing is ever ticked for them except the few downloads that are plainly leftovers, and everything goes to the Trash.
public enum Clutter {
    /// Folders never looked in. A Git repository's insides only make sense to Git, and what's in a Trash is already
    /// thrown away.
    public static let skippedFolders: Set<String> = [".git", ".Trash", ".Trashes"]

    /// Whether Clutter leaves something out: somewhere the person's own files aren't kept, or a file hidden as Finder
    /// hides it. That's what's hidden (a Git repository's insides, a Trash, tools' own folders such as ~/.docker or
    /// ~/.ollama), apps' own data in the Library folder and the apps in the Applications folder of a home folder or a
    /// drive, and macOS's own folders on the startup disk. What's there is for Tidy Up's rules and the Uninstaller,
    /// which know what each thing is: offered as someone's own file, an app's database or a virtual machine's disk looks
    /// like any big file, and removing it breaks the app.
    public static func leavesOut(_ path: String, home: String) -> Bool {
        let name = name(path)
        if name.hasPrefix(".") || skippedFolders.contains(name) { return true }
        let parent = (path as NSString).deletingLastPathComponent
        if parent == "/" { return startupFolders.contains(name) }
        guard name == "Library" || name == "Applications" else { return false }
        if parent == NeverTouch.canonical(home) { return true }
        // Any home folder (/Users/name), or a drive (/Volumes/name).
        let parts = parent.split(separator: "/")
        return parts.count == 2 && (parts[0] == "Users" || parts[0] == "Volumes")
    }

    /// Whether a folder is a project kept with Git. Its files belong to the project and are kept on purpose, often
    /// several times over (an icon at every size, a test's copy of a file), so Duplicates and Similar Images don't look
    /// inside; Large & Old Files still shows a big file there.
    public static func isProject(_ folder: String) -> Bool { access(folder + "/.git", F_OK) == 0 }

    /// Whether `path` is somewhere Clutter leaves out, or inside it: no folder chosen there is looked through.
    public static func isLeftOut(_ path: String, home: String) -> Bool {
        let home = NeverTouch.canonical(home)
        var current = NeverTouch.canonical(path)
        // Up to the home folder for what's in it, else up to the top of the disk.
        while current != "/", !current.isEmpty, current != home {
            if leavesOut(current, home: home) { return true }
            current = (current as NSString).deletingLastPathComponent
        }
        return false
    }

    /// The startup disk's own folders, at its top: macOS's, apps', and the other drives'. Only Users is someone's.
    static let startupFolders: Set<String> = [
        "System", "Library", "Applications", "private", "usr", "bin", "sbin", "opt", "cores", "dev", "Volumes", "etc",
        "tmp", "var", "home", "Network",
    ]

    /// Folders macOS shows as one item, by extension: apps, libraries, bundles and documents kept as folders. What's
    /// inside them only makes sense to the app they belong to, so they're offered whole or not at all.
    public static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "prefpane", "saver", "qlgenerator", "mdimporter",
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "musiclibrary", "tvlibrary",
        "imovielibrary", "fcpbundle", "theater", "logicx", "band", "lrdata", "lrlibrary",
        "xcarchive", "xcodeproj", "xcworkspace", "playground", "docarchive", "mlmodelc",
        "sparsebundle", "utm", "pvm", "vmwarevm", "pkg", "mpkg", "download",
        "rtfd", "pages", "numbers", "key", "scriptd", "workflow",
    ]

    /// Whether the folder at `path` is one macOS shows as a single item: by its extension, or else by what macOS knows
    /// of that extension. A folder whose name has no extension never is.
    public static func isPackage(_ path: String) -> Bool {
        let name = name(path)
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, !ext.contains(" ") else { return false }
        if packageExtensions.contains(ext) { return true }
        // Folders named after bundle IDs ("com.apple.Safari") fill the Library and are never packages: asking Launch
        // Services about each of them would only slow the scan.
        if ext.count > 15 || name.filter({ $0 == "." }).count > 1 { return false }
        let values = try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey])
        return values?.isPackage ?? false
    }

    /// Finder's sizes are in thousands, not 1,024s, so 50 MB here is what Finder calls 50 MB.
    public static let megabyte: Int64 = 1_000_000
    public static let kilobyte: Int64 = 1_000

    /// Large & Old Files' choice of folder to look in, and Downloads': the person's own.
    public static func downloads(home: String) -> String { NeverTouch.canonical(home) + "/Downloads" }

    static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// Whether `path` is `folder` or anything in it.
    static func isWithin(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }
}

/// What sort of file something is, as Large & Old Files sorts what it finds.
public enum FileKind: String, Codable, Sendable, CaseIterable {
    case archive, diskImage, video, audio, picture, document, other

    public var title: String {
        switch self {
        case .archive: "Archives"
        case .diskImage: "Disk Images"
        case .video: "Videos"
        case .audio: "Audio"
        case .picture: "Pictures"
        case .document: "Documents"
        case .other: "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .archive: "archivebox"
        case .diskImage: "externaldrive"
        case .video: "film"
        case .audio: "music.note"
        case .picture: "photo"
        case .document: "doc.text"
        case .other: "doc"
        }
    }

    // TidyPaws' own list comes first, so the common kinds never depend on which apps happen to be installed.
    private static let byExtension: [String: FileKind] = {
        var kinds: [String: FileKind] = [:]
        let lists: [(FileKind, [String])] = [
            (.archive, ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "lz", "lzma", "z",
                        "cab", "xip", "sit", "sitx", "jar", "pkg", "mpkg", "cpio", "xar", "aar"]),
            (.diskImage, ["dmg", "iso", "img", "sparseimage", "sparsebundle", "cdr", "toast", "vmdk", "vdi", "vhd", "vhdx",
                          "qcow2", "hdd", "ipsw", "utm", "pvm", "vmwarevm"]),
            (.video, ["mp4", "m4v", "mov", "avi", "mkv", "wmv", "flv", "webm", "mpg", "mpeg", "m2ts", "mts", "3gp", "vob",
                      "ogv", "braw", "r3d", "dv", "hevc", "tvlibrary", "fcpbundle", "imovielibrary", "theater"]),
            (.audio, ["mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "alac", "ogg", "oga", "opus", "wma", "caf", "mid",
                      "midi", "m4b", "m4p", "amr", "musiclibrary", "band", "logicx"]),
            (.picture, ["jpg", "jpeg", "png", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp", "avif", "jxl", "raw",
                        "cr2", "cr3", "nef", "arw", "dng", "orf", "rw2", "raf", "psd", "psb", "svg", "exr", "hdr", "icns",
                        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "lrlibrary", "lrdata"]),
            (.document, ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "rtf",
                         "rtfd", "md", "csv", "odt", "ods", "odp", "epub", "mobi", "azw3", "ibooks", "xps", "ai", "indd",
                         "sketch"]),
        ]
        for (kind, extensions) in lists { for ext in extensions { kinds[ext] = kind } }
        return kinds
    }()

    /// The kind of something named `name`, by its extension, and by what macOS knows of the extension where TidyPaws'
    /// own list doesn't say.
    public static func of(_ name: String) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }
        if let kind = byExtension[ext] { return kind }
        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return .other }
        if type.conforms(to: .diskImage) { return .diskImage }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .picture }
        if [UTType.pdf, .text, .presentation, .spreadsheet, .epub, .compositeContent].contains(where: type.conforms) {
            return .document
        }
        return .other
    }
}

/// How big something is, in the steps Large & Old Files shows.
public enum SizeBucket: String, Codable, Sendable, CaseIterable, Comparable {
    /// Up to 100 MB: from the smallest size looked for (50 MB, unless the person chose otherwise).
    case upTo100MB
    case upTo1GB
    case over1GB

    public init(bytes: Int64) {
        if bytes >= 1_000 * Clutter.megabyte { self = .over1GB }
        else if bytes >= 100 * Clutter.megabyte { self = .upTo1GB }
        else { self = .upTo100MB }
    }

    /// "50 MB to 100 MB", starting from the smallest size looked for.
    public func title(from minimum: Int64 = LargeFilesScanner.defaultMinimumSize) -> String {
        switch self {
        case .upTo100MB: "\(Sizes.text(minimum)) to 100 MB"
        case .upTo1GB: "100 MB to 1 GB"
        case .over1GB: "1 GB or more"
        }
    }

    public static func < (lhs: SizeBucket, rhs: SizeBucket) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// When something was last opened, in the steps Large & Old Files shows.
public enum LastOpened: String, Codable, Sendable, CaseIterable {
    case thisWeek, overAWeek, overAMonth, overSixMonths, overAYear
    /// macOS has no record of it being opened: it may never have been, or it was opened in a way macOS doesn't note.
    case unknown

    static let week: TimeInterval = 7 * 24 * 60 * 60
    static let month: TimeInterval = 30 * 24 * 60 * 60
    static let sixMonths: TimeInterval = 182 * 24 * 60 * 60
    static let year: TimeInterval = 365 * 24 * 60 * 60

    public init(_ date: Date?, now: Date) {
        guard let date else {
            self = .unknown
            return
        }
        let age = now.timeIntervalSince(date)
        if age >= Self.year { self = .overAYear }
        else if age >= Self.sixMonths { self = .overSixMonths }
        else if age >= Self.month { self = .overAMonth }
        else if age >= Self.week { self = .overAWeek }
        else { self = .thisWeek }
    }

    public var title: String {
        switch self {
        case .thisWeek: "Opened in the last week"
        case .overAWeek: "Last opened over a week ago"
        case .overAMonth: "Last opened over a month ago"
        case .overSixMonths: "Last opened over six months ago"
        case .overAYear: "Last opened over a year ago"
        case .unknown: "Never opened, as far as macOS knows"
        }
    }
}
