import AppKit
import TidyPawsKit
import Observation
import os

import PuggleUpdate

/// Downloads and installs a new version of TidyPaws: when asked, from Update Now, from the banner in the window, or from
/// Update in TidyPaws Helper's question; and as TidyPaws opens (`checkAsOpening`), with Automatic Updates on. The Helper
/// does the daily looking.
///
/// A copy not signed by its developer doesn't update itself. Debug builds use only the feed given with
/// `-UpdateFeedURL <url>`.
@Observable
@MainActor
final class AppUpdater {
    enum Stage: Equatable {
        case idle, checking
        /// `received` of the installer's `size` bytes.
        case downloading(version: String, received: Int64, size: Int64)
        /// macOS's installer is putting it in place; `started` once the password has been given.
        case installing(version: String, fraction: Double, phase: String, started: Bool)
        case restarting
        /// Something to say, with OK.
        case notice(title: String, detail: String)
    }

    /// What Update Now's look for a newer version came to.
    enum Look: Equatable {
        case newer(String)
        case current, unanswered
        /// This copy doesn't update itself.
        case cannot
    }

    private(set) var stage = Stage.idle
    /// While macOS's installer may be changing the app, TidyPaws mustn't quit.
    var isInstalling: Bool { if case .installing = stage { true } else { false } }
    /// Settings ▸ General ▸ Automatic Updates: on unless turned off. With it on, a newer version is installed as TidyPaws
    /// opens.
    private(set) var automaticUpdates = UserDefaults.standard.object(forKey: AppUpdater.automaticKey) as? Bool ?? true
    /// The update under way began as TidyPaws opened: its progress shows in the splash screen, not over the window.
    private(set) var isOpeningUpdate = false
    /// A newer version the check as TidyPaws opened found and didn't install: the banner offers it.
    private(set) var found: String?

    /// Whether TidyPaws Helper is in the middle of something, asked afresh. Installing closes the Helper (the installer
    /// registers it again), so nothing is installed while it's cleaning or scanning.
    @ObservationIgnored var helperIsWorking: @MainActor () async -> Bool = { false }

    @ObservationIgnored private var openingVersion: String?
    /// Lets TidyPaws' window open once an update that began as it opened stops short of opening the new version.
    @ObservationIgnored private var openingEnded: (@MainActor () -> Void)?

    @ObservationIgnored private var download: PackageDownload?
    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private let log = Logger(subsystem: TidyIdentifiers.app, category: "Updates")

    private static let name = "TidyPaws"
    private static let automaticKey = "AutomaticUpdates"
    /// A version whose installation as TidyPaws opened was stopped, or failed: it isn't installed by itself again, and the
    /// banner offers it instead, until a newer one comes out.
    private static let declinedKey = "UpdateDeclinedVersion"

    private static var feed: (manifest: URL, trustedHosts: Set<String>)? {
        #if DEBUG
        guard let feed = UserDefaults.standard.string(forKey: "UpdateFeedURL").flatMap(URL.init(string:)),
              let host = feed.host() else { return nil }
        return (feed, [host.lowercased(), "github.com"])
        #else
        guard CodeSigning.teamID != nil,
              let feed = (Bundle.main.object(forInfoDictionaryKey: "PuggleUpdateURL") as? String).flatMap(URL.init(string:))
        else { return nil }
        return (feed, ["github.com"])
        #endif
    }

