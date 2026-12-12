import Foundation

/// How hard macOS is working to find memory, as it says itself. Warning means it's compressing and swapping more than
/// it would like; critical means apps are about to be asked to give memory back.
public enum MemoryPressure: String, Codable, Sendable, CaseIterable, Comparable {
    case normal, warning, critical

    /// From `kern.memorystatus_vm_pressure_level`: 1, 2 or 4.
    public init?(level: Int) {
        switch level {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Under Pressure"
        case .critical: "Critical"
        }
    }

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: MemoryPressure, b: MemoryPressure) -> Bool { a.rank < b.rank }
}

/// The memory panel's figures, in bytes, as Activity Monitor divides them.
public struct MemorySnapshot: Codable, Sendable, Equatable {
    /// The memory this Mac has.
    public var total: UInt64
    /// What apps are using.
    public var app: UInt64
    /// What macOS keeps for itself and can't move out of memory.
    public var wired: UInt64
    /// What's been squeezed to make room.
    public var compressed: UInt64
    /// Copies of files kept in case they're wanted again, which macOS drops whenever the room is needed.
    public var cached: UInt64
    /// What's doing nothing at all.
    public var free: UInt64
    public var swapTotal: UInt64
    public var swapUsed: UInt64
    public var pressure: MemoryPressure
    public var readAt: Date

    public init(total: UInt64, app: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, free: UInt64,
                swapTotal: UInt64, swapUsed: UInt64, pressure: MemoryPressure, readAt: Date) {
        self.total = total
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
        self.free = free
        self.swapTotal = swapTotal
        self.swapUsed = swapUsed
        self.pressure = pressure
        self.readAt = readAt
    }

    /// What Activity Monitor calls Memory Used.
    public var used: UInt64 { app + wired + compressed }
    public var usedFraction: Double { MonitorMath.fraction(Double(used), of: Double(total)) ?? 0 }
}

/// The page counts the kernel gives, which the snapshot is worked out from.
public struct MemoryPages: Sendable, Equatable {
    public var pageSize: UInt64
    /// Pages holding apps' own data, purgeable ones included.
    public var internalPages: UInt64
    /// Pages apps have said can be thrown away.
    public var purgeable: UInt64
    /// Pages holding copies of files.
    public var external: UInt64
    public var wired: UInt64
    /// Pages the compressor occupies.
    public var compressor: UInt64

    public init(pageSize: UInt64, internalPages: UInt64, purgeable: UInt64, external: UInt64, wired: UInt64,
                compressor: UInt64) {
        self.pageSize = pageSize
        self.internalPages = internalPages
        self.purgeable = purgeable
        self.external = external
        self.wired = wired
        self.compressor = compressor
    }
}

/// Reads how memory is being used: `host_statistics64` for the pages, `vm.swapusage` for swap and
/// `kern.memorystatus_vm_pressure_level` for the pressure.
public struct MemoryReader: Sendable {
    public init() {}

    public func read(now: Date = Date()) -> MemorySnapshot? {
        guard let pages = Self.pages(), let total = MonitorSysctl.value("hw.memsize", as: UInt64.self) else { return nil }
        let swap = MonitorSysctl.value("vm.swapusage", as: xsw_usage.self)
        let pressure = MonitorSysctl.integer("kern.memorystatus_vm_pressure_level").flatMap(MemoryPressure.init(level:))
        return Self.snapshot(pages, total: total, swapTotal: swap?.xsu_total ?? 0, swapUsed: swap?.xsu_used ?? 0,
                             pressure: pressure ?? .normal, at: now)
    }

    /// Activity Monitor's division: apps' memory is their own pages less what they've said can be thrown away,
    /// and what's thrown away first is counted with the files' copies.
    public static func snapshot(_ pages: MemoryPages, total: UInt64, swapTotal: UInt64, swapUsed: UInt64,
                                pressure: MemoryPressure, at date: Date) -> MemorySnapshot {
        let size = pages.pageSize
        let app = pages.internalPages > pages.purgeable ? (pages.internalPages - pages.purgeable) * size : 0
        let wired = pages.wired * size
        let compressed = pages.compressor * size
        let cached = (pages.external + pages.purgeable) * size
        let taken = app + wired + compressed + cached
        return MemorySnapshot(total: total, app: app, wired: wired, compressed: compressed, cached: cached,
                              free: total > taken ? total - taken : 0, swapTotal: swapTotal, swapUsed: swapUsed,
                              pressure: pressure, readAt: date)
    }

    static func pages() -> MemoryPages? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryPages(pageSize: UInt64(pageSize), internalPages: UInt64(info.internal_page_count),
                           purgeable: UInt64(info.purgeable_count), external: UInt64(info.external_page_count),
                           wired: UInt64(info.wire_count), compressor: UInt64(info.compressor_page_count))
    }
}
