import Foundation

/// One of TidyPaws' tools. Each scans for one kind of thing and offers what it found. Cleanup's tools run on rules; the
/// uninstaller and Leftovers look at apps instead, and the Updater at their newer versions. Clutter's tools look at the
/// person's own files, Space Map at everything on a disk, and Cloud Folders at what cloud services keep on the Mac.
/// Speed's tools look at what slows the Mac down: they run tasks and change settings, and remove little. Privacy looks
/// at what browsers and macOS keep of what the person has done.
public enum Tool: String, Codable, Sendable, CaseIterable, Identifiable {
    case systemJunk, developerJunk, aiClutter, mailAttachments, trashBins, uninstaller, leftovers, updater
    case largeFiles, duplicates, similarImages, downloads, spaceMap, cloudFolders
    case maintenance, backgroundItems, heavyApps, localSnapshots, privacy
    case browserTabs

    public var id: Self { self }

    public var title: String {
        switch self {
        case .systemJunk: "System Junk"
        case .developerJunk: "Developer Junk"
        case .aiClutter: "AI Clutter"
        case .mailAttachments: "Mail Attachments"
        case .trashBins: "Trash Bins"
        case .uninstaller: "Uninstaller"
        case .leftovers: "Leftovers"
        case .updater: "Updater"
        case .largeFiles: "Large & Old Files"
        case .duplicates: "Duplicates"
        case .similarImages: "Similar Images"
        case .downloads: "Downloads"
        case .spaceMap: "Space Map"
        case .cloudFolders: "Cloud Folders"
        case .maintenance: "Maintenance"
        case .backgroundItems: "Login & Background Items"
        case .heavyApps: "Heavy Apps"
        case .localSnapshots: "Time Machine Snapshots"
        case .privacy: "Privacy"
        case .browserTabs: "Browser Tabs"
        }
    }

    /// What it looks for, in a line.
    public var purpose: String {
        switch self {
        case .systemJunk: "Caches, logs and crash reports that apps make again when they need them."
        case .developerJunk: "Build files, simulator caches and editors’ caches that Xcode and other developer tools make again."
        case .aiClutter: "Caches and logs of AI apps and tools, and local AI models you may no longer use."
        case .mailAttachments: "Copies of attachments Mail saved as you opened them. The attachments stay in your mail."
        case .trashBins: "What’s in the Trash on this Mac and its drives. Emptying it can’t be undone."
        case .uninstaller: "Apps you no longer use, with everything they keep around the Mac."
        case .leftovers: "What apps you’ve already removed left behind, and installers for apps you have."
        case .updater: "Newer versions of your apps, from their developers and Homebrew, checked before they’re installed."
        case .largeFiles: "Big files and packages, sorted by kind, by size and by when you last opened them."
        case .duplicates: "Files with exactly the same bytes, so you can keep one copy, or keep both and share the space."
        case .similarImages: "Pictures that look alike, such as retakes, edited copies and screenshots, with the best one to keep first."
        case .downloads: "What’s piled up in Downloads: unfinished downloads, second copies, and installers you’ve used."
        case .spaceMap: "Everything on a disk as bubbles by size, so you can see what takes the space."
        case .cloudFolders: "How much of iCloud Drive and your other cloud folders is kept on this Mac."
        case .maintenance: "Tasks that fix one slow thing each, such as Spotlight or Mail, suggested when a check finds the problem."
        case .backgroundItems: "What starts by itself when you log in or your Mac starts up, to turn off or remove."
        case .heavyApps: "The apps using the most memory and processor right now, to quit."
        case .localSnapshots: "Time Machine’s snapshots kept on this Mac, which hold space until Time Machine removes them."
        case .browserTabs: "The tabs open in Safari, Chrome and other browsers, with what each browser uses, to close pages open more than once."
        case .privacy: "The history, cookies and caches browsers keep, and what macOS remembers of what you’ve opened. Passwords and bookmarks stay."
        }
    }

    public var symbol: String {
        switch self {
        case .systemJunk: "shippingbox"
        case .developerJunk: "hammer"
        case .aiClutter: "brain"
        case .mailAttachments: "paperclip"
        case .trashBins: "trash"
        case .uninstaller: "app.badge.checkmark"
        case .leftovers: "puzzlepiece.extension"
        case .updater: "arrow.down.app"
        case .largeFiles: "archivebox"
        case .duplicates: "doc.on.doc"
        case .similarImages: "photo.on.rectangle.angled"
        case .downloads: "arrow.down.circle"
        case .spaceMap: "circle.hexagongrid"
        case .cloudFolders: "icloud"
        case .maintenance: "wrench.and.screwdriver"
        case .backgroundItems: "power"
        case .heavyApps: "gauge.with.dots.needle.67percent"
        case .localSnapshots: "externaldrive.badge.timemachine"
        case .privacy: "hand.raised"
        case .browserTabs: "rectangle.stack"
        }
    }

    /// Cleanup's tools, in the order the window shows them.
    public static let cleanup: [Tool] = [.systemJunk, .developerJunk, .aiClutter, .mailAttachments, .trashBins]

    /// Clutter's tools, in the order the window shows them.
    public static let clutter: [Tool] = [.largeFiles, .duplicates, .similarImages, .downloads]

    /// Speed's tools, in the order the window shows them.
    public static let speed: [Tool] = [.maintenance, .backgroundItems, .heavyApps, .browserTabs, .localSnapshots]

    /// The tools whose scans run on rules.
    public var usesRules: Bool { Self.cleanup.contains(self) }
}
