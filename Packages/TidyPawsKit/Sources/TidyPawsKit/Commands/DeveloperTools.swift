import Foundation

/// A clean-up a developer tool does itself, which TidyPaws runs rather than deleting files: what it removes is kept in
/// a way only that tool understands. A rule names one by its id; what each one runs is fixed here, so no rule can run
/// anything else.
public enum OwnCleanup: String, Codable, Sendable, CaseIterable {
    /// Simulator systems Xcode downloaded, removed with `simctl runtime delete`.
    case simulatorRuntimes = "simulator-runtimes"
    /// Simulators whose system is gone, removed with `simctl delete`.
    case unavailableSimulators = "unavailable-simulators"
    /// Homebrew's old versions and downloads, removed with `brew cleanup`.
    case homebrew = "homebrew-cleanup"
    /// Go's module cache, whose files Go makes read-only, removed with `go clean -modcache`.
    case goModules = "go-module-cache"
    /// What pnpm's store holds that no project uses any more, removed with `pnpm store prune`.
    case pnpmStore = "pnpm-store-prune"
    /// Ollama's models, whose files are shared between them, removed with `ollama rm`.
    case ollamaModels = "ollama-models"
    /// Docker's build cache, inside Docker's own disk, removed with `docker builder prune`.
    case dockerBuildCache = "docker-build-cache"

    /// The command, as people see it.
    public var shown: String {
        switch self {
        case .simulatorRuntimes: "simctl runtime delete"
        case .unavailableSimulators: "simctl delete"
        case .homebrew: "brew cleanup --prune=all"
        case .goModules: "go clean -modcache"
        case .pnpmStore: "pnpm store prune"
        case .ollamaModels: "ollama rm"
        case .dockerBuildCache: "docker builder prune --all"
        }
    }
}

/// One thing a tool's own clean-up would remove.
public struct OwnFind: Sendable, Equatable {
    /// What its command is given to remove it: a system's or a simulator's identifier. Empty when the command takes
    /// everything at once.
    public var key: String
    /// Where it is, for showing it.
    public var path: String
    public var name: String
    /// About what removing it frees.
    public var bytes: Int64
    public var files: Int
    public var lastUsed: Date?

    public init(key: String, path: String, name: String, bytes: Int64, files: Int, lastUsed: Date? = nil) {
        self.key = key
        self.path = path
        self.name = name
        self.bytes = bytes
        self.files = files
        self.lastUsed = lastUsed
    }
}

/// The developer tools on this Mac whose own clean-ups TidyPaws can run, and how to ask them what they'd remove.
/// Asking only looks: the tools are asked for lists, and TidyPaws measures what it can itself.
public struct DeveloperTools: Sendable {
    public var runner: CommandRunner
    /// Xcode's simulator tool: nil when Xcode's simulators aren't installed.
    public var simctl: String?
    /// The Xcode chosen with xcode-select.
    public var developerFolder: String?
    /// Where Homebrew is installed: nil when it isn't.
    public var homebrew: String?
    /// Where Homebrew keeps what it downloads.
    public var homebrewCache: String?
    /// The go, pnpm, ollama and docker programs: nil for each that isn't installed.
    public var go: String?
    public var pnpm: String?
    public var ollama: String?
    /// Where Ollama keeps its models.
    public var ollamaFolder: String?
    public var docker: String?
    /// The socket of a Docker running on this Mac, which is the only Docker TidyPaws asks.
    public var dockerSocket: String?
    /// Whether a program of this name is running.
    public var isRunning: @Sendable (String) -> Bool

    public init(runner: CommandRunner, simctl: String? = nil, developerFolder: String? = nil, homebrew: String? = nil,
                homebrewCache: String? = nil, go: String? = nil, pnpm: String? = nil, ollama: String? = nil,
                ollamaFolder: String? = nil, docker: String? = nil, dockerSocket: String? = nil,
                isRunning: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.runner = runner
        self.simctl = simctl
        self.developerFolder = developerFolder
        self.homebrew = homebrew
        self.homebrewCache = homebrewCache
        self.go = go
        self.pnpm = pnpm
        self.ollama = ollama
        self.ollamaFolder = ollamaFolder
        self.docker = docker
        self.dockerSocket = dockerSocket
        self.isRunning = isRunning
    }

