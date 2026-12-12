import Foundation

/// What one tool's scan found, grouped by the rule that found it.
public struct ToolResults: Codable, Sendable, Equatable {
    public var tool: Tool
    public var scannedAt: Date
    public var groups: [ResultGroup]
    /// Folders the scan couldn't look in: usually Full Disk Access is missing.
    public var unreadable: [String]
    /// Set when the scan was stopped before it was through.
    public var isPartial: Bool

    public init(tool: Tool, scannedAt: Date = Date(), groups: [ResultGroup] = [], unreadable: [String] = [],
                isPartial: Bool = false) {
        self.tool = tool
        self.scannedAt = scannedAt
        self.groups = groups
        self.unreadable = unreadable
        self.isPartial = isPartial
    }

    public var bytes: Int64 { groups.reduce(0) { $0 + $1.bytes } }
    public var selectedBytes: Int64 { groups.reduce(0) { $0 + $1.selectedBytes } }
    public var itemCount: Int { groups.reduce(0) { $0 + $1.items.count } }

    public func item(_ id: ResultItem.ID) -> (group: ResultGroup, item: ResultItem)? {
        for group in groups { if let item = group.items.first(where: { $0.id == id }) { return (group, item) } }
        return nil
    }

    public var summary: ToolSummary {
        ToolSummary(tool: tool, scannedAt: scannedAt, bytes: bytes, selectedBytes: selectedBytes, items: itemCount)
    }
}

public struct ResultGroup: Codable, Sendable, Equatable, Identifiable {
    /// The rule's id.
    public var id: String
    public var title: String
    public var description: String
    public var removal: Rule.Removal
    public var needsAdmin: Bool
    public var items: [ResultItem]
    /// The rule's SF Symbol, if it has one.
    public var symbol: String?
    /// The tool's own command that removes it, as people see it, when its removal is `command`.
    public var command: String?

    public init(id: String, title: String, description: String, removal: Rule.Removal, needsAdmin: Bool,
                items: [ResultItem], symbol: String? = nil, command: String? = nil) {
        self.id = id
        self.title = title
        self.description = description
        self.removal = removal
        self.needsAdmin = needsAdmin
        self.items = items
        self.symbol = symbol
        self.command = command
    }

    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var selectedBytes: Int64 { items.filter(\.selected).reduce(0) { $0 + $1.bytes } }
}

public struct ResultItem: Codable, Sendable, Equatable, Identifiable {
    /// The rule's id and the path: the only thing the window sends back to have an item removed.
    public var id: String
    public var path: String
    /// What people call it: the app's name for an app's folder.
    public var name: String
    /// About what removing it frees.
    public var bytes: Int64
    /// The space it takes, when that's more than removing it frees: parts of it are shared with copies made as clones,
    /// or kept by a snapshot, which keep that space in use.
    public var allocated: Int64?
    public var files: Int
    public var modified: Date?
    /// Ticked to begin with.
    public var selected: Bool
    /// The app that has to quit before this can go, while it's open.
    public var blockedBy: String?
    /// The app it belongs to, by bundle ID, for its icon.
    public var app: String?
    /// What the scan saw there, so nothing put in its place since is removed instead.
    public var device: Int32
    public var inode: UInt64
    /// When it was last used, for what a tool keeps track of that way, such as simulators.
    public var lastUsed: Date?
    /// Something to know about it, such as why it isn't ticked to begin with.
    public var note: String?

    public init(id: String, path: String, name: String, bytes: Int64, files: Int, modified: Date?, selected: Bool,
                blockedBy: String? = nil, app: String? = nil, device: Int32, inode: UInt64, lastUsed: Date? = nil,
                note: String? = nil, allocated: Int64? = nil) {
        self.id = id
        self.path = path
        self.name = name
        self.bytes = bytes
        self.allocated = allocated
        self.files = files
        self.modified = modified
        self.selected = selected
        self.blockedBy = blockedBy
        self.app = app
        self.device = device
        self.inode = inode
        self.lastUsed = lastUsed
        self.note = note
    }
}

