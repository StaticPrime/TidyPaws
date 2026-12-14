import Foundation

/// Runs one tool's rules over the disk and says what they found, and how much removing each thing would free. It only
/// looks: nothing is opened or changed.
public struct RuleScanner: Sendable {
    public var book: RuleBook
    public var environment: PathEnvironment
    public var neverTouch: NeverTouch
    public var settings: TidySettings
    /// Whether an app is open, by bundle ID.
    public var isRunning: @Sendable (String) -> Bool
    /// An installed app's name, by bundle ID.
    public var appName: @Sendable (String) -> String?
    /// Asks APFS what each file shares with clones, so what's offered is what removing it frees.
    public var measuresClones: Bool
    /// The developer tools whose own clean-ups command rules run: none unless given.
    public var tools: DeveloperTools
    /// Whether to look inside other apps' containers. From macOS 15, an app without Full Disk Access that does is
    /// asked about, or the person warned, rather than simply told no, so without it TidyPaws says it couldn't look.
    public var readsAppContainers: Bool
    /// Whether a rule's search looks in Desktop, Documents and Downloads, which macOS asks the person about unless
    /// TidyPaws has Full Disk Access.
    public var readsPersonalFolders: Bool

    public init(book: RuleBook, environment: PathEnvironment, neverTouch: NeverTouch, settings: TidySettings = TidySettings(),
                isRunning: @escaping @Sendable (String) -> Bool = { _ in false },
                appName: @escaping @Sendable (String) -> String? = { _ in nil }, measuresClones: Bool = true,
                tools: DeveloperTools = .none, readsAppContainers: Bool = true, readsPersonalFolders: Bool = true) {
        self.book = book
        self.environment = environment
        self.neverTouch = neverTouch
        self.settings = settings
        self.isRunning = isRunning
        self.appName = appName
        self.measuresClones = measuresClones
        self.tools = tools
        self.readsAppContainers = readsAppContainers
        self.readsPersonalFolders = readsPersonalFolders
    }

    /// Runs every rule of `tool`. `progress` hears each place as it's measured, with the total found so far.
    public func scan(_ tool: Tool, now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                     shouldStop: () -> Bool = { false }) -> ToolResults {
        var groups: [ResultGroup] = []
        var unreadable: [String] = []
        var total: Int64 = 0
        var stopped = false
        rules: for rule in book.rules(for: tool) {
            var items: [ResultItem] = []
            var seen: Set<String> = []
            if let cleanup = rule.command {
                if shouldStop() {
                    stopped = true
                    break rules
                }
                progress(rule.title, total)
                items = found(by: cleanup, rule: rule)
                total += items.reduce(0) { $0 + $1.bytes }
            }
            for pattern in rule.paths where rule.command == nil {
                if !readsAppContainers, let start = PathPattern.fixedStart(of: pattern, in: environment),
                   isInAppContainers(start) {
                    if !rule.needsAdmin { unreadable.append(start) }
                    continue
                }
                var closed: [String] = []
                let paths = PathPattern.expand(pattern, in: environment, unreadable: &closed)
                if !rule.needsAdmin { unreadable += closed }
                for path in paths {
                    if shouldStop() {
                        stopped = true
                        break rules
                    }
                    guard seen.insert(path).inserted,
                          let item = measure(path, rule: rule, now: now, unreadable: &unreadable) else { continue }
                    total += item.bytes
                    progress(path, total)
                    items.append(item)
                }
            }
            if let search = rule.search, rule.command == nil {
                progress(rule.title, total)
                let paths = search.find(in: environment, personalFolders: readsPersonalFolders, shouldStop: shouldStop)
                for path in paths {
                    if shouldStop() {
                        stopped = true
                        break rules
                    }
                    guard seen.insert(path).inserted,
                          let item = measure(path, rule: rule, now: now, unreadable: &unreadable) else { continue }
                    total += item.bytes
                    progress(path, total)
                    items.append(item)
                }
            }
            if !items.isEmpty {
                groups.append(ResultGroup(id: rule.id, title: rule.title, description: rule.description,
                                          removal: rule.removal, needsAdmin: rule.needsAdmin,
                                          items: items.sorted { $0.bytes > $1.bytes }, symbol: rule.symbol,
                                          command: rule.command?.shown))
            }
        }
        return ToolResults(tool: tool, scannedAt: now, groups: groups, unreadable: Array(Set(unreadable)).sorted(),
                           isPartial: stopped)
    }

