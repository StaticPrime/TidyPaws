import Foundation

/// Picks the copy to keep in each group of duplicates, so the rest can be selected in one go. It goes down its rules in
/// order, as dupeGuru does, and the first rule that tells the copies apart decides: a copy in a folder the person
/// prefers, then one outside Downloads, the Desktop and temporary folders, then one whose name has no "copy" or "(1)",
/// then the shortest path, then the one that arrived first. One copy always stays: it never selects them all.
public struct SmartSelect: Codable, Sendable, Equatable {
    public enum Rule: String, Codable, Sendable, CaseIterable {
        /// Keep the copy in one of the folders the person prefers.
        case inPreferredFolder
        /// Keep a copy that isn't in Downloads, on the Desktop or in a temporary folder: those are where copies pile up.
        case notInDownloadsDesktopOrTemp
        /// Keep the copy whose name has no "copy", " (1)" or " 2", which Finder and browsers add to copies.
        case nameWithoutCopyMarks
        /// Keep the copy with the shortest path.
        case shortestPath
        /// Keep the copy that arrived first: copying resets the date added, so that's usually the original.
        case oldestAdded

        public static let standard: [Rule] = [.inPreferredFolder, .notInDownloadsDesktopOrTemp, .nameWithoutCopyMarks,
                                              .shortestPath, .oldestAdded]
    }

    public enum Strategy: String, Codable, Sendable, CaseIterable {
        /// By the rules, in order.
        case smart
        /// Keep the copy changed most recently.
        case newest
        /// Keep the copy changed longest ago.
        case oldest
    }

    public var rules: [Rule]
    public var preferredFolders: [String]
    /// Downloads, the Desktop and the temporary folders.
    public var avoidedFolders: [String]

    /// `temporaryFolders`: where apps keep what they need only for a while; `/tmp` and the person's own folders in
    /// `/var/folders` unless given.
    public init(home: String, temporaryFolders: [String] = ["/private/tmp", "/private/var/tmp", "/private/var/folders"],
                preferredFolders: [String] = [], rules: [Rule] = Rule.standard) {
        let home = NeverTouch.canonical(home)
        self.rules = rules
        self.preferredFolders = preferredFolders.map(NeverTouch.canonical)
        avoidedFolders = [home + "/Downloads", home + "/Desktop"] + temporaryFolders.map(NeverTouch.canonical)
    }

    /// The copy to keep.
    public func keeper(of group: DuplicateGroup, strategy: Strategy = .smart) -> DuplicateFile? {
        group.files.min { isBetter($0, than: $1, strategy: strategy) }
    }

    /// The copies to select: every one but the keeper.
    public func selection(in group: DuplicateGroup, strategy: Strategy = .smart) -> [String] {
        guard group.files.count > 1, let kept = keeper(of: group, strategy: strategy) else { return [] }
        return group.files.map(\.path).filter { $0 != kept.path }
    }

    /// The copies to select in every group.
    public func selection(in groups: [DuplicateGroup], strategy: Strategy = .smart) -> Set<String> {
        Set(groups.flatMap { selection(in: $0, strategy: strategy) })
    }

    /// Whether `one` is the better copy to keep.
    func isBetter(_ one: DuplicateFile, than other: DuplicateFile, strategy: Strategy) -> Bool {
        switch strategy {
        case .newest where one.modified != other.modified: return one.modified > other.modified
        case .oldest where one.modified != other.modified: return one.modified < other.modified
        default: break
        }
        for rule in rules {
            let mine = score(one, rule), theirs = score(other, rule)
            if mine != theirs { return mine < theirs }
        }
        return one.path < other.path
    }

    /// Lower is better.
    func score(_ file: DuplicateFile, _ rule: Rule) -> Double {
        switch rule {
        case .inPreferredFolder: preferredFolders.contains { Clutter.isWithin(file.path, $0) } ? 0 : 1
        case .notInDownloadsDesktopOrTemp: avoidedFolders.contains { Clutter.isWithin(file.path, $0) } ? 1 : 0
        case .nameWithoutCopyMarks: Self.hasCopyMark(file.name) ? 1 : 0
        case .shortestPath: Double(file.path.count)
        case .oldestAdded: file.arrived.timeIntervalSince1970
        }
    }

    /// Whether a name carries what's added to a copy's: "Report copy.pdf", "Report copy 2.pdf", "Report (1).pdf",
    /// "Report(1).pdf" or "Report 2.pdf".
    public static func hasCopyMark(_ name: String) -> Bool {
        let base = (name as NSString).deletingPathExtension.lowercased()
        let words = base.split(separator: " ")
        guard let last = words.last else { return false }
        if last == "copy" { return true }
        if words.count > 1, last.count <= 3, last.allSatisfy(\.isASCIIDigit) { return true }
        // "(1)", on its own or on the end of the name.
        if last.hasSuffix(")"), let open = last.lastIndex(of: "(") {
            let number = last[last.index(after: open)..<last.index(before: last.endIndex)]
            let isNumber = !number.isEmpty && number.count <= 3 && number.allSatisfy(\.isASCIIDigit)
            if isNumber, open != last.startIndex || words.count > 1 { return true }
        }
        return false
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
