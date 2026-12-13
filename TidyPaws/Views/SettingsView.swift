import AppKit
import PuggleLink
import SwiftUI
import TidyPawsKit

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(AppModel.SettingsTab.general)
            MenuBarSettings(model: model)
                .tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
                .tag(AppModel.SettingsTab.menuBar)
            IntegrationsSettings(model: model)
                .tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }
                .tag(AppModel.SettingsTab.integrations)
            IgnoreListSettings(model: model)
                .tabItem { Label("Ignore List", systemImage: "eye.slash") }
                .tag(AppModel.SettingsTab.ignoreList)
        }
        .frame(width: 540, height: 520)
        .tint(Theme.tint)
    }
}

private struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            BackdropColorSettings()
            Section {
                Toggle("Open TidyPaws Helper at login", isOn: setting(\.startAtLogin))
                Text("The Helper scans and cleans for TidyPaws, and looks for new versions of it. It never removes anything by itself: only Clean, in this window, does. With this off, it runs only while TidyPaws is open.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle("Tell me when a removed app leaves things behind", isOn: setting(\.watchesApps))
                Text("When you drag an app to the Trash, or remove it another way, the Helper sends a notification about what it left behind. It removes nothing until you choose to, in Applications ▸ Leftovers.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle("Ask Apple which App Store apps have updates", isOn: setting(\.asksAppStore))
                Text("When the Updater checks, TidyPaws sends Apple’s public App Store lookup the bundle IDs of your apps from the App Store, without your Apple ID, and lists those with newer versions. The App Store still installs them.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle("Automatic Updates", isOn: Binding(get: { model.updater.automaticUpdates },
                                                          set: { model.updater.setAutomaticUpdates($0) }))
                Text("TidyPaws installs a new version as it opens. With this off, a banner says when one is available.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            ScheduleSettings(model: model)
            Section {
                LabeledContent("Full Disk Access") {
                    if model.snapshot?.access.fullDiskAccess == true {
                        Text("Given").foregroundStyle(Theme.accentText)
                    } else {
                        Button("Give Full Disk Access…") { model.showsFullDiskAccess = true }
                    }
                }
            } footer: {
                Text("TidyPaws never sends anything about your Mac anywhere.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
    }

    private func setting(_ key: WritableKeyPath<TidySettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: key] }, set: { on in
            var settings = model.settings
            settings[keyPath: key] = on
            model.settings = settings
        })
    }
}

/// The broom in the menu bar: what its panel shows, and when it sends alerts. Alerts only ever say something: nothing is
/// removed or changed because of one.
private struct MenuBarSettings: View {
    let model: AppModel

