import Foundation

/// Everything a walk of a volume or folder found, with how much space each folder takes. A whole disk can hold millions
/// of items, so every one is kept in a single array of small fixed-size records, with all the names in one block of
/// bytes beside it: no object or string per item. The app asks for one level at a time, which is built when asked.
public struct SizeTree: Sendable {
    /// One item. A folder's children sit side by side in `nodes`, as they're added all at once when the folder is read,
    /// so a folder only needs to know where they start and how many there are.
    struct Node: Sendable {
        /// Bytes on this Mac: for a folder or package, everything in it.
        var size: Int64 = 0
        /// Bytes only in the cloud, by their files' own lengths.
        var cloud: Int64 = 0
        var nameStart: Int
        var parent: Int32
        var firstChild: Int32 = 0
        var childCount: Int32 = 0
        /// Files: 1 for a file, and everything but folders in a folder or package.
        var items: Int32 = 0
        var nameLength: UInt16
        var kind: Kind
        var flags: Flags = []
    }

    enum Kind: UInt8, Sendable {
        case folder, file, package
    }

    struct Flags: OptionSet, Sendable {
        let rawValue: UInt8
        /// On the never-touch list, so it can't be chosen. Files are marked only when everything around them is
        /// protected; the others are asked about when they're shown.
        static let protected = Flags(rawValue: 1 << 0)
        /// It couldn't be looked inside, or not all the way.
        static let unreadable = Flags(rawValue: 1 << 1)
        /// It turned out to be on another volume once opened, so it isn't shown.
        static let elsewhere = Flags(rawValue: 1 << 2)
        /// Only in the cloud.
        static let inCloud = Flags(rawValue: 1 << 3)
        /// Moved to the Trash since the walk, so it isn't shown.
        static let removed = Flags(rawValue: 1 << 4)
        /// What keeps an item out of sight.
        static let hidden: Flags = [.elsewhere, .removed]
    }

    /// Where the walk started, as it was asked for.
    public let rootPath: String
    /// Folders the walk couldn't look inside, or not all the way: macOS kept TidyPaws out, or reading took too long.
    public let unreadable: [String]
    /// Set when the walk was stopped before it was through.
    public let isPartial: Bool
    var nodes: [Node]
    let names: [UInt8]
    /// Asked about files when they're shown.
    let neverTouch: NeverTouch?

    init(rootPath: String, nodes: [Node], names: [UInt8], unreadable: [String], isPartial: Bool,
         neverTouch: NeverTouch? = nil) {
        self.rootPath = rootPath
        self.nodes = nodes
        self.names = names
        self.unreadable = unreadable
        self.isPartial = isPartial
        self.neverTouch = neverTouch
    }

    /// Bytes on this Mac, all told.
    public var bytes: Int64 { nodes.first?.size ?? 0 }
    /// Bytes only in the cloud, all told.
    public var cloudBytes: Int64 { nodes.first?.cloud ?? 0 }
    /// Every file found, folders not counted.
    public var items: Int { Int(nodes.first?.items ?? 0) }
    /// How many items the tree keeps, folders included.
    public var nodeCount: Int { nodes.count }

    /// The item at `path`, without what's in it.
    public func entry(at path: String) -> SpaceMapEntry? {
        guard let (index, resolved) = find(path) else { return nil }
        return entry(index, path: resolved)
    }

