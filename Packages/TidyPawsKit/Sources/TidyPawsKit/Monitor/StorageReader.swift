import Foundation

/// The storage panel's figures: each drive's size and room.
public struct StorageSnapshot: Codable, Sendable, Equatable {
    public struct Volume: Codable, Sendable, Equatable, Identifiable {
        public var name: String
        /// Where it's mounted.
        public var path: String
        public var total: Int64
        /// What's free now.
        public var available: Int64
        /// What macOS can free by itself when something needs the room, as Time Machine's local snapshots and
        /// copies of iCloud files that are also in iCloud.
        public var purgeable: Int64
        public var isStartup: Bool
        /// A drive plugged in or attached, not built into the Mac.
        public var isExternal: Bool
        public var isReadOnly: Bool

        public var id: String { path }

        public init(name: String, path: String, total: Int64, available: Int64, purgeable: Int64 = 0,
                    isStartup: Bool = false, isExternal: Bool = false, isReadOnly: Bool = false) {
            self.name = name
            self.path = path
            self.total = total
            self.available = available
            self.purgeable = purgeable
            self.isStartup = isStartup
            self.isExternal = isExternal
            self.isReadOnly = isReadOnly
        }

        /// What Finder calls available: what's free, and what macOS would free when asked.
        public var usable: Int64 { available + purgeable }
        /// `usable` as a share of the whole drive, from 0 to 1.
        public var freeFraction: Double { MonitorMath.fraction(Double(usable), of: Double(total)) ?? 0 }
    }

    public var volumes: [Volume]
    public var readAt: Date

    public init(volumes: [Volume], readAt: Date) {
        self.volumes = volumes
        self.readAt = readAt
    }

    public var startup: Volume? { volumes.first(where: \.isStartup) }
    public var external: [Volume] { volumes.filter(\.isExternal) }
}

/// Reads each visible drive's size and room from its URL resource values, as Finder does.
public struct StorageReader: Sendable {
    public init() {}

    static let keys: [URLResourceKey] = [.volumeNameKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey,
                                         .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeIsRootFileSystemKey, .volumeIsInternalKey, .volumeIsEjectableKey,
                                         .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsReadOnlyKey]

    public func read(now: Date = Date()) -> StorageSnapshot {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Self.keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        var volumes = urls.compactMap(Self.volume)
        if !volumes.contains(where: \.isStartup), let startup = Self.volume(at: URL(fileURLWithPath: "/")) {
            volumes.insert(startup, at: 0)
        }
        return StorageSnapshot(volumes: volumes, readAt: now)
    }

    /// One drive's figures. Purgeable space is what's available for something important beyond what's free now.
    public static func volume(at url: URL) -> StorageSnapshot.Volume? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), let total = values.volumeTotalCapacity,
              total > 0 else { return nil }
        let available = Int64(values.volumeAvailableCapacity ?? 0)
        let important = values.volumeAvailableCapacityForImportantUsage ?? available
        let isStartup = values.volumeIsRootFileSystem ?? (url.path == "/")
        // A drive is external when macOS says it isn't built in, or it can be ejected; network drives aren't drives.
        let external = !isStartup && values.volumeIsLocal != false
            && (values.volumeIsInternal == false || values.volumeIsEjectable == true || values.volumeIsRemovable == true)
        return StorageSnapshot.Volume(name: values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent,
                                      path: url.path, total: Int64(total), available: available,
                                      purgeable: max(important - available, 0), isStartup: isStartup,
                                      isExternal: external, isReadOnly: values.volumeIsReadOnly ?? false)
    }
}
