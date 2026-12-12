import Foundation

// What Clutter's tools found, as the window's review shows every tool's results: groups of items, each with what
// removing it frees. Everything goes to the Trash, whole, and nothing is ticked unless it's plainly a leftover.

extension LargeFilesScan {
    /// How Large & Old Files' review sorts what it found.
    public enum Grouping: String, Codable, Sendable, CaseIterable {
        case kind, size, lastOpened
    }

    static let groupDescription =
        "Big files and packages in this folder, which you may no longer need. What you choose goes to the Trash."

    /// The items in groups, biggest groups first. Nothing is ticked: everything here is the person's own.
    public func resultGroups(by grouping: Grouping = .kind) -> [ResultGroup] {
        var groups: [ResultGroup] = []
        func add(_ id: String, _ title: String, _ symbol: String, _ items: [LargeFile]) {
            guard !items.isEmpty else { return }
            let id = "large-old-\(id)"
            groups.append(ResultGroup(id: id, title: title, description: Self.groupDescription, removal: .trash,
                                      needsAdmin: false, items: items.map { $0.resultItem(group: id) }, symbol: symbol))
        }
        switch grouping {
        case .kind:
            for kind in FileKind.allCases {
                add("kind-\(kind.rawValue)", kind.title, kind.symbol, items.filter { $0.kind == kind })
            }
            groups.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        case .size:
            for bucket in SizeBucket.allCases.reversed() {
                add("size-\(bucket.rawValue)", bucket.title(from: minimumSize), "internaldrive",
                    items.filter { $0.size == bucket })
            }
        case .lastOpened:
            // Longest ago first, and what macOS has no record of last.
            for opened in LastOpened.allCases.dropLast().reversed() + [.unknown] {
                add("opened-\(opened.rawValue)", opened.title, "clock", items.filter { $0.opened == opened })
            }
        }
        return groups
    }
}

extension LargeFile {
    func resultItem(group: String) -> ResultItem {
        ResultItem(id: "\(group):\(path)", path: path, name: name, bytes: frees, files: files, modified: modified,
                   selected: false, device: device, inode: inode, lastUsed: lastOpened)
    }
}

extension DuplicatesScan {
    /// One group for each set of copies, most space to gain first. `selecting` is what to tick: none to begin with, or
    /// what Smart Select chose. A group never has every copy ticked: if `selecting` would, the copy Smart Select would
    /// keep is left unticked.
    ///
    /// The copy Smart Select would keep comes first in each group, so the window can tick the rest in one go, and
    /// whatever isn't ticked first is the copy that stays when the rest go.
    public func resultGroups(selecting selected: Set<String> = [], keeping smartSelect: SmartSelect? = nil) -> [ResultGroup] {
        groups.map { group in
            var ticked = selected.intersection(group.files.map(\.path))
            let keeper = smartSelect?.keeper(of: group) ?? group.files.first
            if !group.keepsACopy(removing: ticked), let keeper { ticked.remove(keeper.path) }
            let files = keeper.map { kept in [kept] + group.files.filter { $0.path != kept.path } } ?? group.files
            let id = "duplicates-\(group.id)"
            let name = keeper?.name ?? "Copies"
            let copies = "\(group.files.count) copies of the same \(Sizes.text(group.size)) file."
            let description = group.files.contains(where: \.freesNothing)
                ? "\(copies) Some share their space with another copy, so removing them frees nothing. One copy always stays."
                : "\(copies) What you choose goes to the Trash, and one copy always stays."
            return ResultGroup(id: id, title: name, description: description, removal: .trash, needsAdmin: false,
                               items: files.map { file in
                                   ResultItem(id: "\(id):\(file.path)", path: file.path, name: file.name, bytes: file.frees,
                                              files: 1, modified: file.modified, selected: ticked.contains(file.path),
                                              device: file.device, inode: file.inode,
                                              note: file.freesNothing ? Self.freesNothingNote : nil)
                               }, symbol: "doc.on.doc")
        }
    }
}

extension DuplicatesScan {
    static let freesNothingNote = "It shares its space with another copy, so removing it frees nothing."
}

extension DownloadsScan {
    /// One group for each reason things are offered, then one for each app that saved the rest. Only unfinished
    /// downloads and second downloads are ticked.
    public func resultGroups() -> [ResultGroup] {
        var order: [DownloadItem.Group] = []
        var byGroup: [DownloadItem.Group: [DownloadItem]] = [:]
        for item in items {
            if byGroup[item.group] == nil { order.append(item.group) }
            byGroup[item.group, default: []].append(item)
        }
        return order.map { group in
            ResultGroup(id: group.id, title: group.title, description: group.description, removal: .trash,
                        needsAdmin: false, items: byGroup[group, default: []].map { item in
                            ResultItem(id: "\(group.id):\(item.path)", path: item.path, name: item.name, bytes: item.frees,
                                       files: item.files, modified: item.modified, selected: item.suggested,
                                       device: item.device, inode: item.inode, lastUsed: item.lastOpened)
                        }, symbol: group.symbol)
        }
    }
}

extension ResultItem {
    /// What the Helper hands the Remover for something Clutter found, once the person has chosen it: the whole item,
    /// to the Trash, and only if it's still what the scan found and nothing in it has changed since.
    public var clutterTrashRequest: Remover.Request {
        Remover.Request(path: path, scope: .item, removal: .trash, modified: modified, device: device, inode: inode)
    }
}
