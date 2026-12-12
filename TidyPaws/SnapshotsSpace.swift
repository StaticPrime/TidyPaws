#if DEBUG
import AppKit
import TidyPawsKit

/// Made-up records for Clutter, Space Map and Cloud Folders, for `-TPSnapshots`.
extension Snapshots {
    /// Large & Old Files, Duplicates, Similar Images and Downloads, as a scan of the home folder might find them.
    static func sampleClutter(_ now: Date) -> [ToolResults] {
        let home = NSHomeDirectory()
        var inode: UInt64 = 9000
        func item(_ group: String, _ path: String, _ bytes: Int64, files: Int = 1, days: Double = 200, opened: Double? = nil,
                  selected: Bool = false, note: String? = nil) -> ResultItem {
            inode += 1
            let full = path.hasPrefix("/") ? path : home + "/" + path
            return ResultItem(id: "\(group):\(full)", path: full, name: (full as NSString).lastPathComponent, bytes: bytes,
                              files: files, modified: now - days * 86400, selected: selected, device: 16_777_230,
                              inode: inode, lastUsed: opened.map { now - $0 * 86400 }, note: note)
        }
        func group(_ id: String, _ title: String, _ symbol: String, _ description: String, _ items: [ResultItem]) -> ResultGroup {
            ResultGroup(id: id, title: title, description: description, removal: .trash, needsAdmin: false,
                        items: items, symbol: symbol)
        }
        let largeWords = "Big files and packages in this folder, which you may no longer need. What you choose goes to the Trash."
        let large = ToolResults(tool: .largeFiles, scannedAt: now - 40, groups: [
            group("large-old-kind-video", "Videos", "film", largeWords, [
                item("large-old-kind-video", "Movies/Iceland 2024 – raw footage.mov", 18_400_000_000, opened: 620),
                item("large-old-kind-video", "Movies/Wedding edit v3 export.mp4", 6_250_000_000, opened: 410),
                item("large-old-kind-video", "Desktop/Screen Recording 2025-03-02.mov", 2_180_000_000, opened: 280),
            ]),
            group("large-old-kind-diskImage", "Disk Images", "opticaldiscdrive", largeWords, [
                item("large-old-kind-diskImage", "Downloads/Windows 11 ARM.iso", 6_020_000_000, opened: 500),
                item("large-old-kind-diskImage", "Documents/Old Laptop Backup.sparsebundle", 41_700_000_000, files: 5_204),
            ]),
            group("large-old-kind-archive", "Archives", "doc.zipper", largeWords, [
                item("large-old-kind-archive", "Documents/Photos 2019.zip", 3_900_000_000, opened: 900),
                item("large-old-kind-archive", "Downloads/dataset-2023.tar.gz", 1_140_000_000),
            ]),
            group("large-old-kind-audio", "Audio", "waveform", largeWords, [
                item("large-old-kind-audio", "Music/Session multitracks.aif", 912_000_000, opened: 360),
            ]),
        ])
        let duplicatesWords = "3 copies of the same 2.1 GB file. What you choose goes to the Trash, and one copy always stays."
        func copies(_ id: String, _ paths: [String], _ bytes: Int64, days: [Double]) -> [ResultItem] {
            zip(paths, days).map { item("duplicates-\(id)", $0, bytes, days: $1) }
        }
        let duplicates = ToolResults(tool: .duplicates, scannedAt: now - 40, groups: [
            group("duplicates-a1", "Iceland 2024 – selects.mov", "doc.on.doc", duplicatesWords,
                  copies("a1", ["Movies/Iceland 2024 – selects.mov", "Desktop/Iceland 2024 – selects.mov",
                                "Downloads/Iceland 2024 – selects (1).mov"], 2_100_000_000, days: [300, 120, 90])),
            group("duplicates-b2", "Tax Return 2025.pdf", "doc.on.doc",
                  "2 copies of the same 14.2 MB file. What you choose goes to the Trash, and one copy always stays.",
                  copies("b2", ["Documents/Taxes/Tax Return 2025.pdf", "Downloads/Tax Return 2025.pdf"], 14_200_000, days: [60, 61])),
            group("duplicates-c3", "Brand Kit.zip", "doc.on.doc",
                  "4 copies of the same 640 MB file. What you choose goes to the Trash, and one copy always stays.",
                  copies("c3", ["Documents/Work/Brand Kit.zip", "Downloads/Brand Kit.zip", "Downloads/Brand Kit (1).zip",
                                "Desktop/Brand Kit copy.zip"], 640_000_000, days: [400, 399, 250, 30])),
        ])
        let downloads = ToolResults(tool: .downloads, scannedAt: now - 40, groups: [
            group("downloads-partial", "Unfinished Downloads", "arrow.down.circle.dotted",
                  "Downloads that stopped part way and were never finished. They’re no use as they are.", [
                      item("downloads-partial", "Downloads/ubuntu-24.04-desktop-arm64.iso.crdownload", 1_830_000_000, days: 40,
                           selected: true),
                  ]),
            group("downloads-duplicates", "Downloaded Twice", "doc.on.doc",
                  "Second downloads of files already here, with exactly the same bytes.", [
                      item("downloads-duplicates", "Downloads/Brand Kit (1).zip", 640_000_000, days: 250, selected: true),
                      item("downloads-duplicates", "Downloads/invoice-0423 (2).pdf", 220_000, days: 33, selected: true),
                  ]),
            group("downloads-installers", "Installers for Apps You Have", "shippingbox",
                  "Disk images and installers for apps that are installed now.", [
                      item("downloads-installers", "Downloads/Sketchpad Pro 5.2.dmg", 312_000_000, days: 80,
                           note: "Sketchpad Pro is installed already."),
                      item("downloads-installers", "Downloads/Tunebox-2.0.pkg", 96_000_000, days: 150,
                           note: "Tunebox is installed already."),
                  ]),
            group("downloads-old-and-large", "Old and Large", "clock", "Big downloads you haven’t opened for months.", [
                item("downloads-old-and-large", "Downloads/Windows 11 ARM.iso", 6_020_000_000, opened: 500),
            ]),
            group("downloads-from-Safari", "From Safari", "safari", "What Safari saved here.", [
                item("downloads-from-Safari", "Downloads/Boarding pass.pdf", 180_000, days: 12),
                item("downloads-from-Safari", "Downloads/Recipe cards", 4_100_000, files: 12, days: 3),
            ]),
        ])
        return [large, duplicates, sampleSimilar(now), downloads]
    }

