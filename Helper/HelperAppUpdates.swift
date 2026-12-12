import AppKit
import TidyPawsKit

/// The Updater: checks every app for a newer version, online, and installs the ones the person chooses. Updates are
/// checked only when asked, from the window or the command, and installed only when chosen.
extension HelperCore {
    /// Where downloaded updates and Homebrew's catalog are kept: caches, which macOS may clear.
    var updatesFolder: String { environment.home + "/Library/Caches/" + TidyIdentifiers.app + "/AppUpdates" }

    /// Asks Apple about the App Store's apps only when the person hasn't turned that off.
    func updateChecker() -> UpdateChecker {
        UpdateChecker(catalogStore: CaskCatalogStore(folder: updatesFolder + "/Homebrew"),
                      appStore: settings.asksAppStore ? AppStoreLookup() : nil)
    }

    /// Checks every app in the places apps are installed, as one piece of work the window shows as it goes.
    func checkAppUpdates() async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let state = begin([.updater], .scanning)
        let watching = watch(state)
        let environment = environment
        let checker = updateChecker()
        let found = await Task.detached(priority: .userInitiated) {
            var unreadable: [String] = []
            let apps = UpdateChecker.apps(at: AppFinder(environment: environment).bundles(unreadable: &unreadable))
            return await checker.check(apps, progress: { state.report($0, Int64($1)) }, shouldStop: { state.isStopping })
        }.value
        watching.cancel()
        appUpdates = found
        end()
        return HelperReply(snapshot: snapshot, appUpdates: found)
    }

    /// Installs the update the last check found for each app, in turn, and says how each went. An app is asked to quit
    /// only once its new copy is downloaded, checked and waiting beside it.
    func installAppUpdates(_ paths: [String]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        guard let updates = appUpdates else { return HelperReply(error: Self.staleUpdatesReason) }
        let chosen = paths.compactMap(updates.candidate)
        guard !chosen.isEmpty else { return HelperReply(error: Self.staleUpdatesReason) }
        let state = begin([.updater], .cleaning)
        let watching = watch(state)
        // Written down before anything is replaced, as every clean-up is.
        let entry = try? ledger.begin(tool: .updater, planned: chosen.map(\.appPath))
        var outcomes: [UpdateOutcome] = []
        for candidate in chosen {
            if state.isStopping { break }
            let done = Int64(outcomes.count)
            state.report("\(candidate.appName): Getting ready", done)
            let outcome = await install(candidate, report: { state.report("\(candidate.appName): \($0)", done) })
            outcomes.append(outcome)
            // What's in now is no longer on offer.
            if outcome.problem == nil, outcome.version != nil {
                appUpdates?.candidates.removeAll { $0.appPath == candidate.appPath }
            }
        }
        watching.cancel()
        if let entry {
            try? ledger.finish(entry, report: UpdateActivity.report(chosen: chosen, done: outcomes), trashed: [])
            revision += 1
        }
        appUpdates?.checkedAt = Date()
        end()
        return HelperReply(snapshot: snapshot, appUpdates: appUpdates, installed: outcomes)
    }

    static let staleUpdatesReason = "That update is no longer in the list. Check for updates again, then try again."

    private func install(_ candidate: UpdateCandidate, report: @escaping @Sendable (String) -> Void) async -> UpdateOutcome {
        let failed = { (reason: String) in UpdateOutcome(appPath: candidate.appPath, problem: reason) }
        if let problem = InstallPlan.problem(for: candidate) { return failed(problem.description) }
        let runner = UpdateRunner(runner: .system(environment: environment), quit: { await Self.quitApp($0) })
        do {
            let token: String? = if case let .cask(token) = candidate.source { token } else { nil }
            if let plan = try InstallPlan.withoutDownload(for: candidate, brew: token.flatMap { CaskCatalog.brew(forToken: $0) }) {
                try await runner.run(plan, progress: report)
                // Homebrew's done when its command is; the App Store and the app itself take it from here.
                guard case .cask = candidate.source else { return UpdateOutcome(appPath: candidate.appPath) }
                return UpdateOutcome(appPath: candidate.appPath, version: UpdatableApp.read(candidate.appPath)?.displayVersion)
            }
            guard let url = candidate.downloadURL else { return failed(InstallPlan.Problem.nothingToDownload.description) }
            report("Downloading")
            let work = updatesFolder + "/" + UUID().uuidString
            try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let (archive, kind) = try await Self.download(url, into: work)
            let staging = try UpdateInstall.stagingFolder(for: candidate.appPath)
            let plan: InstallPlan
            do {
                plan = try InstallPlan.make(for: candidate, archive: archive, kind: kind, workFolder: work, stagingFolder: staging)
            } catch {
                try? FileManager.default.removeItem(atPath: work)
                try? FileManager.default.removeItem(atPath: staging)
                throw error
            }
            let installer = InstallPlan.opensInstaller(candidate, kind: kind)
            if installer { try? FileManager.default.removeItem(atPath: staging) }
            try await runner.run(plan, progress: report)
            // A package is Installer's to finish.
            if installer { return UpdateOutcome(appPath: candidate.appPath) }
            return UpdateOutcome(appPath: candidate.appPath, version: UpdatableApp.read(candidate.appPath)?.displayVersion)
        } catch let problem as InstallPlan.Problem {
            return failed(problem.description)
        } catch {
            return failed(error.localizedDescription)
        }
    }

    /// Downloads `url` into `folder`, under the name the server gives it, and says what kind of archive it is.
    nonisolated static func download(_ url: URL, into folder: String) async throws -> (String, ArchiveKind) {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 600)
        let temporary = URL(fileURLWithPath: folder).appendingPathComponent("download")
        let response = try await SessionFetcher().download(request, to: temporary)
        guard response.statusCode == 200 else { throw FetchProblem.status(response.statusCode) }
        let name = [response.suggestedFilename, response.url?.lastPathComponent, url.lastPathComponent]
            .compactMap { $0 }.first { ArchiveKind(fileName: $0) != nil }
        guard let kind = name.flatMap(ArchiveKind.init(fileName:)) ?? ArchiveKind.sniff(temporary.path) else {
            throw UpdateRunner.Failure(step: "Downloading", reason: "TidyPaws can’t tell what kind of file the download is")
        }
        let named = (folder as NSString).appendingPathComponent(name.map { ($0 as NSString).lastPathComponent } ?? "download.\(kind.rawValue)")
        try FileManager.default.moveItem(atPath: temporary.path, toPath: named)
        return (named, kind)
    }

    /// Asks every copy of the app with this bundle ID that's open to quit, the way choosing Quit would, and waits up to
    /// fifteen seconds for it to.
    static func quitApp(_ bundleID: String) async -> Bool {
        let open = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !open.isEmpty else { return true }
        for app in open { app.terminate() }
        for _ in 0 ..< 60 {
            if open.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return open.allSatisfy(\.isTerminated)
    }
}