    private static var downloads: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(TidyIdentifiers.app)/Updates", isDirectory: true)
    }

    func dismiss() {
        if case .notice = stage { stage = .idle }
    }

    #if DEBUG
    /// For `-TPSnapshots`: an update under way as TidyPaws opens, as the splash screen shows it.
    func showSample(_ stage: Stage) {
        self.stage = stage
        isOpeningUpdate = true
    }
    #endif

    func setAutomaticUpdates(_ on: Bool) {
        automaticUpdates = on
        UserDefaults.standard.set(on, forKey: Self.automaticKey)
    }

    /// As TidyPaws opens: asks GitHub whether there's a newer version. With Automatic Updates on, opening waits for the
    /// answer (`UpdatePolicy.checkTimeout` at most), and a newer version is downloaded and installed straight away, its
    /// progress in the splash screen, unless TidyPaws Helper is busy; otherwise the banner offers what's found. `open` lets the window open: at once when
    /// opening doesn't wait (`waiting` false, a copy that doesn't update itself, Automatic Updates off), after the answer,
    /// or once an update that began stops short of opening the new version.
    func checkAsOpening(waiting: Bool, open: @escaping @MainActor () -> Void) {
        guard let feed = Self.feed else { return open() }
        let waits = waiting && UpdatePolicy.waitsForCheck(updatesItself: true, automatic: automaticUpdates)
        if !waits { open() }
        Task {
            let update: AvailableUpdate?
            do {
                update = try await Self.newest(from: feed, timeout: UpdatePolicy.checkTimeout)
            } catch {
                log.info("No answer from GitHub as TidyPaws opened: \(error.localizedDescription, privacy: .public)")
                update = nil
            }
            let declined = UserDefaults.standard.string(forKey: Self.declinedKey).flatMap(AppVersion.init)
            let action = UpdatePolicy.action(for: update, automatic: automaticUpdates, declined: declined)
            // The Helper busy cleaning: the banner offers the update instead, and it installs by itself next time.
            var busy = false
            if waits, action == .install, update != nil { busy = await helperIsWorking() }
            if waits, action == .install, !busy, stage == .idle, let update {
                log.info("Installing version \(update.version.description, privacy: .public) as TidyPaws opens")
                isOpeningUpdate = true
                openingVersion = update.version.description
                openingEnded = open
                fetch(update)
                return
            }
            if action != .none, let update { found = update.version.description }
            if waits { open() }
        }
    }

    /// An update that began as TidyPaws opened has stopped short of opening the new version: stopped, or failed (`declined`),
    /// or installed but not opened. The window opens, saying what happened, and a version stopped or failed isn't
    /// installed again by itself: the banner offers it.
    private func endOpeningUpdate(declined: Bool) {
        guard isOpeningUpdate else { return }
        isOpeningUpdate = false
        if declined, let openingVersion {
            UserDefaults.standard.set(openingVersion, forKey: Self.declinedKey)
            found = openingVersion
        }
        openingVersion = nil
        let ended = openingEnded
        openingEnded = nil
        ended?()
    }

    /// Looks for the newest version, and installs it if it's newer than this one.
    func install() {
        guard stage == .idle else { return }
        guard let feed = Self.feed else {
            say("There’s no update to install", "This copy wasn’t installed from a release.")
            return
        }
        stage = .checking
        Task {
            do {
                let update = try await Self.newest(from: feed)
                guard stage == .checking else { return }
                guard let update else {
                    say("TidyPaws is up to date", "You have the newest version, \(AppModel.version).")
                    return
                }
                guard await !helperIsWorking() else { return sayBusy() }
                guard stage == .checking else { return }
                fetch(update)
            } catch {
                guard stage == .checking else { return }
                say("TidyPaws couldn’t check for a new version", "GitHub didn’t answer just now. Try again in a little while.")
            }
        }
    }

    /// Update Now's look. Nothing comes up unless there is a newer version, which it goes on to install.
    func installIfNewer() async -> Look {
        guard let feed = Self.feed else { return .cannot }
        do {
            guard let update = try await Self.newest(from: feed) else { return .current }
            // One asked for meanwhile, from the banner say, is left to get on.
            if stage == .idle { fetch(update) }
            return .newer(update.version.description)
        } catch {
            log.info("No update information: \(error.localizedDescription, privacy: .public)")
            return .unanswered
        }
    }

    /// The version to install, if the feed has one newer than this.
    private static func newest(from feed: (manifest: URL, trustedHosts: Set<String>), timeout: TimeInterval = 20) async throws
        -> AvailableUpdate? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        let (data, response) = try await URLSession(configuration: configuration).data(from: feed.manifest)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let current = AppVersion(AppModel.version) ?? AppVersion("0")!
        return try UpdateManifest.decode(data).update(over: current, trustedHosts: feed.trustedHosts)
    }

    func cancel() {
        guard !isInstalling else { return }
        download?.cancel()
        download = nil
        stage = .idle
        endOpeningUpdate(declined: true)
    }

    /// Something to say, with OK. It ends an update that began as TidyPaws opened: `declined` unless the new version was
    /// installed after all.
    private func say(_ title: String, _ detail: String, declined: Bool = true) {
        log.info("\(title, privacy: .public): \(detail, privacy: .public)")
        stage = .notice(title: title, detail: detail)
        endOpeningUpdate(declined: declined)
    }

    private func fetch(_ update: AvailableUpdate) {
        guard case let .github(package, size, sha256) = update.source else { return }
        let version = update.version.description
        let destination = Self.downloads.appendingPathComponent("\(version).pkg")
        try? FileManager.default.removeItem(at: Self.downloads)
        stage = .downloading(version: version, received: 0, size: size)
        let download = PackageDownload(from: package, to: destination, size: size, sha256: sha256, progress: { [weak self] received in
            guard let self, case .downloading = stage else { return }
            stage = .downloading(version: version, received: received, size: size)
        }, completion: { [weak self] result in
            guard let self, case .downloading = stage else { return }
            self.download = nil
            switch result {
            case let .success(file): handWhenFree(file, version: version)
            case let .failure(error): say("TidyPaws couldn’t download the update", error.localizedDescription)
            }
        })
        self.download = download
        download.start()
    }

    /// Hands the package to the installer, unless the Helper has started something while it downloaded: installing
    /// would close it partway.
    private func handWhenFree(_ file: URL, version: String) {
        Task {
            let busy = await helperIsWorking()
            guard case .downloading = stage else { return }
            if busy {
                if isOpeningUpdate { found = version }
                sayBusy()
            } else {
                hand(file, version: version)
            }
        }
    }

    /// The Helper is busy: nothing is installed, and an update that began as TidyPaws opened isn't taken as declined.
    private func sayBusy() {
        say("TidyPaws can’t update just now", "It’s busy with something else. Try again once it’s done.", declined: false)
    }

    /// Gives the package to the update installer, which checks its signature and asks for an administrator's password.
    private func hand(_ file: URL, version: String) {
        stage = .installing(version: version, fraction: 0, phase: "", started: false)
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            say("TidyPaws couldn’t be updated", "The downloaded update couldn’t be read.")
            return
        }
        let connection = NSXPCConnection(serviceName: UpdateInstallerService.name(forApp: TidyIdentifiers.app))
        connection.remoteObjectInterface = UpdateInstallerService.installingInterface
        connection.exportedInterface = UpdateInstallerService.observingInterface
        connection.exportedObject = InstallObserver { @Sendable [weak self] fraction, phase, started in
            Task { @MainActor in self?.progressed(fraction, phase: phase, started: started) }
        }
        let lost: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                self?.finished(nil, error: UpdateInstallError.unavailable.rawValue, message: "The update installer stopped unexpectedly.")
            }
        }
        connection.interruptionHandler = lost
        connection.invalidationHandler = lost
        connection.resume()
        self.connection = connection
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ @Sendable _ in lost() }) as? UpdateInstalling else {
            lost()
            return
        }
        let prompt = "TidyPaws is updating to version \(version). Enter an administrator’s password to install it."
        proxy.installPackage(handle, version: version, appName: Self.name, prompt: prompt) { @Sendable [weak self] installed, error, message in
            Task { @MainActor in self?.finished(installed, error: error, message: message) }
        }
    }

    private func progressed(_ fraction: Double, phase: String, started: Bool) {
        guard case let .installing(version, before, was, _) = stage else { return }
        stage = .installing(version: version, fraction: max(before, fraction), phase: phase.isEmpty ? was : phase, started: started)
    }

    private func finished(_ installed: String?, error: Int, message: String?) {
        guard isInstalling else { return }
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
        connection = nil
        let code = UpdateInstallError(rawValue: error) ?? .failed
        if code == .none, let installed {
            try? FileManager.default.removeItem(at: Self.downloads)
            reopen(URL(fileURLWithPath: installed))
        } else if code == .cancelled {
            stage = .idle
            endOpeningUpdate(declined: true)
        } else {
            say("TidyPaws couldn’t be updated", message ?? "The update couldn’t be installed.")
        }
    }

    /// Opens the new version in place of this one. The new window asks the old Helper to close, and the new one opens.
    private func reopen(_ app: URL) {
        stage = .restarting
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { @Sendable [weak self] _, error in
            let problem = error?.localizedDescription
            Task { @MainActor in
                guard let problem else { return NSApp.terminate(nil) }
                self?.say("The new version is installed", "It couldn’t be opened just now (\(problem)). Open TidyPaws again to use it.",
                          declined: false)
            }
        }
    }
}

/// Receives the update installer's progress reports.
private nonisolated final class InstallObserver: NSObject, UpdateInstallObserving, @unchecked Sendable {
    private let report: @Sendable (Double, String, Bool) -> Void

    init(_ report: @escaping @Sendable (Double, String, Bool) -> Void) { self.report = report }

    func installProgressed(_ fraction: Double, phase: String, started: Bool) { report(fraction, phase, started) }
}