extension ResultItem {
    /// Of things offered together, the ones to count or act on: each path once, the first time it comes, and nothing
    /// inside a folder that's also there, which goes with it. Tools can find the same file: a large download is in
    /// Large & Old Files and in Downloads.
    public static func outermost<Thing>(_ things: [Thing], path: (Thing) -> String) -> [Thing] {
        let paths = Set(things.map(path))
        var seen = Set<String>()
        return things.filter { thing in
            let place = path(thing)
            return seen.insert(place).inserted && !isInside(place, anyOf: paths)
        }
    }

    /// What items free together, counting each place once.
    public static func bytesTogether(_ items: [ResultItem]) -> Int64 {
        outermost(items, path: \.path).reduce(0) { $0 + $1.bytes }
    }

    /// Whether a folder above the path is one of these.
    static func isInside(_ path: String, anyOf paths: Set<String>) -> Bool {
        var end = path.endIndex
        while let slash = path[..<end].lastIndex(of: "/"), slash > path.startIndex {
            if paths.contains(String(path[..<slash])) { return true }
            end = slash
        }
        return false
    }
}

/// A tool's last scan in brief, for the sidebar and the menu bar.
public struct ToolSummary: Codable, Sendable, Equatable {
    public var tool: Tool
    public var scannedAt: Date
    public var bytes: Int64
    public var selectedBytes: Int64
    public var items: Int

    public init(tool: Tool, scannedAt: Date, bytes: Int64, selectedBytes: Int64, items: Int) {
        self.tool = tool
        self.scannedAt = scannedAt
        self.bytes = bytes
        self.selectedBytes = selectedBytes
        self.items = items
    }
}

/// How a scan or a clean-up is going.
public struct WorkProgress: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case scanning, cleaning }

    /// The tool at work now.
    public var tool: Tool
    /// Every tool this scan or clean-up takes in, in turn.
    public var tools: [Tool]
    public var kind: Kind
    /// What it's looking at now.
    public var current: String
    /// What it has found (scanning) or freed (cleaning) so far.
    public var bytes: Int64
    public var startedAt: Date
    public var stopping: Bool

    public init(tool: Tool, tools: [Tool]? = nil, kind: Kind, current: String = "", bytes: Int64 = 0,
                startedAt: Date = Date(), stopping: Bool = false) {
        self.tool = tool
        self.tools = tools ?? [tool]
        self.kind = kind
        self.current = current
        self.bytes = bytes
        self.startedAt = startedAt
        self.stopping = stopping
    }
}

/// How a clean-up went.
public struct CleanReport: Codable, Sendable, Equatable {
    /// The tools it cleaned for.
    public var tools: [Tool]
    /// About how much space was freed now (what went to the Trash frees space once the Trash is emptied).
    public var freed: Int64
    /// What went to the Trash, which frees space once the Trash is emptied.
    public var trashedBytes: Int64
    public var removedFiles: Int
    public var trashedItems: Int
    /// What was left, and why.
    public var skipped: [Skip]
    /// How many of Privacy's kinds of traces were cleared, which can free little: entries taken out of a browser's
    /// history leave its file. Nil for every other tool, and from a Helper older than Privacy.
    public var cleared: Int?

    public init(tools: [Tool], freed: Int64 = 0, trashedBytes: Int64 = 0, removedFiles: Int = 0, trashedItems: Int = 0,
                skipped: [Skip] = [], cleared: Int? = nil) {
        self.tools = tools
        self.freed = freed
        self.trashedBytes = trashedBytes
        self.removedFiles = removedFiles
        self.trashedItems = trashedItems
        self.skipped = skipped
        self.cleared = cleared
    }

    /// Adds how another tool's clean-up went.
    public mutating func add(_ other: CleanReport) {
        tools += other.tools.filter { !tools.contains($0) }
        freed += other.freed
        trashedBytes += other.trashedBytes
        removedFiles += other.removedFiles
        trashedItems += other.trashedItems
        skipped += other.skipped
        if let more = other.cleared { cleared = (cleared ?? 0) + more }
    }
}

/// Something left where it was, and why, in words to show.
public struct Skip: Codable, Sendable, Equatable, Hashable {
    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}