    /// No tools: every clean-up finds nothing, and nothing is run.
    public static let none = DeveloperTools(runner: .none)

    /// simctl itself, not the launcher in Xcode, which can start installing Xcode's extra parts.
    static let simctlProgram = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl"

    /// The tools installed on this Mac, run as the person whose folders `environment` names.
    public static func onThisMac(environment: PathEnvironment) -> DeveloperTools {
        let manager = FileManager.default
        let chosen = (try? manager.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
            ?? "/Applications/Xcode.app/Contents/Developer"
        let brew = "/opt/homebrew"
        let home = environment.home
        func first(_ programs: [String]) -> String? { programs.first { access($0, X_OK) == 0 } }
        return DeveloperTools(runner: .system(environment: environment),
                              simctl: access(simctlProgram, X_OK) == 0 ? simctlProgram : nil,
                              developerFolder: manager.fileExists(atPath: chosen) ? chosen : nil,
                              homebrew: access(brew + "/bin/brew", X_OK) == 0 ? brew : nil,
                              homebrewCache: home + "/Library/Caches/Homebrew",
                              go: first(["/usr/local/go/bin/go", "/opt/homebrew/bin/go", "/usr/local/bin/go"]),
                              pnpm: first(["/opt/homebrew/bin/pnpm", "/usr/local/bin/pnpm", home + "/Library/pnpm/pnpm"]),
                              ollama: first(["/Applications/Ollama.app/Contents/Resources/ollama", "/opt/homebrew/bin/ollama",
                                             "/usr/local/bin/ollama"]),
                              ollamaFolder: home + "/.ollama/models",
                              docker: first(["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                                             "/Applications/Docker.app/Contents/Resources/bin/docker"]),
                              dockerSocket: localDockerSocket(home: home),
                              isRunning: { ProcessReader.isRunning(named: $0) })
    }

    // MARK: Looking

    /// What `cleanup` would remove now. `measuresClones` asks APFS what each file shares, as scans do.
    public func find(_ cleanup: OwnCleanup, measuresClones: Bool = true) -> [OwnFind] {
        switch cleanup {
        case .simulatorRuntimes:
            guard let output = ask(simctl, ["runtime", "list", "-j"]) else { return [] }
            return Self.runtimes(from: output)
        case .unavailableSimulators:
            guard let output = ask(simctl, ["list", "devices", "-j"]) else { return [] }
            return Self.unavailableDevices(from: output).compactMap { device in
                let tally = Self.measure([device.path], measuresClones: measuresClones)
                guard tally.files > 0 else { return nil }
                return OwnFind(key: device.key, path: device.path, name: device.name, bytes: tally.bytes,
                               files: tally.files, lastUsed: device.lastUsed)
            }
        case .homebrew:
            return homebrewLeftovers(measuresClones: measuresClones)
        case .goModules:
            return goModules(measuresClones: measuresClones)
        case .pnpmStore:
            return pnpmOrphans(measuresClones: measuresClones)
        case .ollamaModels:
            return ollamaModels(measuresClones: measuresClones)
        case .dockerBuildCache:
            return dockerBuildCache()
        }
    }

    /// Why a tool's clean-up can't run now, when it can't.
    public func notReady(_ cleanup: OwnCleanup) -> String? {
        switch cleanup {
        case .ollamaModels where !isRunning("ollama"): Self.ollamaClosedReason
        default: nil
        }
    }

    /// The commands that remove what was found, one for each thing, or one for all when the command takes everything.
    public func commands(_ cleanup: OwnCleanup, for finds: [OwnFind]) -> [(find: OwnFind, command: ToolCommand)] {
        switch cleanup {
        case .simulatorRuntimes:
            guard let simctl else { return [] }
            return finds.filter { UUID(uuidString: $0.key) != nil }.map {
                ($0, ToolCommand(program: simctl, arguments: ["runtime", "delete", $0.key], environment: xcodeSettings,
                                 timeout: 600))
            }
        case .unavailableSimulators:
            guard let simctl else { return [] }
            return finds.filter { UUID(uuidString: $0.key) != nil }.map {
                ($0, ToolCommand(program: simctl, arguments: ["delete", $0.key], environment: xcodeSettings, timeout: 120))
            }
        case .homebrew:
            guard let homebrew, let all = finds.first else { return [] }
            return [(all, ToolCommand(program: homebrew + "/bin/brew", arguments: ["cleanup", "--prune=all"],
                                      environment: Self.homebrewSettings, timeout: 900))]
        case .goModules:
            guard let go, let all = finds.first else { return [] }
            return [(all, ToolCommand(program: go, arguments: ["clean", "-modcache"], environment: Self.goSettings,
                                      timeout: 900))]
        case .pnpmStore:
            guard let pnpm, let all = finds.first else { return [] }
            return [(all, ToolCommand(program: pnpm, arguments: ["store", "prune"], environment: Self.pnpmSettings,
                                      timeout: 900))]
        case .ollamaModels:
            guard let ollama else { return [] }
            return finds.filter { Self.isOllamaName($0.key) }.map {
                ($0, ToolCommand(program: ollama, arguments: ["rm", $0.key], timeout: 120))
            }
        case .dockerBuildCache:
            guard let docker, let settings = dockerSettings, let all = finds.first else { return [] }
            return [(all, ToolCommand(program: docker, arguments: ["builder", "prune", "--all", "--force"],
                                      environment: settings, timeout: 900))]
        }
    }

    /// Homebrew with nothing sent about this Mac, and no updating itself first.
    static let homebrewSettings = ["HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_AUTO_UPDATE": "1",
                                   "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1", "HOMEBREW_NO_EMOJI": "1"]

    private var xcodeSettings: [String: String] { developerFolder.map { ["DEVELOPER_DIR": $0] } ?? [:] }

    /// What a tool prints when asked something, if it answers. Xcode's tools are asked about the Xcode chosen.
    func ask(_ program: String?, _ arguments: [String], environment: [String: String]? = nil) -> Data? {
        guard let program else { return nil }
        let outcome = runner.run(ToolCommand(program: program, arguments: arguments,
                                             environment: environment ?? xcodeSettings, timeout: 60))
        return outcome.succeeded ? Data(outcome.output.utf8) : nil
    }

    // MARK: Simulators

    static func platformName(_ identifier: String) -> String {
        switch identifier {
        case "com.apple.platform.iphonesimulator": "iOS"
        case "com.apple.platform.watchsimulator": "watchOS"
        case "com.apple.platform.appletvsimulator": "tvOS"
        case "com.apple.platform.xrsimulator": "visionOS"
        default: identifier.split(separator: ".").last.map(String.init) ?? identifier
        }
    }

    /// "iOS 17.2", from a runtime's identifier such as `com.apple.CoreSimulator.SimRuntime.iOS-17-2`.
    static func runtimeName(_ identifier: String) -> String {
        guard let tail = identifier.split(separator: ".").last else { return identifier }
        let parts = tail.split(separator: "-")
        guard let platform = parts.first else { return identifier }
        let version = parts.dropFirst().prefix { Int($0) != nil }
        return version.isEmpty ? String(platform) : "\(platform) \(version.joined(separator: "."))"
    }

    static func date(_ value: Any?) -> Date? {
        (value as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
    }

    /// The simulator systems `simctl runtime list -j` lists that can be removed: every one but the newest version of
    /// each platform, which is the one Xcode builds for.
    static func runtimes(from json: Data) -> [OwnFind] {
        guard let list = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return [] }
        struct Runtime {
            var id, platform, version, build, path: String
            var bytes: Int64
            var lastUsed: Date?
            var deletable: Bool
        }
        let runtimes: [Runtime] = list.values.compactMap { value in
            guard let entry = value as? [String: Any], let id = entry["identifier"] as? String,
                  UUID(uuidString: id) != nil, let platform = entry["platformIdentifier"] as? String,
                  let version = entry["version"] as? String, let path = entry["path"] as? String else { return nil }
            return Runtime(id: id, platform: platform, version: version, build: entry["build"] as? String ?? "",
                           path: path, bytes: (entry["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                           lastUsed: date(entry["lastUsedAt"]), deletable: entry["deletable"] as? Bool ?? false)
        }
        var newest: [String: String] = [:]
        for runtime in runtimes where newest[runtime.platform].map({ runtime.version.compare($0, options: .numeric)
            == .orderedDescending }) ?? true {
            newest[runtime.platform] = runtime.version
        }
        return runtimes
            .filter { $0.deletable && $0.bytes > 0 && $0.version.compare(newest[$0.platform] ?? "", options: .numeric) == .orderedAscending }
            .map { runtime in
                let build = runtime.build.isEmpty ? "" : " (\(runtime.build))"
                return OwnFind(key: runtime.id, path: runtime.path,
                               name: "\(platformName(runtime.platform)) \(runtime.version)\(build)", bytes: runtime.bytes,
                               files: 1, lastUsed: runtime.lastUsed)
            }
            .sorted { $0.bytes > $1.bytes }
    }

    /// The simulators `simctl list devices -j` says can't start, because their system is gone.
    static func unavailableDevices(from json: Data) -> [OwnFind] {
        guard let list = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let devices = list["devices"] as? [String: Any] else { return [] }
        var found: [OwnFind] = []
        for (runtime, value) in devices {
            for case let device as [String: Any] in value as? [Any] ?? [] {
                guard device["isAvailable"] as? Bool == false, let udid = device["udid"] as? String,
                      UUID(uuidString: udid) != nil, let data = device["dataPath"] as? String else { continue }
                // The simulator's own folder, named after it.
                let folder = (data as NSString).deletingLastPathComponent
                guard (folder as NSString).lastPathComponent == udid else { continue }
                let name = device["name"] as? String ?? udid
                found.append(OwnFind(key: udid, path: folder, name: "\(name) · \(runtimeName(runtime))", bytes: 0,
                                     files: 0, lastUsed: date(device["lastBootedAt"])))
            }
        }
        return found.sorted { $0.name < $1.name }
    }

    // MARK: Homebrew

    /// Homebrew's leftovers, as one thing, since `brew cleanup` takes them all at once: each formula's old versions
    /// (not the one in use, and none of a pinned formula's), the Ruby versions it ran on before, and its downloads.
    /// Nothing when Homebrew isn't this person's, as when another account installed it: brew cleanup couldn't
    /// remove what that account's folders hold.
    func homebrewLeftovers(measuresClones: Bool) -> [OwnFind] {
        guard let prefix = homebrew, Self.isOwn(prefix), Self.isOwn(prefix + "/Cellar"),
              access(prefix + "/Cellar", W_OK) == 0 else { return [] }
        var places: [String] = []
        for name in Self.names(in: prefix + "/Cellar") {
            guard let inUse = try? FileManager.default.destinationOfSymbolicLink(atPath: "\(prefix)/opt/\(name)"),
                  Walker.Item.at("\(prefix)/var/homebrew/pinned/\(name)") == nil else { continue }
            let kept = (inUse as NSString).lastPathComponent
            places += Self.names(in: "\(prefix)/Cellar/\(name)").filter { $0 != kept }.map { "\(prefix)/Cellar/\(name)/\($0)" }
        }
        let rubies = prefix + "/Library/Homebrew/vendor/portable-ruby"
        if let inUse = try? FileManager.default.destinationOfSymbolicLink(atPath: rubies + "/current") {
            let kept = (inUse as NSString).lastPathComponent
            places += Self.names(in: rubies).filter { $0 != kept && $0 != "current" }.map { "\(rubies)/\($0)" }
        }
        if let cache = homebrewCache { places += Self.names(in: cache + "/downloads").map { "\(cache)/downloads/\($0)" } }
        let tally = Self.measure(places, measuresClones: measuresClones)
        guard tally.files > 0, tally.bytes > 0 else { return [] }
        return [OwnFind(key: "", path: prefix, name: "Homebrew", bytes: tally.bytes, files: tally.files)]
    }

    /// Whether this person owns what's at `path`.
    static func isOwn(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_uid == getuid()
    }

    /// What's in a folder, but for hidden items.
    static func names(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// What removing everything at these paths would free. Links are measured as links, never followed.
    static func measure(_ paths: [String], measuresClones: Bool) -> SpaceTally {
        var tally = SpaceTally()
        for path in paths where Walker.Item.at(path) != nil {
            Walker().walk(path) { item in
                if item.kind != .folder { measuresClones ? tally.addMeasuring(item) : tally.add(item) }
                return .goOn
            }
        }
        return tally
    }
}
