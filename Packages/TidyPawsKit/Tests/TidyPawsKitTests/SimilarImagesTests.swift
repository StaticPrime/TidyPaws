import Foundation
import Testing
@testable import TidyPawsKit

/// Random numbers that come out the same every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A vector of length 1 pointing the way `values` does.
private func unit(_ values: [Float]) -> [Float] {
    let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return values.map { $0 / length }
}

/// A picture as a pretend Imaging service would describe it.
private func analysis(_ vector: [Float], sharpness: Double = 0.1, faces: Double? = nil, looks: Double? = nil,
                      utility: Bool? = nil, width: Int = 4000, height: Int = 3000) -> ImageAnalysis {
    ImageAnalysis(vector: vector, sharpness: sharpness, faceQuality: faces, aesthetics: looks, isUtility: utility,
                  pixelWidth: width, pixelHeight: height)
}

/// Counts what a pretend Imaging service was asked.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    func note(_ batch: [ImageCandidate]) { lock.withLock { paths += batch.map(\.file.path) } }
    var count: Int { lock.withLock { paths.count } }
}

@Suite("Similar Images")
struct SimilarImagesTests {
    // MARK: Grouping

    @Test("Comparing every print with every other in blocks finds exactly the close pairs")
    func blocks() {
        var random = Seeded(state: 7)
        // Clusters of close vectors among scattered ones, more than fit in one block.
        var vectors: [[Float]] = []
        for _ in 0 ..< 60 {
            let centre = (0 ..< 24).map { _ in Float.random(in: -1 ... 1, using: &random) }
            for _ in 0 ..< Int.random(in: 1 ... 8, using: &random) {
                vectors.append(ImageAnalysis.kept(centre.map { $0 + Float.random(in: -0.12 ... 0.12, using: &random) }))
            }
        }
        let found = SimilarGrouping.neighbours(vectors, within: 0.25, block: 64)
        var expected = [[Int]](repeating: [], count: vectors.count)
        for one in vectors.indices {
            for other in vectors.indices where other != one
                && SimilarGrouping.distance(vectors[one], vectors[other]) <= 0.25 { expected[one].append(other) }
        }
        #expect(vectors.count > 64 * 3)
        #expect(found.contains { !$0.isEmpty })
        // Products near the edge may round either way.
        let differences = zip(found, expected).filter { $0 != $1 }.count
        #expect(differences <= 2)
    }

    @Test("Groups form around the picture close to the most others, and a chain doesn't become one group")
    func chains() {
        // Each step a little round from the last: neighbours are close, those two steps apart aren't.
        let step: Float = 0.2
        let vectors = (0 ..< 6).map { index -> [Float] in
            let angle = Float(index) * step
            return [cos(angle), sin(angle), 0, 0]
        }
        let facts = vectors.indices.map {
            KeepScore.Facts(path: "/p/\($0).jpg", sharpness: 0.1, pixels: 100, size: 1000, modified: .distantPast)
        }
        let neighbours = SimilarGrouping.neighbours(vectors, within: 0.25)
        #expect(neighbours[0] == [1])
        #expect(neighbours[2] == [1, 3])
        let groups = SimilarGrouping.groups(neighbours: neighbours, facts: facts)
        #expect(groups.map { Set($0) } == [[0, 1, 2], [3, 4, 5]])

        // Three alike and two alike, apart from each other and from a picture alike to nothing.
        let alike = [unit([1, 0.15, 0, 0]), unit([1, 0, 0.15, 0]), unit([1, 0, 0, 0.15]), unit([0, 1, 0.15, 0]),
                     unit([0, 1, 0, 0.15]), unit([0, 0, 1, 1])]
        let some = alike.indices.map {
            KeepScore.Facts(path: "/q/\($0).jpg", sharpness: $0 == 2 ? 0.5 : 0.1, pixels: 100, size: 1000,
                            modified: .distantPast)
        }
        let found = SimilarGrouping.groups(neighbours: SimilarGrouping.neighbours(alike, within: 0.25), facts: some)
        #expect(found.map { Set($0) } == [[0, 1, 2], [3, 4]])
        // Best to keep first.
        #expect(found[0].first == 2)
        #expect(SimilarGrouping.groups(neighbours: SimilarGrouping.neighbours(alike, within: 0.12), facts: some).isEmpty)
    }

