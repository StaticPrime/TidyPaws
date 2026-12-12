import Foundation

/// How clearing went.
public struct PrivacyOutcome: Codable, Sendable, Equatable {
    /// About how much space was freed: by what was deleted, emptied, and what databases shrank by.
    public var freed: Int64 = 0
    public var removedFiles = 0
    /// Entries taken out of databases.
    public var rowsRemoved = 0
    public var emptiedFiles = 0
    /// What was run, in order.
    public var commands: [ToolCommand] = []
    /// The finds that were cleared with nothing left.
    public var cleared: [PrivacyFind.ID] = []
    /// What was left, and why.
    public var skipped: [Skip] = []

    public init() {}
}

/// Clears what the person chose of Privacy's finds. Each profile's browser has to be quit, which is checked again
/// right before its turn; what each category clears is found again on disk, and only what's both found now and was
/// offered is cleared, after the never-touch lists. Files and folders are deleted by the Remover; rows are taken out of
/// databases with SQLite; macOS's own programs are run through the runner.
public struct PrivacyCleaner: Sendable {
    public var remover: Remover
    public var runner: CommandRunner
    /// Whether an app is open, by bundle ID.
    public var isRunning: @Sendable (String) -> Bool

    public init(remover: Remover, runner: CommandRunner,
                isRunning: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.remover = remover
        self.runner = runner
        self.isRunning = isRunning
    }

    var home: String { remover.neverTouch.home }
    var scanner: PrivacyScanner { PrivacyScanner(home: home, isRunning: isRunning) }
    var never: PrivacyNeverTouch { PrivacyNeverTouch(home: home) }

    static let goneReason = "It’s no longer there."
    static let offeredReason = "Privacy doesn’t offer it now, so it was left."
    static func openReason(_ browser: String) -> String {
        "\(browser) is open, so nothing of it was changed. Quit \(browser) and clear it again."
    }

    /// Clears these finds: each profile's in turn, then macOS's. `progress` hears each place as it's cleared, with
    /// what's been freed so far.
    public func clean(_ finds: [PrivacyFind], progress: (String, Int64) -> Void = { _, _ in },
                      shouldStop: () -> Bool = { false }) -> PrivacyOutcome {
        var outcome = PrivacyOutcome()
        var seen = Set<String>()
        var groups: [(profile: BrowserProfile?, finds: [PrivacyFind])] = []
        for find in finds where seen.insert(find.id).inserted {
            if let index = groups.firstIndex(where: { $0.profile?.path == find.profile?.path }) {
                groups[index].finds.append(find)
            } else {
                groups.append((find.profile, [find]))
            }
        }
        // Browsers' first, so macOS's commands run once the browsers' files are gone.
        groups.sort { ($0.profile == nil ? 1 : 0) < ($1.profile == nil ? 1 : 0) }
        let scanner = scanner
        let profiles = groups.contains { $0.profile != nil } ? scanner.browsers() : []
        for group in groups {
            if shouldStop() { break }
            let ordered = group.finds.sorted { a, b in
                (PrivacyCategory.allCases.firstIndex(of: a.category) ?? 0)
                    < (PrivacyCategory.allCases.firstIndex(of: b.category) ?? 0)
            }
            var profile: BrowserProfile?
            if let given = group.profile {
                // Only a profile found afresh, of the same browser, in the same place.
                guard let found = profiles.first(where: { $0.path == given.path && $0.browserID == given.browserID }) else {
                    outcome.skipped += ordered.map { _ in Skip(path: given.path, reason: Self.goneReason) }
                    continue
                }
                // Asked again right before: the browser may have been opened since the scan.
                if let open = scanner.blockedBy(found) {
                    outcome.skipped += ordered.map { _ in Skip(path: found.path, reason: Self.openReason(open)) }
                    continue
                }
                profile = found
            }
            var done: Set<PrivacyCategory> = []
            for find in ordered {
                if shouldStop() { break }
                let before = outcome.skipped.count
                clear(find, in: profile, done: done, scanner: scanner, into: &outcome, progress: progress,
                      shouldStop: shouldStop)
                // One cut short by Stop isn't counted as cleared.
                if outcome.skipped.count == before, !shouldStop() {
                    done.insert(find.category)
                    outcome.cleared.append(find.id)
                }
            }
        }
        return outcome
    }

