import Foundation

/// What the last check for app updates found: each update on offer, the App Store's apps (which the App Store updates)
/// and what Apple said of them, and the apps whose own feed couldn't be read.
public struct AppUpdates: Codable, Sendable, Equatable {
    /// An app whose updates couldn't be checked, and why.
    public struct Problem: Codable, Sendable, Equatable {
        public var appPath: String
        public var reason: String

        public init(appPath: String, reason: String) {
            self.appPath = appPath
            self.reason = reason
        }

        public var appName: String { ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    public var checkedAt: Date
    /// Every app looked at.
    public var looked: Int
    /// The updates on offer, by app name.
    public var candidates: [UpdateCandidate]
    /// The App Store's apps, by path: it updates them. Those Apple says have a newer version are among `candidates`.
    public var appStoreApps: [String]
    /// What Apple said about the App Store's apps; nil when it wasn't asked, as Settings ▸ General can choose.
    public var appStore: AppStoreAnswer?
    public var problems: [Problem]
    /// Why Homebrew's catalog couldn't be read, when it couldn't: then only apps with a feed of their own were checked.
    public var catalogProblem: String?
    /// The check was stopped before it was through.
    public var isPartial: Bool

    public init(checkedAt: Date = Date(), looked: Int = 0, candidates: [UpdateCandidate] = [], appStoreApps: [String] = [],
                appStore: AppStoreAnswer? = nil, problems: [Problem] = [], catalogProblem: String? = nil,
                isPartial: Bool = false) {
        self.checkedAt = checkedAt
        self.looked = looked
        self.candidates = candidates
        self.appStoreApps = appStoreApps
        self.appStore = appStore
        self.problems = problems
        self.catalogProblem = catalogProblem
        self.isPartial = isPartial
    }

    public func candidate(_ appPath: String) -> UpdateCandidate? { candidates.first { $0.appPath == appPath } }

    /// The updates TidyPaws can install itself, or have Homebrew install: not those an app or the App Store installs.
    public var installable: [UpdateCandidate] {
        candidates.filter { $0.source != .updatesItself && $0.source != .appStore && InstallPlan.problem(for: $0) == nil }
    }
}

/// How installing one app's update went.
public struct UpdateOutcome: Codable, Sendable, Equatable {
    public var appPath: String
    /// The version that's in now, when it went in.
    public var version: String?
    /// What went wrong; nil when the update is in, or was handed to the App Store, the app itself or Installer.
    public var problem: String?

    public init(appPath: String, version: String? = nil, problem: String? = nil) {
        self.appPath = appPath
        self.version = version
        self.problem = problem
    }
}

/// What installing updates did, for Activity: each app updated, and why each other wasn't updated here, whether it
/// failed or another took it from there.
public enum UpdateActivity {
    static let stoppedReason = "Updating was stopped before its turn."
    static let appStoreReason = "The App Store installs it."
    static let itselfReason = "It updates itself, now that it’s open."
    static let installerReason = "Installer finishes it."

    /// `done` pairs each update tried with how it went; those chosen but never tried were stopped before their turn.
    public static func report(chosen: [UpdateCandidate], done: [UpdateOutcome]) -> CleanReport {
        var report = CleanReport(tools: [.updater])
        let outcomes = Dictionary(done.map { ($0.appPath, $0) }, uniquingKeysWith: { _, last in last })
        for candidate in chosen {
            guard let outcome = outcomes[candidate.appPath] else {
                report.skipped.append(Skip(path: candidate.appName, reason: stoppedReason))
                continue
            }
            if let problem = outcome.problem {
                report.skipped.append(Skip(path: candidate.appName, reason: problem))
            } else if outcome.version == nil {
                let reason = switch candidate.source {
                case .appStore: appStoreReason
                case .updatesItself: itselfReason
                case .cask, .sparkle: installerReason
                }
                report.skipped.append(Skip(path: candidate.appName, reason: reason))
            }
        }
        return report
    }
}

/// Checks every app for updates, online: Homebrew's catalog at most once a day, the Sparkle feed of each app that
/// names one, a few at a time, and, when it's given a lookup, Apple about the App Store's apps. Nothing else about the
/// Mac is sent: each feed gets the plain request the app's own updater makes, the catalog is the same file for
/// everyone, and Apple is told only which App Store apps these are.
public struct UpdateChecker: Sendable {
    public var catalogStore: CaskCatalogStore
    public var appcasts: AppcastFetcher
    /// Asks Apple about the App Store's apps; nil to leave them to the App Store unasked.
    public var appStore: AppStoreLookup?
    public var system: String
    public var isAppleSilicon: Bool
    public var caskPrefixes: [String]
    /// How many feeds are read at once.
    public var width: Int

    public init(catalogStore: CaskCatalogStore, appcasts: AppcastFetcher = AppcastFetcher(),
                appStore: AppStoreLookup? = nil, system: String = UpdateFinder.systemVersion,
                isAppleSilicon: Bool = UpdateFinder.isAppleSilicon, caskPrefixes: [String] = CaskCatalog.prefixes,
                width: Int = 6) {
        self.catalogStore = catalogStore
        self.appcasts = appcasts
        self.appStore = appStore
        self.system = system
        self.isAppleSilicon = isAppleSilicon
        self.caskPrefixes = caskPrefixes
        self.width = width
    }

