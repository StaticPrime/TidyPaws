import Foundation

/// Something that starts by itself: a launch agent or daemon, a login item an app brings, or a privileged helper tool.
/// macOS has no public list of these, so they're found where they're kept on disk.
public struct BackgroundItem: Codable, Sendable, Equatable, Identifiable {
    /// Who it starts for, which is also who may change it.
    public enum Scope: String, Codable, Sendable, CaseIterable {
        /// Starts when this person logs in, from `~/Library/LaunchAgents`.
        case user
        /// Starts when anyone logs in, from `/Library/LaunchAgents`.
        case everyone
        /// Starts with the Mac and runs as the system, from `/Library/LaunchDaemons` or
        /// `/Library/PrivilegedHelperTools`.
        case systemDaemon
        /// Comes inside an app, and starts when the app asks macOS to start it.
        case insideApp

        public var title: String {
            switch self {
            case .user: "Starts when you log in"
            case .everyone: "Starts when anyone logs in"
            case .systemDaemon: "Starts with your Mac"
            case .insideApp: "Part of an app"
            }
        }
    }

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case launchAgent, launchDaemon, loginItem
        /// A helper tool in `/Library/PrivilegedHelperTools` that no launch daemon starts any more: usually left
        /// behind by an app that's gone, and the usual reason a removed item comes back.
        case helperTool
    }

    /// The app it belongs to, as far as can be told.
    public struct Owner: Codable, Sendable, Equatable {
        public var name: String
        public var bundleID: String?
        public var path: String?

        public init(name: String, bundleID: String? = nil, path: String? = nil) {
            self.name = name
            self.bundleID = bundleID
            self.path = path
        }
    }

    /// What launchd knows it by.
    public var label: String
    public var kind: Kind
    public var scope: Scope
    /// Where it's set up: its launch property list, a login item's app, or a helper tool nothing starts.
    public var path: String
    /// What it runs, when that's a full path.
    public var program: String?
    /// Whether what it runs is there; nil when there's no full path to look at.
    public var programExists: Bool?
    /// The privileged helper tool it starts, which goes with it when it's removed.
    public var helperTool: String?
    public var owner: Owner?
    /// Whether it has been turned off. nil when launchd hasn't been told either way, as for an app's own item the
    /// app has never asked macOS to start.
    public var isDisabled: Bool?
    /// Whether it, or the helper tool it starts, is on the never-touch list, so it can be turned off but never removed.
    public var isProtected: Bool?

    public var id: String { path }

    public init(label: String, kind: Kind, scope: Scope, path: String, program: String? = nil,
                programExists: Bool? = nil, helperTool: String? = nil, owner: Owner? = nil, isDisabled: Bool? = nil,
                isProtected: Bool? = nil) {
        self.label = label
        self.kind = kind
        self.scope = scope
        self.path = path
        self.program = program
        self.programExists = programExists
        self.helperTool = helperTool
        self.owner = owner
        self.isDisabled = isDisabled
        self.isProtected = isProtected
    }
}

/// What can be done to a background item.
public enum BackgroundItemAction: String, Codable, Sendable, CaseIterable {
    /// Stops it, and keeps it from starting again until it's turned on.
    case turnOff
    /// Lets it start again, and starts it.
    case turnOn
    /// Stops it, and moves its property list and any helper tool it starts to the Trash.
    case remove

    public var title: String {
        switch self {
        case .turnOff: "Turn Off"
        case .turnOn: "Turn On"
        case .remove: "Remove"
        }
    }
}

/// How to carry out an action on a background item.
public enum BackgroundItemPlan: Codable, Sendable, Equatable {
    /// Run these commands, then move these files to the Trash.
    case steps(LaunchSteps)
    /// It's inside an app, and changing an app's insides would break its signature, so the person turns it on or
    /// off in System Settings ▸ General ▸ Login Items & Extensions instead.
    case openLoginItemsSettings
    /// It can't be done, for the reason given.
    case unavailable(String)
}

/// launchctl commands for one action, and what to move to the Trash after them.
public struct LaunchSteps: Codable, Sendable, Equatable {
    public struct Step: Codable, Sendable, Equatable {
        public var command: ToolCommand
        /// Whether going on regardless is right when it fails: stopping something that isn't running fails, and so
        /// does starting something that already is.
        public var mayFail: Bool

        public init(_ command: ToolCommand, mayFail: Bool = false) {
            self.command = command
            self.mayFail = mayFail
        }
    }

    public var steps: [Step]
    /// Moved to the Trash once the commands have run, so the item can be put back.
    public var trash: [String]
    /// What starts for everyone, or as the system, is only an administrator's to change.
    public var needsAdmin: Bool

