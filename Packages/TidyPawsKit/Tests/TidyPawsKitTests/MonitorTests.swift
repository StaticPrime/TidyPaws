import Foundation
import Testing
@testable import TidyPawsKit

@Suite("The menu bar's readers, on this Mac")
struct MonitorReaderTests {
    @Test("Memory adds up")
    func memory() throws {
        let memory = try #require(MemoryReader().read())
        #expect(memory.total > 0 && memory.total == ProcessInfo.processInfo.physicalMemory)
        #expect(memory.app > 0 && memory.wired > 0)
        #expect(memory.used + memory.cached + memory.free <= memory.total)
        #expect(memory.swapUsed <= memory.swapTotal)
        #expect((0...1).contains(memory.usedFraction))
    }

    @Test("The processor's cores are counted, and usage between two reads is a share")
    func cpu() throws {
        var reader = CPUReader()
        let first = reader.read()
        #expect(first.logicalCores > 0 && first.usage == nil && first.cores.isEmpty)
        Thread.sleep(forTimeInterval: 0.25)
        let second = reader.read()
        let usage = try #require(second.usage)
        #expect((0...1).contains(usage) && second.cores.count == second.logicalCores)
        #expect(second.cores.allSatisfy { (0...1).contains($0) })
        if let performance = second.performanceCores, let efficiency = second.efficiencyCores {
            #expect(performance + efficiency == second.logicalCores)
        }
        let booted = try #require(second.bootedAt)
        #expect(booted < Date() && (second.uptime ?? 0) > 0)
    }

    @Test("Running programs are listed with their memory, and processor use between two reads")
    func processes() throws {
        var reader = ProcessReader()
        let first = reader.read()
        #expect(!first.processes.isEmpty && first.processes.allSatisfy { $0.cpu == nil })
        // Some work, so this program has used some processor between the reads.
        var sum = 0.0
        for index in 0..<2_000_000 { sum += sqrt(Double(index)) }
        #expect(sum > 0)
        let second = reader.read()
        let me = try #require(second.processes.first { $0.pid == getpid() })
        #expect(me.memory > 0 && me.cpuTime > 0 && (me.cpu ?? -1) >= 0)
        #expect(second.topByMemory(3).count <= 3)
        #expect(ProcessReader.isRunning(me.path))
        #expect(!ProcessReader.isRunning("/nowhere/TidyPaws-not-running"))
    }

    @Test("Drives report what they've read and written")
    func disks() throws {
        var reader = DiskActivityReader()
        let firstRead = reader.read()
        let first = try #require(firstRead)
        #expect(first.bytesRead > 0 && first.readRate == nil)
        Thread.sleep(forTimeInterval: 0.1)
        let secondRead = reader.read()
        let second = try #require(secondRead)
        #expect((second.readRate ?? -1) >= 0 && (second.writeRate ?? -1) >= 0)
    }

    @Test("Network interfaces are counted, without the loopback one")
    func network() {
        var reader = NetworkReader()
        let first = reader.read()
        #expect(!first.interfaces.contains { $0.name == "lo0" })
        if let primary = first.primary, first.interfaces.contains(where: { $0.name == primary }) {
            #expect(first.counted == [primary])
        }
        Thread.sleep(forTimeInterval: 0.1)
        let second = reader.read()
        if second.counted == first.counted, !second.counted.isEmpty {
            #expect((second.receiveRate ?? -1) >= 0 && (second.sendRate ?? -1) >= 0)
        }
    }

