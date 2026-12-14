import Foundation

extension Rule.Search {
    /// Everything it finds, for a scan. `personalFolders`: whether to look in Desktop, Documents and Downloads, which
    /// macOS asks the person about unless TidyPaws has Full Disk Access.
    public func find(in environment: PathEnvironment, personalFolders: Bool = true,
                     shouldStop: () -> Bool = { false }) -> [String] {
        switch self {
        case .xcodeBuildFolders:
            XcodeBuildFolders.find(home: environment.home, personalFolders: personalFolders, shouldStop: shouldStop)
        }
    }

    /// Whether what's at `path` is still something it finds: checked again just before it goes.
    public func accepts(_ path: String, in environment: PathEnvironment) -> Bool {
        switch self {
        case .xcodeBuildFolders: XcodeBuildFolders.accepts(path, home: environment.home)
        }
    }

    /// What people call what it found at `path`, when the name on disk says little.
    func name(of path: String) -> String? {
        switch self {
        case .xcodeBuildFolders: XcodeBuildFolders.project(of: path)
        }
    }
}

/// Xcode's build folders (its DerivedData), wherever they're kept. Xcode's settings may name another folder for them,
/// or one in each project's folder, and `xcodebuild -derivedDataPath` puts them anywhere. Each holds an `info.plist`
/// naming the project it's for, and nothing but what Xcode makes: a folder with anything else in it isn't one, so a
/// project's own folder can never be taken for its build folder.
enum XcodeBuildFolders {
    /// What Xcode keeps in a build folder, besides its `*.noindex` caches.
    static let contents: Set<String> = [
        "Build", "Index", "Logs", "SourcePackages", "TextIndex", "ModuleCache", "SDKExplicitPrecompiledModules",
        "info.plist", "scm.plist", ".DS_Store",
    ]
    /// What shows Xcode has built or indexed there.
    static let made: Set<String> = ["Build", "Index.noindex", "Index", "Logs"]
    /// Folders in the home folder macOS asks about, without Full Disk Access.
    static let personalFolders: Set<String> = ["Desktop", "Documents", "Downloads"]
    /// How far into the home folder build folders are looked for.
    static let deepest = 12

    static func find(home: String, personalFolders: Bool, shouldStop: () -> Bool) -> [String] {
        let home = NeverTouch.canonical(home)
        var found: [String] = []
        if let custom = customLocation(home: home), let names = try? FileManager.default.contentsOfDirectory(atPath: custom) {
            found += names.sorted().map { custom + "/" + $0 }.filter(isOne)
        }
        // Projects are kept among the person's own files: never in Library, Applications or what's hidden, which is
        // where Clutter doesn't look either, nor inside an app, a package or a JavaScript project's modules.
        Walker().walk(home) { item in
            if shouldStop() { return .stop }
            guard item.depth > 0, item.kind == .folder else { return .goOn }
            let name = (item.path as NSString).lastPathComponent
            if item.depth > deepest || Clutter.leavesOut(item.path, home: home) { return .skipInside }
            if !personalFolders, item.depth == 1, Self.personalFolders.contains(name) { return .skipInside }
            if isOne(item.path) {
                found.append(item.path)
                return .skipInside
            }
            return name == "node_modules" || Clutter.isPackage(item.path) ? .skipInside : .goOn
        }
        var seen: Set<String> = []
        return found.filter { seen.insert($0).inserted }
    }

    static func accepts(_ path: String, home: String) -> Bool {
        let home = NeverTouch.canonical(home)
        let path = NeverTouch.canonical(path)
        let amongOwnFiles = path.hasPrefix(home + "/") && !Clutter.isLeftOut(path, home: home)
        let inCustom = (path as NSString).deletingLastPathComponent == customLocation(home: home)
        return (amongOwnFiles || inCustom) && isOne(path)
    }

    /// Whether the folder at `path` is one of Xcode's build folders.
    static func isOne(_ path: String) -> Bool {
        // Asked of every folder in the home folder, so the cheapest question first.
        guard let plist = Walker.Item.at(path + "/info.plist"), plist.kind == .file,
              let folder = Walker.Item.at(path), folder.kind == .folder, !folder.isDataless,
              project(of: path) != nil,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return names.contains(where: made.contains) && names.allSatisfy { contents.contains($0) || $0.hasSuffix(".noindex") }
    }

    /// The project a build folder is for, by its name ("TidyPaws" for …/TidyPaws.xcodeproj), from its `info.plist`.
    static func project(of path: String) -> String? {
        guard let data = Rule.Condition.contents(of: path + "/info.plist"),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let workspace = list["WorkspacePath"] as? String else { return nil }
        let name = ((workspace as NSString).lastPathComponent as NSString).deletingPathExtension
        return name.isEmpty ? nil : name
    }

    /// The folder Xcode's settings name for build folders, in place of its usual one, by its full path. One named
    /// relative to each project is in the project's folder, where the walk finds it.
    static func customLocation(home: String) -> String? {
        guard let data = Rule.Condition.contents(of: home + "/Library/Preferences/com.apple.dt.Xcode.plist"),
              let settings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              var location = settings["IDECustomDerivedDataLocation"] as? String else { return nil }
        if location.hasPrefix("~/") { location = home + location.dropFirst() }
        guard location.hasPrefix("/"), !location.split(separator: "/").contains("..") else { return nil }
        return NeverTouch.canonical(location)
    }
}