    public init(steps: [Step], trash: [String] = [], needsAdmin: Bool) {
        self.steps = steps
        self.trash = trash
        self.needsAdmin = needsAdmin
    }

    public var commands: [ToolCommand] { steps.map(\.command) }
}

/// Finds what starts by itself, and says how to turn each thing off, on, or remove it. It only reads: the commands it
/// builds are run elsewhere, those that need an administrator by the admin tool. It never resets macOS's own record
/// of background items, which would turn every one of them back on.
public struct BackgroundItems: Sendable {
    /// An installed app, for telling whose each item is.
    public struct App: Codable, Sendable, Equatable {
        public var bundleID: String
        public var name: String
        public var path: String

        public init(bundleID: String, name: String, path: String) {
            self.bundleID = bundleID
            self.name = name
            self.path = path
        }
    }

    public var home: String
    /// `/Library`, or a pretend one in tests.
    public var library: String
    /// The apps whose own items are listed, and against which owners are matched.
    public var apps: [App]
    /// The person whose login items these are.
    public var user: uid_t

    public init(home: String, library: String = "/Library", apps: [App], user: uid_t = getuid()) {
        self.home = home
        self.library = library
        self.apps = apps
        self.user = user
    }

    static let launchctl = "/bin/launchctl"

    // MARK: Apps