    @Test("The battery, when there is one, reads in range")
    func battery() {
        guard let battery = BatteryReader().read() else { return }
        #expect((0...100).contains(battery.charge))
        #expect((battery.cycleCount ?? 0) >= 0)
        if let health = battery.health { #expect(health > 0 && health <= 1) }
        for device in DeviceBatteryReader().read().devices { #expect((0...100).contains(device.percent)) }
    }

    @Test("The startup disk has a size, and room no bigger than it")
    func storage() throws {
        let storage = StorageReader().read()
        let startup = try #require(storage.startup)
        #expect(startup.total > 0 && startup.available > 0 && startup.purgeable >= 0)
        #expect(startup.usable <= startup.total && !startup.isExternal)
        #expect(storage.volumes.filter(\.isStartup).count == 1)
    }
}

@Suite("The menu bar's sums")
struct MonitorMathTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("Rates come from two readings of a counter, and not when it went backwards")
    func rates() {
        #expect(MonitorMath.rate(from: 100, to: 1_100, over: 2) == 500)
        #expect(MonitorMath.rate(from: 1_100, to: 100, over: 2) == nil)
        #expect(MonitorMath.rate(from: 100, to: 200, over: 0) == nil)
        #expect(MonitorMath.fraction(1, of: 4) == 0.25)
        #expect(MonitorMath.fraction(5, of: 4) == 1)
        #expect(MonitorMath.fraction(1, of: 0) == nil)
        #expect(ProcessUsage.cpuShare(from: 10, to: 13, over: 2) == 1.5)
        #expect(ProcessUsage.cpuShare(from: 13, to: 10, over: 2) == nil)
    }

    @Test("Memory is divided as Activity Monitor divides it")
    func memory() {
        let pages = MemoryPages(pageSize: 16_384, internalPages: 100_000, purgeable: 10_000, external: 50_000,
                                wired: 20_000, compressor: 5_000)
        let total: UInt64 = 8 << 30
        let memory = MemoryReader.snapshot(pages, total: total, swapTotal: 2 << 30, swapUsed: 1 << 30,
                                           pressure: .warning, at: start)
        #expect(memory.app == 90_000 * 16_384)
        #expect(memory.wired == 20_000 * 16_384 && memory.compressed == 5_000 * 16_384)
        #expect(memory.cached == 60_000 * 16_384)
        #expect(memory.used == 115_000 * 16_384)
        #expect(memory.free == total - 175_000 * 16_384)
        #expect(memory.usedFraction == Double(115_000 * 16_384) / Double(total))
        #expect(MemoryPressure(level: 1) == .normal && MemoryPressure(level: 2) == .warning)
        #expect(MemoryPressure(level: 4) == .critical && MemoryPressure(level: 3) == nil)
        #expect(MemoryPressure.critical > .warning && MemoryPressure.warning > .normal)
    }

    @Test("Processor usage weighs each core by its ticks, and survives the counters filling up")
    func cpu() throws {
        let before = [CPUTicks(user: 100, system: 50, idle: 850, nice: 0),
                      CPUTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)]
        let after = [CPUTicks(user: 700, system: 200, idle: 1_100, nice: 0),
                     CPUTicks(user: 10, system: 0, idle: 60, nice: 0)]
        // The first core: 750 busy of 1,000. The second: 20 busy (across the wrap) of 80.
        let usage = try #require(CPUReader.usage(from: before, to: after))
        #expect(usage.cores == [0.75, 0.25])
        #expect(usage.total == 770.0 / 1_080 && usage.user == 620.0 / 1_080 && usage.system == 150.0 / 1_080)
        #expect(CPUReader.usage(from: before, to: Array(after.prefix(1))) == nil)
        #expect(CPUReader.usage(from: before, to: before) == nil)
        let core = try #require(after[0].usage(since: before[0]))
        #expect(core.user == 0.6 && core.system == 0.15)
    }

    @Test("Disk rates come from two snapshots")
    func disk() {
        let first = DiskActivitySnapshot(bytesRead: 1_000, bytesWritten: 5_000, readAt: start)
        let second = DiskActivitySnapshot(bytesRead: 3_000, bytesWritten: 5_500, readAt: start.addingTimeInterval(2))
            .rates(since: first)
        #expect(second.readRate == 1_000 && second.writeRate == 250)
        // A drive was ejected, and the totals fell.
        let fewer = DiskActivitySnapshot(bytesRead: 10, bytesWritten: 10, readAt: start.addingTimeInterval(4))
            .rates(since: second)
        #expect(fewer.readRate == nil && fewer.writeRate == nil)
    }

    @Test("Network rates count the primary interface alone, and only when it didn't change")
    func network() {
        let wifi = NetworkSnapshot.Interface(name: "en0", received: 1_000, sent: 100)
        let vpn = NetworkSnapshot.Interface(name: "utun3", received: 900, sent: 90)
        let down = NetworkSnapshot.Interface(name: "en5", received: 50, sent: 5, isUp: false)
        let first = NetworkSnapshot(interfaces: [wifi, vpn, down], primary: "en0", readAt: start)
        #expect(first.counted == ["en0"] && first.received == 1_000 && first.sent == 100)
        var later = wifi
        later.received = 5_000
        later.sent = 300
        let second = NetworkSnapshot(interfaces: [later, vpn, down], primary: "en0", readAt: start.addingTimeInterval(2))
            .rates(since: first)
        #expect(second.receiveRate == 2_000 && second.sendRate == 100)
        // No primary: every interface that's up.
        let none = NetworkSnapshot(interfaces: [wifi, vpn, down], primary: nil, readAt: start)
        #expect(none.counted == ["en0", "utun3"] && none.received == 1_900)
        let moved = NetworkSnapshot(interfaces: [later, vpn], primary: "utun3", readAt: start.addingTimeInterval(4))
            .rates(since: second)
        #expect(moved.receiveRate == nil)
    }