    /// One matched item, measured; nil when it's to be left alone, or there's nothing in it the rule would remove.
    func measure(_ path: String, rule: Rule, now: Date, unreadable: inout [String]) -> ResultItem? {
        let name = rule.name(of: path, in: environment)
        guard neverTouch.reason(for: path) == nil, !rule.excludes(name: name), !ProtectedApps.protects(name),
              !settings.isIgnored(path),
              let top = Walker.Item.at(path), top.kind != .link, !top.isDataless, !top.isProtected,
              rule.condition?.holds(at: path) ?? true else { return nil }
        let cutoff = rule.cutoff(now: now)
        var tally = SpaceTally()
        var unreadableHere: [String] = []
        Walker().walk(path, unreadable: { unreadableHere.append($0) }) { item in
            // The folder itself: it stays when only what's in it goes.
            if item.depth == 0, item.kind == .folder { return .goOn }
            if item.isProtected { return .skipInside }
            if item.kind == .folder { return .goOn }
            // Rules that take only what's old take each file only once it's old, when they empty a folder.
            if rule.scope == .contents, let cutoff, item.modified >= cutoff { return .goOn }
            if measuresClones { tally.addMeasuring(item) } else { tally.add(item) }
            return .goOn
        }
        // What only an administrator may open stays closed to TidyPaws as well, whatever access it's given.
        if !rule.needsAdmin { unreadable += unreadableHere }
        // Removing what frees nothing (empty files, or clones whose data another file shares) isn't worth offering,
        // except when emptying the Trash, which takes everything in it.
        guard tally.files > 0, tally.bytes > 0 || rule.removal == .erase else { return nil }
        // Something taken whole is taken only once all of it is old.
        if rule.scope == .item, let cutoff, let newest = tally.newest, newest >= cutoff { return nil }
        let blockedBy = runningOwner(of: name, rule: rule)
        let app = rule.app ?? rule.owner(of: name)
        return ResultItem(id: "\(rule.id):\(path)", path: path, name: displayName(path, rule: rule), bytes: tally.bytes,
                          files: tally.files, modified: tally.newest, selected: rule.autoSelect && blockedBy == nil,
                          blockedBy: blockedBy, app: app, device: top.device, inode: top.inode)
    }

    /// What a tool's own clean-up would remove, as items.
    func found(by cleanup: OwnCleanup, rule: Rule) -> [ResultItem] {
        tools.find(cleanup, measuresClones: measuresClones).compactMap { find in
            guard !settings.isIgnored(find.path) else { return nil }
            let top = Walker.Item.at(find.path)
            let blockedBy = runningOwner(of: find.name, rule: rule)
            return ResultItem(id: "\(rule.id):\(find.path)", path: find.path, name: find.name, bytes: find.bytes,
                              files: find.files, modified: nil, selected: rule.autoSelect && blockedBy == nil,
                              blockedBy: blockedBy, app: rule.app, device: top?.device ?? 0, inode: top?.inode ?? 0,
                              lastUsed: find.lastUsed)
        }
    }

    /// The name of the app that has to quit before `name` can go, while it's open.
    func runningOwner(of name: String, rule: Rule) -> String? {
        if let app = rule.app, isRunning(app) { return appName(app) ?? app }
        if let owner = rule.owner(of: name), isRunning(owner) { return appName(owner) ?? owner }
        if let owner = rule.owners.first(where: isRunning) { return appName(owner) ?? owner }
        return nil
    }

    /// What people call the item at `path`: the app's name for a folder named after it, or the name its rule reads.
    func displayName(_ path: String, rule: Rule) -> String {
        var name = (path as NSString).lastPathComponent
        // What a search found away from the rule's paths: its own name for it ("TidyPaws", not "DerivedData").
        if let search = rule.search, let named = search.name(of: path),
           !rule.paths.contains(where: { PathPattern.matches(path: path, pattern: $0, in: environment) }) {
            name = named
        }
        if let source = rule.nameFrom, !source.file.contains(".."),
           let list = NSDictionary(contentsOfFile: path + "/" + source.file),
           let named = list[source.key] as? String, !named.isEmpty {
            return named
        }
        // A rule for one folder names it by its app or label alone.
        let one = rule.paths.count == 1 && !PathPattern.hasWildcards(rule.paths[0])
        if let app = rule.app {
            guard let appName = appName(app) else { return name }
            return one ? appName : "\(appName) · \(name)"
        }
        if let label = rule.label {
            return one || name.caseInsensitiveCompare(label) == .orderedSame ? label : "\(label) · \(name)"
        }
        let key = rule.name(of: path, in: environment)
        if let owner = rule.owner(of: key), let app = appName(owner) {
            // One of the app's helpers: "Google Chrome · helper.GPU".
            let helper = key.dropFirst(owner.count + 1)
            return key.hasPrefix(owner + ".") && helper.lowercased().hasPrefix("helper") ? "\(app) · \(helper)" : app
        }
        return Self.hubName(key) ?? key
    }

    /// Whether `path` is in, or is, the folders that hold apps' containers.
    func isInAppContainers(_ path: String) -> Bool {
        ["/Library/Containers", "/Library/Group Containers"].map { environment.home + $0 }.contains {
            path == $0 || path.hasPrefix($0 + "/")
        }
    }

    /// "mlx-community/Llama-3.2-3B-Instruct-4bit", from the name of a Hugging Face model's folder in its cache,
    /// models--mlx-community--Llama-3.2-3B-Instruct-4bit. Its names never have two hyphens together.
    static func hubName(_ name: String) -> String? {
        guard name.hasPrefix("models--") else { return nil }
        let parts = name.dropFirst("models--".count).components(separatedBy: "--")
        return parts.contains(where: \.isEmpty) ? nil : parts.joined(separator: "/")
    }

    public static func looksLikeBundleID(_ name: String) -> Bool {
        name.contains(".") && !name.contains(" ") && !name.hasPrefix(".") && !name.hasSuffix(".")
    }
}
