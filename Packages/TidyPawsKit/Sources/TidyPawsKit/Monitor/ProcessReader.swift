import Foundation

/// One running program, and what it's using.
public struct ProcessUsage: Codable, Sendable, Equatable, Identifiable {
    public var pid: Int32
    public var name: String
    public var path: String
    /// The app it's part of, as `/Applications/Example.app` for one of its helpers, so it can be quit with its app.
    public var app: String?
    /// Its memory footprint: what Activity Monitor shows in its Memory column.
    public var memory: UInt64
    /// The processor time it has used since it started, in seconds.
    public var cpuTime: TimeInterval
    /// How much processor it used since the last read, where 1 is one core kept busy, as Activity Monitor counts;
    /// nil on the first read, or for a program that started since.
    public var cpu: Double?

    public var id: Int32 { pid }

    public init(pid: Int32, name: String, path: String, app: String? = nil, memory: UInt64, cpuTime: TimeInterval,
                cpu: Double? = nil) {
        self.pid = pid
        self.name = name
        self.path = path
        self.app = app
        self.memory = memory
        self.cpuTime = cpuTime
        self.cpu = cpu
    }

    /// Processor use between two readings of a program's processor time: 1 is one core busy all the while.
    public static func cpuShare(from previous: TimeInterval, to current: TimeInterval, over seconds: TimeInterval)
        -> Double? {
        guard seconds > 0, current >= previous else { return nil }
        return (current - previous) / seconds
    }
}

public struct ProcessSnapshot: Codable, Sendable, Equatable {
    public var processes: [ProcessUsage]
    public var readAt: Date

    public init(processes: [ProcessUsage], readAt: Date) {
        self.processes = processes
        self.readAt = readAt
    }

    /// The `count` using the most memory.
    public func topByMemory(_ count: Int = 5) -> [ProcessUsage] {
        Array(processes.sorted { $0.memory > $1.memory }.prefix(count))
    }

    /// The `count` using the most processor since the last read.
    public func topByCPU(_ count: Int = 5) -> [ProcessUsage] {
        Array(processes.filter { $0.cpu != nil }.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }.prefix(count))
    }
}

/// Reads the running programs with libproc: `proc_listallpids`, `proc_pidpath` and `proc_pid_rusage`. macOS only
/// tells an app about the programs of the account it runs as, so others' and the system's own aren't included.
/// Processor use is what happened between two reads, so keep one reader and read it again for each update.
public struct ProcessReader: Sendable {
    private struct Sample: Sendable {
        var cpuTime: TimeInterval
        /// When the program started, so a new program given an old one's number isn't taken for it.
        var started: UInt64
    }

    private var last: [Int32: Sample] = [:]
    private var lastRead: Date?

    public init() {}

    public mutating func read(now: Date = Date()) -> ProcessSnapshot {
        let seconds = lastRead.map { now.timeIntervalSince($0) } ?? 0
        let scale = Self.timebase
        var samples: [Int32: Sample] = [:]
        var processes: [ProcessUsage] = []
        for pid in Self.allPIDs() where pid > 0 {
            guard let path = Self.path(of: pid), let usage = Self.usage(of: pid) else { continue }
            let cpuTime = Double(usage.ri_user_time &+ usage.ri_system_time) * scale / 1_000_000_000
            let sample = Sample(cpuTime: cpuTime, started: usage.ri_proc_start_abstime)
            samples[pid] = sample
            var cpu: Double?
            if let before = last[pid], before.started == sample.started {
                cpu = ProcessUsage.cpuShare(from: before.cpuTime, to: cpuTime, over: seconds)
            }
            processes.append(ProcessUsage(pid: pid, name: (path as NSString).lastPathComponent, path: path,
                                          app: BackgroundItems.outermostApp(path), memory: usage.ri_phys_footprint,
                                          cpuTime: cpuTime, cpu: cpu))
        }
        last = samples
        lastRead = now
        return ProcessSnapshot(processes: processes, readAt: now)
    }

    /// Whether a program is running from `path`, whoever's it is.
    public static func isRunning(_ path: String) -> Bool {
        allPIDs().contains { $0 > 0 && Self.path(of: $0) == path }
    }

    /// Whether a program called `name` is running, from wherever, whoever's it is.
    public static func isRunning(named name: String) -> Bool {
        allPIDs().contains { pid in pid > 0 && Self.path(of: pid).map { ($0 as NSString).lastPathComponent == name } == true }
    }

    /// Nanoseconds in each tick of the clock processor time is counted in.
    static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return 1 }
        return Double(info.numer) / Double(info.denom)
    }()

    static func allPIDs() -> [Int32] {
        // Room for some that start between asking how many there are and listing them.
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let found = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard found > 0 else { return [] }
        return Array(pids.prefix(min(Int(found), pids.count)))
    }

    static func path(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    static func usage(of pid: Int32) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info : nil
    }
}
