#if DEBUG
import AppKit
import TidyPawsKit

extension HelperSelfTest {
    /// Reads every one of the menu bar's readers once, as the panel does, prints what each read and the health verdict,
    /// and fails on what can't be: a size below zero, more used than there is, a charge outside 0–100. It only looks.
    static func monitor() -> Bool {
        var failed = false
        func fail(_ what: String) {
            print("  FAILED: \(what)")
            failed = true
        }
        print("\nMenu bar monitor:")

        let storage = StorageReader().read()
        if storage.startup == nil { fail("no startup disk was read") }
        for volume in storage.volumes {
            print("  Drive \(volume.name) (\(volume.path)): \(Sizes.text(volume.usable)) usable of "
                + "\(Sizes.text(volume.total)), about \(Sizes.text(volume.purgeable)) purgeable"
                + (volume.isStartup ? ", startup" : "") + (volume.isExternal ? ", external" : "")
                + (volume.isReadOnly ? ", read only" : ""))
            if volume.total <= 0 || volume.available < 0 || volume.purgeable < 0 || volume.usable > volume.total {
                fail("\(volume.name)’s sizes don’t add up")
            }
        }
        var measure = TrashMeasure()
        let trash = measure.bytes(now: Date(), volumes: storage.volumes)
        print("  Trash: \(trash.map(Sizes.text) ?? "can’t be measured without Full Disk Access")")
        if let trash, trash < 0 { fail("the Trash measured below zero") }

        guard let memory = MemoryReader().read() else {
            fail("memory couldn’t be read")
            return false
        }
        print("  Memory: \(PanelText.memory(memory.used)) used of \(PanelText.memory(memory.total)): apps "
            + "\(PanelText.memory(memory.app)), wired \(PanelText.memory(memory.wired)), compressed "
            + "\(PanelText.memory(memory.compressed)); swap \(PanelText.memory(memory.swapUsed)) of "
            + "\(PanelText.memory(memory.swapTotal)); pressure \(memory.pressure.title)")
        if memory.total == 0 || memory.used > memory.total || memory.swapUsed > memory.swapTotal {
            fail("memory’s figures don’t add up")
        }

        // Rates come from two readings, a moment apart.
        var cpuReader = CPUReader(), diskReader = DiskActivityReader(), networkReader = NetworkReader()
        var processReader = ProcessReader()
        _ = cpuReader.read()
        _ = diskReader.read()
        _ = networkReader.read()
        _ = processReader.read()
        Thread.sleep(forTimeInterval: 1)
        let cpu = cpuReader.read()
        print("  Processor: \(PanelText.percent(cpu.usage)) busy (apps \(PanelText.percent(cpu.user)), macOS "
            + "\(PanelText.percent(cpu.system))); \(MonitorPanelView.cores(cpu)); up for "
            + "\(cpu.uptime.map(PanelText.duration) ?? "?")")
        for share in [cpu.usage, cpu.user, cpu.system].compactMap({ $0 }) + cpu.cores where !(0 ... 1).contains(share) {
            fail("a processor share of \(share), outside 0–1")
        }
        if cpu.usage == nil { fail("the processor’s second reading gave no usage") }
        if cpu.logicalCores < 1 { fail("no processor cores") }
        if (cpu.uptime ?? -1) < 0 { fail("no time since the Mac started") }

        if let disk = diskReader.read() {
            print("  Disk activity: reading \(PanelText.rate(disk.readRate)), writing \(PanelText.rate(disk.writeRate))")
            if (disk.readRate ?? 0) < 0 || (disk.writeRate ?? 0) < 0 { fail("a disk rate below zero") }
        } else {
            print("  Disk activity: no drive reports it")
        }

        let network = networkReader.read()
        print("  Network: \(network.primary.map { "\(MonitorSampler.interfaceName($0)) (\($0))" } ?? "not connected"), "
            + "receiving \(PanelText.rate(network.receiveRate)), sending \(PanelText.rate(network.sendRate))")
        if (network.receiveRate ?? 0) < 0 || (network.sendRate ?? 0) < 0 { fail("a network rate below zero") }

        let processes = processReader.read()
        if processes.processes.isEmpty { fail("no running programs were read") }
        let topMemory = MonitorReading.consumers(processes.processes, cores: cpu.logicalCores) { Double($0.memory) }
        let topCPU = MonitorReading.consumers(processes.processes, cores: cpu.logicalCores) { $0.cpu ?? -1 }
        print("  Programs: \(processes.processes.count) of this account’s")
        for consumer in topMemory {
            print("    \(PanelText.memory(consumer.memory))  \(consumer.name)\(consumer.app == nil ? "" : " (app)")")
        }
        for consumer in topCPU {
            print("    \(PanelText.percent(consumer.cpu))  \(consumer.name)")
            if let share = consumer.cpu, share < 0 || share > 1.01 { fail("\(consumer.name) used \(share) of the processor") }
        }

        if let battery = BatteryReader().read() {
            print("  Battery: \(battery.charge)%, \(MonitorPanelView.batteryState(battery)) "
                + MonitorPanelView.batteryCondition(battery))
            if !(0 ... 100).contains(battery.charge) { fail("a battery charge of \(battery.charge)%") }
            if let minutes = battery.minutesRemaining, minutes < 0 { fail("negative time left on the battery") }
            if let health = battery.health, !(0 ... 1).contains(health) { fail("a battery health of \(health)") }
        } else {
            print("  Battery: none")
        }
        let devices = DeviceBatteryReader().read().devices
        print("  Device batteries: " + (devices.isEmpty ? "none report one"
            : devices.map { "\($0.name) \($0.percent)%" }.joined(separator: ", ")))
        for device in devices where !(0 ... 100).contains(device.percent) {
            fail("\(device.name)’s battery at \(device.percent)%")
        }

        // The verdict from what was read, as the panel judges it with nothing else known.
        var reading = MonitorReading(storage: storage, trashBytes: trash, memory: memory, cpu: cpu)
        reading.battery = BatteryReader().read()
        let facts = HelperFacts(fullDiskAccess: Access.hasFullDiskAccess(),
                                lastScan: UserDefaults.standard.object(forKey: "monitorLastScan") as? Date)
        let verdict = HealthVerdict.judge(MonitorModel.healthInputs(reading: reading, facts: facts))
        print("  Health: \(verdict.health.title)")
        for reason in verdict.reasons { print("    \(reason.text)") }

        // The alerts, against this reading: listed, never sent.
        var pressure = PressureHistory()
        pressure.record(memory.pressure, at: Date())
        let alerts = MonitorAlerts.current(storage: storage, trashBytes: trash, pressure: pressure, devices: devices)
        print("  Alerts that would be sent now: " + (alerts.isEmpty ? "none" : alerts.map(\.title).joined(separator: "; ")))

        // The alerts' record keeps snoozes between launches, readable only by the person.
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TidyPaws-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Alerts.json")
            var record = AlertRecord()
            record.snoozes.snooze("trashOverLimit", for: .week)
            record.snoozes.snooze("deviceBatteryLow:Magic Mouse", for: .forever)
            try record.save(to: file)
            let mode = ((try FileManager.default.attributesOfItem(atPath: file.path))[.posixPermissions] as? Int) ?? 0
            if mode & 0o077 != 0 { fail("the alerts’ record can be read by others (mode \(String(mode, radix: 8)))") }
            if AlertRecord.load(from: file) != record { fail("the alerts’ record didn’t read back as it was saved") }
            record.wake(kinds: [.deviceBatteryLow])
            if record.snoozes.isSnoozed("deviceBatteryLow:Magic Mouse") || !record.snoozes.isSnoozed("trashOverLimit") {
                fail("turning an alert back on didn’t wake only its own snoozes")
            }
        } catch {
            fail("the alerts’ record couldn’t be saved: \(error.localizedDescription)")
        }
        print(failed ? "  Monitor FAILED" : "  Monitor: every reading makes sense.")
        return !failed
    }
}
#endif
