import AppKit
import TidyPawsKit
import os

import PuggleUpdate

/// TidyPaws Helper's update check. It asks GitHub whether there's a newer version of TidyPaws as it starts, then a
/// day after GitHub last answered, and on waking when that day went by while the Mac slept (`UpdateSchedule`). A newer
/// version shows at the top of the panel and in the window, and a day's check also asks whether to install it, one
/// question at a time. Check for Updates… checks at once and always gives an answer. Installing is the window's work:
/// Update opens it at `tidypaws://update`.
///
/// A copy not signed by its developer doesn't check. Debug builds check only the feed given with `-UpdateFeedURL <url>`.
@MainActor
final class HelperUpdates: NSObject {
    private struct Feed {
        let manifest: URL
        let trustedHosts: Set<String>
    }

    private enum Answer {
        case newer(String)
        case upToDate
        case unanswered(String)
    }

    /// The newer version the last check found.
    private(set) var available: String? { didSet { if available != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    /// Opens the window to install the new version.
    var onInstall: () -> Void = {}

    private let feed = HelperUpdates.findFeed()
    private var schedule = UpdateSchedule()
    private var timer: Timer?
    private var isChecking = false
    private var isCheckingNow = false
    private var started = false
    /// The question or the word on screen.
    private let alert = FloatingAlert()
    private let log = Logger(subsystem: TidyIdentifiers.helper, category: "Updates")

    /// Keeps nothing (no cache, no cookies), and waits a while for the network, which a Mac just woken may not have.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 5 * 60
        return URLSession(configuration: configuration)
    }()

    /// Read afresh each time: an update may have replaced the app since the Helper started.
    private static var installedVersion: String? {
        let info = NSDictionary(contentsOf: HelperDelegate.app.appendingPathComponent("Contents/Info.plist"))
        return info?["CFBundleShortVersionString"] as? String
    }

    private static func findFeed() -> Feed? {
        #if DEBUG
        guard let feed = UserDefaults.standard.string(forKey: "UpdateFeedURL").flatMap(URL.init(string:)),
              let host = feed.host() else { return nil }
        return Feed(manifest: feed, trustedHosts: [host.lowercased(), "github.com"])
        #else
        let info = NSDictionary(contentsOf: HelperDelegate.app.appendingPathComponent("Contents/Info.plist"))
        guard CodeSigning.teamID != nil,
              let feed = (info?["PuggleUpdateURL"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Feed(manifest: feed, trustedHosts: ["github.com"])
        #endif
    }

    func start() {
        guard !started, feed != nil else { return }
        started = true
        // Timers stand still while the Mac sleeps: waking makes up for a day that went by meanwhile.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.woke() }
        }
        check()
    }

    private func woke() {
        if schedule.isDue(at: Date()) { check() } else { scheduleNext() }
    }

    /// Check for Updates…: a check now, whose answer is always told.
    func checkNow() {
        guard feed != nil else {
            tell("TidyPaws can’t check for updates", "This copy wasn’t installed from a release.")
            return
        }
        isCheckingNow = true
        alert.close()
        check()
    }

    private func check() {
        guard let feed, !isChecking, let installed = Self.installedVersion else { return }
        isChecking = true
        timer?.invalidate()
        let session = session
        Task {
            let answer = await Self.ask(session, feed: feed, installed: installed)
            isChecking = false
            let kind = isCheckingNow ? .manual : schedule.kind
            isCheckingNow = false
            take(answer, kind: kind)
        }
    }

    private nonisolated static func ask(_ session: URLSession, feed: Feed, installed: String) async -> Answer {
        do {
            let (data, response) = try await session.data(from: feed.manifest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { return .unanswered("HTTP \(status)") }
            let newer = try UpdateCheck.newerVersion(in: data, over: installed, trustedHosts: feed.trustedHosts)
            return newer.map(Answer.newer) ?? .upToDate
        } catch {
            return .unanswered(error.localizedDescription)
        }
    }

    private func take(_ answer: Answer, kind: UpdateSchedule.Kind) {
        switch answer {
        case let .unanswered(reason):
            log.info("No update information: \(reason, privacy: .public)")
            schedule.failed(at: Date())
            if kind == .manual {
                tell("TidyPaws couldn’t check for a new version", "GitHub didn’t answer just now. Try again in a little while.")
            }
        case .upToDate:
            schedule.answered(at: Date())
            available = nil
            if kind == .manual {
                tell("TidyPaws is up to date", "You have the newest version\(Self.installedVersion.map { ", \($0)" } ?? "").")
            }
        case let .newer(version):
            log.info("TidyPaws \(version, privacy: .public) is available")
            schedule.answered(at: Date())
            available = version
            if UpdateSchedule.response(to: kind, found: true, isAsking: alert.isShowing) == .ask { offer(version) }
        }
        scheduleNext()
    }

    private func scheduleNext() {
        guard started else { return }
        timer?.invalidate()
        let timer = Timer(fire: schedule.nextCheck ?? Date(), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Asking

    private func offer(_ version: String) {
        let installed = Self.installedVersion.map { "You have TidyPaws \($0). " } ?? ""
        alert.show("TidyPaws \(version) is available", installed + "macOS asks for your password to install the new version.",
                   buttons: [("Update", { [weak self] in self?.onInstall() }), ("Not Now", {})])
    }

    private func tell(_ message: String, _ detail: String) {
        alert.show(message, detail, buttons: [("OK", {})])
    }
}
