#if DEBUG
import AppKit
import SwiftUI
import TidyPawsKit

/// `TidyPaws Helper -TPPanelSnapshots <folder>` draws the menu bar panel with made-up readings to PNGs in the folder,
/// light and dark, then quits. It reads nothing of this Mac's, asks nothing of TidyPaws' window, sends no alerts and
/// changes nothing. `-TPShots typical,attention` draws only those, and `-TPLight YES` only the light ones.
@MainActor
enum PanelSnapshots {
    static func run() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: "TPPanelSnapshots") else { return false }
        Task {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let wanted = UserDefaults.standard.string(forKey: "TPShots")?.split(separator: ",").map(String.init)
            let appearances = [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")]
            for (appearance, suffix) in appearances.prefix(UserDefaults.standard.bool(forKey: "TPLight") ? 1 : 2) {
                NSApp.appearance = NSAppearance(named: appearance)
                for shot in shots where wanted?.contains(shot.name) != false {
                    await draw(shot, to: folder.appendingPathComponent("panel-\(shot.name)\(suffix).png"))
                }
            }
            print("Panel snapshots: \(folder.path)")
            exit(0)
        }
        return true
    }

    private struct Shot {
        var name: String
        var reading: MonitorReading
        var facts: HelperFacts
        var settings = TidySettings()
        var speed = SpeedTest.State.idle
        var problem: String?
        /// As tall as it needs, rather than scrolling as it would on a screen.
        var tall = true
    }

    private static func draw(_ shot: Shot, to file: URL) async {
        let monitor = MonitorModel(folder: nil)
        monitor.show(sample: shot.reading, facts: shot.facts, settings: shot.settings, problem: shot.problem)
        monitor.speedTest.show(shot.speed)
        monitor.scrollHeight = shot.tall ? 3000 : min(640, PanelWindow.room(on: NSScreen.main) - 110)
        let panel = PanelWindow { PanelHostingController.make(monitor) }
        panel.show(under: nil)
        try? await Task.sleep(for: .milliseconds(1200))
        if let window = panel.window, let picture = picture(of: window) {
            try? picture.representation(using: .png, properties: [:])?.write(to: file)
            print("  \(file.lastPathComponent): \(Int(window.frame.width)) × \(Int(window.frame.height)) points")
        }
        panel.close()
    }

    /// The window as the window server draws it, its glass over what's behind it (`CGWindowListCreateImage`, looked up
    /// at run time, as TidyPaws' own snapshots do), else drawn by its views.
    private static func picture(of window: NSWindow) -> NSBitmapImageRep? {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: Create.self)
            if let image = create(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() {
                return NSBitmapImageRep(cgImage: image)
            }
        }
        guard let frame = window.contentView?.superview,
              let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: image)
        return image
    }

    // MARK: Made-up readings

    private static let gb: Int64 = 1_000_000_000
    private static let gib: UInt64 = 1 << 30

    private static var shots: [Shot] {
        let now = Date()
        let day: TimeInterval = 24 * 60 * 60

        // A laptop that could do with a tidy, a drive and a disk image plugged in, a mouse running low.
        var typical = MonitorReading(readAt: now)
        typical.storage = StorageSnapshot(volumes: [
            .init(name: "Macintosh HD", path: "/", total: 994_662_584_320, available: 268 * gb, purgeable: 14 * gb,
                  isStartup: true),
            .init(name: "Backup", path: "/Volumes/Backup", total: 2_000 * gb, available: 410 * gb, isExternal: true),
            .init(name: "Install Xcode", path: "/Volumes/Install Xcode", total: 12 * gb, available: 0,
                  isExternal: true, isReadOnly: true),
        ], readAt: now)
        typical.trashBytes = 3_400_000_000
        typical.memory = MemorySnapshot(total: 16 * gib, app: 7 * gib + gib / 3, wired: 2 * gib + gib / 5,
                                        compressed: gib + gib / 4, cached: 4 * gib, free: gib / 2, swapTotal: 2 * gib,
                                        swapUsed: gib / 3, pressure: .normal, readAt: now)
        typical.cpu = CPUSnapshot(usage: 0.23, user: 0.15, system: 0.08, cores: [], logicalCores: 10,
                                  performanceCores: 4, efficiencyCores: 6,
                                  bootedAt: now.addingTimeInterval(-(3 * day + 4 * 3600)), readAt: now)
        typical.disk = DiskActivitySnapshot(bytesRead: 0, bytesWritten: 0, readRate: 12_400_000, writeRate: 3_100_000,
                                            readAt: now)
        var network = NetworkSnapshot(interfaces: [.init(name: "en0", received: 0, sent: 0)], primary: "en0", readAt: now)
        network.receiveRate = 1_240_000
        network.sendRate = 82_000
        typical.network = network
        typical.networkName = "Wi-Fi"
        typical.topMemory = [
            consumer("Safari", memory: 3 * gib + gib / 4, cpu: 0.04),
            consumer("Xcode", memory: 2 * gib + gib / 2, cpu: 0.06),
            consumer("Photos", memory: gib + gib / 5, cpu: 0.002),
            consumer("Mail", memory: gib / 2 + gib / 8, cpu: 0.001),
        ]
        typical.topCPU = [
            consumer("Xcode", memory: 2 * gib, cpu: 0.06),
            consumer("Safari", memory: 3 * gib, cpu: 0.04),
            MonitorReading.Consumer(path: "/usr/libexec/sharingd", name: "sharingd", memory: 30_000_000, cpu: 0.012),
            consumer("Music", memory: gib / 3, cpu: 0.004),
        ]
        typical.battery = BatterySnapshot(charge: 82, isCharging: false, onPower: false, minutesRemaining: 252,
                                          cycleCount: 312, maximumCapacityPercent: 91, condition: .normal, readAt: now)
        typical.devices = [DeviceBattery(name: "Magic Keyboard", percent: 76),
                           DeviceBattery(name: "Magic Mouse", percent: 14)]
        let typicalFacts = HelperFacts(summaries: [
            ToolSummary(tool: .systemJunk, scannedAt: now.addingTimeInterval(-16 * day), bytes: 4_100_000_000,
                        selectedBytes: 3_200_000_000, items: 820),
        ], appUpdateCount: 2, unusedApps: 2, fullDiskAccess: true, lastScan: now.addingTimeInterval(-16 * day))

        // Short of space and memory, a worn battery, no Full Disk Access, a scan under way and a new version.
        var attention = typical
        attention.storage = StorageSnapshot(volumes: [
            .init(name: "Macintosh HD", path: "/", total: 494_384_795_648, available: 19 * gb, purgeable: 3 * gb,
                  isStartup: true),
            .init(name: "Photos Archive With a Very Long Name", path: "/Volumes/Photos", total: 1_000 * gb,
                  available: 38 * gb, isExternal: true),
        ], readAt: now)
        attention.trashBytes = nil
        attention.memory = MemorySnapshot(total: 8 * gib, app: 4 * gib + gib / 2, wired: gib + gib / 2,
                                          compressed: gib + gib / 2, cached: gib / 4, free: gib / 10,
                                          swapTotal: 6 * gib, swapUsed: 5 * gib, pressure: .critical, readAt: now)
        attention.cpu?.usage = 0.91
        attention.cpu?.user = 0.74
        attention.cpu?.system = 0.17
        attention.cpu?.performanceCores = nil
        attention.cpu?.efficiencyCores = nil
        attention.cpu?.logicalCores = 8
        attention.cpu?.bootedAt = now.addingTimeInterval(-(23 * day + 2 * 3600))
        attention.battery = BatterySnapshot(charge: 100, isCharging: false, onPower: true, cycleCount: 1_104,
                                            designCapacity: 5_103, fullCapacity: 3_790, condition: .serviceRecommended,
                                            readAt: now)
        attention.devices = []
        var attentionFacts = typicalFacts
        attentionFacts.fullDiskAccess = false
        attentionFacts.updateAvailable = "1.2"
        attentionFacts.work = WorkProgress(tool: .developerJunk, tools: Tool.cleanup, kind: .scanning,
                                           bytes: 8_700_000_000)
        attentionFacts.unusedApps = 7

        // A desktop Mac with nothing to do: no battery, no devices, a speed test just run.
        var good = typical
        good.storage = StorageSnapshot(volumes: [
            .init(name: "Macintosh HD", path: "/", total: 1_995_218_165_760, available: 1_410 * gb, purgeable: 0,
                  isStartup: true),
        ], readAt: now)
        good.trashBytes = 0
        good.battery = nil
        good.devices = []
        good.network?.primary = "en1"
        good.networkName = "Ethernet"
        let goodFacts = HelperFacts(summaries: [], appUpdateCount: 0, unusedApps: 0, fullDiskAccess: true,
                                    lastScan: now.addingTimeInterval(-2 * day))
        let result = SpeedTest.Result(download: 487_300_000, upload: 41_800_000, responsiveness: 1_284, finished: now)

        var hidden = TidySettings()
        hidden.hiddenPanelSections = [.processor, .diskActivity, .network]

        return [
            Shot(name: "typical", reading: typical, facts: typicalFacts),
            Shot(name: "attention", reading: attention, facts: attentionFacts, speed: .running(since: now),
                 problem: "“Backup” couldn’t be ejected. Quit the apps using it, then try again."),
            Shot(name: "good", reading: good, facts: goodFacts, speed: .done(result)),
            Shot(name: "fewer", reading: typical, facts: typicalFacts, settings: hidden,
                 speed: .failed("The speed test couldn’t reach Apple’s servers. Check that you’re online, then try again.")),
            Shot(name: "screen", reading: typical, facts: typicalFacts, tall: false),
        ]
    }

    private static func consumer(_ name: String, memory: UInt64, cpu: Double?) -> MonitorReading.Consumer {
        let path = "/Applications/\(name).app"
        let system = "/System/Applications/\(name).app"
        let found = FileManager.default.fileExists(atPath: path) ? path : system
        return MonitorReading.Consumer(path: found, name: name, app: found, memory: memory, cpu: cpu)
    }
}
#endif