    /// One level for the app: the item at `path` and what's directly in it, largest first. Beyond the largest `cap`,
    /// the rest come together as one "N smaller items" entry, as hundreds of slivers would be no use to anyone.
    public func level(_ path: String, cap: Int = 200) -> SpaceMapLevel? {
        guard let (index, resolved) = find(path) else { return nil }
        let sorted = visibleChildren(of: index).sorted(by: isLarger)
        let shown = sorted.prefix(max(0, cap))
        var children = shown.map { entry($0, path: Self.join(resolved, name($0))) }
        let rest = sorted.dropFirst(shown.count)
        if !rest.isEmpty {
            var bytes: Int64 = 0
            var cloud: Int64 = 0
            var items = 0
            for child in rest {
                bytes += nodes[child].size
                cloud += nodes[child].cloud
                items += Int(nodes[child].items)
            }
            children.append(SpaceMapEntry(id: "smaller-items:" + resolved, path: nil,
                                          name: rest.count == 1 ? "1 smaller item" : "\(rest.count) smaller items",
                                          kind: .smallerItems, bytes: bytes, cloudBytes: cloud, items: items,
                                          grouped: rest.count))
        }
        return SpaceMapLevel(entry: entry(index, path: resolved), children: children, trail: trail(to: index))
    }

    // MARK: Finding

    /// The node at `path` and its path as this tree writes it. `/var/…` finds what was walked as `/private/var/…`,
    /// and the other way round.
    func find(_ path: String) -> (Int, String)? {
        guard !nodes.isEmpty else { return nil }
        let asked = Self.trimmed(path)
        for (wanted, root) in [(asked, rootPath), (NeverTouch.canonical(asked), NeverTouch.canonical(rootPath))] {
            if wanted == root { return (0, rootPath) }
            let prefix = root == "/" ? "/" : root + "/"
            guard wanted.hasPrefix(prefix) else { continue }
            var index = 0
            var resolved = rootPath
            var found = true
            for part in wanted.dropFirst(prefix.count).split(separator: "/") {
                guard let child = child(of: index, named: part) else {
                    found = false
                    break
                }
                index = child
                resolved = Self.join(resolved, String(part))
            }
            if found { return (index, resolved) }
        }
        return nil
    }

    func child(of index: Int, named name: Substring) -> Int? {
        let wanted = Array(name.utf8)
        for child in children(of: index) {
            let candidate = nodes[child]
            guard Int(candidate.nameLength) == wanted.count, !candidate.flags.contains(.removed) else { continue }
            if names[candidate.nameStart..<(candidate.nameStart + wanted.count)].elementsEqual(wanted) { return child }
        }
        return nil
    }

    func name(_ index: Int) -> String {
        let node = nodes[index]
        return String(decoding: names[node.nameStart..<(node.nameStart + Int(node.nameLength))], as: UTF8.self)
    }

    /// The full path of a node, from its ancestors' names.
    func path(of index: Int) -> String {
        var parts: [String] = []
        var at = index
        while at != 0 {
            parts.append(name(at))
            at = Int(nodes[at].parent)
        }
        return parts.reversed().reduce(rootPath, Self.join)
    }

    func visibleChildren(of index: Int) -> [Int] {
        children(of: index).filter { nodes[$0].flags.isDisjoint(with: .hidden) }
    }

    func children(of index: Int) -> Range<Int> {
        let first = Int(nodes[index].firstChild)
        return first..<(first + Int(nodes[index].childCount))
    }

    /// Largest first; then what's in the cloud; then by name, so the same tree always gives the same order.
    private func isLarger(_ a: Int, _ b: Int) -> Bool {
        let left = nodes[a], right = nodes[b]
        if left.size != right.size { return left.size > right.size }
        if left.cloud != right.cloud { return left.cloud > right.cloud }
        return names[left.nameStart..<(left.nameStart + Int(left.nameLength))]
            .lexicographicallyPrecedes(names[right.nameStart..<(right.nameStart + Int(right.nameLength))])
    }

    private func entry(_ index: Int, path: String) -> SpaceMapEntry {
        let node = nodes[index]
        let kind: SpaceMapEntry.Kind = switch node.kind {
        case .folder: .folder
        case .file: .file
        case .package: .package
        }
        let isProtected = node.flags.contains(.protected)
            || (node.kind == .file && neverTouch?.reason(for: path) != nil)
        return SpaceMapEntry(id: path, path: path, name: name(index), kind: kind, bytes: node.size,
                             cloudBytes: node.cloud, items: Int(node.items),
                             isProtected: isProtected, isUnreadable: node.flags.contains(.unreadable),
                             isInCloud: node.flags.contains(.inCloud),
                             hasChildren: node.kind == .folder
                                && children(of: index).contains { nodes[$0].flags.isDisjoint(with: .hidden) })
    }