    /// The apps in these folders, and in the folders inside them, as `/Applications/Utilities`. Only those with a
    /// bundle ID are taken, as that's what owners are matched by.
    public static func apps(in folders: [String]) -> [App] {
        var found: [App] = []
        for folder in folders {
            for name in names(in: folder) {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    if let app = app(at: path) { found.append(app) }
                } else if isFolder(path) {
                    found += names(in: path).filter { $0.hasSuffix(".app") }.compactMap { app(at: path + "/" + $0) }
                }
            }
        }
        return found
    }

    static func app(at path: String) -> App? {
        guard let id = info(path)?["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        return App(bundleID: id, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                   path: path)
    }

    private static func info(_ bundle: String) -> NSDictionary? {
        NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")
    }

    // MARK: Turned off

    /// Read-only: what has been turned off for this person's logins, and for the system.
    public var disabledCommands: (user: ToolCommand, system: ToolCommand) {
        (ToolCommand(program: Self.launchctl, arguments: ["print-disabled", "gui/\(user)"], timeout: 30),
         ToolCommand(program: Self.launchctl, arguments: ["print-disabled", "system"], timeout: 30))
    }

    /// Each label `launchctl print-disabled` names, and whether it's turned off. Lines read
    /// `"com.example.agent" => disabled` or `=> enabled`; older versions of macOS wrote `true` and `false`.
    public static func parseDisabled(_ output: String) -> [String: Bool] {
        var states: [String: Bool] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let quoted = parts[0].trimmingCharacters(in: .whitespaces)
            guard quoted.count >= 3, quoted.hasPrefix("\""), quoted.hasSuffix("\"") else { continue }
            let label = String(quoted.dropFirst().dropLast())
            switch parts[1].trimmingCharacters(in: .whitespaces) {
            case "disabled", "true": states[label] = true
            case "enabled", "false": states[label] = false
            default: continue
            }
        }
        return states
    }

    // MARK: Finding

    /// Everything that starts by itself, with what launchctl has turned off: run `disabledCommands` for these.
    public func inventory(userDisabled: [String: Bool] = [:], systemDisabled: [String: Bool] = [:])
        -> [BackgroundItem] {
        var items: [BackgroundItem] = []
        let folders: [(String, BackgroundItem.Kind, BackgroundItem.Scope)] = [
            (home + "/Library/LaunchAgents", .launchAgent, .user),
            (library + "/LaunchAgents", .launchAgent, .everyone),
            (library + "/LaunchDaemons", .launchDaemon, .systemDaemon),
        ]
        for (folder, kind, scope) in folders {
            for name in Self.names(in: folder) where name.hasSuffix(".plist") {
                let states = scope == .systemDaemon ? systemDisabled : userDisabled
                items.append(launchItem(folder + "/" + name, kind: kind, scope: scope, app: nil, states: states))
            }
        }
        // Helper tools that no daemon starts any more.
        let helpers = library + "/PrivilegedHelperTools"
        let started = Set(items.compactMap(\.helperTool))
        for name in Self.names(in: helpers) where !started.contains(helpers + "/" + name) {
            guard let path = helperTool(helpers + "/" + name) else { continue }
            items.append(BackgroundItem(label: name, kind: .helperTool, scope: .systemDaemon, path: path, program: path,
                                        programExists: true, owner: owner(label: name, program: path, associated: []),
                                        isDisabled: Self.state(of: name, in: systemDisabled)))
        }
        for app in apps { items += appItems(app, userDisabled: userDisabled, systemDisabled: systemDisabled) }
        return items
    }

    /// The same, asking launchctl what's turned off through `runner`, which only looks.
    public func inventory(runner: CommandRunner) -> [BackgroundItem] {
        let commands = disabledCommands
        func states(_ command: ToolCommand) -> [String: Bool] {
            let outcome = runner.run(command)
            return outcome.succeeded ? Self.parseDisabled(outcome.output) : [:]
        }
        return inventory(userDisabled: states(commands.user), systemDisabled: states(commands.system))
    }

    /// A launch agent or daemon, from its property list.
    func launchItem(_ path: String, kind: BackgroundItem.Kind, scope: BackgroundItem.Scope, app: App?,
                    states: [String: Bool]) -> BackgroundItem {
        let plist = NSDictionary(contentsOfFile: path)
        let label = plist?["Label"] as? String ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var program = plist?["Program"] as? String ?? (plist?["ProgramArguments"] as? [String])?.first
        // An app's own items name their program from inside the app.
        if let app, let inside = plist?["BundleProgram"] as? String, !inside.hasPrefix("/"), !inside.contains("..") {
            program = app.path + "/" + inside
        }
        let full = program.flatMap { $0.hasPrefix("/") ? $0 : nil }
        var helper = full.flatMap(helperTool)
        // When a daemon's program can't be read, as when only root may read its property list, it's taken to start
        // the helper tool named after it: that's how macOS installs them.
        if helper == nil, full == nil, scope == .systemDaemon, app == nil {
            helper = helperTool(library + "/PrivilegedHelperTools/" + label)
        }
        var associated: [String] = []
        if let one = plist?["AssociatedBundleIdentifiers"] as? String { associated = [one] }
        if let many = plist?["AssociatedBundleIdentifiers"] as? [String] { associated = many }
        // Turned off with launchctl, or else in the property list itself.
        let disabled = Self.state(of: label, in: states) ?? (app == nil ? plist?["Disabled"] as? Bool ?? false : nil)
        return BackgroundItem(label: label, kind: kind, scope: app == nil ? scope : .insideApp, path: path,
                              program: full, programExists: full.map { FileManager.default.fileExists(atPath: $0) },
                              helperTool: helper,
                              owner: app.map { Self.owner($0) } ?? owner(label: label, program: full,
                                                                         associated: associated),
                              isDisabled: disabled)
    }

    /// `path`, when it's a helper tool: a file directly inside `/Library/PrivilegedHelperTools`. Anything else, such
    /// as a path that climbs out of it, is never taken for one, as a helper tool goes with its daemon when that's
    /// removed.
    func helperTool(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard (path as NSString).deletingLastPathComponent == library + "/PrivilegedHelperTools", !name.isEmpty,
              name != ".", name != "..", Self.isFile(path) else { return nil }
        return path
    }

    /// The launch agents, daemons and login items an app brings inside itself.
    func appItems(_ app: App, userDisabled: [String: Bool], systemDisabled: [String: Bool]) -> [BackgroundItem] {
        let library = app.path + "/Contents/Library"
        var items: [BackgroundItem] = []
        for (folder, kind) in [("LaunchAgents", BackgroundItem.Kind.launchAgent), ("LaunchDaemons", .launchDaemon)] {
            for name in Self.names(in: library + "/" + folder) where name.hasSuffix(".plist") {
                items.append(launchItem(library + "/" + folder + "/" + name, kind: kind, scope: .insideApp, app: app,
                                        states: kind == .launchDaemon ? systemDisabled : userDisabled))
            }
        }
        for name in Self.names(in: library + "/LoginItems") where name.hasSuffix(".app") {
            let path = library + "/LoginItems/" + name
            let info = Self.info(path)
            let label = info?["CFBundleIdentifier"] as? String ?? (name as NSString).deletingPathExtension
            let program = (info?["CFBundleExecutable"] as? String).map { path + "/Contents/MacOS/" + $0 }
            items.append(BackgroundItem(label: label, kind: .loginItem, scope: .insideApp, path: path, program: program,
                                        programExists: program.map { FileManager.default.fileExists(atPath: $0) },
                                        owner: Self.owner(app), isDisabled: Self.state(of: label, in: userDisabled)))
        }
        return items
    }

    /// Whether launchctl has `label` turned off. Login items of apps from the Mac App Store are recorded with their
    /// developer's team ID in front, as `ABCDE12345.com.example.helper`.
    static func state(of label: String, in states: [String: Bool]) -> Bool? {
        if let state = states[label] { return state }
        let key = states.keys.sorted().first { key in
            guard key.count == label.count + 11, key.hasSuffix("." + label) else { return false }
            return key.prefix(10).allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
        }
        return key.flatMap { states[$0] }
    }

    // MARK: Owners

    static func owner(_ app: App) -> BackgroundItem.Owner {
        BackgroundItem.Owner(name: app.name, bundleID: app.bundleID, path: app.path)
    }

    /// The app an item belongs to, as far as can be told: the app its program is inside; the app it names as its
    /// own; the app whose bundle ID starts its label; or the only installed app from the same developer.
    func owner(label: String, program: String?, associated: [String]) -> BackgroundItem.Owner? {
        if let bundle = program.flatMap(Self.outermostApp) {
            if let app = apps.first(where: { NeverTouch.canonical($0.path) == NeverTouch.canonical(bundle) }) {
                return Self.owner(app)
            }
            if let app = Self.app(at: bundle) { return Self.owner(app) }
        }
        for id in associated {
            if let app = apps.first(where: { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame }) {
                return Self.owner(app)
            }
        }
        let name = Self.withoutTeam(label).lowercased()
        let prefixed = apps.filter { app in
            let id = app.bundleID.lowercased()
            return name == id || name.hasPrefix(id + ".")
        }
        if let app = prefixed.max(by: { $0.bundleID.count < $1.bundleID.count }) { return Self.owner(app) }
        // Apple's own are many, and its labels say nothing of which app they're for.
        let developer = Self.developer(name)
        guard let developer, developer != "com.apple" else { return nil }
        let same = apps.filter { Self.developer($0.bundleID.lowercased()) == developer }
        return same.count == 1 ? Self.owner(same[0]) : nil
    }

    /// The outermost app in a path: `/Applications/Example.app` for its helper's program deep inside it.
    static func outermostApp(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// A label without the team ID some have in front.
    static func withoutTeam(_ label: String) -> String {
        let parts = label.split(separator: ".", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 10,
              parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return label }
        return String(parts[1])
    }

    /// The developer's part of a reverse-DNS name: `com.example` in `com.example.app`.
    static func developer(_ name: String) -> String? {
        let parts = name.split(separator: ".")
        return parts.count >= 3 ? parts.prefix(2).joined(separator: ".") : nil
    }

    // MARK: Acting

    /// How to carry out `action` on the item at `path`, found afresh on disk: what's acted on is only ever something
    /// this inventory found itself, never a path handed in from elsewhere.
    public func plan(_ action: BackgroundItemAction, forItemAt path: String) -> BackgroundItemPlan {
        guard let item = inventory().first(where: { $0.path == path }) else {
            return .unavailable("It’s no longer there.")
        }
        return plan(action, for: item)
    }

    /// How to carry out `action` on `item`. Items inside an app are never edited: they're turned on and off in
    /// System Settings. What starts for everyone or as the system goes to the admin tool.
    public func plan(_ action: BackgroundItemAction, for item: BackgroundItem) -> BackgroundItemPlan {
        if item.scope == .insideApp { return .openLoginItemsSettings }
        if item.kind == .helperTool {
            guard action == .remove else {
                return .unavailable("Nothing starts it any more, so there’s nothing to turn on or off.")
            }
            return .steps(LaunchSteps(steps: [], trash: [item.path], needsAdmin: true))
        }
        guard Self.isSafeLabel(item.label) else { return .unavailable("Its label can’t be handed to launchctl.") }
        let domain = item.scope == .systemDaemon ? "system" : "gui/\(user)"
        let target = domain + "/" + item.label
        func launchctl(_ arguments: String...) -> ToolCommand {
            ToolCommand(program: Self.launchctl, arguments: arguments, timeout: 30)
        }
        let needsAdmin = item.scope != .user
        switch action {
        case .turnOff:
            return .steps(LaunchSteps(steps: [.init(launchctl("bootout", target), mayFail: true),
                                              .init(launchctl("disable", target))], needsAdmin: needsAdmin))
        case .turnOn:
            return .steps(LaunchSteps(steps: [.init(launchctl("enable", target)),
                                              .init(launchctl("bootstrap", domain, item.path), mayFail: true)],
                                      needsAdmin: needsAdmin))
        case .remove:
            return .steps(LaunchSteps(steps: [.init(launchctl("bootout", target), mayFail: true)],
                                      trash: [item.path] + [item.helperTool].compactMap { $0 }, needsAdmin: needsAdmin))
        }
    }

    /// A label launchctl reads as one name: not empty, with no slash to reach another domain, and nothing unprintable.
    static func isSafeLabel(_ label: String) -> Bool {
        !label.isEmpty && !label.hasPrefix("-") && !label.contains("/")
            && label.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    // MARK: Disk

    static func names(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    static func isFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }
}