    /// Three sets of pictures alike, each drawn here so the review shows them.
    static func sampleSimilar(_ now: Date) -> ToolResults {
        let home = NSHomeDirectory()
        var inode: UInt64 = 12_000
        func picture(_ group: String, _ path: String, _ bytes: Int64, days: Double, files: Int = 1, note: String? = nil,
                     drawn: NSImage) -> ResultItem {
            inode += 1
            let full = home + "/" + path
            Thumbnails.standIns[full] = drawn
            return ResultItem(id: "\(group):\(full)", path: full, name: (full as NSString).lastPathComponent, bytes: bytes,
                              files: files, modified: now - days * 86400, selected: false, device: 16_777_230,
                              inode: inode, note: note)
        }
        func group(_ id: String, _ count: Int, movies: Bool = false, _ items: [ResultItem]) -> ResultGroup {
            ResultGroup(id: id, title: items[0].name,
                        description: "\(count) pictures that look nearly the same. The one best to keep is first."
                            + (movies ? " What you choose goes to the Trash, with its RAW file or Live Photo movie."
                                      : " What you choose goes to the Trash."),
                        removal: .trash, needsAdmin: false, items: items, symbol: "photo.stack")
        }
        let beach = NSColor(red: 0.98, green: 0.72, blue: 0.42, alpha: 1)
        let dusk = NSColor(red: 0.55, green: 0.38, blue: 0.75, alpha: 1)
        return ToolResults(tool: .similarImages, scannedAt: now - 40, groups: [
            group("similar-1", 3, movies: true, [
                picture("similar-1", "Pictures/Iceland/IMG_2042.HEIC", 4_800_000, days: 400,
                        note: "Best to keep: the sharpest of these.", drawn: scene(sky: beach, sun: 0.62, tilt: 0)),
                picture("similar-1", "Pictures/Iceland/IMG_2041.HEIC", 4_600_000, days: 400, files: 2,
                        note: "Its Live Photo movie goes with it.", drawn: scene(sky: beach, sun: 0.6, tilt: 0.04, haze: 0.18)),
                picture("similar-1", "Pictures/Iceland/IMG_2043.HEIC", 4_700_000, days: 400,
                        drawn: scene(sky: beach, sun: 0.64, tilt: -0.03, haze: 0.08)),
            ]),
            group("similar-2", 2, [
                picture("similar-2", "Desktop/Harbour at dusk.jpg", 9_100_000, days: 120,
                        note: "Best to keep: the most detailed of these.", drawn: scene(sky: dusk, sun: 0.3, tilt: 0)),
                picture("similar-2", "Downloads/Harbour at dusk (edited).jpg", 2_300_000, days: 90,
                        drawn: scene(sky: dusk, sun: 0.3, tilt: 0, haze: -0.12)),
            ]),
        ])
    }

