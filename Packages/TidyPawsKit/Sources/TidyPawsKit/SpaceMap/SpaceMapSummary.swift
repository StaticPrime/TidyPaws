import Foundation

/// The last Space Map walk, summed up for the window, which then asks for one level at a time.
public struct SpaceMapSummary: Codable, Sendable, Equatable {
    /// Where the walk started.
    public var root: String
    /// What the window calls it: the volume's name, or the folder's.
    public var name: String
    public var walkedAt: Date
    /// Goes up whenever something in the walk is moved to the Trash, so the window knows to read its level again.
    public var revision: Int
    /// Bytes on this Mac, all told.
    public var bytes: Int64
    /// Bytes only in the cloud, all told.
    public var cloudBytes: Int64
    /// Files found.
    public var items: Int
    /// Folders it couldn't look inside, or not all the way.
    public var unreadable: [String]
    /// Set when the walk was stopped before it was through.
    public var isPartial: Bool
    /// The volume's space, when the walk was of a whole volume.
    public var volume: VolumeSpace?

    public init(root: String, name: String, walkedAt: Date, revision: Int = 0, bytes: Int64, cloudBytes: Int64 = 0,
                items: Int = 0, unreadable: [String] = [], isPartial: Bool = false, volume: VolumeSpace? = nil) {
        self.root = root
        self.name = name
        self.walkedAt = walkedAt
        self.revision = revision
        self.bytes = bytes
        self.cloudBytes = cloudBytes
        self.items = items
        self.unreadable = unreadable
        self.isPartial = isPartial
        self.volume = volume
    }

    /// What's used on the volume but wasn't found by the walk: shown as System Data.
    public var systemData: Int64 { volume?.systemData(walked: bytes) ?? 0 }
}

extension SizeTree {
    /// The walk summed up, as the window first sees it.
    public func summary(name: String, walkedAt: Date, revision: Int = 0, volume: VolumeSpace?) -> SpaceMapSummary {
        SpaceMapSummary(root: rootPath, name: name, walkedAt: walkedAt, revision: revision, bytes: bytes,
                        cloudBytes: cloudBytes, items: items, unreadable: unreadable, isPartial: isPartial,
                        volume: volume)
    }

    /// Takes what's at `path` out of the tree once it's gone, and its size out of every folder it was in. False when
    /// the tree has no such item, or it's where the walk started.
    @discardableResult
    public mutating func remove(_ path: String) -> Bool {
        guard let (index, _) = find(path), index != 0, !nodes[index].flags.contains(.removed) else { return false }
        let node = nodes[index]
        nodes[index].flags.insert(.removed)
        var at = Int(node.parent)
        while true {
            nodes[at].size -= node.size
            nodes[at].cloud -= node.cloud
            nodes[at].items -= node.items
            if at == 0 { break }
            at = Int(nodes[at].parent)
        }
        return true
    }
}
