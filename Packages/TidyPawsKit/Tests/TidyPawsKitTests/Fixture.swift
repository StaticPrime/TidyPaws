import Foundation
@testable import TidyPawsKit

/// A pretend Mac in a temporary folder: a home folder with its Library, the temporary and cache folders macOS keeps for
/// its person, and a Trash.
final class Fixture {
    static let day: TimeInterval = 24 * 60 * 60

    let root: String
    let home: String
    let trash: String
    let environment: PathEnvironment
    let neverTouch: NeverTouch

    init() throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        root = NeverTouch.canonical(base + "/TidyPawsTests-\(UUID().uuidString)")
        home = root + "/home"
        trash = root + "/Trash"
        for folder in ["home/Library/Caches", "home/Library/Logs/DiagnosticReports", "tmp", "cache", "Trash"] {
            try FileManager.default.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
        }
        environment = PathEnvironment(home: home, temporary: root + "/tmp", cache: root + "/cache")
        neverTouch = NeverTouch(home: home, extraFolders: environment.folders)
    }

    deinit {
        // Unlocks and opens up whatever a test locked, so all of it can go.
        Walker().walk(root) { item in
            if item.flags != 0 { chflags(item.path, 0) }
            if item.kind == .folder { chmod(item.path, 0o755) }
            return .goOn
        }
        try? FileManager.default.removeItem(atPath: root)
    }

    /// A path in the home folder, unless it's already a full one.
    func path(_ relative: String) -> String { relative.hasPrefix("/") ? relative : home + "/" + relative }

    /// A file of `bytes` random bytes, last changed `age` seconds ago.
    @discardableResult
    func file(_ relative: String, bytes: Int = 4096, age: TimeInterval = 0) throws -> String {
        let path = path(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        var data = Data(count: bytes)
        if bytes > 0 { data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) } }
        try data.write(to: URL(fileURLWithPath: path))
        if age > 0 { try self.age(path, age) }
        return path
    }

    @discardableResult
    func folder(_ relative: String) throws -> String {
        let path = path(relative)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    func age(_ path: String, _ age: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: path)
    }

    func exists(_ relative: String) -> Bool { Walker.Item.at(path(relative)) != nil }

    /// The rules TidyPaws ships with, against this pretend Mac.
    func bundledRules() throws -> RuleBook {
        try RuleBook.bundled(environment: environment, neverTouch: neverTouch)
    }

    /// A Remover whose Trash is this pretend Mac's.
    func remover() -> Remover {
        let trash = trash
        return Remover(neverTouch: neverTouch) { url in
            let target = URL(fileURLWithPath: trash).appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }
}