    /// A made-up photo: a sky, a sun, the sea and a shore.
    private static func scene(sky: NSColor, sun: CGFloat, tilt: CGFloat, haze: CGFloat = 0) -> NSImage {
        NSImage(size: NSSize(width: 160, height: 120), flipped: false) { rect in
            let top = sky.blended(withFraction: 0.45, of: .systemBlue) ?? sky
            NSGradient(starting: top, ending: sky)?.draw(in: rect, angle: -90)
            NSColor(red: 1, green: 0.93, blue: 0.7, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width * sun - 16, y: rect.height * 0.42, width: 32, height: 32)).fill()
            let transform = NSAffineTransform()
            transform.rotate(byRadians: tilt)
            transform.concat()
            NSColor(red: 0.12, green: 0.32, blue: 0.5, alpha: 1).setFill()
            NSRect(x: -20, y: -20, width: rect.width + 40, height: rect.height * 0.42 + 20).fill()
            NSColor(red: 0.86, green: 0.78, blue: 0.62, alpha: 1).setFill()
            NSRect(x: -20, y: -20, width: rect.width + 40, height: rect.height * 0.18 + 20).fill()
            (haze > 0 ? NSColor.white : NSColor.black).withAlphaComponent(abs(haze)).setFill()
            rect.fill(using: .sourceOver)
            return true
        }
    }

    /// The top of a walk of the startup disk, and what's in it.
    static func sampleSpace(_ now: Date) -> (summary: SpaceMapSummary, level: SpaceMapLevel) {
        let home = NSHomeDirectory()
        // Shown in place of this Mac's own account name, which shouldn't be in pictures of the app.
        let name = "alex"
        func entry(_ path: String, _ bytes: Int64, kind: SpaceMapEntry.Kind = .folder, items: Int = 1000,
                   protected: Bool = false, children: Bool = true, unreadable: Bool = false) -> SpaceMapEntry {
            SpaceMapEntry(id: path, path: path, name: (path as NSString).lastPathComponent, kind: kind, bytes: bytes,
                          items: items, isProtected: protected, isUnreadable: unreadable,
                          hasChildren: kind == .folder && children)
        }
        let children = [
            entry(home + "/Library", 121_300_000_000, items: 1_204_000, protected: true),
            entry(home + "/Movies", 58_900_000_000, items: 412),
            entry(home + "/Documents", 44_100_000_000, items: 38_200, protected: true),
            entry(home + "/Downloads", 33_700_000_000, items: 1_390, protected: true),
            entry(home + "/GitHub", 31_500_000_000, items: 402_000),
            entry(home + "/Pictures", 29_900_000_000, items: 61_000),
            entry(home + "/.npm", 11_800_000_000, items: 210_000),
            entry(home + "/Music", 9_200_000_000, items: 4_800),
            entry(home + "/.gradle", 7_550_000_000, items: 64_000),
            entry(home + "/Desktop", 4_400_000_000, items: 96, protected: true),
            entry(home + "/Old Laptop.dmg", 3_100_000_000, kind: .file),
            entry(home + "/.docker", 2_900_000_000, items: 1_200),
            SpaceMapEntry(id: "smaller-items:" + home, path: nil, name: "38 smaller items", kind: .smallerItems,
                          bytes: 1_900_000_000, items: 12_000, grouped: 38),
        ]
        let total = children.reduce(0) { $0 + $1.bytes }
        let level = SpaceMapLevel(entry: SpaceMapEntry(id: home, path: home, name: name, kind: .folder, bytes: total,
                                                       items: 2_000_000, isProtected: true, hasChildren: true),
                                  children: children,
                                  trail: [SpaceMapCrumb(name: "Macintosh HD", path: "/"),
                                          SpaceMapCrumb(name: "Users", path: "/Users"),
                                          SpaceMapCrumb(name: name, path: home)])
        let volume = VolumeSpace(total: 994_660_000_000, available: 412_000_000_000, availableForImportantUsage: 468_000_000_000)
        let summary = SpaceMapSummary(root: "/", name: "Macintosh HD", walkedAt: now - 30, bytes: 501_000_000_000,
                                      items: 3_400_000, unreadable: ["/private/var/db/oah", "/Library/Application Support/com.apple.TCC"],
                                      volume: volume)
        return (summary, level)
    }

    /// iCloud Drive, a Dropbox, and a folder macOS kept after a sign-out.
    static func sampleCloud(_ now: Date) -> [CloudFolderReport] {
        let home = NSHomeDirectory()
        let iCloud = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        func file(_ path: String, _ bytes: Int64, days: Double, pinned: Bool = false) -> CloudFile {
            CloudFile(path: path, name: (path as NSString).lastPathComponent, bytes: bytes, modified: now - days * 86400,
                      isPinned: pinned)
        }
        return [
            CloudFolderReport(provider: CloudProvider(path: home + "/Library/Mobile Documents", service: .iCloudDrive,
                                                      name: "iCloud Drive", removesDownloads: true),
                              onThisMac: 38_400_000_000, inCloud: 112_000_000_000, items: 48_210, largeFiles: [
                                  file(iCloud + "/Video Projects/Iceland cut 4K.mov", 9_800_000_000, days: 210),
                                  file(iCloud + "/Backups/Phone photos 2022.zip", 6_400_000_000, days: 700),
                                  file(iCloud + "/Music/Live set master.wav", 2_100_000_000, days: 90, pinned: true),
                                  file(iCloud + "/Books/Design references.pdf", 640_000_000, days: 30),
                                  file(iCloud + "/Keynote/Conference talk.key", 410_000_000, days: 120),
                              ], unreadable: [], isPartial: false),
            CloudFolderReport(provider: CloudProvider(path: home + "/Library/CloudStorage/Dropbox", service: .dropbox,
                                                      name: "Dropbox", removesDownloads: false),
                              onThisMac: 12_900_000_000, inCloud: 3_200_000_000, items: 9_440, largeFiles: [
                                  file(home + "/Library/CloudStorage/Dropbox/Clients/Shoot raw.zip", 4_800_000_000, days: 330),
                              ], unreadable: [], isPartial: false),
            CloudFolderReport(provider: CloudProvider(path: home + "/Library/CloudStorage/iCloudDrive-iCloudDrive (11-19-26 12:34 PM)",
                                                      service: .iCloudDrive, name: "iCloud Drive", removesDownloads: true,
                                                      keptSince: "11-19-26 12:34 PM"),
                              onThisMac: 3_800_000, inCloud: 0, items: 41, largeFiles: [], unreadable: [], isPartial: false),
        ]
    }
}
#endif