    @Test("The battery's figures come from its power source and its registry entry")
    func battery() throws {
        let source: [String: Any] = ["Current Capacity": 80, "Max Capacity": 100, "Is Charging": false,
                                     "Power Source State": "Battery Power", "Time to Empty": 300,
                                     "BatteryHealth": "Good", "Type": "InternalBattery"]
        let appleSilicon: [String: Any] = ["CycleCount": 75, "BatteryData": ["DesignCapacity": 6249,
                                                                            "NominalChargeCapacity": 5973,
                                                                            "AppleRawMaxCapacity": 5821]]
        let battery = try #require(BatteryReader.snapshot(powerSource: source, registry: appleSilicon, at: start))
        #expect(battery.charge == 80 && !battery.isCharging && !battery.onPower && battery.minutesRemaining == 300)
        #expect(battery.cycleCount == 75 && battery.designCapacity == 6249 && battery.fullCapacity == 5973)
        #expect(battery.health == 5973.0 / 6249 && battery.condition == .normal)

        var charging = source
        charging["Is Charging"] = true
        charging["Power Source State"] = "AC Power"
        charging["Time to Full Charge"] = 45
        let intel: [String: Any] = ["CycleCount": 900, "DesignCapacity": 5000, "AppleRawMaxCapacity": 3900]
        let plugged = try #require(BatteryReader.snapshot(powerSource: charging, registry: intel, at: start))
        #expect(plugged.isCharging && plugged.onPower && plugged.minutesRemaining == 45)
        #expect(plugged.health == 0.78)

        var full = charging
        full["Is Charging"] = false
        #expect(BatteryReader.snapshot(powerSource: full, registry: nil, at: start)?.minutesRemaining == nil)
        var working = source
        working["Time to Empty"] = -1
        #expect(BatteryReader.snapshot(powerSource: working, registry: nil, at: start)?.minutesRemaining == nil)
        #expect(BatteryReader.snapshot(powerSource: [:], registry: nil, at: start) == nil)

        // Apple silicon's power sources don't say how the battery is: its registry entry and capacity do.
        var silent = source
        silent["BatteryHealth"] = nil
        var worn = appleSilicon
        worn["BatteryData"] = ["DesignCapacity": 6249, "NominalChargeCapacity": 4800, "PermanentFailureStatus": 0]
        #expect(BatteryReader.snapshot(powerSource: silent, registry: appleSilicon, at: start)?.condition == .normal)
        #expect(BatteryReader.snapshot(powerSource: silent, registry: worn, at: start)?.condition == .serviceRecommended)
        #expect(BatteryReader.snapshot(powerSource: silent, registry: nil, at: start)?.condition == .unknown)
        var reported = appleSilicon
        reported["MaximumCapacityPercent"] = 97
        #expect(BatteryReader.snapshot(powerSource: silent, registry: reported, at: start)?.health == 0.97)
        #expect(BatteryReader.condition(health: nil, healthCondition: nil, permanentFailure: 0, capacity: 0.97) == .normal)
        #expect(BatteryReader.condition(health: nil, healthCondition: nil, permanentFailure: 1, capacity: 0.97)
            == .serviceRecommended)
        #expect(BatteryReader.condition(health: nil, healthCondition: nil, capacity: 0.79) == .serviceRecommended)
        #expect(BatteryReader.condition(health: "Good", healthCondition: nil) == .normal)
        #expect(BatteryReader.condition(health: "Good", healthCondition: "Permanent Battery Failure")
            == .serviceRecommended)
        #expect(BatteryReader.condition(health: "Poor", healthCondition: "") == .serviceRecommended)
        #expect(BatteryReader.condition(health: nil, healthCondition: nil) == .unknown)
    }

    @Test("A device's battery is read from its registry entry when it's in range and named")
    func devices() {
        #expect(DeviceBatteryReader.device(from: ["BatteryPercent": 64, "Product": "Magic Mouse",
                                                  "DeviceAddress": "aa-bb-cc"])
            == DeviceBattery(name: "Magic Mouse", percent: 64, address: "aa-bb-cc"))
        #expect(DeviceBatteryReader.device(from: ["BatteryPercent": 150, "Product": "Magic Mouse"]) == nil)
        #expect(DeviceBatteryReader.device(from: ["BatteryPercent": 50]) == nil)
    }

    @Test("A drive's usable room counts what macOS can purge")
    func storage() {
        let volume = StorageSnapshot.Volume(name: "Macintosh HD", path: "/", total: 1_000, available: 50, purgeable: 30,
                                            isStartup: true)
        #expect(volume.usable == 80 && volume.freeFraction == 0.08)
        #expect(StorageSnapshot.Volume(name: "Empty", path: "/x", total: 0, available: 0).freeFraction == 0)
    }

    @Test("Snapshots go through JSON unchanged")
    func codable() throws {
        let snapshot = StorageSnapshot(volumes: [StorageSnapshot.Volume(name: "Backup", path: "/Volumes/Backup",
                                                                        total: 10, available: 1, isExternal: true)],
                                       readAt: start)
        let decoded = try JSONDecoder().decode(StorageSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded == snapshot)
        var cpu = CPUReader()
        let read = cpu.read(now: start)
        #expect(try JSONDecoder().decode(CPUSnapshot.self, from: JSONEncoder().encode(read)) == read)
    }
}
