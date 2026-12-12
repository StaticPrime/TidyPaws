import Foundation

/// The stores that Go, pnpm, Ollama and Docker keep in ways only they understand: read-only files, files linked or
/// shared between projects and models, and caches inside a disk image. TidyPaws measures what each would remove, and
/// leaves removing it to the tool.
extension DeveloperTools {
    /// Go with no other version of itself fetched to answer, and no modules fetched either.
    static let goSettings = ["GOTOOLCHAIN": "local", "GOPROXY": "off"]
    /// pnpm without its check for a newer version, and without Corepack fetching pnpm itself.
    static let pnpmSettings = ["npm_config_update_notifier": "false", "COREPACK_ENABLE_NETWORK": "0",
                               "COREPACK_ENABLE_DOWNLOAD_PROMPT": "0", "NO_COLOR": "1"]
    static let ollamaClosedReason = "Ollama removes its models only while it’s running. Open Ollama, then clean again."

    // MARK: Go

    /// Go's module cache, as one thing: `go clean -modcache` takes all of it. Where it is comes from Go itself, so
    /// what's measured is what Go would remove; it has to be this person's.
    func goModules(measuresClones: Bool) -> [OwnFind] {
        guard let output = ask(go, ["env", "GOMODCACHE"], environment: Self.goSettings),
              let folder = Self.lastLine(output), folder.hasPrefix("/"), folder != "/", Self.isOwn(folder) else { return [] }
        let tally = Self.measure([folder], measuresClones: measuresClones)
        guard tally.files > 0, tally.bytes > 0 else { return [] }
        return [OwnFind(key: "", path: folder, name: "Go modules", bytes: tally.bytes, files: tally.files)]
    }

    // MARK: pnpm

    /// What `pnpm store prune` would remove from pnpm's store: the files no project links to, which are those with
    /// only one name. A file a project copied as an APFS clone shares its space, which removing the store's copy
    /// doesn't free, so with `measuresClones` only what isn't shared is counted.
    func pnpmOrphans(measuresClones: Bool) -> [OwnFind] {
        guard let output = ask(pnpm, ["store", "path"], environment: Self.pnpmSettings),
              let store = Self.lastLine(output), store.hasPrefix("/"), store != "/", Self.isOwn(store) else { return [] }
        var tally = SpaceTally()
        Walker().walk(store + "/files") { item in
            if item.kind == .file, item.links == 1, !item.path.hasSuffix("-index.json") {
                measuresClones ? tally.addMeasuring(item) : tally.add(item)
            }
            return .goOn
        }
        guard tally.files > 0, tally.bytes > 0 else { return [] }
        return [OwnFind(key: "", path: store, name: "pnpm store", bytes: tally.bytes, files: tally.files)]
    }

    // MARK: Ollama

    /// One of Ollama's models, as its manifest describes it.
    struct OllamaModel: Equatable {
        /// What `ollama rm` is given, and people call it: "llama3.2:3b", or "hf.co/user/model:tag".
        var name: String
        var manifest: String
        /// The files it's made of, by their digests.
        var digests: Set<String>
    }

