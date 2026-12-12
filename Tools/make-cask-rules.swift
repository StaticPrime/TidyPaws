// Makes the list of where apps keep their files that TidyPaws' uninstaller uses alongside its own search, from
// Homebrew's cask catalog (BSD-2-Clause, see LICENSES/Homebrew.txt). Each cask's `zap` and `uninstall` stanzas name the
// files its app leaves around the Mac. Only the paths those name to trash, delete or rmdir, and the launch jobs they
// name, are kept, never anything run as a script. Run it before a release, and commit what it writes:
//
//   curl -sSfL --compressed -o /tmp/cask.json https://formulae.brew.sh/api/cask.json
//   swift Tools/make-cask-rules.swift /tmp/cask.json
//
// TidyPaws itself never downloads the catalog to uninstall: it uses the copy it ships with.
import Foundation

let output = "Packages/TidyPawsKit/Sources/TidyPawsKit/Resources/Casks/casks.json"

guard CommandLine.arguments.count == 2, let data = FileManager.default.contents(atPath: CommandLine.arguments[1]),
      let casks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
    FileHandle.standardError.write(Data("usage: swift Tools/make-cask-rules.swift cask.json (from formulae.brew.sh/api/cask.json)\n".utf8))
    exit(64)
}

/// A value that's one string or a list of them.
func strings(_ value: Any?) -> [String] {
    if let one = value as? String { return [one] }
    return (value as? [Any])?.compactMap { $0 as? String } ?? []
}

/// `{a,b}` written out, as Ruby's glob reads it: "Foo{,.bar}" is Foo and Foo.bar.
func expandBraces(_ pattern: String) -> [String] {
    guard let open = pattern.firstIndex(of: "{"),
          let close = pattern[open...].firstIndex(of: "}") else { return [pattern] }
    let before = String(pattern[..<open]), after = String(pattern[pattern.index(after: close)...])
    let choices = pattern[pattern.index(after: open) ..< close].split(separator: ",", omittingEmptySubsequences: false)
    return choices.flatMap { (choice: Substring) -> [String] in expandBraces(before + String(choice) + after) }
}

/// Only full paths, never the apps themselves, macOS's own folders, or anything with a variable or `**` in it.
func keeps(_ path: String) -> Bool {
    guard path.hasPrefix("~/") || path.hasPrefix("/"), !path.contains("$"), !path.contains("**"),
          !path.contains("/../"), !path.hasSuffix("/..") else { return false }
    return !["/Applications/", "/System/", "/usr/bin/", "/usr/sbin/", "/bin/", "/sbin/"].contains { path.hasPrefix($0) }
}

var lines: [String] = []
for cask in casks.sorted(by: { ($0["token"] as? String ?? "") < ($1["token"] as? String ?? "") }) {
    guard let token = cask["token"] as? String, let artifacts = cask["artifacts"] as? [[String: Any]] else { continue }
    var apps: [String] = [], paths: [String] = [], jobs: [String] = []
    for artifact in artifacts {
        if let app = artifact["app"] as? [Any], let source = app.first as? String {
            let target = (artifact["target"] as? String) ?? ((app.dropFirst().first as? [String: Any])?["target"] as? String)
            apps.append(((target ?? source) as NSString).lastPathComponent)
        }
        for (key, keys) in [("zap", ["trash", "delete", "rmdir"]), ("uninstall", ["trash", "delete"])] {
            for stanza in artifact[key] as? [[String: Any]] ?? [] {
                for name in keys { paths += strings(stanza[name]).flatMap(expandBraces).filter(keeps) }
                jobs += strings(stanza["launchctl"])
            }
        }
    }
    let shown = apps.filter { $0.hasSuffix(".app") }
    guard !shown.isEmpty, !paths.isEmpty || !jobs.isEmpty else { continue }
    func unique(_ list: [String]) -> [String] {
        var seen: Set<String> = []
        return list.filter { seen.insert($0).inserted }
    }
    let entry: [String: Any] = ["token": token, "apps": unique(shown), "paths": unique(paths), "jobs": unique(jobs)]
    let json = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])
    lines.append(String(decoding: json, as: UTF8.self))
}

// One cask a line, so a new catalog shows as a readable difference.
let text = "{\"source\":\"https://formulae.brew.sh/api/cask.json\",\"licence\":\"BSD-2-Clause, Homebrew contributors\",\"casks\":[\n"
    + lines.joined(separator: ",\n") + "\n]}\n"
try FileManager.default.createDirectory(atPath: (output as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
try text.write(toFile: output, atomically: true, encoding: .utf8)
print("\(lines.count) casks written to \(output)")