    /// Reads each app's bundle at these paths: what the Updater compares.
    public static func apps(at paths: [String]) -> [UpdatableApp] { paths.compactMap(UpdatableApp.read) }

    /// Checks `apps`, telling `progress` the app whose feed it's reading and how many are done.
    public func check(_ apps: [UpdatableApp], now: Date = Date(), progress: @Sendable (String, Int) -> Void = { _, _ in },
                      shouldStop: @Sendable () -> Bool = { false }) async -> AppUpdates {
        var updates = AppUpdates(checkedAt: now, looked: apps.count)
        let storeApps = apps.filter(\.isFromAppStore)
        updates.appStoreApps = storeApps.map(\.path).sorted()
        let others = apps.filter { !$0.isFromAppStore }
        var catalog: CaskCatalog?
        do {
            catalog = try await catalogStore.catalog()
        } catch {
            updates.catalogProblem = "Homebrew’s list of apps couldn’t be read (\(Self.words(for: error))), so only apps with an update feed of their own were checked."
        }
        // Each app with a feed of its own, a few at a time.
        let feeds = others.filter { $0.feed != nil }
        var appcasts: [String: Appcast] = [:]
        var done = 0
        await withTaskGroup(of: (String, Result<Appcast, Error>).self) { group in
            var next = 0
            func add() {
                guard next < feeds.count, !shouldStop(), let feed = feeds[next].feed else { return }
                let app = feeds[next]
                next += 1
                group.addTask { [fetcher = self.appcasts] in
                    do { return (app.path, .success(try await fetcher.appcast(for: feed))) } catch { return (app.path, .failure(error)) }
                }
            }
            for _ in 0 ..< max(1, width) { add() }
            for await (path, result) in group {
                done += 1
                progress(path, done)
                switch result {
                case let .success(appcast): appcasts[path] = appcast
                case let .failure(error): updates.problems.append(AppUpdates.Problem(appPath: path, reason: Self.words(for: error)))
                }
                add()
            }
        }
        for app in others {
            if app.feed != nil, appcasts[app.path] == nil { continue }
            if let candidate = UpdateFinder.candidate(for: app, appcast: appcasts[app.path], catalog: catalog, system: system,
                                                      isAppleSilicon: isAppleSilicon, caskPrefixes: caskPrefixes) {
                updates.candidates.append(candidate)
            }
        }
        if let appStore, !storeApps.isEmpty, !shouldStop() {
            let answer = await Self.ask(appStore, about: storeApps, system: system)
            updates.candidates += answer.candidates
            updates.appStore = answer.answer
        }
        updates.candidates.sort { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
        updates.problems.sort { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
        updates.isPartial = shouldStop()
        return updates
    }

    /// Asks Apple about the App Store's apps, in one request for every hundred: the updates it has for them as Mac
    /// apps, and which it said nothing about.
    static func ask(_ lookup: AppStoreLookup, about apps: [UpdatableApp],
                    system: String) async -> (candidates: [UpdateCandidate], answer: AppStoreAnswer) {
        let releases: [String: AppStoreLookup.Release]
        do {
            releases = try await lookup.releases(for: apps.map(\.bundleID))
        } catch {
            return ([], AppStoreAnswer(problem: "Apple couldn’t be asked about the App Store’s apps (\(words(for: error))), so the App Store’s own Updates page is the place to look."))
        }
        var candidates: [UpdateCandidate] = []
        var answer = AppStoreAnswer()
        for app in apps {
            guard let release = releases[app.bundleID.lowercased()] else {
                answer.unanswered.append(app.path)
                continue
            }
            if let candidate = UpdateFinder.candidate(for: app, release: release, system: system) { candidates.append(candidate) }
        }
        answer.unanswered.sort()
        return (candidates, answer)
    }

    /// An error in a few plain words.
    static func words(for error: Error) -> String {
        if let problem = error as? FetchProblem { return problem.description }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return "the Mac isn’t online"
            case .timedOut: return "it took too long to answer"
            case .cannotFindHost, .dnsLookupFailed: return "its server couldn’t be found"
            case .serverCertificateUntrusted, .secureConnectionFailed: return "its server’s certificate isn’t trusted"
            default: return "it couldn’t be reached"
            }
        }
        return "it couldn’t be read"
    }
}

/// Carries out an install plan's steps in order, stopping at the first that fails, then its clean-up whatever
/// happened. Each step is checked as it goes: nothing is opened before the download is, and nothing replaces the app
/// until the new copy is signed by the same developer as the installed one.
public struct UpdateRunner: Sendable {
    public var runner: CommandRunner
    /// Asks the app with this bundle ID to quit, and says whether it did.
    public var quit: @Sendable (String) async -> Bool
    /// Moves to the Trash, saying where it went.
    public var trash: @Sendable (URL) throws -> URL?
    /// Why the app at the first path mustn't replace the one at the second; nil when it may.
    public var checkSigning: @Sendable (String, String) -> SigningProblem?
    /// The team that signed the app at a path.
    public var team: @Sendable (String) -> String?