    private func clear(_ find: PrivacyFind, in profile: BrowserProfile?, done: Set<PrivacyCategory>,
                       scanner: PrivacyScanner, into outcome: inout PrivacyOutcome, progress: (String, Int64) -> Void,
                       shouldStop: () -> Bool) {
        let category = find.category
        guard category.family == profile?.family else {
            outcome.skipped.append(Skip(path: find.paths.first ?? find.id, reason: Self.offeredReason))
            return
        }
        // History goes as a whole file in Chromium, and takes downloads' entries in Firefox: both take the list of
        // downloads with them.
        if category == .chromiumDownloads, done.contains(.chromiumHistory) { return }
        if category == .firefoxDownloads, done.contains(.firefoxHistory) { return }

        let fresh = scanner.targets(for: category, in: profile)
        var targets: [PrivacyTarget] = []
        if category.kind != .command {
            let offered = find.paths.map(NeverTouch.canonical)
            let found = Dictionary(fresh.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            for path in offered {
                if let target = found[path] {
                    targets.append(target)
                } else {
                    let reason = Walker.Item.at(path) == nil ? Self.goneReason : Self.offeredReason
                    outcome.skipped.append(Skip(path: path, reason: reason))
                }
            }
            // A database's -journal, -wal and -shm files go with it, whether or not they were there at the scan.
            if category.kind == .files {
                let chosen = Set(targets.map(\.path))
                targets += fresh.filter { target in
                    !chosen.contains(target.path) && PrivacyDisk.companions.contains { suffix in
                        target.path.hasSuffix(suffix) && chosen.contains(String(target.path.dropLast(suffix.count)))
                    }
                }
            }
        }
        for target in targets {
            if shouldStop() { return }
            if let reason = never.reason(for: target.path, within: target.root, whole: category.kind != .rows) {
                outcome.skipped.append(Skip(path: target.path, reason: reason))
                continue
            }
            progress(target.path, outcome.freed)
            switch category.kind {
            case .files:
                delete(target, into: &outcome, shouldStop: shouldStop)
            case .rows:
                clearRows(category, in: profile, database: target.path, into: &outcome)
            case .emptied:
                empty(target.path, into: &outcome)
            case .command:
                break
            }
        }
        for step in category.commands {
            if shouldStop() { return }
            outcome.commands.append(step.command)
            let result = runner.run(step.command)
            if !result.succeeded, !step.mayFail {
                let why = result.timedOut ? "it took too long and was stopped" : result.lastLine ?? "it didn’t say why"
                outcome.skipped.append(Skip(path: step.command.shown, reason: "It didn’t finish: \(why)."))
            }
        }
    }

    /// Deletes a file or folder, or what's in a folder, through the Remover, which checks it once more.
    private func delete(_ target: PrivacyTarget, into outcome: inout PrivacyOutcome, shouldStop: () -> Bool) {
        if target.scope == .contents, let inside = never.firstProtected(inside: target.path) {
            let name = (inside as NSString).lastPathComponent
            outcome.skipped.append(Skip(path: target.path, reason: "It holds \(name), which Privacy never removes."))
            return
        }
        let request = Remover.Request(path: target.path, scope: target.scope, removal: .delete)
        let removed = remover.remove(request, shouldStop: shouldStop)
        outcome.freed += removed.freed
        outcome.removedFiles += removed.removedFiles
        outcome.skipped += removed.skipped
    }

    /// Takes the category's rows out of the database.
    private func clearRows(_ category: PrivacyCategory, in profile: BrowserProfile?, database path: String,
                           into outcome: inout PrivacyOutcome) {
        do {
            let result: (rows: Int, freed: Int64)
            switch category {
            case .chromiumDownloads:
                result = try PrivacyDatabase.clear(path, count: { try $0.integer("SELECT COUNT(*) FROM downloads") }) {
                    if $0.hasTable("downloads_url_chains") { try $0.execute("DELETE FROM downloads_url_chains") }
                    try $0.execute("DELETE FROM downloads")
                }
            case .firefoxHistory:
                result = try PrivacyDatabase.clear(path, count: FirefoxPlaces.visits, work: FirefoxPlaces.clearHistory)
            case .firefoxDownloads:
                result = try PrivacyDatabase.clear(path, count: FirefoxPlaces.downloads,
                                                   work: FirefoxPlaces.clearDownloads)
            case .firefoxIcons:
                // Bookmarks are read as Firefox left them, -wal and all, now it's quit.
                let places = (path as NSString).deletingLastPathComponent + "/places.sqlite"
                guard let reading = PrivacyDatabase.reading(places, immutable: false) else {
                    throw PrivacyDatabaseError("Firefox’s bookmarks couldn’t be read, so their icons couldn’t be told "
                                               + "apart, and every icon was left.")
                }
                let keep = try FirefoxPlaces.bookmarked(reading)
                result = try PrivacyDatabase.clear(path, count: { try FirefoxPlaces.icons($0, keeping: keep) }) {
                    try FirefoxPlaces.clearIcons($0, keeping: keep)
                }
            case .downloadLog:
                let events = "SELECT COUNT(*) FROM LSQuarantineEvent"
                result = try PrivacyDatabase.clear(path, count: { try $0.integer(events) }) {
                    try $0.execute("DELETE FROM LSQuarantineEvent")
                }
            default:
                throw PrivacyDatabaseError(Self.offeredReason)
            }
            outcome.rowsRemoved += result.rows
            outcome.freed += result.freed
        } catch {
            outcome.skipped.append(Skip(path: path, reason: error.localizedDescription))
        }
    }

    /// Empties a file, keeping it: shell histories, which TidyPaws' own never-touch list keeps from being removed, so
    /// only this opt-in, which never deletes them, reaches them. Only a plain file of the person's own is emptied,
    /// never through a link.
    private func empty(_ path: String, into outcome: inout PrivacyOutcome) {
        guard let item = Walker.Item.at(path), item.kind == .file else {
            outcome.skipped.append(Skip(path: path, reason: Self.goneReason))
            return
        }
        let descriptor = open(path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            outcome.skipped.append(Skip(path: path, reason: String(cString: strerror(errno))))
            return
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_dev == item.device, info.st_ino == item.inode,
              info.st_uid == getuid() else {
            outcome.skipped.append(Skip(path: path, reason: Remover.changedReason))
            return
        }
        guard ftruncate(descriptor, 0) == 0 else {
            outcome.skipped.append(Skip(path: path, reason: String(cString: strerror(errno))))
            return
        }
        outcome.freed += item.allocated
        outcome.emptiedFiles += 1
    }
}
