import Foundation

/// How a volume's space divides up, for Space Map's bar of Used, Free and Purgeable.
public struct VolumeSpace: Codable, Sendable, Equatable {
    /// Its whole size.
    public var total: Int64
    /// Free right now.
    public var available: Int64
    /// What macOS says it could free for something important, such as an update: the free space, plus caches and
    /// other things it can remove on its own when space runs short.
    public var availableForImportantUsage: Int64

    public init(total: Int64, available: Int64, availableForImportantUsage: Int64) {
        self.total = total
        self.available = available
        self.availableForImportantUsage = availableForImportantUsage
    }

    /// About how much macOS would remove on its own if space ran short. macOS doesn't say this outright, so it's the
    /// difference between the two free figures, and shown as "about".
    public var purgeable: Int64 { max(0, availableForImportantUsage - available) }

    /// Taken, not counting what's purgeable, so Used, Purgeable and Free add up to the whole.
    public var used: Int64 { max(0, total - available - purgeable) }

    /// What's used but wasn't found by a walk that came to `walked` bytes: other volumes sharing the disk, snapshots,
    /// and what macOS keeps out of sight. Space Map shows it as System Data.
    public func systemData(walked: Int64) -> Int64 { max(0, used - walked) }

    /// Gives a volume's figures for any path on it.
    public typealias Reader = @Sendable (URL) throws -> VolumeSpace

    /// The figures macOS gives in a URL's resource values. A volume that doesn't know what's purgeable, such as a
    /// network drive, has none.
    public static let resourceValues: Reader = { url in
        let values = try url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                      .volumeAvailableCapacityForImportantUsageKey])
        let available = Int64(values.volumeAvailableCapacity ?? 0)
        return VolumeSpace(total: Int64(values.volumeTotalCapacity ?? 0), available: available,
                           availableForImportantUsage: values.volumeAvailableCapacityForImportantUsage ?? available)
    }

    /// The figures for the volume `path` is on.
    public static func of(_ path: String, reader: Reader = resourceValues) throws -> VolumeSpace {
        try reader(URL(fileURLWithPath: path))
    }
}
