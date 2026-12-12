import Foundation

/// How long one core has spent on each kind of work since the Mac started, in ticks. The kernel keeps these as 32-bit
/// counters, which start again from zero when they fill, so differences are taken with wrapping arithmetic.
public struct CPUTicks: Codable, Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// How busy the core was between `previous` and now: the share of its time spent on apps (user, nice) and on
    /// macOS (system). nil when no time passed.
    public func usage(since previous: CPUTicks) -> (user: Double, system: Double)? {
        let user = Double(self.user &- previous.user) + Double(nice &- previous.nice)
        let system = Double(self.system &- previous.system)
        let total = user + system + Double(idle &- previous.idle)
        guard total > 0 else { return nil }
        return (user / total, system / total)
    }
}

/// The CPU panel's figures.
public struct CPUSnapshot: Codable, Sendable, Equatable {
    /// How busy all the cores were together since the last read, from 0 to 1; nil on the first read.
    public var usage: Double?
    /// The parts of that spent on apps and on macOS.
    public var user: Double?
    public var system: Double?
    /// Each core's usage since the last read; empty on the first.
    public var cores: [Double]
    public var logicalCores: Int
    /// Apple silicon's performance and efficiency cores; nil on Macs that don't have two kinds.
    public var performanceCores: Int?
    public var efficiencyCores: Int?
    public var bootedAt: Date?
    public var readAt: Date

    public init(usage: Double?, user: Double?, system: Double?, cores: [Double], logicalCores: Int,
                performanceCores: Int?, efficiencyCores: Int?, bootedAt: Date?, readAt: Date) {
        self.usage = usage
        self.user = user
        self.system = system
        self.cores = cores
        self.logicalCores = logicalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.bootedAt = bootedAt
        self.readAt = readAt
    }

    /// How long the Mac has been on since it last started.
    public var uptime: TimeInterval? { bootedAt.map { max(readAt.timeIntervalSince($0), 0) } }
}

/// Reads how busy the processor is from `host_processor_info`. Usage is what happened between two reads, so it keeps
/// the last read's ticks: keep one reader and read it again for each update.
public struct CPUReader: Sendable {
    private var last: [CPUTicks]?

    public init() {}

    public mutating func read(now: Date = Date()) -> CPUSnapshot {
        let ticks = Self.ticks()
        let usage = last.flatMap { last in ticks.flatMap { Self.usage(from: last, to: $0) } }
        if let ticks { last = ticks }
        let boot = MonitorSysctl.value("kern.boottime", as: timeval.self).map {
            Date(timeIntervalSince1970: TimeInterval($0.tv_sec) + TimeInterval($0.tv_usec) / 1_000_000)
        }
        let performance = MonitorSysctl.integer("hw.perflevel0.logicalcpu")
        let efficiency = MonitorSysctl.integer("hw.perflevel1.logicalcpu")
        return CPUSnapshot(usage: usage?.total, user: usage?.user, system: usage?.system, cores: usage?.cores ?? [],
                           logicalCores: ticks?.count ?? MonitorSysctl.integer("hw.logicalcpu") ?? 0,
                           performanceCores: efficiency == nil ? nil : performance, efficiencyCores: efficiency,
                           bootedAt: boot, readAt: now)
    }

    /// Usage between two readings of every core: each core's own, and all of them together, which weighs each core
    /// by the time it counted. nil when the cores changed in number, or no time passed.
    public static func usage(from previous: [CPUTicks], to current: [CPUTicks])
        -> (total: Double, user: Double, system: Double, cores: [Double])? {
        guard previous.count == current.count, !current.isEmpty else { return nil }
        var user = 0.0, system = 0.0, idle = 0.0
        var cores: [Double] = []
        for (before, after) in zip(previous, current) {
            let coreUser = Double(after.user &- before.user) + Double(after.nice &- before.nice)
            let coreSystem = Double(after.system &- before.system)
            let coreIdle = Double(after.idle &- before.idle)
            user += coreUser
            system += coreSystem
            idle += coreIdle
            cores.append(MonitorMath.fraction(coreUser + coreSystem, of: coreUser + coreSystem + coreIdle) ?? 0)
        }
        let total = user + system + idle
        guard total > 0 else { return nil }
        return ((user + system) / total, user / total, system / total, cores)
    }

    /// Every core's ticks now. The kernel hands over memory of its own for them, which is given back.
    static func ticks() -> [CPUTicks]? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        guard Int(infoCount) >= Int(count) * states else { return nil }
        return (0..<Int(count)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * states + Int(state)]) }
            return CPUTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM), idle: ticks(CPU_STATE_IDLE),
                            nice: ticks(CPU_STATE_NICE))
        }
    }
}