    @Test("Feature prints are kept at length 1 and half precision, and come back exactly as they went")
    func vectors() throws {
        let made = analysis([3, 4, 0, 0, 1e-3])
        let length = made.vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        #expect(abs(length - 1) < 1e-3)
        #expect(ImageAnalysis.kept(made.vector) == made.vector)
        let sent = try JSONEncoder().encode(made)
        #expect(try JSONDecoder().decode(ImageAnalysis.self, from: sent) == made)
        // Half precision: two bytes for each value, as base 64.
        let long = analysis((0 ..< 768).map { Float($0 % 7) - 3 })
        #expect(try JSONEncoder().encode(long).count < 2_400)
        #expect(analysis([0, 0]).vector.isEmpty)
    }

    @Test("The service's interface lets a list of open files across")
    func interface() {
        let classes = ImagingWire.interface().classes(for: #selector(ImagingService.describe(_:files:reply:)),
                                                      argumentIndex: 1, ofReply: false)
        #expect(classes.contains { ($0.base as AnyObject) === FileHandle.self })
        #expect(classes.contains { ($0.base as AnyObject) === NSArray.self })
    }

    // MARK: Best to keep

    @Test("The best to keep is the sharpest, the one whose faces came out best, the best looking or the most detailed")
    func bestToKeep() {
        func facts(_ path: String, sharpness: Double = 0.1, faces: Double? = nil, looks: Double? = nil,
                   utility: Bool? = nil, pixels: Int = 12_000_000, size: Int64 = 1_000_000,
                   modified: Date = .distantPast) -> KeepScore.Facts {
            KeepScore.Facts(path: path, sharpness: sharpness, faceQuality: faces, aesthetics: looks, isUtility: utility,
                            pixels: pixels, size: size, modified: modified)
        }
        func best(_ all: [KeepScore.Facts]) -> (String, KeepReason) {
            let order = KeepScore.ordered(Array(all.indices), facts: all).map { all[$0] }
            return (order[0].path, KeepScore.reason(order))
        }
        #expect(best([facts("a", sharpness: 0.1), facts("b", sharpness: 0.3)]) == ("b", .sharpest))
        #expect(best([facts("a", faces: 0.4), facts("b", faces: 0.8)]) == ("b", .bestFaces))
        #expect(best([facts("a"), facts("b", faces: 0.6)]) == ("b", .bestFaces))
        #expect(best([facts("a", looks: 0.5), facts("b", looks: -0.2)]) == ("a", .bestLooking))
        #expect(best([facts("a", pixels: 3_000_000), facts("b", pixels: 12_000_000)]) == ("b", .mostDetail))
        // Sharpness counts for more than faces.
        #expect(best([facts("a", sharpness: 0.4, faces: 0.5), facts("b", sharpness: 0.1, faces: 0.9)]).0 == "a")
        // A photo beats a screenshot of it.
        #expect(best([facts("a", utility: true), facts("b", utility: false)]) == ("b", .notAScreenshot))
        // Differences too small to see decide nothing: then the biggest file, then the oldest.
        #expect(best([facts("a", sharpness: 0.100, size: 900_000), facts("b", sharpness: 0.105, size: 1_000_000)])
            == ("b", .largest))
        #expect(best([facts("a", modified: Date(timeIntervalSince1970: 2)), facts("b", modified: Date(timeIntervalSince1970: 1))])
            == ("b", .oldest))
        #expect(KeepReason.sharpest.note == "Best to keep: the sharpest of these.")
    }

    // MARK: The cache

    @Test("A print worked out once is remembered by file and revision, kept and read back, and forgotten when full")
    func cache() throws {
        let cache = ImagePrintCache(limit: 4)
        let key = ImagePrintCache.Key(device: 1, inode: 2, size: 3, modified: 4)
        let print = analysis(unit([1, 2, 3]), sharpness: 0.2, faces: 0.7)
        cache.store(print, for: key)
        #expect(cache.analysis(for: key) == print)
        // Another revision's print is another print.
        #expect(cache.analysis(for: ImagePrintCache.Key(device: 1, inode: 2, size: 3, modified: 4, revision: 1)) == nil)
        #expect(cache.analysis(for: ImagePrintCache.Key(device: 1, inode: 2, size: 3, modified: 5)) == nil)

        let saved = try JSONEncoder().encode(cache.snapshot())
        let restored = ImagePrintCache(snapshot: try JSONDecoder().decode(ImagePrintCache.Snapshot.self, from: saved))
        #expect(restored.analysis(for: key) == print)
        // Prints made another way are forgotten.
        #expect(ImagePrintCache(snapshot: ImagePrintCache.Snapshot(recipe: 0, entries: cache.snapshot().entries)).count == 0)

        for inode in 10 ..< 14 { cache.store(print, for: ImagePrintCache.Key(device: 1, inode: UInt64(inode), size: 3, modified: 4)) }
        #expect(cache.count <= 4)
        #expect(cache.analysis(for: key) == nil)
    }

    // MARK: Finding pictures

    @Test("A RAW file goes with its JPEG and a Live Photo's movie with its picture, unless either can't go")
    func pairs() throws {
        let fixture = try Fixture()
        let trip = "Pictures/Trip/"
        for (name, bytes) in [("IMG_1.JPG", 150_000), ("IMG_1.CR2", 200_000), ("IMG_2.HEIC", 120_000), ("IMG_2.MOV", 50_000),
                              ("IMG_3.JPG", 150_000), ("IMG_3.HEIC", 150_000), ("IMG_4.PNG", 150_000), ("IMG_5.MOV", 500_000),
                              ("IMG_6.HEIC", 150_000), ("IMG_6.MOV", 50_000), ("IMG_7.CR2", 200_000), ("small.jpg", 50_000),
                              ("IMG_8.JPG", 60_000), ("IMG_8.DNG", 300_000), ("notes.txt", 200_000)] {
            try fixture.file(trip + name, bytes: bytes)
        }
        let finder = SimilarImageFinder(neverTouch: fixture.neverTouch, isIgnored: { $0.hasSuffix("IMG_6.MOV") })
        let found = finder.candidates([fixture.home])
        let byName = Dictionary(uniqueKeysWithValues: found.candidates.map {
            ($0.file.name, $0.companions.map { "\($0.kind.rawValue):\(Clutter.name($0.path))" })
        })
        #expect(byName == [
            "IMG_1.JPG": ["raw:IMG_1.CR2"],
            "IMG_2.HEIC": ["liveMovie:IMG_2.MOV"],
            // Two pictures of one name: which file is which can't be told.
            "IMG_3.JPG": [], "IMG_3.HEIC": [],
            "IMG_4.PNG": [],
            "IMG_7.CR2": [],
            // Small, but its RAW file isn't.
            "IMG_8.JPG": ["raw:IMG_8.DNG"],
        ])
        #expect(!found.stopped)
    }

    @Test("Never inside packages, Photos libraries or Git repositories, nor what's protected, locked or linked")
    func skips() throws {
        let fixture = try Fixture()
        let kept = try fixture.file("Pictures/a.jpg", bytes: 150_000)
        for place in ["Applications/Thing.app/Contents/Resources/a.jpg", "Pictures/Photos Library.photoslibrary/originals/a.jpg",
                      "Projects/repo/.git/a.jpg", "Projects/repo/Assets.xcassets/Icon.imageset/a.jpg",
                      "Library/Keychains/a.jpg", "Library/Application Support/PugglePhotos/a.jpg", ".Trash/a.jpg",
                      ".cache/thumbs/a.jpg", "Pictures/.hidden.jpg"] {
            try fixture.file(place, bytes: 150_000)
        }
        let locked = try fixture.file("Pictures/locked.jpg", bytes: 150_000)
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        #expect(symlink(kept, fixture.path("Pictures/link.jpg")) == 0)
        try fixture.folder("Desktop")
        #expect(link(kept, fixture.path("Desktop/same.jpg")) == 0)
        let found = SimilarImageFinder(neverTouch: fixture.neverTouch).candidates([fixture.home])
        #expect(found.candidates.count == 1)
        #expect([kept, fixture.path("Desktop/same.jpg")].contains(found.candidates.first?.file.path ?? ""))
    }

    @Test("A file is opened only if it's still what the scan saw, and never through a link")
    func opening() throws {
        let fixture = try Fixture()
        let path = try fixture.file("Pictures/a.jpg", bytes: 150_000)
        let file = try #require(SimilarImageFinder(neverTouch: fixture.neverTouch).candidates([fixture.home]).candidates.first?.file)
        let handle = try #require(file.openForReading())
        #expect(try handle.read(upToCount: 16)?.count == 16)
        #expect(file.isUnchanged)

        #expect(symlink(path, fixture.path("Pictures/link.jpg")) == 0)
        var linked = file
        linked.path = fixture.path("Pictures/link.jpg")
        #expect(linked.openForReading() == nil)

        try fixture.age(path, 60)
        #expect(file.openForReading() == nil)
        #expect(!file.isUnchanged)
    }

    // MARK: Scanning

    /// Pictures whose pretend prints put them in two sets alike, and one picture alike to nothing.
    private func pictures(_ fixture: Fixture) throws {
        for (name, bytes) in [("a1.jpg", 150_000), ("a2.jpg", 150_000), ("a3.jpg", 150_000), ("IMG_9.HEIC", 150_000),
                              ("IMG_9.MOV", 400_000), ("b1.png", 200_000), ("b2.png", 150_000), ("c.jpg", 150_000),
                              ("broken.jpg", 150_000)] {
            try fixture.file("Pictures/" + name, bytes: bytes)
        }
    }

    /// Which way each picture leans from the middle of its set.
    private static let offsets = ["a1.jpg": 0, "a2.jpg": 1, "a3.jpg": 2, "IMG_9.HEIC": 3, "b1.png": 4, "b2.png": 5, "c.jpg": 6]

    /// What a pretend Imaging service makes of the pictures above: the first letter of a name says which set it's in.
    private func pretend(_ asked: Asked) -> SimilarImageFinder.Analyser {
        { batch in
            asked.note(batch)
            return batch.map { candidate in
                let name = candidate.file.name
                guard name != "broken.jpg" else { return nil }
                var vector = [Float](repeating: 0, count: 16)
                vector[name.hasPrefix("b") ? 1 : name.hasPrefix("c") ? 2 : 0] = 1
                vector[4 + (Self.offsets[name] ?? 0)] = 0.15
                return analysis(vector, sharpness: name == "a2.jpg" ? 0.3 : 0.1)
            }
        }
    }

    @Test("Pictures alike are grouped with the best to keep first, nothing ticked, and what goes with each goes too")
    func scan() async throws {
        let fixture = try Fixture()
        try pictures(fixture)
        let asked = Asked()
        let cache = ImagePrintCache()
        let finder = SimilarImageFinder(neverTouch: fixture.neverTouch, cache: cache, batchSize: 3)
        let scan = await finder.scan(analyse: pretend(asked))
        #expect(asked.count == 8)
        #expect(scan.picturesCompared == 7)
        #expect(scan.picturesRead == 7)
        #expect(scan.picturesFailed == 1)
        #expect(scan.level == .nearlyIdentical)
        #expect(!scan.isPartial)
        #expect(scan.groups.count == 2)
        let first = try #require(scan.groups.first)
        #expect(first.images.first?.name == "a2.jpg")
        #expect(Set(first.images.map(\.name)) == ["a1.jpg", "a2.jpg", "a3.jpg", "IMG_9.HEIC"])
        #expect(scan.groups[1].images.map(\.name) == ["b1.png", "b2.png"])
        #expect(first.keepReason == .sharpest)
        #expect(first.images[0].distance == 0)
        #expect(first.images.dropFirst().allSatisfy { $0.distance > 0.1 && $0.distance <= 0.25 })
        #expect(scan.groups[1].keepReason == .largest)

        let groups = scan.resultGroups()
        #expect(groups.map(\.id) == ["similar-1", "similar-2"])
        #expect(groups.allSatisfy { $0.removal == .trash && !$0.needsAdmin })
        #expect(groups.flatMap(\.items).allSatisfy { !$0.selected })
        let items = groups[0].items
        #expect(items[0].name == "a2.jpg")
        #expect(items[0].note == "Best to keep: the sharpest of these.")
        #expect(items[0].id == "similar-1:" + fixture.path("Pictures/a2.jpg"))
        let live = try #require(items.first { $0.name == "IMG_9.HEIC" })
        #expect(live.files == 2)
        #expect(live.bytes >= 550_000)
        #expect(live.note == "Its Live Photo movie goes with it.")
        #expect(groups[0].description.contains("Live Photo movie"))
        #expect(scan.trashRequests(for: live.path).map(\.path) == [live.path, fixture.path("Pictures/IMG_9.MOV")])
        #expect(scan.trashRequests(for: live.path).allSatisfy { $0.removal == .trash && $0.inode != nil })
        #expect(scan.trashRequests(for: fixture.path("Pictures/c.jpg")).isEmpty)

        // Nothing changed, so nothing stops it going; once its movie changes, none of it goes.
        let image = try #require(scan.image(at: live.path))
        #expect(image.reasonToLeave == nil)
        try fixture.age(fixture.path("Pictures/IMG_9.MOV"), 60)
        #expect(image.reasonToLeave?.contains("Live Photo movie") == true)

        let sent = try JSONDecoder().decode(SimilarImagesScan.self, from: JSONEncoder().encode(scan))
        #expect(sent == scan)
    }

    @Test("A picture whose print is remembered isn't read again, and the steps of the control group more or less")
    func remembered() async throws {
        let fixture = try Fixture()
        try pictures(fixture)
        let asked = Asked()
        let cache = ImagePrintCache()
        _ = await SimilarImageFinder(neverTouch: fixture.neverTouch, cache: cache).scan(analyse: pretend(asked))
        #expect(asked.count == 8)
        #expect(cache.count == 7)

        let again = await SimilarImageFinder(neverTouch: fixture.neverTouch, level: .identical, cache: cache)
            .scan(analyse: pretend(asked))
        // Only the picture that couldn't be read is asked about again.
        #expect(asked.count == 9)
        #expect(again.picturesRead == 0)
        #expect(again.groups.isEmpty)
        let similar = await SimilarImageFinder(neverTouch: fixture.neverTouch, level: .similar, cache: cache)
            .scan(analyse: pretend(asked))
        #expect(similar.groups.count == 2)

        try fixture.age(fixture.path("Pictures/a1.jpg"), 60)
        let changed = await SimilarImageFinder(neverTouch: fixture.neverTouch, cache: cache).scan(analyse: pretend(asked))
        #expect(changed.picturesRead == 1)
    }

    @Test("A scan groups again at another step from remembered prints, reading nothing and looking nowhere")
    func regrouping() async throws {
        let fixture = try Fixture()
        try pictures(fixture)
        let asked = Asked()
        let cache = ImagePrintCache()
        let first = await SimilarImageFinder(neverTouch: fixture.neverTouch, cache: cache).scan(analyse: pretend(asked))
        let read = asked.count
        #expect(first.compared.count == first.picturesCompared)

        let similar = SimilarImageFinder(neverTouch: fixture.neverTouch, level: .similar, cache: cache).regroup(first)
        let scanned = await SimilarImageFinder(neverTouch: fixture.neverTouch, level: .similar, cache: ImagePrintCache())
            .scan(analyse: pretend(Asked()))
        #expect(asked.count == read)
        #expect(similar.level == .similar)
        #expect(similar.groups.map { $0.images.map(\.path) } == scanned.groups.map { $0.images.map(\.path) })
        #expect(similar.scannedAt == first.scannedAt)
        #expect(!similar.isPartial)
        let identical = SimilarImageFinder(neverTouch: fixture.neverTouch, level: .identical, cache: cache).regroup(first)
        #expect(identical.groups.isEmpty)

        // A print the cache has let go of leaves its picture out, and says so.
        let forgetful = SimilarImageFinder(neverTouch: fixture.neverTouch, level: .similar, cache: ImagePrintCache())
            .regroup(first)
        #expect(forgetful.groups.isEmpty)
        #expect(forgetful.isPartial)
    }

    @Test("A chosen picture goes to the Trash with its Live Photo movie, only while a picture of its set stays")
    func removing() async throws {
        let fixture = try Fixture()
        try pictures(fixture)
        let scan = await SimilarImageFinder(neverTouch: fixture.neverTouch).scan(analyse: pretend(Asked()))
        let found = ToolResults(tool: .similarImages, scannedAt: scan.scannedAt, groups: scan.resultGroups())
        let set = try #require(found.groups.first)
        let id = Dictionary(uniqueKeysWithValues: set.items.map { ($0.name, $0.id) })
        let removal = ClutterRemoval(remover: fixture.remover(), keepBoth: KeepBoth(neverTouch: fixture.neverTouch))

        // Every picture of the set chosen: none goes.
        var report = try removal.remove(found, chosen: set.items.map(\.id), similar: scan, ledger: nil)
        #expect(report.trashedItems == 0)
        #expect(report.skipped.allSatisfy { $0.reason == ClutterRemoval.everyPictureReason })
        // Without the scan that found them, what goes with each isn't known: nothing goes.
        report = try removal.remove(found, chosen: [id["IMG_9.HEIC"]!], ledger: nil)
        #expect(report.trashedItems == 0)
        #expect(report.skipped.first?.reason == ClutterRemoval.unscannedReason)

        let ledger = try Ledger(file: nil)
        report = try removal.remove(found, chosen: [id["IMG_9.HEIC"]!, id["a1.jpg"]!], similar: scan, ledger: ledger)
        #expect(report.trashedItems == 3)
        #expect(!fixture.exists("Pictures/IMG_9.HEIC"))
        #expect(!fixture.exists("Pictures/IMG_9.MOV"))
        #expect(!fixture.exists("Pictures/a1.jpg"))
        #expect(fixture.exists("Pictures/a2.jpg"))
        let entry = try #require(try ledger.page().entries.first)
        #expect(Set(entry.trashed.map(\.original)) == Set(["IMG_9.HEIC", "IMG_9.MOV", "a1.jpg"].map { fixture.path("Pictures/" + $0) }))

        // The picture that stays is gone now: the rest stay.
        try FileManager.default.removeItem(atPath: fixture.path("Pictures/a2.jpg"))
        report = try removal.remove(found, chosen: [id["a3.jpg"]!], similar: scan, ledger: nil)
        #expect(report.trashedItems == 0)
        #expect(fixture.exists("Pictures/a3.jpg"))
    }

    @Test("Stopped part of the way, it groups what it has read and says it's partial")
    func stopping() async throws {
        let fixture = try Fixture()
        try pictures(fixture)
        let asked = Asked()
        let finder = SimilarImageFinder(neverTouch: fixture.neverTouch, batchSize: 2, batchesAtOnce: 1)
        let scan = await finder.scan(shouldStop: { asked.count >= 2 }, analyse: pretend(asked))
        #expect(scan.isPartial)
        #expect(asked.count == 2)
        #expect(scan.picturesCompared <= 2)
    }
}
