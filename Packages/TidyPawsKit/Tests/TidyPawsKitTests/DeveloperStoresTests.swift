import Foundation
import Testing
@testable import TidyPawsKit

/// A stand-in for go, pnpm, ollama and docker: answers from what it's given, and does what it's told to its folders.
final class PretendStores: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var ran: [ToolCommand] = []
    var answers: [[String]: String] = [:]
    /// What each command removes when it's run.
    var removes: [[String]: () -> Void] = [:]

    var runner: CommandRunner { CommandRunner { [self] in run($0) } }

    private func run(_ command: ToolCommand) -> CommandOutcome {
        lock.withLock {
            ran.append(command)
            if let answer = answers[command.arguments] { return CommandOutcome(status: 0, output: answer) }
            if let remove = removes[command.arguments] {
                remove()
                return CommandOutcome(status: 0)
            }
            return CommandOutcome(status: 1, output: "Error: unknown command")
        }
    }

    var arguments: [[String]] { lock.withLock { ran.map(\.arguments) } }
}

@Suite("Go, pnpm, Ollama and Docker clean up after themselves")
struct DeveloperStoresTests {
    @Test("Go's module cache is where Go says, measured whole, never ticked, and removed by Go")
    func goModules() throws {
        let fixture = try Fixture()
        let cache = fixture.path("go/pkg/mod")
        try fixture.file(cache + "/github.com/pug/paws@v1.0.0/paws.go", bytes: 8192)
        try fixture.file(cache + "/cache/download/github.com/pug/paws/@v/v1.0.0.zip", bytes: 4096)
        let tool = PretendStores()
        tool.answers[["env", "GOMODCACHE"]] = cache + "\n"
        tool.removes[["clean", "-modcache"]] = { try? FileManager.default.removeItem(atPath: cache) }
        let tools = DeveloperTools(runner: tool.runner, go: "/pretend/go")
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false, tools: tools)
        let results = scanner.scan(.developerJunk)
        let group = try #require(results.groups.first { $0.id == "go-module-cache" })
        #expect(group.command == "go clean -modcache")
        let item = try #require(group.items.first)
        #expect(item.name == "Go modules")
        #expect(item.path == cache)
        #expect(item.files == 2)
        #expect(!item.selected)

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == item.bytes)
        let clean = try #require(tool.ran.first { $0.arguments == ["clean", "-modcache"] })
        #expect(clean.program == "/pretend/go")
        #expect(clean.environment["GOTOOLCHAIN"] == "local")
        #expect(clean.environment["GOPROXY"] == "off")
        #expect(tool.ran.first?.environment["GOTOOLCHAIN"] == "local")

        // An answer that isn't a full path to something there is no answer.
        tool.answers[["env", "GOMODCACHE"]] = "go/pkg/mod\n"
        #expect(tools.find(.goModules, measuresClones: false).isEmpty)
        #expect(DeveloperTools(runner: tool.runner).find(.goModules).isEmpty)
    }

    @Test("pnpm's store offers only the files no project links to, and pnpm prunes them")
    func pnpmStore() throws {
        let fixture = try Fixture()
        let store = fixture.path("Library/pnpm/store/v10")
        let unused = try fixture.file(store + "/files/ab/cdef0123", bytes: 16 * 1024)
        let used = try fixture.file(store + "/files/12/34567890", bytes: 32 * 1024)
        try fixture.folder("project/node_modules/.pnpm/paws/node_modules/paws")
        #expect(link(used, fixture.path("project/node_modules/.pnpm/paws/node_modules/paws/index.js")) == 0)
        try fixture.file(store + "/files/ab/cdef0123-index.json", bytes: 512)
        let tool = PretendStores()
        tool.answers[["store", "path"]] = "Progress: resolved 0\n\(store)\n"
        tool.removes[["store", "prune"]] = { unlink(unused) }
        let tools = DeveloperTools(runner: tool.runner, pnpm: "/pretend/pnpm")
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false, tools: tools)
        let results = scanner.scan(.developerJunk)
        let item = try #require(results.groups.first { $0.id == "pnpm-store-prune" }?.items.first)
        #expect(item.name == "pnpm store")
        #expect(item.files == 1)
        #expect(item.bytes >= 16 * 1024 && item.bytes < 32 * 1024)
        #expect(item.selected)

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == item.bytes)
        let prune = try #require(tool.ran.first { $0.arguments == ["store", "prune"] })
        #expect(prune.environment["npm_config_update_notifier"] == "false")
        #expect(prune.environment["COREPACK_ENABLE_NETWORK"] == "0")
        #expect(fixture.exists(used))
    }

    static let config = "sha256:" + String(repeating: "c", count: 64)
    static let shared = "sha256:" + String(repeating: "5", count: 64)
    static let big = "sha256:" + String(repeating: "b", count: 64)
    static let small = "sha256:" + String(repeating: "a", count: 64)
    static let other = "sha256:" + String(repeating: "d", count: 64)

    static func manifest(_ digests: [String]) -> String {
        let layers = digests.map { #"{"mediaType":"application/vnd.ollama.image.model","digest":"\#($0)","size":1}"# }
        return #"{"schemaVersion":2,"config":{"digest":"\#(config)","size":1},"layers":[\#(layers.joined(separator: ","))]}"#
    }

    /// Ollama's folder with three models: two from its own library sharing a file, and one from elsewhere.
    static func ollama(_ fixture: Fixture) throws -> String {
        let folder = fixture.path(".ollama/models")
        for (digest, bytes) in [(config, 512), (shared, 8192), (big, 64 * 1024), (small, 16 * 1024), (other, 24 * 1024)] {
            try fixture.file(DeveloperTools.blob(folder, digest), bytes: bytes)
        }
        let library = folder + "/manifests/registry.ollama.ai/library/llama3.2"
        try fixture.folder(library)
        try manifest([big, shared]).write(toFile: library + "/3b", atomically: true, encoding: .utf8)
        try manifest([small, shared]).write(toFile: library + "/1b", atomically: true, encoding: .utf8)
        try fixture.folder(folder + "/manifests/hf.co/pug/paws-gguf")
        try manifest([other]).write(toFile: folder + "/manifests/hf.co/pug/paws-gguf/Q4_K_M", atomically: true,
                                    encoding: .utf8)
        try fixture.file(library + "/.DS_Store", bytes: 10)
        try fixture.file(fixture.path(".ollama/id_ed25519"), bytes: 400)
        return folder
    }

    @Test("Each Ollama model counts only the files it has to itself, and none is offered if one can't be read")
    func ollamaModels() throws {
        let fixture = try Fixture()
        let folder = try Self.ollama(fixture)
        let tools = DeveloperTools(runner: .none, ollama: "/pretend/ollama", ollamaFolder: folder)
        let found = tools.find(.ollamaModels, measuresClones: false)
        #expect(found.map(\.name) == ["llama3.2:3b", "hf.co/pug/paws-gguf:Q4_K_M", "llama3.2:1b"])
        #expect(found.map(\.key) == found.map(\.name))
        // Its manifest and its own big file; the shared file and the config every model names stay.
        #expect(found[0].files == 2)
        #expect(found[0].bytes >= 64 * 1024 && found[0].bytes < 72 * 1024)
        #expect(found[2].files == 2)
        #expect(DeveloperTools.ollamaName(["registry.ollama.ai", "pug", "paws", "latest"]) == "pug/paws:latest")
        #expect(!DeveloperTools.isOllamaName("--force:x"))
        #expect(!DeveloperTools.isOllamaName("llama3.2"))
        #expect(!DeveloperTools.isOllamaName("../x:y"))

        // Without Ollama itself, nothing can remove them, so nothing is offered.
        #expect(DeveloperTools(runner: .none, ollamaFolder: folder).find(.ollamaModels).isEmpty)
        // A manifest that isn't one hides what it shares, so no model is offered.
        try "not json".write(toFile: folder + "/manifests/hf.co/pug/paws-gguf/broken", atomically: true, encoding: .utf8)
        #expect(tools.find(.ollamaModels, measuresClones: false).isEmpty)
    }

    @Test("Ollama models are removed with ollama rm by name, only while Ollama is running, and are never ticked")
    func ollamaRemoval() throws {
        let fixture = try Fixture()
        let folder = try Self.ollama(fixture)
        let library = folder + "/manifests/registry.ollama.ai/library/llama3.2"
        let tool = PretendStores()
        tool.removes[["rm", "llama3.2:3b"]] = {
            unlink(library + "/3b")
            unlink(DeveloperTools.blob(folder, Self.big))
        }
        let closed = DeveloperTools(runner: tool.runner, ollama: "/pretend/ollama", ollamaFolder: folder)
        let book = try fixture.bundledRules()
        let scanner = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  measuresClones: false, tools: closed)
        let results = scanner.scan(.aiClutter)
        let group = try #require(results.groups.first { $0.id == "ollama-models" })
        #expect(group.command == "ollama rm")
        #expect(!group.items.contains { $0.selected })
        let item = try #require(group.items.first { $0.name == "llama3.2:3b" })

        let refused = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                         ledger: nil)
        #expect(refused.skipped.map(\.reason) == [DeveloperTools.ollamaClosedReason])
        #expect(tool.ran.isEmpty)

        var open = closed
        open.isRunning = { $0 == "ollama" }
        let running = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  measuresClones: false, tools: open)
        let report = try RuleCleaner(scanner: running, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == item.bytes)
        #expect(tool.arguments == [["rm", "llama3.2:3b"]])
        #expect(fixture.exists(DeveloperTools.blob(folder, Self.shared)))
        #expect(fixture.exists(".ollama/id_ed25519"))
        #expect(fixture.neverTouch.reason(for: fixture.path(".ollama/id_ed25519")) != nil)
    }

    @Test("Docker's build cache is asked of the Docker on this Mac only, and pruned by Docker")
    func dockerBuildCache() throws {
        #expect(DeveloperTools.dockerSize("1.234GB") == 1_234_000_000)
        #expect(DeveloperTools.dockerSize("512.5kB") == 512_500)
        #expect(DeveloperTools.dockerSize("2.1GB (40%)") == 2_100_000_000)
        #expect(DeveloperTools.dockerSize("0B") == 0)
        #expect(DeveloperTools.dockerSize("lots") == nil)
        let df = """
        {"Active":"2","Reclaimable":"1.2GB (40%)","Size":"3GB","TotalCount":"5","Type":"Images"}
        {"Active":"0","Reclaimable":"4.5GB","Size":"4.5GB","TotalCount":"120","Type":"Build Cache"}
        """
        #expect(DeveloperTools.dockerBuildCache(from: Data(df.utf8)) == 4_500_000_000)

        let fixture = try Fixture()
        let tool = PretendStores()
        tool.answers[["system", "df", "--format", "{{json .}}"]] = df
        tool.removes[["builder", "prune", "--all", "--force"]] = {
            tool.answers[["system", "df", "--format", "{{json .}}"]] =
                #"{"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Build Cache"}"#
        }
        let socket = fixture.root + "/docker.sock"
        let tools = DeveloperTools(runner: tool.runner, docker: "/pretend/docker", dockerSocket: socket)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false, tools: tools)
        let results = scanner.scan(.developerJunk)
        let item = try #require(results.groups.first { $0.id == "docker-build-cache" }?.items.first)
        #expect(item.name == "Docker build cache")
        #expect(item.bytes == 4_500_000_000)
        #expect(!item.selected)

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == 4_500_000_000)
        #expect(tool.ran.allSatisfy { $0.environment["DOCKER_HOST"] == "unix://" + socket })
        #expect(tool.arguments.contains(["builder", "prune", "--all", "--force"]))

        // With no Docker running here, Docker isn't asked at all.
        let before = tool.ran.count
        #expect(DeveloperTools(runner: tool.runner, docker: "/pretend/docker").find(.dockerBuildCache).isEmpty)
        #expect(tool.ran.count == before)
        #expect(DeveloperTools.localDockerSocket(home: fixture.home) == nil
            || DeveloperTools.localDockerSocket(home: fixture.home) == "/var/run/docker.sock")
    }

    @Test("Hugging Face models are offered whole, by their names, and its token never is")
    func huggingFace() throws {
        let fixture = try Fixture()
        let hub = fixture.path(".cache/huggingface/hub")
        try fixture.file(hub + "/models--mlx-community--Llama-3.2-3B-Instruct-4bit/blobs/0123abcd", bytes: 32 * 1024)
        try fixture.file(hub + "/datasets--pug--barks/blobs/4567", bytes: 8192)
        try fixture.file(fixture.path(".cache/huggingface/token"), bytes: 40)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false)
        let group = try #require(scanner.scan(.aiClutter).groups.first { $0.id == "local-models" })
        #expect(group.items.map(\.name) == ["mlx-community/Llama-3.2-3B-Instruct-4bit"])
        #expect(group.removal == .trash)
        #expect(!group.items[0].selected)
        #expect(RuleScanner.hubName("models--a--b--c") == "a/b/c")
        #expect(RuleScanner.hubName("models----b") == nil)
        #expect(fixture.neverTouch.reason(for: fixture.path(".cache/huggingface/token")) != nil)
    }
}