    var body: some View {
        let settings = model.settings
        Form {
            Section {
                Toggle("Show TidyPaws in the menu bar", isOn: setting(\.showsMenuBarIcon))
                Text("Click the broom to see how your Mac stands, with its storage, memory, processor, network and batteries. Right-click it for TidyPaws’ menu. With the broom hidden, the alerts below still come.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                ForEach(PanelSection.allCases) { section in
                    Toggle(section.title, isOn: shows(section))
                }
            } header: {
                Text("Show in the Panel")
            } footer: {
                Text("Battery shows only on a Mac with one, and Device Batteries only for keyboards, mice and trackpads that report theirs.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle("When your startup disk is running out of space", isOn: alert(.lowSpace))
                Picker("Below", selection: limit(\.lowSpaceFraction)) {
                    ForEach(Self.choices([0.05, 0.10, 0.15, 0.20], settings.alerts.lowSpaceFraction), id: \.self) { fraction in
                        Text("\(Int((fraction * 100).rounded()))% free").tag(fraction)
                    }
                }
                .disabled(!settings.alertIsOn(.lowSpace))
                Toggle("When the Trash is getting full", isOn: alert(.trashOverLimit))
                Picker("Over", selection: limit(\.trashLimit)) {
                    ForEach(Self.choices([1, 2, 5, 10, 20].map { $0 * 1_000_000_000 }, settings.alerts.trashLimit), id: \.self) { bytes in
                        Text(Sizes.text(bytes)).tag(bytes)
                    }
                }
                .disabled(!settings.alertIsOn(.trashOverLimit))
                Toggle("When your Mac is short of memory for a while", isOn: alert(.memoryPressure))
                Picker("For", selection: limit(\.pressureMinutes)) {
                    ForEach(Self.choices([2, 5, 10, 15, 30], settings.alerts.pressureMinutes), id: \.self) { minutes in
                        Text("\(minutes) minutes").tag(minutes)
                    }
                }
                .disabled(!settings.alertIsOn(.memoryPressure))
                Toggle("When a keyboard, mouse or trackpad’s battery is low", isOn: alert(.deviceBatteryLow))
                Picker("Below", selection: limit(\.deviceBatteryPercent)) {
                    ForEach(Self.choices([10, 15, 20, 30], settings.alerts.deviceBatteryPercent), id: \.self) { percent in
                        Text("\(percent)%").tag(percent)
                    }
                }
                .disabled(!settings.alertIsOn(.deviceBatteryLow))
                Toggle("When an external drive is almost full", isOn: alert(.externalDriveAlmostFull))
                Picker("Below", selection: limit(\.externalFullFraction)) {
                    ForEach(Self.choices([0.05, 0.10, 0.15, 0.20], settings.alerts.externalFullFraction), id: \.self) { fraction in
                        Text("\(Int((fraction * 100).rounded()))% free").tag(fraction)
                    }
                }
                .disabled(!settings.alertIsOn(.externalDriveAlmostFull))
            } header: {
                Text("Alerts")
            } footer: {
                Text("Alerts come as notifications from TidyPaws Helper, which checks once a minute while it’s running, and say the same thing at most once a day. Each one’s Options can snooze it for a day, 3 days or a week, or stop it for good; turning an alert off and on again brings back any you snoozed. TidyPaws never removes or changes anything because of an alert.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
    }

    /// The choices offered, with the one set now among them even if it was set some other way.
    private static func choices<Value: Comparable>(_ offered: [Value], _ current: Value) -> [Value] {
        offered.contains(current) ? offered : (offered + [current]).sorted()
    }

    private func setting(_ key: WritableKeyPath<TidySettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: key] }, set: { on in
            var settings = model.settings
            settings[keyPath: key] = on
            model.settings = settings
        })
    }

    private func shows(_ section: PanelSection) -> Binding<Bool> {
        Binding(get: { model.settings.shows(section) }, set: { on in
            var settings = model.settings
            if on { settings.hiddenPanelSections.remove(section) } else { settings.hiddenPanelSections.insert(section) }
            model.settings = settings
        })
    }

    private func alert(_ kind: MonitorAlert.Kind) -> Binding<Bool> {
        Binding(get: { model.settings.alertIsOn(kind) }, set: { on in
            var settings = model.settings
            if on { settings.alertsOff.remove(kind) } else { settings.alertsOff.insert(kind) }
            model.settings = settings
        })
    }

    private func limit<Value>(_ key: WritableKeyPath<AlertSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings.alerts[keyPath: key] }, set: { value in
            var settings = model.settings
            settings.alerts[keyPath: key] = value
            model.settings = settings
        })
    }
}

/// Scans on a schedule: the Helper only looks, and sends a notification about what it found.
private struct ScheduleSettings: View {
    let model: AppModel