    /// Ollama's models, each with what removing it alone would free: its manifest, and the files no other model
    /// shares. Nothing is offered when any manifest can't be read, since what it shares wouldn't be known.
    func ollamaModels(measuresClones: Bool) -> [OwnFind] {
        guard ollama != nil, let folder = ollamaFolder, let models = Self.ollamaModels(in: folder) else { return [] }
        var uses: [String: Int] = [:]
        for model in models { for digest in model.digests { uses[digest, default: 0] += 1 } }
        return models.compactMap { model in
            guard Self.isOllamaName(model.name) else { return nil }
            let own = model.digests.filter { uses[$0] == 1 }.sorted().map { Self.blob(folder, $0) }
            let tally = Self.measure([model.manifest] + own, measuresClones: measuresClones)
            guard tally.files > 0 else { return nil }
            return OwnFind(key: model.name, path: model.manifest, name: model.name, bytes: tally.bytes,
                           files: tally.files)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// The models in Ollama's `models` folder, from `manifests/<host>/<namespace>/<model>/<tag>`; nil when one of
    /// them can't be read.
    static func ollamaModels(in folder: String) -> [OllamaModel]? {
        let manifests = folder + "/manifests"
        var models: [OllamaModel] = []
        var unreadable = false
        Walker().walk(manifests) { item in
            let name = (item.path as NSString).lastPathComponent
            if item.depth > 0, name.hasPrefix(".") { return item.kind == .folder ? .skipInside : .goOn }
            guard item.kind == .file else { return item.depth < 4 ? .goOn : .skipInside }
            guard item.depth == 4 else {
                unreadable = true
                return .stop
            }
            guard let data = FileManager.default.contents(atPath: item.path),
                  let digests = Self.ollamaDigests(data) else {
                unreadable = true
                return .stop
            }
            let parts = item.path.dropFirst(manifests.count + 1).split(separator: "/").map(String.init)
            models.append(OllamaModel(name: Self.ollamaName(parts), manifest: item.path, digests: digests))
            return .goOn
        }
        return unreadable ? nil : models
    }

    /// The digests of the files a manifest names, its config included; nil if it isn't a manifest, or names a file
    /// in a way TidyPaws doesn't know.
    static func ollamaDigests(_ manifest: Data) -> Set<String>? {
        guard let object = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any],
              let layers = object["layers"] as? [[String: Any]] else { return nil }
        var digests: Set<String> = []
        for entry in layers + [object["config"] as? [String: Any] ?? [:]] {
            guard let digest = entry["digest"] as? String, isDigest(digest) else { return nil }
            digests.insert(digest)
        }
        return digests
    }

    static func isDigest(_ digest: String) -> Bool {
        let hex = digest.dropFirst("sha256:".count)
        return digest.hasPrefix("sha256:") && hex.count == 64 && hex.allSatisfy(\.isHexDigit)
    }

    /// Where Ollama keeps the file with this digest.
    static func blob(_ folder: String, _ digest: String) -> String {
        folder + "/blobs/" + digest.replacingOccurrences(of: ":", with: "-")
    }

    /// What people call a model, from its manifest's place: Ollama's own library needs no host or namespace.
    static func ollamaName(_ parts: [String]) -> String {
        guard parts.count == 4 else { return parts.joined(separator: "/") }
        let (host, namespace, model, tag) = (parts[0], parts[1], parts[2], parts[3])
        if host == "registry.ollama.ai" {
            return namespace == "library" ? "\(model):\(tag)" : "\(namespace)/\(model):\(tag)"
        }
        return "\(host)/\(namespace)/\(model):\(tag)"
    }

    /// Whether `name` is something `ollama rm` can only take as a model's name.
    static func isOllamaName(_ name: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/:")
        return !name.isEmpty && name.unicodeScalars.allSatisfy(allowed.contains) && !name.hasPrefix("-")
            && !name.contains("..") && name.split(separator: ":").count == 2
    }

    // MARK: Docker

    /// The socket of a Docker that runs on this Mac: Docker Desktop's, OrbStack's, Colima's or Rancher Desktop's.
    static func localDockerSocket(home: String) -> String? {
        let sockets = [home + "/.docker/run/docker.sock", home + "/.orbstack/run/docker.sock",
                       home + "/.colima/default/docker.sock", home + "/.rd/docker.sock", "/var/run/docker.sock"]
        return sockets.first { path in
            var info = stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
        }
    }

    /// Docker told to use the socket on this Mac, whatever context is chosen, so it never asks a Docker elsewhere.
    var dockerSettings: [String: String]? {
        dockerSocket.map { ["DOCKER_HOST": "unix://" + $0, "DOCKER_CLI_HINTS": "false"] }
    }

    /// Docker's build cache, as Docker counts it: what `docker builder prune --all` removes is what no build is using.
    /// It's inside Docker's own disk, so it's shown at Docker. Nothing when Docker isn't running.
    func dockerBuildCache() -> [OwnFind] {
        guard let docker, let settings = dockerSettings,
              let output = ask(docker, ["system", "df", "--format", "{{json .}}"], environment: settings),
              let bytes = Self.dockerBuildCache(from: output), bytes > 0 else { return [] }
        let real = (docker as NSString).resolvingSymlinksInPath
        let app = real.range(of: ".app/").map { String(real[..<$0.lowerBound]) + ".app" } ?? real
        return [OwnFind(key: "", path: app, name: "Docker build cache", bytes: bytes, files: 1)]
    }

    /// What `docker system df --format '{{json .}}'` says the build cache could free.
    static func dockerBuildCache(from output: Data) -> Int64? {
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  row["Type"] as? String == "Build Cache", let text = row["Reclaimable"] as? String else { continue }
            return dockerSize(text)
        }
        return nil
    }

    /// Bytes from the sizes Docker prints, which count in thousands: "1.234GB", "512.5kB", or "2.1GB (40%)".
    static func dockerSize(_ text: String) -> Int64? {
        let size = text.prefix { $0 != " " && $0 != "(" }
        let number = size.prefix { $0.isNumber || $0 == "." }
        let units: [String: Double] = ["B": 1, "kB": 1e3, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15]
        guard let value = Double(number), let scale = units[String(size.dropFirst(number.count))] else { return nil }
        return Int64((value * scale).rounded())
    }

    // MARK: Helpers

    static func lastLine(_ output: Data) -> String? {
        String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).last
            .map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}
