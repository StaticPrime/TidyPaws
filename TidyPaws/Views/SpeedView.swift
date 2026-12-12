import SwiftUI
import TidyPawsKit

/// Speed: maintenance tasks to run when they'd help, what starts by itself, the apps using the most right now, and Time
/// Machine's snapshots on this Mac.
struct SpeedView: View {
    let model: AppModel
    /// The Mac's own light or dark, for the panel.
    let colorScheme: ColorScheme

    var body: some View {
        Group {
            if model.snapshot == nil {
                WakingScene()
            } else if let work = model.snapshot?.work, Tool.speed.contains(work.tool) {
                SpeedWorking(work: work)
            } else if let report = model.speed {
                SpeedScene(model: model, report: report, colorScheme: colorScheme)
            } else {
                SpeedLanding(model: model)
            }
        }
        .transition(.opacity)
    }
}

/// What Speed does, before it's looked.
private struct SpeedLanding: View {
    let model: AppModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 56) {
                PugDisc(size: 290)
                words
            }
            HStack(spacing: 36) {
                PugDisc(size: 210)
                words
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Speed")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Text(AppModel.Page.speed.purpose)
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            point("wrench.and.screwdriver.fill", .amber, "Only what helps",
                  "Each task fixes one thing, such as a slow Spotlight. One is suggested only when a check finds that problem, and nothing runs until you choose it.")
            point("power", .coral, "What starts by itself",
                  "See what opens when you log in or your Mac starts, turn off what you don’t need, and remove what an app left behind.")
            PawButton("Look") { model.lookAtSpeed() }
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Look at what slows your Mac")
                .padding(.top, 4)
        }
        .frame(maxWidth: 440, alignment: .leading)
    }

    private func point(_ symbol: String, _ palette: TilePalette, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(symbol: symbol, palette: palette, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.onBackdrop)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// While Speed looks, or does what was chosen.
private struct SpeedWorking: View {
    let work: WorkProgress

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 16)
            PugDisc(size: 220, busy: true)
                .padding(.bottom, 14)
            Text(title)
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
            Text(work.current.isEmpty ? " " : Words.path(work.current))
                .font(.callout)
                .foregroundStyle(Theme.onBackdropSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 600)
            if work.kind == .cleaning {
                Text("If macOS asks, an administrator’s password lets TidyPaws do this.")
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
            }
            Spacer(minLength: 16)
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { SceneTitle("Speed") }
    }

    private var title: String {
        guard work.kind == .cleaning else { return "Looking at your Mac…" }
        switch work.tool {
        case .maintenance: return "Running maintenance…"
        case .localSnapshots: return "Deleting snapshots…"
        default: return "Changing what starts by itself…"
        }
    }
}