    /// The way from the top of the tree to `index`, for a breadcrumb.
    private func trail(to index: Int) -> [SpaceMapCrumb] {
        var chain: [Int] = []
        var at = index
        while true {
            chain.append(at)
            if at == 0 { break }
            at = Int(nodes[at].parent)
        }
        var crumbs: [SpaceMapCrumb] = []
        var path = rootPath
        for (step, node) in chain.reversed().enumerated() {
            if step > 0 { path = Self.join(path, name(node)) }
            crumbs.append(SpaceMapCrumb(name: name(node), path: path))
        }
        return crumbs
    }

    // MARK: Paths

    static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    /// Without the slashes on the end, except for `/` itself.
    static func trimmed(_ path: String) -> String {
        var path = path
        while path.utf8.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

/// One item in Space Map, as the app shows it.
public struct SpaceMapEntry: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case folder, file, package
        /// The smallest items of a level, together.
        case smallerItems
    }

    /// The path, or for the smaller items together, something no path can be, as it doesn't start with a slash.
    public var id: String
    /// Nil for the smaller items together, which can't be chosen.
    public var path: String?
    public var name: String
    public var kind: Kind
    /// Bytes on this Mac: for a folder, everything in it. A file with several hard links counts once.
    public var bytes: Int64
    /// Bytes only in the cloud, by their files' own lengths. They take no space here.
    public var cloudBytes: Int64
    /// Files: 1 for a file, and everything but folders in a folder or package.
    public var items: Int
    /// How many items the smaller items entry stands for; 0 for anything else.
    public var grouped: Int
    /// On the never-touch list.
    public var isProtected: Bool
    /// It couldn't be looked inside, or not all the way, so it may hold more than it shows.
    public var isUnreadable: Bool
    /// Only in the cloud.
    public var isInCloud: Bool
    /// A folder with something in it, so the app can go into it. Packages, such as apps, are shown whole.
    public var hasChildren: Bool

    public init(id: String, path: String?, name: String, kind: Kind, bytes: Int64, cloudBytes: Int64 = 0,
                items: Int = 0, grouped: Int = 0, isProtected: Bool = false, isUnreadable: Bool = false,
                isInCloud: Bool = false, hasChildren: Bool = false) {
        self.id = id
        self.path = path
        self.name = name
        self.kind = kind
        self.bytes = bytes
        self.cloudBytes = cloudBytes
        self.items = items
        self.grouped = grouped
        self.isProtected = isProtected
        self.isUnreadable = isUnreadable
        self.isInCloud = isInCloud
        self.hasChildren = hasChildren
    }

    /// Whether it may be picked to go to the Trash: never what's protected, nor the smaller items together.
    public var canBeSelected: Bool { path != nil && !isProtected && kind != .smallerItems }
}

/// One step on the way down from where the walk started, for a breadcrumb.
public struct SpaceMapCrumb: Codable, Sendable, Equatable {
    public var name: String
    public var path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

/// What the app asks for each time it shows a folder: the folder, what's in it largest first, and the way back up.
public struct SpaceMapLevel: Codable, Sendable, Equatable {
    public var entry: SpaceMapEntry
    public var children: [SpaceMapEntry]
    /// From where the walk started down to this folder, this folder last.
    public var trail: [SpaceMapCrumb]

    public init(entry: SpaceMapEntry, children: [SpaceMapEntry], trail: [SpaceMapCrumb]) {
        self.entry = entry
        self.children = children
        self.trail = trail
    }
}
