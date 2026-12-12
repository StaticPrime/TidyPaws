import Foundation

/// How alike pictures must look to be grouped: the three steps of Similar Images' control. Each is the most a picture's
/// feature print (revision 2, worked out from its 512-pixel thumbnail) may be from that of the picture in the middle of
/// its group. Measured on photos and screenshots on a Mac: the same photo saved again, made smaller, compressed harder
/// or a little brighter came out 0.01 to 0.12 apart; cropped by 5 to 10 percent, tilted, mirrored, warmer or blurred,
/// 0.14 to 0.30; two different bathtubs or taps, two screenshots of one app a few minutes apart, or versions of one
/// logo, 0.26 to 0.35; the same room from a few steps away, 0.41. So Nearly Identical stops at 0.25, short of where
/// different things of one kind begin, though a plain picture cropped hard can fall just outside it.
public enum SimilarityLevel: String, Codable, Sendable, CaseIterable {
    case identical, nearlyIdentical, similar

    public static let standard = SimilarityLevel.nearlyIdentical

    public var title: String {
        switch self {
        case .identical: "Identical"
        case .nearlyIdentical: "Nearly Identical"
        case .similar: "Similar"
        }
    }

    /// What the step takes in, in a line.
    public var explanation: String {
        switch self {
        case .identical: "The same picture, even saved again, made smaller or a little brighter."
        case .nearlyIdentical: "Also shots taken moments apart, and pictures cropped, tilted or touched up a little."
        case .similar: "Also pictures of the same kind of thing, such as screenshots of the same app."
        }
    }

    /// How far apart two feature prints may be.
    public var maximumDistance: Float {
        switch self {
        case .identical: 0.12
        case .nearlyIdentical: 0.25
        case .similar: 0.35
        }
    }

    /// How a group's pictures look, for its description.
    var look: String {
        switch self {
        case .identical: "look the same"
        case .nearlyIdentical: "look nearly the same"
        case .similar: "look alike"
        }
    }
}

/// What goes with a picture wherever it goes: the RAW file a camera saved beside its JPEG or HEIC, or the movie of a
/// Live Photo. Each is a file of its own with the picture's name, in the same folder.
public struct ImageCompanion: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case raw, liveMovie

        public var title: String {
            switch self {
            case .raw: "RAW file"
            case .liveMovie: "Live Photo movie"
            }
        }
    }

    public var kind: Kind
    public var file: ImageFile
    /// What only it holds, by APFS's count; nil where the volume can't say.
    public var privateSize: Int64?

    public init(kind: Kind, file: ImageFile, privateSize: Int64? = nil) {
        self.kind = kind
        self.file = file
        self.privateSize = privateSize
    }

    public var path: String { file.path }
    public var frees: Int64 { file.frees(privateSize: privateSize) }

    public var trashRequest: Remover.Request {
        Remover.Request(path: file.path, scope: .item, removal: .trash, modified: file.modified, device: file.device,
                        inode: file.inode)
    }
}

/// A picture Similar Images will look at, with what goes with it.
public struct ImageCandidate: Codable, Sendable, Equatable {
    /// The picture that's looked at: the JPEG or HEIC when there is one, else the RAW file.
    public var file: ImageFile
    public var companions: [ImageCompanion]

    public init(file: ImageFile, companions: [ImageCompanion] = []) {
        self.file = file
        self.companions = companions
    }
}

/// One picture of several alike, as the review shows it.
public struct SimilarImage: Codable, Sendable, Equatable, Identifiable {
    public var file: ImageFile
    /// What only it holds, by APFS's count; nil where the volume can't say.
    public var privateSize: Int64?
    /// What goes to the Trash with it.
    public var companions: [ImageCompanion]
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var taken: Date?
    public var sharpness: Double
    public var faceQuality: Double?
    public var aesthetics: Double?
    public var isUtility: Bool?
    /// How far its feature print is from that of the picture best to keep: 0 for that one.
    public var distance: Float