/// Speed's parts down the left, and the open one on the right.
private struct SpeedScene: View {
    let model: AppModel
    let report: SpeedReport
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Looked \(Words.ago(report.lookedAt).lowercased())")
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                Spacer()
                Button { model.lookAtSpeed() } label: {
                    Label("Look Again", systemImage: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.onBackdrop)
                }
                .buttonStyle(.plain)
            }
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 14) {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Tool.speed) { part in
                                PartCard(part: part, line: line(part), selected: model.speedPart == part)
                                    .onTapGesture { model.speedPart = part }
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { model.speedPart = part }
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .frame(width: min(300, max(230, proxy.size.width / 3)))
                    Group {
                        switch model.speedPart {
                        case .backgroundItems: ItemsPanel(model: model, items: report.items)
                        case .heavyApps: HeavyAppsPanel(model: model)
                        case .browserTabs: BrowserTabsPanel(model: model)
                        case .localSnapshots: SnapshotsPanel(model: model, snapshots: report.snapshots)
                        default: MaintenancePanel(model: model, tasks: report.tasks)
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                    // Buttons' words in the colour that reads on the panel, light or dark.
                    .tint(Theme.accentText)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
                    .environment(\.colorScheme, colorScheme)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .overlay(alignment: .top) { SceneTitle("Speed") }
    }

    /// What a part's card says about it.
    private func line(_ part: Tool) -> String {
        switch part {
        case .maintenance:
            let suggested = report.tasks.filter(\.suggested).count
            return suggested == 0 ? "Nothing suggested" : "\(suggested) suggested"
        case .backgroundItems:
            let off = report.items.filter { $0.isDisabled == true }.count
            return Words.count(report.items.count, "item") + (off > 0 ? " · \(off) turned off" : "")
        case .heavyApps:
            guard let top = model.heavyApps?.first else { return "Apps using the most" }
            return "\(top.name) uses the most"
        case .browserTabs:
            guard let looks = model.browserTabs else { return "Pages open more than once" }
            let twice = looks.reduce(0) { $0 + $1.duplicates.count }
            return twice == 0 ? "No page open twice" : "\(Words.count(twice, "page")) open twice or more"
        default:
            guard let snapshots = report.snapshots else { return "Couldn’t be listed" }
            return snapshots.isEmpty ? "None on this Mac" : Words.count(snapshots.count, "snapshot")
        }
    }
}

/// One of Speed's parts.
private struct PartCard: View {
    let part: Tool
    let line: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: part.symbol, palette: palette, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                // Two lines in a small window, rather than cut short.
                Text(part.title).font(.headline).foregroundStyle(Theme.onBackdrop).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(line).font(.callout).foregroundStyle(Theme.onBackdropSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard(radius: 16)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var palette: TilePalette {
        switch part {
        case .maintenance: .amber
        case .backgroundItems: .coral
        case .heavyApps: .violet
        case .browserTabs: .green
        default: .blue
        }
    }
}

/// A part's heading on the panel.
struct PanelHeading: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold))
            Text(text)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

/// The panel's foot: what's ticked, and what to do with it.
struct PanelBar<Action: View>: View {
    let text: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(.headline)
            Spacer(minLength: 8)
            action
        }
        .padding(.horizontal, 18)
        .frame(height: 64)
        .background(Theme.canvas)
    }
}

/// A small word beside a title: Suggested, Off.
private struct SpeedBadge: View {
    let text: String
    var color = Theme.accentText

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }
}

// MARK: Maintenance

private struct MaintenancePanel: View {
    let model: AppModel
    let tasks: [MaintenanceStatus]
    @State private var showsLeftOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeading(title: "Maintenance",
                         text: "Each task fixes one thing, so run one when you see the problem it’s for. A task is marked Suggested when a check finds that problem.")
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(tasks) { status in
                        TaskRow(model: model, status: status)
                        Divider().padding(.leading, 76)
                    }
                    DisclosureGroup(isExpanded: $showsLeftOut) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(MaintenanceTask.leftOut) { task in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.title).font(.body.weight(.medium))
                                    Text(task.reason)
                                        .font(.callout)
                                        .foregroundStyle(Theme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("Why aren’t Free Up RAM and other tasks here?")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.accentText)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            Divider()
            let chosen = model.chosenTasks
            PanelBar(text: chosen.isEmpty ? "Nothing ticked" : "\(Words.count(chosen.count, "task")) ticked") {
                PawButton("Run", look: .teal) { model.confirmingSpeed = .runMaintenance }
                    .disabled(chosen.isEmpty)
            }
        }
    }
}

private struct TaskRow: View {
    let model: AppModel
    let status: MaintenanceStatus

