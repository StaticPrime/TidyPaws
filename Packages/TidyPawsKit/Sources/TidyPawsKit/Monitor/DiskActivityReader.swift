import Foundation
import IOKit

/// The disk activity panel's figures: what every drive has read and written since it was attached, and how fast.
public struct DiskActivitySnapshot: Codable, Sendable, Equatable {
    public var bytesRead: UInt64
    public var bytesWritten: UInt64
    /// Bytes a second since the last read; nil on the first read, or after a drive came or went.
    public var readRate: Double?
    public var writeRate: Double?
    public var readAt: Date

    public init(bytesRead: UInt64, bytesWritten: UInt64, readRate: Double? = nil, writeRate: Double? = nil,
                readAt: Date) {
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
        self.readRate = readRate
        self.writeRate = writeRate
        self.readAt = readAt
    }

    /// This reading, with rates worked out from `previous`.
    public func rates(since previous: DiskActivitySnapshot) -> DiskActivitySnapshot {
        let seconds = readAt.timeIntervalSince(previous.readAt)
        var snapshot = self
        snapshot.readRate = MonitorMath.rate(from: previous.bytesRead, to: bytesRead, over: seconds)
        snapshot.writeRate = MonitorMath.rate(from: previous.bytesWritten, to: bytesWritten, over: seconds)
        return snapshot
    }
}

/// Reads each drive's "Statistics" from its `IOBlockStorageDriver` in the I/O Registry. Rates are what happened
/// between two reads, so keep one reader and read it again for each update.
public struct DiskActivityReader: Sendable {
    private var last: DiskActivitySnapshot?

    public init() {}

    public mutating func read(now: Date = Date()) -> DiskActivitySnapshot? {
        guard let totals = Self.totals() else { return nil }
        var snapshot = DiskActivitySnapshot(bytesRead: totals.read, bytesWritten: totals.written, readAt: now)
        if let last { snapshot = snapshot.rates(since: last) }
        last = snapshot
        return snapshot
    }

    /// What all the drives have read and written; nil when no drive reports it.
    static func totals() -> (read: UInt64, written: UInt64)? {
        let statistics = MonitorRegistry.property("Statistics", matching: IOServiceMatching("IOBlockStorageDriver"))
            .compactMap { $0 as? [String: Any] }
        guard !statistics.isEmpty else { return nil }
        return statistics.reduce((UInt64(0), UInt64(0))) { sum, drive in
            (sum.0 &+ ((drive["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0),
             sum.1 &+ ((drive["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0))
        }
    }
}