    public init(runner: CommandRunner, quit: @escaping @Sendable (String) async -> Bool,
                trash: @escaping @Sendable (URL) throws -> URL? = { try Remover.moveToTrash($0) },
                checkSigning: @escaping @Sendable (String, String) -> SigningProblem? = {
                    CodeSignatureCheck.check(newApp: $0, against: $1)
                },
                team: @escaping @Sendable (String) -> String? = { CodeSignatureCheck.identity(of: $0)?.teamID }) {
        self.runner = runner
        self.quit = quit
        self.trash = trash
        self.checkSigning = checkSigning
        self.team = team
    }

    /// Why a step stopped the update, in words to show.
    public struct Failure: Error, LocalizedError, Equatable {
        public var step: String
        public var reason: String

        public init(step: String, reason: String) {
            self.step = step
            self.reason = reason
        }

        public var errorDescription: String? { "\(step) didn’t work: \(reason)" }
    }

    static let everyoneReason = "the app was installed for everyone who uses this Mac, so only an administrator may replace it. Update it from inside the app."
    static let appManagementReason = "macOS didn’t let TidyPaws replace the app. Allow TidyPaws Helper in System Settings ▸ Privacy & Security ▸ App Management, then try again, or update it from inside the app."

    /// Runs `plan`, telling `progress` each step's title as it starts. Throws the first step's failure.
    public func run(_ plan: InstallPlan, progress: @Sendable (String) -> Void = { _ in }) async throws {
        var found: String?
        var failure: Failure?
        for step in plan.steps {
            progress(step.title)
            do {
                try await perform(step, found: &found)
            } catch let stop as Failure {
                failure = stop
                break
            } catch {
                failure = Failure(step: step.title, reason: error.localizedDescription)
                break
            }
        }
        for step in plan.cleanup { try? await perform(step, found: &found) }
        if let failure { throw failure }
    }

    private func perform(_ step: InstallStep, found: inout String?) async throws {
        func fail(_ reason: String) -> Failure { Failure(step: step.title, reason: reason) }
        func command(_ command: ToolCommand) throws -> CommandOutcome {
            let outcome = runner.run(command)
            guard outcome.succeeded else {
                throw fail(outcome.timedOut ? "it took too long" : outcome.lastLine ?? "\(command.shown) stopped with \(outcome.status)")
            }
            return outcome
        }
        switch step {
        case let .checkDownload(file, check):
            switch check {
            case .codeSignatureOnly: return
            case .unverifiable: throw fail("there’s nothing to check it against")
            case .edDSA, .sha256:
                guard DownloadVerifier.verify(file: file, against: check) else {
                    throw fail("it isn’t what its developer published, so it was left unopened")
                }
            }
        case let .mount(tool, mountPoint):
            try FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
            _ = try command(tool)
        case let .unpack(tool, folder):
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            _ = try command(tool)
        case let .findApp(folder, bundleID, name):
            guard let app = UpdateInstall.findApp(in: folder, bundleID: bundleID, name: name) else {
                throw fail("the download has no app with the same bundle ID")
            }
            found = app
        case let .checkSigning(installed):
            guard let found else { throw fail("there’s no app to check") }
            if let problem = checkSigning(found, installed) { throw fail(problem.description) }
        case let .findPackage(folder, copyTo):
            guard let package = UpdateInstall.findPackage(in: folder) else {
                throw fail("the download doesn’t hold exactly one installer")
            }
            try? FileManager.default.removeItem(atPath: copyTo)
            // On APFS this is a clone, so it takes no more space.
            try FileManager.default.copyItem(atPath: package, toPath: copyTo)
        case let .stage(path):
            guard let found else { throw fail("there’s no app to copy") }
            // ditto keeps everything the app is made of as it is: links, permissions and extended attributes.
            _ = try command(ToolCommand(program: "/usr/bin/ditto", arguments: [found, path], timeout: 600))
        case let .quit(bundleID):
            guard await quit(bundleID) else { throw fail("the app is still open. Quit it, then try again") }
        case let .swap(staged, installed):
            do {
                try UpdateInstall.swap(staged, installed)
            } catch let error as POSIXError where error.code == .EPERM {
                throw fail(Self.appManagementReason)
            } catch let error as POSIXError where error.code == .EACCES {
                throw fail(Self.everyoneReason)
            }
        case let .trash(path):
            // The update is in; the old copy staying where it was staged is only untidy.
            _ = try? trash(URL(fileURLWithPath: path))
        case let .checkPackage(tool, appPath):
            let outcome = try command(tool)
            guard UpdateInstall.packageIsFromTeam(pkgutilOutput: outcome.output, team: team(appPath)) else {
                throw fail("the installer isn’t signed by the app’s own developer")
            }
        case let .open(tool), let .run(tool):
            _ = try command(tool)
        case let .detach(tool):
            _ = runner.run(tool)
        case let .removeFolder(path):
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