    var body: some View {
        let task = status.task
        HStack(alignment: .top, spacing: 12) {
            Toggle(isOn: Binding(get: { model.maintenanceChosen.contains(task) }, set: { _ in model.toggle(task) })) {
                Text(task.title)
            }
            .toggleStyle(TickBoxStyle())
            .padding(.top, 6)
            IconTile(symbol: task.symbol, palette: .amber, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(task.title).font(.body.weight(.semibold))
                    if status.suggested { SpeedBadge(text: "Suggested") }
                }
                Text(task.description)
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let caution = task.caution {
                    Label(caution, systemImage: "clock")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(status.notes, id: \.self) { note in
                    Label(note, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(Theme.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if task.needsAdmin {
                    Label("Asks for an administrator’s password", systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if task.needsFullDiskAccess, model.snapshot?.access.fullDiskAccess == false {
                    Label("Needs Full Disk Access to reach Mail’s index", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(Theme.caution)
                }
                if let outcome = model.maintained[task] {
                    Label(outcome.message, systemImage: outcome.status == .done ? "checkmark.circle.fill"
                          : "exclamationmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(outcome.status == .done ? Theme.accentText : Theme.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(task) }
    }
}

// MARK: Login & Background Items

private struct ItemsPanel: View {
    let model: AppModel
    let items: [BackgroundItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeading(title: "Login & Background Items",
                         text: "What starts by itself when you log in or your Mac starts. Turning one off keeps it from starting until you turn it on again.")
            Divider()
            if items.isEmpty {
                ContentUnavailableView("Nothing Starts by Itself", systemImage: "power",
                                       description: Text("No app has set anything to start when you log in or your Mac starts."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(BackgroundItem.Scope.allCases, id: \.self) { scope in
                        let these = items.filter { $0.scope == scope }
                        if !these.isEmpty {
                            Section {
                                ForEach(these) { item in ItemRow(model: model, item: item) }
                            } header: {
                                Text(scope.title)
                            } footer: {
                                if scope == .insideApp {
                                    Text("These are part of their apps, so they’re turned on or off in System Settings ▸ General ▸ Login Items & Extensions.")
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }
}

private struct ItemRow: View {
    let model: AppModel
    let item: BackgroundItem

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.owner?.name ?? item.label).font(.body.weight(.medium)).lineLimit(1)
                    if item.isDisabled == true { SpeedBadge(text: "Off", color: Theme.textSecondary) }
                    if item.programExists == false { SpeedBadge(text: "Its program is gone", color: Theme.caution) }
                    if item.kind == .helperTool { SpeedBadge(text: "Nothing starts it", color: Theme.caution) }
                }
                Text(item.owner == nil ? kind : "\(item.label) · \(kind)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(item.path)
            Spacer(minLength: 8)
            if item.scope == .insideApp {
                Button("Settings…") { model.change(item, .turnOff) }
                    .help("Open Login Items & Extensions in System Settings")
            } else if item.kind != .helperTool {
                Button(item.isDisabled == true ? "Turn On" : "Turn Off") {
                    model.change(item, item.isDisabled == true ? .turnOn : .turnOff)
                }
                .help(item.scope == .user ? "" : "macOS asks for an administrator’s password")
            }
            Menu {
                if item.scope != .insideApp, item.isProtected != true {
                    Button("Remove…") { model.confirmingSpeed = .removeItem(item) }
                }
                Button("Show in Finder") { model.reveal(item.path) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(item.owner?.name ?? item.label)")
        }
        .padding(.vertical, 4)
    }

    private var kind: String {
        switch item.kind {
        case .launchAgent: "Launch agent"
        case .launchDaemon: "Launch daemon"
        case .loginItem: "Login item"
        case .helperTool: "Helper tool"
        }
    }

    private var icon: NSImage {
        guard let app = item.owner?.path else { return NSWorkspace.shared.icon(for: .unixExecutable) }
        return FileManager.default.fileExists(atPath: app) ? FileIcons.icon(app) : NSWorkspace.shared.icon(for: .application)
    }
}

// MARK: Heavy Apps

private struct HeavyAppsPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                PanelHeading(title: "Heavy Apps",
                             text: "The apps using the most right now, each with its helpers. Quitting one gives back what it uses, and it asks you to save your work first.")
                Picker("Order", selection: $model.heavyOrder) {
                    ForEach(HeavyOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.trailing, 18)
                .padding(.top, 14)
            }
            Divider()
            if let apps = model.heavyApps {
                if apps.isEmpty {
                    ContentUnavailableView("No Apps Open", systemImage: "app.dashed")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.heavyAppsInOrder.prefix(15)) { app in
                                HeavyRow(model: model, app: app)
                                Divider().padding(.leading, 62)
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Text("What macOS runs for itself isn’t listed, nor what other accounts run.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(Theme.canvas)
        }
        .task { await model.watchHeavyApps() }
    }
}

private struct HeavyRow: View {
    let model: AppModel
    let app: HeavyApp

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: FileManager.default.fileExists(atPath: app.path) ? FileIcons.icon(app.path)
                  : NSWorkspace.shared.icon(for: .application))
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.body.weight(.medium)).lineLimit(1)
                if app.pids.count > 1 {
                    Text("With \(Words.count(app.pids.count - 1, "helper"))")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 8)
            Text(Words.size(Int64(app.memory)))
                .monospacedDigit()
                .foregroundStyle(model.heavyOrder == .memory ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 80, alignment: .trailing)
                .accessibilityLabel("\(Words.size(Int64(app.memory))) of memory")
            Text(app.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                .monospacedDigit()
                .foregroundStyle(model.heavyOrder == .processor ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 56, alignment: .trailing)
                .help("Processor: 100% is one core kept busy")
                .accessibilityLabel(app.cpu.map { "\(Int(($0 * 100).rounded())) percent of a processor core" } ?? "Processor not read yet")
            Button("Quit") { model.quit(app) }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .contextMenu {
            Button("Quit") { model.quit(app) }
            Button("Force Quit…") { model.confirmingSpeed = .forceQuit(app) }
            Divider()
            Button("Show in Finder") { model.reveal(app.path) }
        }
    }
}

// MARK: Time Machine snapshots

private struct SnapshotsPanel: View {
    let model: AppModel
    let snapshots: [LocalSnapshot]?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeading(title: "Time Machine Snapshots",
                         text: "When Time Machine backs up, it keeps a snapshot on this Mac and removes it after 24 hours. macOS counts their space as purgeable and frees it as soon as anything needs the room, so delete them only when you need the space now.")
            Divider()
            if let snapshots {
                if snapshots.isEmpty {
                    ContentUnavailableView("No Snapshots", systemImage: "externaldrive.badge.timemachine",
                                           description: Text("Time Machine has no snapshots on this Mac."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(snapshots.reversed()) { snapshot in
                                SnapshotRow(model: model, snapshot: snapshot)
                                Divider().padding(.leading, 76)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Snapshots Couldn’t Be Listed", systemImage: "exclamationmark.triangle",
                                       description: Text("Time Machine didn’t say which snapshots it keeps. Look again in a moment."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            let chosen = model.chosenSnapshots
            PanelBar(text: chosen.isEmpty ? "Nothing ticked" : "\(Words.count(chosen.count, "snapshot")) ticked") {
                PawButton("Delete", look: .teal) { model.confirmingSpeed = .deleteSnapshots }
                    .disabled(chosen.isEmpty)
            }
        }
    }
}

private struct SnapshotRow: View {
    let model: AppModel
    let snapshot: LocalSnapshot

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { model.snapshotsChosen.contains(snapshot.stamp) },
                                 set: { _ in model.toggle(snapshot: snapshot) })) {
                Text(snapshot.date.formatted(date: .complete, time: .shortened))
            }
            .toggleStyle(TickBoxStyle())
            IconTile(symbol: "clock.fill", palette: .blue, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.date.formatted(date: .complete, time: .shortened)).font(.body.weight(.medium))
                Text(Words.ago(snapshot.date)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(snapshot: snapshot) }
    }
}

// MARK: Confirming

/// Asks before Speed does what was chosen.
struct ConfirmSpeedSheet: View {
    let model: AppModel
    let action: SpeedAction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            lines
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(verb) { go() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }

    private var title: String {
        switch action {
        case .runMaintenance:
            let tasks = model.chosenTasks
            return tasks.count == 1 ? "\(tasks[0].title)?" : "Run \(Words.count(tasks.count, "task"))?"
        case .deleteSnapshots: return "Delete \(Words.count(model.chosenSnapshots.count, "snapshot"))?"
        case let .removeItem(item): return "Remove “\(item.owner?.name ?? item.label)”?"
        case let .forceQuit(app): return "Force quit \(app.name)?"
        case .closeTabs: return "Close \(Words.count(model.chosenTabs.count, "tab"))?"
        }
    }

    private var subtitle: String {
        switch action {
        case .runMaintenance: return Words.list(model.chosenTasks.map(\.title)) + "."
        case .deleteSnapshots:
            let dates = model.chosenSnapshots.map { $0.date.formatted(date: .abbreviated, time: .shortened) }
            return dates.count <= 3 ? Words.list(dates) + "." : "From \(dates.first ?? "") to \(dates.last ?? "")."
        case let .removeItem(item): return item.label
        case .forceQuit: return "It closes straight away, without asking to save."
        case .closeTabs:
            let names = Set(model.chosenTabs.map(\.browser))
            return "Extra copies of pages in " + Words.list(TabBrowser.all.filter { names.contains($0.bundleID) }.map(\.name)) + "."
        }
    }

    private var verb: String {
        switch action {
        case .runMaintenance: "Run"
        case .deleteSnapshots: "Delete"
        case .removeItem: "Remove"
        case .forceQuit: "Force Quit"
        case .closeTabs: "Close Tabs"
        }
    }

    @ViewBuilder private var lines: some View {
        switch action {
        case .runMaintenance:
            let tasks = model.chosenTasks
            if tasks.contains(where: \.needsAdmin) {
                Label("macOS asks for an administrator’s password for \(Words.list(tasks.filter(\.needsAdmin).map(\.title))).",
                      systemImage: "lock")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(tasks.compactMap(\.caution), id: \.self) { caution in
                Label(caution, systemImage: "clock").fixedSize(horizontal: false, vertical: true)
            }
            if tasks.contains(.speedUpMail) {
                Label("Quit Mail first. Your messages aren’t changed.", systemImage: "envelope")
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .deleteSnapshots:
            Label("They’re deleted for good. Your backups on your Time Machine disk aren’t touched.",
                  systemImage: "externaldrive.badge.timemachine")
                .fixedSize(horizontal: false, vertical: true)
            Label("macOS asks for an administrator’s password.", systemImage: "lock")
        case let .removeItem(item):
            Label("It stops now, and doesn’t start again.", systemImage: "power")
                .fixedSize(horizontal: false, vertical: true)
            if item.scope == .user {
                Label("Its settings file goes to the Trash. Until the Trash is emptied, Activity can put it back.",
                      systemImage: "trash")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Its settings file\(item.helperTool == nil ? " is" : " and the helper tool it starts are") deleted, not moved to the Trash, as \(item.helperTool == nil ? "it belongs" : "they belong") to everyone who uses this Mac. macOS asks for an administrator’s password.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.programExists != false, item.kind != .helperTool {
                Label("To keep it but stop it starting, turn it off instead.", systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .forceQuit:
            Label("Anything not saved in it is lost.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.caution)
                .fixedSize(horizontal: false, vertical: true)
        case .closeTabs:
            Label("Each page stays open in the tab kept, and the tab showing in each window is never closed.",
                  systemImage: "rectangle.stack")
                .fixedSize(horizontal: false, vertical: true)
            Label("A tab that has moved to another page since is left open.", systemImage: "arrow.uturn.left")
                .fixedSize(horizontal: false, vertical: true)
            Label("Anything typed into a page and not sent is lost. A closed tab can be opened again from the browser’s History menu.",
                  systemImage: "exclamationmark.triangle.fill")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func go() {
        switch action {
        case .runMaintenance: model.runMaintenance()
        case .deleteSnapshots: model.deleteChosenSnapshots()
        case let .removeItem(item): model.change(item, .remove)
        case let .forceQuit(app): model.quit(app, force: true)
        case .closeTabs: model.closeChosenTabs()
        }
    }
}
