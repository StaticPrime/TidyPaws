import AppKit
import TidyPawsKit
import UserNotifications

/// TidyPaws Helper's notifications: what a scheduled scan found to clean up, what an app that was just removed left
/// behind, the reminder to clean the screen, and the menu bar's alerts. Clicking one opens TidyPaws at what it found, or the panel. Nothing has been
/// removed, and the notification says so; an alert's Options put it off for a while, or for good.
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let review = "review", found = "found", leftovers = "leftovers", screen = "screen"
    /// The menu bar's alerts: about space, with Review in TidyPaws; and the rest, which open the panel.
    private nonisolated static let spaceAlert = "monitor-space", otherAlert = "monitor"
    private nonisolated static let snoozePrefix = "snooze-", alertKey = "alert"
    private let center = UNUserNotificationCenter.current()
    private var asked = false
    /// An alert put off from its notification, by the alert's ID.
    var onSnooze: (String, SnoozeLength) -> Void = { _, _ in }
    /// Opens the menu bar's panel.
    var onShowPanel: () -> Void = {}

    override init() {
        super.init()
        let snoozes = SnoozeLength.allCases.map { length in
            UNNotificationAction(identifier: Self.snoozePrefix + length.rawValue,
                                 title: length == .forever ? length.title
                                     : "Snooze " + length.title.prefix(1).lowercased() + length.title.dropFirst())
        }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.found, actions: [UNNotificationAction(identifier: Self.review, title: "Review")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.leftovers,
                                   actions: [UNNotificationAction(identifier: Self.review, title: "Review")], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.screen,
                                   actions: [UNNotificationAction(identifier: Self.review, title: "Clean Screen…")], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.spaceAlert,
                                   actions: [UNNotificationAction(identifier: Self.review, title: "Review in TidyPaws")] + snoozes,
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.otherAlert, actions: snoozes, intentIdentifiers: []),
        ])
        center.delegate = self
    }

    /// Asks macOS whether TidyPaws may send notifications, once there's a schedule: only then are there any to send.
    func askPermission() {
        guard !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Says what a scheduled scan found, when what's ticked to begin with is worth mentioning.
    func tell(found: [ToolResults]) {
        let bytes = found.reduce(Int64(0)) { $0 + $1.selectedBytes }
        guard bytes >= ScanSchedule.worthMentioning else { return }
        let content = UNMutableNotificationContent()
        content.title = "TidyPaws found \(Sizes.text(bytes)) to clean up"
        let parts = found.filter { $0.selectedBytes > 0 }.map { "\($0.tool.title): \(Sizes.text($0.selectedBytes))" }
        content.body = parts.joined(separator: ", ") + ". Nothing has been removed. Open TidyPaws to look it over and clean it up."
        content.sound = .default
        content.categoryIdentifier = Self.found
        center.add(UNNotificationRequest(identifier: Self.found, content: content, trigger: nil))
    }

    /// Asks whether to remove what apps that were just removed left behind, when there's something to remove.
    func tell(gone: [HelperCore.GoneApp]) {
        guard !gone.isEmpty else { return }
        askPermission()
        let bytes = gone.reduce(Int64(0)) { $0 + $1.bytes }
        let content = UNMutableNotificationContent()
        if gone.count == 1 {
            content.title = "Remove what \(gone[0].name) left behind?"
            content.body = "\(gone[0].name) was removed, and left \(Sizes.text(bytes)) behind."
        } else {
            content.title = "Remove what \(gone.count) apps left behind?"
            content.body = "\(Words.list(gone.map(\.name))) were removed, and left \(Sizes.text(bytes)) behind."
        }
        content.body += " Nothing has been removed. Open TidyPaws to look it over."
        content.sound = .default
        content.categoryIdentifier = Self.leftovers
        content.threadIdentifier = Self.leftovers
        center.add(UNNotificationRequest(identifier: Self.leftovers + "-" + UUID().uuidString, content: content, trigger: nil))
    }

    /// Reminds the person to wipe the screen, keyboard and trackpad, as they asked. Nothing starts until they click
    /// Start in TidyPaws.
    func remindToCleanScreen() {
        let content = UNMutableNotificationContent()
        content.title = "Time to clean your screen?"
        content.body = "Screen Cleaning turns the screen black and has the keyboard, trackpad and mouse do nothing for up to 2 minutes, so you can wipe them."
        content.sound = .default
        content.categoryIdentifier = Self.screen
        center.add(UNNotificationRequest(identifier: Self.screen, content: content, trigger: nil))
    }

    // MARK: The menu bar's alerts

    /// Says what a menu bar alert is about. Each alert has a notification of its own, by its ID, so sending it again
    /// replaces the last one rather than piling up. It only says so: nothing is removed because of an alert.
    func tell(_ alert: MonitorAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        content.sound = .default
        content.categoryIdentifier = Self.page(for: alert.kind) == nil ? Self.otherAlert : Self.spaceAlert
        content.threadIdentifier = Self.otherAlert
        content.userInfo = [Self.alertKey: alert.id, "kind": alert.kind.rawValue]
        waiting.append(UNNotificationRequest(identifier: Self.otherAlert + "-" + alert.id, content: content, trigger: nil))
        // Asked the first time there's something to say, and sent once macOS has answered.
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in self?.send(granted) }
        }
    }

    /// Alerts waiting for macOS to say whether TidyPaws may send notifications.
    private var waiting: [UNNotificationRequest] = []

    private func send(_ allowed: Bool) {
        let requests = waiting
        waiting = []
        guard allowed else { return }
        for request in requests { center.add(request) }
    }

    /// Takes back the notifications of alerts that no longer stand: a drive that has room again, a mouse charged.
    func withdraw(_ ids: Set<String>) {
        let identifiers = ids.map { Self.otherAlert + "-" + $0 }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Where TidyPaws' window helps with an alert: alerts about memory or a device's battery open the panel instead.
    private nonisolated static func page(for kind: MonitorAlert.Kind) -> String? {
        switch kind {
        case .lowSpace, .trashOverLimit: "cleanup"
        case .externalDriveAlmostFull: "spacemap"
        case .memoryPressure, .deviceBatteryLow: nil
        }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        if content.categoryIdentifier == Self.spaceAlert || content.categoryIdentifier == Self.otherAlert {
            guard let id = content.userInfo[Self.alertKey] as? String else { return }
            let kind = (content.userInfo["kind"] as? String).flatMap(MonitorAlert.Kind.init(rawValue:))
            let snooze = action.hasPrefix(Self.snoozePrefix)
                ? SnoozeLength(rawValue: String(action.dropFirst(Self.snoozePrefix.count))) : nil
            await MainActor.run {
                if let snooze {
                    onSnooze(id, snooze)
                } else if action == Self.review || action == UNNotificationDefaultActionIdentifier {
                    if let page = kind.flatMap(Self.page) { HelperDelegate.open(page) } else { onShowPanel() }
                }
            }
            return
        }
        guard action == Self.review || action == UNNotificationDefaultActionIdentifier else { return }
        let page = switch content.categoryIdentifier {
        case Self.leftovers: "leftovers"
        case Self.screen: "screencleaning"
        default: "cleanup"
        }
        await MainActor.run { HelperDelegate.open(page) }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter,
                                            willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