    var body: some View {
        let schedule = model.settings.schedule
        Section {
            Toggle("Scan for junk on a schedule", isOn: setting(\.isOn))
            if schedule.isOn {
                Picker("Every", selection: setting(\.every)) {
                    Text("Day").tag(ScanSchedule.Frequency.day)
                    Text("Week").tag(ScanSchedule.Frequency.week)
                    Text("Month").tag(ScanSchedule.Frequency.month)
                }
                if schedule.every == .week {
                    Picker("On", selection: setting(\.weekday)) {
                        ForEach(1 ... 7, id: \.self) { day in Text(Calendar.current.weekdaySymbols[day - 1]).tag(day) }
                    }
                }
                if schedule.every == .month {
                    Picker("On day", selection: setting(\.day)) {
                        ForEach(1 ... 28, id: \.self) { day in Text("\(day)").tag(day) }
                    }
                }
                DatePicker("At", selection: time, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("Scheduled Scans")
        } footer: {
            Text("TidyPaws only looks. When it finds \(Sizes.text(ScanSchedule.worthMentioning)) or more to clean up, it sends a notification, and nothing is removed until you choose Clean. It scans only while TidyPaws Helper is running, so keep Open TidyPaws Helper at login on.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func setting<Value>(_ key: WritableKeyPath<ScanSchedule, Value>) -> Binding<Value> {
        Binding(get: { model.settings.schedule[keyPath: key] }, set: { value in
            var settings = model.settings
            settings.schedule[keyPath: key] = value
            model.settings = settings
        })
    }

    /// The hour and minute, as a time today.
    private var time: Binding<Date> {
        Binding(get: {
            let schedule = model.settings.schedule
            return Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            var settings = model.settings
            settings.schedule.hour = parts.hour ?? 12
            settings.schedule.minute = parts.minute ?? 0
            model.settings = settings
        })
    }
}

private struct IgnoreListSettings: View {
    let model: AppModel

    var body: some View {
        let ignored = model.settings.ignored
        VStack(alignment: .leading, spacing: 10) {
            Text("TidyPaws never offers these again. To add one, choose Never Offer This Again on it in a scan’s results.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(ignored, id: \.self) { path in
                    HStack {
                        Text(Words.path(path)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove") { model.stopIgnoring(path) }
                    }
                }
            }
            .overlay {
                if ignored.isEmpty {
                    ContentUnavailableView("Nothing ignored", systemImage: "eye.slash")
                }
            }
        }
        .padding(20)
    }
}

/// Working with HealthyPaws, PuggleSoft's malware protection, on this Mac only.
private struct IntegrationsSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Text(state).foregroundStyle(Theme.textSecondary)
                } label: {
                    HStack(spacing: 10) {
                        Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        Text("HealthyPaws")
                    }
                }
                switch model.protection {
                case .notInstalled:
                    Text("HealthyPaws looks for malware and adware, which TidyPaws doesn’t. It’s free, from PuggleSoft too.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                    Link("Learn About HealthyPaws", destination: AppModel.healthyPawsPage)
                case let .answered(status) where status.canQuickScan == true:
                    Toggle("Work with HealthyPaws", isOn: Binding(get: { model.healthyPawsConsent.isOn == true },
                                                                   set: { model.workWithHealthyPaws($0) }))
                    Text("Deep Clean shows how HealthyPaws is protecting your Mac either way. Working together also lets Deep Clean start HealthyPaws’ Quick Scan. Turning it off here turns it off in HealthyPaws too.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                default:
                    Text("A newer HealthyPaws can show here how it’s protecting your Mac, and start its Quick Scan from Deep Clean.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Open HealthyPaws") { model.openHealthyPaws() }
                }
            } footer: {
                Text("The two apps talk only on this Mac, through macOS, which checks each is PuggleSoft’s before either listens.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .task { model.lookAtProtection() }
    }

    private var state: String {
        switch model.protection {
        case nil: "Asking…"
        case .notInstalled: "Not on this Mac"
        case .unreachable: "Didn’t answer"
        case let .answered(status): status.protectionOn ? "Protecting your Mac" : "Protection is off"
        }
    }

    private var icon: NSImage {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: PuggleLink.healthyPawsApp)
            .map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }
}