    public init(file: ImageFile, privateSize: Int64? = nil, companions: [ImageCompanion] = [], pixelWidth: Int,
                pixelHeight: Int, taken: Date? = nil, sharpness: Double, faceQuality: Double? = nil,
                aesthetics: Double? = nil, isUtility: Bool? = nil, distance: Float = 0) {
        self.file = file
        self.privateSize = privateSize
        self.companions = companions
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.taken = taken
        self.sharpness = sharpness
        self.faceQuality = faceQuality
        self.aesthetics = aesthetics
        self.isUtility = isUtility
        self.distance = distance
    }

    public var id: String { file.path }
    public var path: String { file.path }
    public var name: String { file.name }

    /// About what moving it and what goes with it to the Trash, and emptying the Trash, would free.
    public var frees: Int64 { file.frees(privateSize: privateSize) + companions.reduce(0) { $0 + $1.frees } }

    /// The space it and what goes with it take.
    public var allocated: Int64 { file.allocated + companions.reduce(0) { $0 + $1.file.allocated } }

    /// What the Helper hands the Remover once the person has chosen it: the picture, then each file that goes with it,
    /// each to the Trash and only if it's still what the scan found.
    public var trashRequests: [Remover.Request] {
        [Remover.Request(path: file.path, scope: .item, removal: .trash, modified: file.modified, device: file.device,
                         inode: file.inode)] + companions.map(\.trashRequest)
    }

    /// Why none of it should go now, if it shouldn't: the picture or a file that goes with it is gone or changed since
    /// the scan. Checked just before any of it goes, so a picture never leaves without its RAW file or movie.
    public var reasonToLeave: String? {
        guard Walker.Item.at(file.path) != nil else { return Remover.goneReason }
        guard file.isUnchanged else { return Self.changedReason }
        for companion in companions where !companion.file.isUnchanged {
            return "Its \(companion.kind.title) changed or went since the scan, so neither went."
        }
        return nil
    }

    static let changedReason = "It changed since the scan, so it stayed."

