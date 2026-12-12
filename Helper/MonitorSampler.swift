import Foundation
import SystemConfiguration
import TidyPawsKit

/// Everything the menu bar panel shows, read at one moment. What wasn't read, or can't be on this Mac, is nil.
nonisolated struct MonitorReading: Sendable, Equatable {
    var storage: StorageSnapshot?
    /// What's in the Trash, on this Mac and its drives; nil when it can't be measured (no Full Disk Access).
    var trashBytes: Int64?
    var memory: MemorySnapshot?
    var cpu: CPUSnapshot?
    var disk: DiskActivitySnapshot?
    var network: NetworkSnapshot?
    /// The network interface the Mac is using, as System Settings names it ("Wi-Fi").
    var networkName: String?
    /// The apps using the most memory, and the most processor, with their helpers counted in.
    var topMemory: [Consumer] = []
    var topCPU: [Consumer] = []
    var battery: BatterySnapshot?
    var devices: [DeviceBattery] = []
    var readAt = Date()

    /// An app and its helpers, or a program on its own, and what it's using.
    struct Consumer: Sendable, Equatable, Identifiable {
        /// The app's path, or the program's.
        var path: String
        var name: String
        /// The app it's part of, when it's in one: what Quit would quit.
        var app: String?
        /// Its programs' process IDs: the app's own among them, when it's an app.
        var pids: [Int32] = []
        var memory: UInt64
        /// The processor it used, as a share of the whole processor, from 0 to 1; nil when not known yet.
        var cpu: Double?

        var id: String { path }
    }

    /// Adds each app's helpers in with the app, as people think of them, and keeps the `count` using the most.
    static func consumers(_ processes: [ProcessUsage], cores: Int, count: Int = 4,
                          by measure: (Consumer) -> Double) -> [Consumer] {
        var grouped: [String: Consumer] = [:]
        for process in processes {
            let key = process.app ?? process.path
            let share = process.cpu.map { $0 / Double(max(cores, 1)) }
            if var known = grouped[key] {
                known.pids.append(process.pid)
                known.memory += process.memory
                if let share { known.cpu = (known.cpu ?? 0) + share }
                grouped[key] = known
            } else {
                let name = process.app.map(Self.appName) ?? process.name
                grouped[key] = Consumer(path: key, name: name, app: process.app, pids: [process.pid],
                                        memory: process.memory, cpu: share)
            }
        }
        return Array(grouped.values.sorted { measure($0) != measure($1) ? measure($0) > measure($1) : $0.name < $1.name }
            .prefix(count))
    }

    /// An app's name as Finder shows it, without ".app".
    static func appName(_ path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// Reads the Mac for the menu bar, away from the main thread: some readings, such as a drive's space, can take a moment
/// when a drive is waking. It keeps the readers whose rates come from the reading before.
actor MonitorSampler {
    enum Scope: Sendable {
        /// Everything the panel shows.
        case panel
        /// Only what the alerts need: the drives, the Trash, memory pressure and devices' batteries.
        case alerts
    }

    private var cpu = CPUReader()
    private var disk = DiskActivityReader()
    private var network = NetworkReader()
    private var processes = ProcessReader()
    private var trash = TrashMeasure()

    /// Starts the rates afresh, so the first figures after the panel opens cover the moment before, not the last
    /// time it was open.
    func restartRates() {
        cpu = CPUReader()
        disk = DiskActivityReader()
        network = NetworkReader()
        processes = ProcessReader()
    }

    func read(_ scope: Scope, now: Date = Date()) -> MonitorReading {
        var reading = MonitorReading(readAt: now)
        reading.storage = StorageReader().read(now: now)
        reading.trashBytes = trash.bytes(now: now, volumes: reading.storage?.volumes ?? [])
        reading.memory = MemoryReader().read(now: now)
        reading.devices = DeviceBatteryReader().read(now: now).devices
        guard scope == .panel else { return reading }
        let processor = cpu.read(now: now)
        reading.cpu = processor
        reading.disk = disk.read(now: now)
        let traffic = network.read(now: now)
        reading.network = traffic
        reading.networkName = traffic.primary.map(Self.interfaceName)
        let running = processes.read(now: now).processes
        reading.topMemory = MonitorReading.consumers(running, cores: processor.logicalCores) { Double($0.memory) }
        reading.topCPU = MonitorReading.consumers(running, cores: processor.logicalCores) { $0.cpu ?? -1 }
            .filter { $0.cpu != nil }
        reading.battery = BatteryReader().read(now: now)
        return reading
    }

    /// "Wi-Fi" for en0, as System Settings names the interface, from System Configuration. The name of the network
    /// itself isn't read: macOS asks for Location access for that.
    nonisolated static func interfaceName(_ bsd: String) -> String {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        for interface in interfaces where SCNetworkInterfaceGetBSDName(interface) as String? == bsd {
            if let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? { return name }
        }
        if bsd.hasPrefix("utun") || bsd.hasPrefix("ipsec") { return "VPN" }
        return bsd
    }
}

/// Measures the Trash: the home folder's and the person's own on every other drive, as Finder's Empty Trash would take
/// them. It only looks. Walking a full Trash takes a moment, so it's measured again only when something was put in or
/// taken out (its folders' dates change), or after a while in any case.
nonisolated struct TrashMeasure: Sendable {
    private var measured: (signature: [String: Date], bytes: Int64?, at: Date)?
    /// How long a measure stands when nothing seems to have changed.
    static let lasts: TimeInterval = 10 * 60

    /// nil when the Trash can't be looked in: macOS keeps it from apps without Full Disk Access.
    mutating func bytes(now: Date, volumes: [StorageSnapshot.Volume],
                        home: String = NSHomeDirectory()) -> Int64? {
        let folders = Self.folders(home: home, volumes: volumes)
        var signature: [String: Date] = [:]
        for folder in folders { signature[folder] = Walker.Item.at(folder)?.modified }
        if let measured, measured.signature == signature, now.timeIntervalSince(measured.at) < Self.lasts {
            return measured.bytes
        }
        let bytes = Self.measure(folders)
        self.measured = (signature, bytes, now)
        return bytes
    }

    /// The home folder's Trash, then each other drive's for this person.
    static func folders(home: String, volumes: [StorageSnapshot.Volume]) -> [String] {
        let uid = getuid()
        return [home + "/.Trash"] + volumes.filter { !$0.isStartup && !$0.isReadOnly }.map { "\($0.path)/.Trashes/\(uid)" }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// The space what's in them takes, each file once; nil when the home folder's can't be opened.
    static func measure(_ folders: [String]) -> Int64? {
        var tally = SpaceTally()
        for (index, folder) in folders.enumerated() {
            guard let opened = opendir(folder) else {
                if index == 0 { return nil }
                continue
            }
            closedir(opened)
            Walker().walk(folder) { item in
                if item.depth > 0 { tally.add(item) }
                return .goOn
            }
        }
        return tally.allocated
    }
}
