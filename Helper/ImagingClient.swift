import Foundation
import os
import TidyPawsKit

/// Similar Images as the Helper runs it. The Helper finds the pictures and opens each one itself, read-only, never
/// through a link and never one that's only in iCloud, then hands the open files a batch at a time to the Imaging
/// service inside it, which does all the decoding in its sandbox. If the service stops part of the way through a batch
/// (a damaged picture can make it), each picture of that batch is tried again on its own, so one bad file costs only
/// itself; a batch it hasn't answered in time is given up and the service let go. The service is let go when a scan is
/// through, and leaves soon after.
nonisolated final class ImagingClient: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private let log = Logger(subsystem: TidyIdentifiers.helper, category: "Imaging")

    init() {}

    /// Looks through `roots` (the home folder when empty) for pictures that look alike, as `level` says, and groups
    /// them with the one best to keep first. Nothing is changed or ticked: what the person chooses goes to the Trash,
    /// with `SimilarImagesScan.trashRequests(for:)`. `cache` remembers prints between scans.
    @concurrent
    func scan(roots: [String], minimumSize: Int64 = SimilarImageFinder.defaultMinimumSize,
              level: SimilarityLevel = .standard, neverTouch: NeverTouch,
              isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }, cache: ImagePrintCache,
              progress: @escaping @Sendable (String, Int64) -> Void = { _, _ in },
              shouldStop: @escaping @Sendable () -> Bool = { false }) async -> SimilarImagesScan {
        let finder = SimilarImageFinder(neverTouch: neverTouch, minimumSize: minimumSize, level: level, cache: cache,
                                        isIgnored: isIgnored)
        let scan = await finder.scan(roots, progress: progress, shouldStop: shouldStop) { [self] batch in
            await analyse(batch)
        }
        close()
        return scan
    }

    /// Lets the service go: it leaves soon after.
    func close() {
        let closing = lock.withLock {
            defer { connection = nil }
            return connection
        }
        closing?.invalidate()
    }

    // MARK: Asking the service

    /// What the service makes of each picture in `batch`, in order: nil for one that couldn't be opened or read.
    func analyse(_ batch: [ImageCandidate]) async -> [ImageAnalysis?] {
        var answers = [ImageAnalysis?](repeating: nil, count: batch.count)
        let opened = batch.enumerated().compactMap { index, candidate in
            candidate.file.openForReading().map { (index: index, name: candidate.file.name, file: $0) }
        }
        guard !opened.isEmpty else { return answers }
        if let all = await send(opened.map(\.name), opened.map(\.file)) {
            for (slot, answer) in zip(opened, all) { answers[slot.index] = answer }
        } else if opened.count > 1 {
            // The service may have stopped on one of them: each again on its own.
            for slot in opened { answers[slot.index] = await send([slot.name], [slot.file])?.first ?? nil }
        }
        return answers
    }

    /// Hands `files` to the service and waits for its answer: nil if it stopped, or didn't answer in time.
    private func send(_ names: [String], _ files: [FileHandle]) async -> [ImageAnalysis?]? {
        let request = Wire.encode(ImagingRequest(names: names))
        let handed = Handed(files)
        let seconds = 30 + 10 * Double(files.count)
        return await withCheckedContinuation { continuation in
            let answer = Answer(continuation)
            let connection = connect()
            let id = ObjectIdentifier(connection)
            let proxy = connection.remoteObjectProxyWithErrorHandler { [log] error in
                log.error("The Imaging service didn’t answer: \(error.localizedDescription, privacy: .public)")
                answer.give(nil)
            }
            guard let service = proxy as? ImagingService else {
                answer.give(nil)
                return
            }
            service.describe(request, files: handed.files) { data in
                let reply = Wire.decode(ImagingReply.self, from: data)
                answer.give(reply?.error == nil && reply?.results.count == names.count ? reply?.results.map(\.analysis) : nil)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                // Stuck on a picture: let go of the service, so it leaves and the next batch starts it afresh.
                if answer.give(nil) {
                    log.error("The Imaging service took too long over \(names.count) pictures.")
                    drop(id)
                }
            }
        }
    }

    private func connect() -> NSXPCConnection {
        lock.withLock {
            if let connection { return connection }
            let new = NSXPCConnection(serviceName: ImagingNames.service)
            new.remoteObjectInterface = ImagingWire.interface()
            let id = ObjectIdentifier(new)
            // Gone for good (the service isn't there, or was let go): the next batch connects again.
            new.invalidationHandler = { [weak self] in
                guard let self else { return }
                lock.withLock { if let current = connection, ObjectIdentifier(current) == id { connection = nil } }
            }
            new.resume()
            connection = new
            return new
        }
    }

    /// Lets go of the connection `id` names, if it's still the one in use.
    private func drop(_ id: ObjectIdentifier) {
        let dropped = lock.withLock {
            guard let current = connection, ObjectIdentifier(current) == id else { return nil as NSXPCConnection? }
            connection = nil
            return current
        }
        dropped?.invalidate()
    }

    /// Open files, passed from one thread to another.
    private struct Handed: @unchecked Sendable {
        let files: [FileHandle]
        init(_ files: [FileHandle]) { self.files = files }
    }

    /// The one answer a message gets: from the service, its failure, or running out of time, whichever comes first.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[ImageAnalysis?]?, Never>?

        init(_ continuation: CheckedContinuation<[ImageAnalysis?]?, Never>) { self.continuation = continuation }

        /// Whether this was the answer, and not one already given.
        @discardableResult
        func give(_ value: [ImageAnalysis?]?) -> Bool {
            let waiting = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: value)
            return waiting != nil
        }
    }

    // MARK: Checking

    #if DEBUG
    /// Similar Images over `folder` at each step of the control, only looking, then the same again to see the cache
    /// at work, and a check that nothing in the folder changed. A line saying how it went; with `listing`, then each
    /// group found at the standard step.
    @concurrent
    static func selfCheck(folder: String, listing: Bool = false) async -> String {
        let folder = NeverTouch.canonical((folder as NSString).expandingTildeInPath)
        let environment = PathEnvironment.current()
        let neverTouch = NeverTouch(home: environment.home, extraFolders: environment.folders)
        let before = contents(of: folder)
        let client = ImagingClient()
        let cache = ImagePrintCache()
        let clock = ContinuousClock()
        var start = clock.now
        let first = await client.scan(roots: [folder], neverTouch: neverTouch, cache: cache)
        let firstTime = clock.now - start
        start = clock.now
        var steps: [SimilarityLevel: SimilarImagesScan] = [first.level: first]
        for level in SimilarityLevel.allCases where level != first.level {
            steps[level] = await client.scan(roots: [folder], level: level, neverTouch: neverTouch, cache: cache)
        }
        let againTime = (clock.now - start) / max(SimilarityLevel.allCases.count - 1, 1)
        let unchanged = contents(of: folder) == before

        func seconds(_ duration: Duration) -> String {
            String(format: "%.1f s", Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
        }
        let byStep = SimilarityLevel.allCases.compactMap { level in
            steps[level].map { scan in
                "\(level.title.lowercased()) \(scan.groups.count) (\(scan.groups.reduce(0) { $0 + $1.images.count }) pictures)"
            }
        }.joined(separator: ", ")
        let readAgain = steps.values.filter { $0.level != first.level }.reduce(0) { $0 + $1.picturesRead }
        var line = "Similar Images in \(folder): \(first.picturesCompared) pictures compared, \(first.picturesRead) read"
            + " and \(first.picturesFailed) unreadable in \(seconds(firstTime)); groups \(byStep);"
            + " \(Sizes.text(first.groups.reduce(0) { $0 + $1.frees })) to gain at \(first.level.title.lowercased());"
            + " looking again read \(readAgain) in \(seconds(againTime)) each;"
            + (first.isPartial ? " stopped part of the way;" : "")
            + (unchanged ? " nothing changed." : " FAILED: something in the folder changed while it looked.")
        guard listing else { return line }
        for group in first.groups {
            line += "\n  \(group.images.count) pictures, \(Sizes.text(group.frees)) to gain"
            for (index, image) in group.images.enumerated() {
                let detail = index == 0 ? group.keepReason.rawValue : String(format: "%.3f away", image.distance)
                let companions = image.companions.map { " + \($0.kind.title)" }.joined()
                line += "\n    \(image.name)\(companions)  [\(detail), sharpness \(String(format: "%.4f", image.sharpness))"
                    + "\(image.faceQuality.map { String(format: ", faces %.2f", $0) } ?? "")"
                    + "\(image.aesthetics.map { String(format: ", looks %.2f", $0) } ?? "")"
                    + "\(image.isUtility == true ? ", utility" : ""), \(image.pixelWidth)×\(image.pixelHeight)]"
            }
        }
        return line
    }

    /// Every file in `folder`, with its length and last change, to tell whether looking changed anything.
    private static func contents(of folder: String) -> [String: String] {
        var contents: [String: String] = [:]
        Walker().walk(folder) { item in
            contents[item.path] = "\(item.kind) \(item.allocated) \(item.modified.timeIntervalSince1970)"
            return .goOn
        }
        return contents
    }
    #endif
}