    /// What the review says about it, beside the picture: why it's best to keep, if it is, and what goes with it.
    func note(keeping reason: KeepReason?) -> String? {
        var sentences: [String] = []
        if let reason { sentences.append(reason.note) }
        let kinds = Array(Set(companions.map(\.kind))).sorted { $0.rawValue > $1.rawValue }
        switch kinds.count {
        case 0: break
        case 1: sentences.append("Its \(kinds[0].title) goes with it.")
        default: sentences.append("Its \(kinds.map(\.title).joined(separator: " and ")) go with it.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}

/// Pictures that look alike, best to keep first.
public struct SimilarGroup: Codable, Sendable, Equatable, Identifiable {
    /// From 1, in the order of the scan's groups.
    public var id: Int
    /// Best to keep first, then from better to worse.
    public var images: [SimilarImage]
    /// Why the first is best to keep.
    public var keepReason: KeepReason

    public init(id: Int, images: [SimilarImage], keepReason: KeepReason) {
        self.id = id
        self.images = images
        self.keepReason = keepReason
    }

    /// What removing every picture but the one best to keep would free.
    public var frees: Int64 { images.dropFirst().reduce(0) { $0 + $1.frees } }
}

/// What a Similar Images scan found.
public struct SimilarImagesScan: Codable, Sendable, Equatable {
    /// The folders looked in.
    public var roots: [String]
    /// The smallest picture looked at.
    public var minimumSize: Int64
    public var level: SimilarityLevel
    public var scannedAt: Date
    /// Most space to gain first.
    public var groups: [SimilarGroup]
    /// Folders that couldn't be looked in: usually Full Disk Access is missing.
    public var unreadable: [String]
    /// Set when the scan was stopped before it was through.
    public var isPartial: Bool
    /// How many pictures were compared.
    public var picturesCompared: Int
    /// How many of them were read to work out their print: those the cache didn't already know.
    public var picturesRead: Int
    /// How many couldn't be looked at: damaged, not really pictures, or changed as they were read.
    public var picturesFailed: Int
    /// Every picture compared, so the scan can be grouped again at another level from the prints the cache remembers,
    /// without looking through the folders or reading a picture again.
    public var compared: [ImageCandidate]

    public init(roots: [String], minimumSize: Int64, level: SimilarityLevel, scannedAt: Date, groups: [SimilarGroup],
                unreadable: [String] = [], isPartial: Bool = false, picturesCompared: Int = 0, picturesRead: Int = 0,
                picturesFailed: Int = 0, compared: [ImageCandidate] = []) {
        self.roots = roots
        self.minimumSize = minimumSize
        self.level = level
        self.scannedAt = scannedAt
        self.groups = groups
        self.unreadable = unreadable
        self.isPartial = isPartial
        self.picturesCompared = picturesCompared
        self.picturesRead = picturesRead
        self.picturesFailed = picturesFailed
        self.compared = compared
    }

    /// The picture at `path`, among those found.
    public func image(at path: String) -> SimilarImage? {
        for group in groups { if let image = group.images.first(where: { $0.path == path }) { return image } }
        return nil
    }

    /// What the Helper hands the Remover for the picture at `path` once the person has chosen it: the picture and every
    /// file that goes with it. Nothing for a path the scan didn't find.
    public func trashRequests(for path: String) -> [Remover.Request] { image(at: path)?.trashRequests ?? [] }

    /// One group for each set of pictures alike, most space to gain first, with the one best to keep first and saying
    /// why. Nothing is ticked. Each item is one picture with whatever goes with it (its RAW file, its Live Photo movie):
    /// `files` counts them all, `bytes` is what all of them free, the note names what goes with it, and
    /// `trashRequests(for:)` gives every file to move.
    public func resultGroups() -> [ResultGroup] {
        groups.map { group in
            let id = "similar-\(group.id)"
            let count = group.images.count
            var description = "\(count) pictures that \(level.look). The one best to keep is first."
            description += group.images.contains { !$0.companions.isEmpty }
                ? " What you choose goes to the Trash, with its RAW file or Live Photo movie."
                : " What you choose goes to the Trash."
            let items = group.images.enumerated().map { index, image in
                ResultItem(id: "\(id):\(image.path)", path: image.path, name: image.name, bytes: image.frees,
                           files: 1 + image.companions.count, modified: image.file.modified, selected: false,
                           device: image.file.device, inode: image.file.inode, lastUsed: nil,
                           note: image.note(keeping: index == 0 ? group.keepReason : nil),
                           allocated: image.allocated > image.frees ? image.allocated : nil)
            }
            return ResultGroup(id: id, title: group.images.first?.name ?? "Pictures", description: description,
                               removal: .trash, needsAdmin: false, items: items, symbol: "photo.stack")
        }
    }
}

/// Finds pictures that look alike, so the person can keep the best of each set and send the rest to the Trash. Every
/// picture of 100 KB or more is compared with every other by Vision's feature print, which the Imaging service works
/// out from a 512-pixel thumbnail, reading only files TidyPaws hands it already open; a picture whose print is
/// remembered isn't read again. A RAW file and the JPEG or HEIC beside it, and a Live Photo's picture and movie, go
/// together, and are left out if either can't go. Packages, Photos libraries and Git repositories are never looked
/// inside, and nothing that's only in iCloud is read. The Photos library itself is Photos' to tidy.
public struct SimilarImageFinder: Sendable {
    public static let defaultMinimumSize: Int64 = 100 * Clutter.kilobyte

    /// Pictures that ImageIO reads and that are worth comparing. Layered documents (Photoshop's, say), drawings and
    /// icons are left out: they're work, not snapshots.
    static let pictureExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "heic", "heif", "hif", "png", "tif", "tiff", "webp", "avif", "bmp", "gif", "jxl",
    ]
    /// The kinds a camera saves beside a RAW file, and a Live Photo's picture is.
    static let pairedExtensions: Set<String> = ["jpg", "jpeg", "jpe", "heic", "heif", "hif"]
    static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "orf", "rw2", "raf", "pef", "srw", "x3f", "3fr",
        "iiq", "erf", "mos", "mrw", "rwl", "kdc", "dcr", "raw",
    ]
    static let liveMovieExtensions: Set<String> = ["mov"]

    public typealias Analyser = @Sendable ([ImageCandidate]) async -> [ImageAnalysis?]

    public var neverTouch: NeverTouch
    /// Smaller pictures are left out: 100 KB unless the person chose otherwise.
    public var minimumSize: Int64
    public var level: SimilarityLevel
    public var cache: ImagePrintCache
    /// What the person told TidyPaws to leave out.
    public var isIgnored: @Sendable (String) -> Bool
    /// How many pictures go to the Imaging service at once, and how many such batches may be out at a time.
    public var batchSize: Int
    public var batchesAtOnce: Int

    public init(neverTouch: NeverTouch, minimumSize: Int64 = SimilarImageFinder.defaultMinimumSize,
                level: SimilarityLevel = .standard, cache: ImagePrintCache = ImagePrintCache(),
                isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }, batchSize: Int = 8,
                batchesAtOnce: Int = 2) {
        self.neverTouch = neverTouch
        self.minimumSize = minimumSize
        self.level = level
        self.cache = cache
        self.isIgnored = isIgnored
        self.batchSize = min(max(batchSize, 1), ImagingRequest.largestBatch)
        self.batchesAtOnce = max(batchesAtOnce, 1)
    }

    /// Looks through `roots` (the home folder when empty), each without leaving its volume, compares every picture
    /// found with every other, and groups those alike. `analyse` works out the prints of a batch the cache doesn't
    /// know, one for each candidate in order, nil where it couldn't; the Helper's asks the Imaging service. `progress`
    /// hears each folder and each batch, then what the groups would free. Stopped part of the way, it groups what it
    /// has read so far.
    public func scan(_ roots: [String] = [], now: Date = Date(),
                     progress: @escaping @Sendable (String, Int64) -> Void = { _, _ in },
                     shouldStop: @escaping @Sendable () -> Bool = { false },
                     analyse: @escaping Analyser) async -> SimilarImagesScan {
        let roots = (roots.isEmpty ? [neverTouch.home] : roots).map(NeverTouch.canonical)
        let found = candidates(roots, progress: progress, shouldStop: shouldStop)
        var stopped = found.stopped
        var prints: [(ImageCandidate, ImageAnalysis)] = []
        var unknown: [ImageCandidate] = []
        for candidate in found.candidates {
            if let known = cache.analysis(for: candidate.file.printKey) {
                prints.append((candidate, known))
            } else {
                unknown.append(candidate)
            }
        }

        // What the cache doesn't know, a batch at a time, a few batches at once.
        var read = 0, failed = 0
        if !stopped, !unknown.isEmpty {
            let batches = stride(from: 0, to: unknown.count, by: batchSize).map {
                Array(unknown[$0 ..< min($0 + batchSize, unknown.count)])
            }
            await withTaskGroup(of: [(ImageCandidate, ImageAnalysis?)].self) { group in
                var next = 0
                func send() {
                    let batch = batches[next]
                    next += 1
                    progress(batch[0].file.path, 0)
                    group.addTask {
                        let answers = await analyse(batch)
                        return answers.count == batch.count ? Array(zip(batch, answers)) : batch.map { ($0, nil) }
                    }
                }
                while next < min(batchesAtOnce, batches.count) { send() }
                while let done = await group.next() {
                    for (candidate, analysis) in done {
                        guard let analysis, analysis.revision == ImageAnalysis.revision, !analysis.vector.isEmpty else {
                            failed += 1
                            continue
                        }
                        read += 1
                        prints.append((candidate, analysis))
                        // Remembered only if the file didn't change while it was read.
                        if candidate.file.isUnchanged { cache.store(analysis, for: candidate.file.printKey) }
                    }
                    if shouldStop() {
                        stopped = true
                    } else if next < batches.count {
                        send()
                    }
                }
            }
        }

        let groups = group(prints)
        let gain = groups.reduce(0) { $0 + $1.frees }
        progress(roots.first ?? "", gain)
        return SimilarImagesScan(roots: roots, minimumSize: minimumSize, level: level, scannedAt: now, groups: groups,
                                 unreadable: Array(Set(found.unreadable)).sorted(), isPartial: stopped,
                                 picturesCompared: prints.count, picturesRead: read, picturesFailed: failed,
                                 compared: prints.map(\.0))
    }

    /// A scan grouped again at this finder's level, from the prints its cache remembers: nothing is looked through or
    /// read again. A picture whose print the cache has let go since is left out, and the scan says it's partial.
    public func regroup(_ scan: SimilarImagesScan) -> SimilarImagesScan {
        let prints = scan.compared.compactMap { candidate in
            cache.analysis(for: candidate.file.printKey).map { (candidate, $0) }
        }
        return SimilarImagesScan(roots: scan.roots, minimumSize: scan.minimumSize, level: level, scannedAt: scan.scannedAt,
                                 groups: group(prints), unreadable: scan.unreadable,
                                 isPartial: scan.isPartial || prints.count < scan.compared.count,
                                 picturesCompared: prints.count, picturesRead: 0, picturesFailed: scan.picturesFailed,
                                 compared: prints.map(\.0))
    }

    // MARK: Finding pictures

    /// What the walk found: every picture to compare, with what goes with it.
    struct Found {
        var candidates: [ImageCandidate] = []
        var unreadable: [String] = []
        var stopped = false
    }

    /// A file the walk saw that matters to Similar Images, whether or not it may go.
    struct Seen {
        let file: ImageFile
        let ext: String
        /// It may be read and moved: on this Mac, not locked, protected or left out by the person.
        let mayGo: Bool
    }

    /// Every picture of at least `minimumSize` in `roots`, with its RAW file or Live Photo movie, each picture once
    /// however many names it has.
    func candidates(_ roots: [String], progress: (String, Int64) -> Void = { _, _ in },
                    shouldStop: () -> Bool = { false }) -> Found {
        var found = Found()
        var byFolder: [String: [Seen]] = [:]
        var folders: [String] = []
        var seen: Set<FileID> = []
        for root in roots where !found.stopped {
            Walker().walk(root, unreadable: { found.unreadable.append($0) }) { item in
                if shouldStop() {
                    found.stopped = true
                    return .stop
                }
                switch item.kind {
                case .folder:
                    guard item.depth > 0 else { return .goOn }
                    if Clutter.leavesOut(item.path, home: neverTouch.home) || item.isDataless
                        || Clutter.isPackage(item.path) || Clutter.isProject(item.path)
                        || neverTouch.protectsEverything(in: item.path)
                        || isIgnored(item.path) { return .skipInside }
                    progress(item.path, 0)
                    return .goOn
                case .file:
                    let ext = (Clutter.name(item.path) as NSString).pathExtension.lowercased()
                    guard !Clutter.leavesOut(item.path, home: neverTouch.home) else { return .goOn }
                    guard Self.pictureExtensions.contains(ext) || Self.rawExtensions.contains(ext)
                        || Self.liveMovieExtensions.contains(ext) else { return .goOn }
                    // Another name for a file already found is the same picture.
                    guard seen.insert(FileID(item)).inserted, let status = FileStatus.of(item.path), status.isFile else {
                        return .goOn
                    }
                    let mayGo = !item.isDataless && !item.isProtected && neverTouch.reason(for: item.path) == nil
                        && !isIgnored(item.path)
                    let folder = (item.path as NSString).deletingLastPathComponent
                    if byFolder[folder] == nil { folders.append(folder) }
                    byFolder[folder, default: []].append(Seen(file: ImageFile(path: item.path, status: status), ext: ext,
                                                              mayGo: mayGo))
                    return .goOn
                case .link, .other:
                    return .goOn
                }
            }
        }
        for folder in folders { found.candidates += pair(byFolder[folder] ?? []) }
        return found
    }

    /// The pictures in one folder, each with what goes with it. Files with the same name but for their extension are
    /// taken together: a JPEG or HEIC with RAW files of its name takes them along, and a Live Photo's picture its
    /// movie. Where two such pictures share a name, which file belongs to which can't be told, so none goes with
    /// another. A picture that can't go, or whose RAW file or movie can't, is left out, as is one below the smallest
    /// size looked for (unless its RAW file is bigger). A movie alone is never offered.
    func pair(_ files: [Seen]) -> [ImageCandidate] {
        var byName: [String: [Seen]] = [:]
        var names: [String] = []
        for seen in files.sorted(by: { $0.file.path < $1.file.path }) {
            let name = (Clutter.name(seen.file.path) as NSString).deletingPathExtension.lowercased()
            if byName[name] == nil { names.append(name) }
            byName[name, default: []].append(seen)
        }
        var candidates: [ImageCandidate] = []
        func offer(_ picture: Seen, with companions: [(ImageCompanion.Kind, Seen)] = []) {
            let biggest = ([picture] + companions.filter { $0.0 == .raw }.map(\.1)).map(\.file.size).max() ?? 0
            guard picture.mayGo, companions.allSatisfy(\.1.mayGo), biggest >= minimumSize else { return }
            candidates.append(ImageCandidate(file: picture.file,
                                             companions: companions.map { ImageCompanion(kind: $0.0, file: $0.1.file) }))
        }
        for name in names {
            let same = byName[name] ?? []
            let paired = same.filter { Self.pairedExtensions.contains($0.ext) }
            let raws = same.filter { Self.rawExtensions.contains($0.ext) }
            let movies = same.filter { Self.liveMovieExtensions.contains($0.ext) }
            let others = same.filter { Self.pictureExtensions.contains($0.ext) && !Self.pairedExtensions.contains($0.ext) }
            for other in others { offer(other) }
            if paired.count == 1 {
                let companions = raws.map { (ImageCompanion.Kind.raw, $0) }
                    + (movies.count == 1 ? [(ImageCompanion.Kind.liveMovie, movies[0])] : [])
                offer(paired[0], with: companions)
            } else {
                for picture in paired + raws { offer(picture) }
            }
        }
        return candidates
    }

    // MARK: Grouping

    /// The groups among `prints`, most space to gain first.
    func group(_ prints: [(ImageCandidate, ImageAnalysis)]) -> [SimilarGroup] {
        // Only prints of the same length can be compared: those of the revision's usual length.
        var lengths: [Int: Int] = [:]
        for (_, analysis) in prints { lengths[analysis.vector.count, default: 0] += 1 }
        guard let length = lengths.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return [] }
        let prints = prints.filter { $0.1.vector.count == length }.sorted { $0.0.file.path < $1.0.file.path }
        let vectors = prints.map(\.1.vector)
        let facts = prints.map { KeepScore.Facts(ImagePrint(file: $0.0.file, analysis: $0.1)) }
        let neighbours = SimilarGrouping.neighbours(vectors, within: level.maximumDistance)
        var groups: [SimilarGroup] = []
        for members in SimilarGrouping.groups(neighbours: neighbours, facts: facts) {
            let kept = vectors[members[0]]
            let images = members.map { index in
                let (candidate, analysis) = prints[index]
                return SimilarImage(file: candidate.file, privateSize: CloneInfo.of(candidate.file.path)?.privateSize,
                                    companions: candidate.companions.map {
                                        ImageCompanion(kind: $0.kind, file: $0.file,
                                                       privateSize: CloneInfo.of($0.file.path)?.privateSize)
                                    },
                                    pixelWidth: analysis.pixelWidth, pixelHeight: analysis.pixelHeight,
                                    taken: analysis.taken, sharpness: analysis.sharpness,
                                    faceQuality: analysis.faceQuality, aesthetics: analysis.aesthetics,
                                    isUtility: analysis.isUtility,
                                    distance: index == members[0] ? 0 : SimilarGrouping.distance(kept, vectors[index]))
            }
            groups.append(SimilarGroup(id: 0, images: images, keepReason: KeepScore.reason(members.map { facts[$0] })))
        }
        groups.sort { ($0.frees, $1.images[0].path) > ($1.frees, $0.images[0].path) }
        for index in groups.indices { groups[index].id = index + 1 }
        return groups
    }
}
