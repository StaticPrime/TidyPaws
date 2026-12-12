import AppKit
import ServiceManagement
import TidyPawsKit

/// Something in Speed waiting to be confirmed.
enum SpeedAction: Identifiable, Equatable {
    case runMaintenance
    case deleteSnapshots
    case removeItem(BackgroundItem)
    case forceQuit(HeavyApp)
    case closeTabs

    var id: String {
        switch self {
        case .runMaintenance: "maintenance"
        case .deleteSnapshots: "snapshots"
        case let .removeItem(item): "remove:" + item.path
        case let .forceQuit(app): "force-quit:" + app.path
        case .closeTabs: "close-tabs"
        }
    }
}

/// How Heavy Apps are listed.
enum HeavyOrder: String, CaseIterable, Identifiable {
    case memory = "Memory"
    case processor = "Processor"

    var id: Self { self }
}

extension AppModel {
    // MARK: Looking

    func lookAtSpeed() {
        go(.speed)
        maintained = [:]
        Task {
            if let report = await send(.lookAtSpeed)?.speed { take(speed: report) }
        }
    }

    /// Reads Speed's last look again when it changes.
    func takeSpeed(_ snapshot: HelperSnapshot) {
        guard let at = snapshot.speedAt, at != seenSpeed, !loadingSpeed else { return }
        seenSpeed = at
        loadingSpeed = true
        Task {
            if let report = await send(.speed)?.speed { take(speed: report) }
            loadingSpeed = false
        }
    }

    func take(speed report: SpeedReport) {
        speed = report
        let stamps = Set((report.snapshots ?? []).map(\.stamp))
        snapshotsChosen = snapshotsChosen.intersection(stamps)
    }

    // MARK: Maintenance

    func toggle(_ task: MaintenanceTask) {
        if maintenanceChosen.contains(task) { maintenanceChosen.remove(task) } else { maintenanceChosen.insert(task) }
    }

    /// The ticked tasks, in the order they're listed.
    var chosenTasks: [MaintenanceTask] { MaintenanceTask.allCases.filter(maintenanceChosen.contains) }

    func runMaintenance() {
        confirmingSpeed = nil
        let tasks = chosenTasks
        guard !tasks.isEmpty else { return }
        for task in tasks { maintained[task] = nil }
        Task {
            guard let reply = await send(.runMaintenance(tasks)) else { return }
            if let report = reply.speed { take(speed: report) }
            for outcome in reply.maintained ?? [] {
                maintained[outcome.task] = outcome
                if outcome.status == .done { maintenanceChosen.remove(outcome.task) }
            }
        }
    }

    // MARK: Background items

    /// Turns an item off or on. What starts for everyone asks for a password, which is its own confirmation.
    func change(_ item: BackgroundItem, _ action: BackgroundItemAction) {
        if item.scope == .insideApp {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        confirmingSpeed = nil
        Task {
            if let report = await send(.changeBackgroundItem(item.path, action))?.speed { take(speed: report) }
        }
    }

    // MARK: Time Machine snapshots

    func toggle(snapshot: LocalSnapshot) {
        if snapshotsChosen.contains(snapshot.stamp) { snapshotsChosen.remove(snapshot.stamp) }
        else { snapshotsChosen.insert(snapshot.stamp) }
    }

    var chosenSnapshots: [LocalSnapshot] { (speed?.snapshots ?? []).filter { snapshotsChosen.contains($0.stamp) } }

    func deleteChosenSnapshots() {
        confirmingSpeed = nil
        let stamps = chosenSnapshots.map(\.stamp)
        guard !stamps.isEmpty else { return }
        Task {
            if let report = await send(.deleteSnapshots(stamps))?.speed { take(speed: report) }
        }
    }

    // MARK: Heavy apps

    /// Reads what each app is using every two seconds, until the task is cancelled: while Heavy Apps is open.
    func watchHeavyApps() async {
        #if DEBUG
        // Snapshots show made-up apps.
        if Snapshots.isWanted { return }
        #endif
        // TidyPaws itself, whose Helper is inside it.
        let leaving: Set<String> = [Bundle.main.bundlePath]
        while !Task.isCancelled {
            let reader = processes
            let (read, snapshot) = await Task.detached(priority: .utility) {
                var reader = reader
                let snapshot = reader.read()
                return (reader, snapshot)
            }.value
            processes = read
            heavyApps = HeavyApp.group(snapshot, leaving: leaving)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// The heavy apps in the order chosen.
    var heavyAppsInOrder: [HeavyApp] {
        guard let apps = heavyApps else { return [] }
        switch heavyOrder {
        case .memory: return apps
        case .processor: return apps.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }
        }
    }

    /// Asks an app to quit, as its own Quit command does: it asks to save anything unsaved first.
    func quit(_ app: HeavyApp, force: Bool = false) {
        confirmingSpeed = nil
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path }
        guard !running.isEmpty else {
            problem = "\(app.name) can’t be quit from here. Quit it from its own menu, or with Activity Monitor."
            return
        }
        for one in running { _ = force ? one.forceTerminate() : one.terminate() }
    }

    #if DEBUG
    /// For `-TPSnapshots`: shows a made-up look at Speed.
    func show(speed report: SpeedReport?, part: Tool = .maintenance, tasks: Set<MaintenanceTask> = [],
              snapshots: Set<String> = [], outcomes: [MaintenanceOutcome] = [], heavy: [HeavyApp]? = nil) {
        speed = report
        speedPart = part
        maintenanceChosen = tasks
        snapshotsChosen = snapshots
        maintained = Dictionary(outcomes.map { ($0.task, $0) }, uniquingKeysWith: { a, _ in a })
        heavyApps = heavy
    }
    #endif
}
