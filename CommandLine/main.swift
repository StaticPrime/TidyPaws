import Foundation
import TidyPawsKit

// The `tidypaws` command: it asks TidyPaws Helper what a tool would clean, as a dry run, and what TidyPaws has cleaned.
// It only ever looks: cleaning is the window's. The Helper knows it by its code signature, and answers no unsigned copy.

extension Tool {
    /// The tools `scan` takes: Tidy Up's, Clutter's and Privacy.
    static let scannable = Tool.tidyUp + Tool.clutter + [.privacy]

    /// How the command names it: "system-junk".
    var argument: String {
        rawValue.reduce(into: "") { name, letter in
            if letter.isUppercase { name += "-" + letter.lowercased() } else { name.append(letter) }
        }
    }
}

let usage = """
    usage: tidypaws scan [--json] TOOL… | all
           tidypaws apps [--json]
           tidypaws app [--json] NAME
           tidypaws leftovers [--json]
           tidypaws updates [--json]
           tidypaws space [--json] PATH
           tidypaws cloud [--json]
           tidypaws speed [--json]
           tidypaws activity [--json]
           tidypaws tools

    scan       has TidyPaws Helper look for what each TOOL (or every Tidy Up tool) would clean, and lists it.
               Clutter's tools look in the folder last chosen in the window, or the home folder. Privacy lists
               what each browser profile and macOS keep, reading their databases without changing them. Nothing
               is removed.
    apps       has TidyPaws Helper look at every app, and lists each with what it keeps around the Mac
    app        lists what uninstalling the app called NAME (or at the path NAME) would remove, from the last look
               at the apps. Nothing is removed.
    leftovers  has TidyPaws Helper look at every app, and lists what apps no longer on the Mac left behind and
               installers for apps that are. Nothing is removed.
    updates    has TidyPaws Helper check every app for a newer version, from its developer's feed or Homebrew's
               list of apps, and lists what it found. Nothing is installed.
    space      has TidyPaws Helper walk the volume or folder at PATH, as Space Map does, and lists what takes the
               most space at its top level
    cloud      has TidyPaws Helper measure each cloud folder, and lists how much of it is on this Mac and its
               largest downloaded files
    speed      has TidyPaws Helper look at what Speed offers, and lists which maintenance tasks a check suggests,
               what starts by itself, and Time Machine's snapshots on this Mac. Nothing is run or changed.
    activity   lists what TidyPaws has cleaned
    tools      lists the tools: \(Tool.scannable.map(\.argument).joined(separator: ", "))

    It exits with 0 when it could ask, and 2 when it couldn't.
    """

func complain(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

struct Unreachable: Error, LocalizedError {
    var errorDescription: String? {
        "TidyPaws Helper didn’t answer. Open TidyPaws once, so macOS knows its Helper, and check this copy of the command is the one inside TidyPaws."
    }
}

/// Sends one command to the Helper, through the command's own door, and waits for the answer.
func ask(_ command: HelperCommand) async throws -> HelperReply {
    let connection = NSXPCConnection(machServiceName: HelperNames.toolService)
    connection.setCodeSigningRequirement(HelperNames.requirement(identifier: TidyIdentifiers.helper))
    connection.remoteObjectInterface = NSXPCInterface(with: HelperService.self)
    connection.resume()
    defer { connection.invalidate() }
    let data = Wire.encode(command)
    let answer: Data? = await withCheckedContinuation { continuation in
        // XPC calls one of the two, once.
        let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable _ in continuation.resume(returning: nil) }
        guard let helper = proxy as? HelperService else { return continuation.resume(returning: nil) }
        helper.perform(data) { continuation.resume(returning: $0) }
    }
    guard let reply = answer.flatMap({ Wire.decode(HelperReply.self, from: $0) }) else { throw Unreachable() }
    if let error = reply.error { throw ReplyError(message: error) }
    return reply
}

struct ReplyError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func printJSON(_ value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

extension Rule.Removal {
    var said: String {
        switch self {
        case .delete: "deleted"
        case .trash: "moved to the Trash"
        case .erase: "erased for good"
        case .command: "removed by its own tool"
        }
    }
}

func show(_ results: ToolResults) {
    print("\(results.tool.title): \(Sizes.text(results.bytes)) in \(results.itemCount) items, "
        + "\(Sizes.text(results.selectedBytes)) ticked to begin with\(results.isPartial ? " (stopped part way)" : "")")
    for group in results.groups {
        let said = group.command.map { "removed with “\($0)”" } ?? group.removal.said
        print("\n  \(group.title): \(Sizes.text(group.bytes)), \(said)\(group.needsAdmin ? ", with an administrator’s password" : "")")
        for item in group.items {
            let note = item.blockedBy.map { "  [quit \($0) first]" } ?? (item.selected ? "" : "  [not ticked]")
            // Privacy's items say what they counted, such as visits, which files don't.
            let counted = results.tool == .privacy ? item.note : nil
            print("    \(Sizes.text(item.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.name)  "
                + "(\((item.path as NSString).abbreviatingWithTildeInPath), \(counted ?? (item.files == 1 ? "1 file" : "\(item.files) files")))\(note)")
        }
    }
    if !results.unreadable.isEmpty {
        print("\n  Couldn’t look in \(results.unreadable.count) folders (Full Disk Access is needed):")
        for folder in results.unreadable { print("    \(folder)") }
    }
}

func run(_ arguments: [String]) async throws -> Int32 {
    var rest = Array(arguments.dropFirst())
    let json = rest.contains("--json")
    rest.removeAll { $0 == "--json" }
    switch arguments.first {
    case "scan" where !rest.isEmpty:
        var tools: [Tool] = []
        for name in rest {
            if name == "all" {
                tools += Tool.tidyUp
            } else if let tool = Tool.scannable.first(where: { $0.argument == name || $0.rawValue == name }) {
                tools.append(tool)
            } else {
                complain("There’s no tool called “\(name)”. The tools: \(Tool.scannable.map(\.argument).joined(separator: ", ")).")
                return 2
            }
        }
        guard let found = try await ask(.scan(tools)).found else { throw Unreachable() }
        if json {
            try printJSON(found)
        } else {
            for (index, results) in found.enumerated() {
                if index > 0 { print("\n") }
                show(results)
            }
        }
        return 0

    case "apps" where rest.isEmpty:
        guard let inventory = try await ask(.scanApps).apps else { throw Unreachable() }
        if json { try printJSON(inventory); return 0 }
        print("\(inventory.apps.count) apps, \(Sizes.text(inventory.size)) with their files, removing them frees about "
            + "\(Sizes.text(inventory.bytes))\(inventory.isPartial ? " (stopped part way)" : "")")
        for app in inventory.apps.sorted(by: { $0.size > $1.size }) {
            var notes = [app.source.title]
            if let vendor = app.vendor { notes.append(vendor) }
            if app.isIntelOnly { notes.append("Intel only") }
            if app.isUnused() { notes.append("unused") }
            if app.isRunning { notes.append("open") }
            if app.refusal != nil { notes.append("not removed by TidyPaws") }
            if app.sharesSpace { notes.append("removing it frees about \(Sizes.text(app.bytes))") }
            print("  \(Sizes.text(app.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(app.name) "
                + "\(app.version ?? "")  (\(Sizes.text(app.appSize)) + \(Sizes.text(app.filesBytes)) of files; "
                + "\(notes.joined(separator: ", ")))")
        }
        return 0

    case "app" where rest.count == 1:
        var inventory = try await ask(.apps).apps
        if inventory == nil { inventory = try await ask(.scanApps).apps }
        let name = rest[0]
        guard let app = inventory?.apps.first(where: {
            $0.path == name || $0.name.caseInsensitiveCompare(name) == .orderedSame
                || ($0.path as NSString).lastPathComponent.caseInsensitiveCompare(name + ".app") == .orderedSame
        }) else {
            complain("There’s no app called “\(name)” in the last look at the apps.")
            return 2
        }
        guard let files = try await ask(.appFiles(app.path)).results else { throw Unreachable() }
        if json { try printJSON(files); return 0 }
        if let refusal = app.refusal { print(refusal) }
        var shown = files
        shown.groups = shown.groups.map { group in
            var group = group
            group.items = group.items.map { item in
                var item = item
                if let note = item.note { item.name += " — \(note)" }
                return item
            }
            return group
        }
        show(shown)
        return 0

    case "leftovers" where rest.isEmpty:
        _ = try await ask(.scanApps)
        let found = try await ask(.results(.leftovers)).results ?? ToolResults(tool: .leftovers)
        if json { try printJSON(found); return 0 }
        var shown = found
        shown.groups = shown.groups.map { group in
            var group = group
            group.items = group.items.map { item in
                var item = item
                if let note = item.note { item.name += " — \(note)" }
                return item
            }
            return group
        }
        show(shown)
        return 0

    case "updates" where rest.isEmpty:
        guard let updates = try await ask(.checkAppUpdates).appUpdates else { throw Unreachable() }
        if json { try printJSON(updates); return 0 }
        print("\(updates.candidates.count) updates for \(updates.looked) apps\(updates.isPartial ? " (stopped part way)" : "")")
        for candidate in updates.candidates {
            let how: String
            switch candidate.source {
            case .sparkle: how = "from its developer"
            case let .cask(token): how = candidate.isHomebrewInstalled ? "with Homebrew (\(token))" : "from Homebrew’s list (\(token))"
            case .updatesItself: how = "updates itself"
            case .appStore: how = "from the App Store"
            }
            let problem = InstallPlan.problem(for: candidate).map { " — \($0.description)" } ?? ""
            print("  \(candidate.appName) \(candidate.installedVersion) → \(candidate.availableVersion ?? "?"), \(how)\(problem)")
        }
        if !updates.appStoreApps.isEmpty {
            print("\n\(updates.appStoreApps.count) apps from the App Store, which updates them itself")
            if let answer = updates.appStore {
                if let problem = answer.problem {
                    print(problem)
                } else if !answer.unanswered.isEmpty {
                    let names = answer.unanswered.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                    print("Apple’s answer didn’t cover \(names.joined(separator: ", ")), which the App Store’s Updates page shows")
                }
            } else {
                print("Apple wasn’t asked about them: Settings ▸ General has it off")
            }
        }
        if let problem = updates.catalogProblem { print("\n\(problem)") }
        for problem in updates.problems { print("  Couldn’t check \(problem.appName): \(problem.reason)") }
        return 0

    case "space" where rest.count == 1:
        let path = (rest[0] as NSString).expandingTildeInPath
        let started = Date()
        guard let level = try await ask(.mapSpace(path)).spaceLevel else { throw Unreachable() }
        let summary = try await ask(.watch).snapshot?.spaceMap
        if json { try printJSON(level); return 0 }
        print("\(level.entry.name): \(Sizes.text(level.entry.bytes)) in \(level.entry.items) files"
            + (level.entry.cloudBytes > 0 ? ", and \(Sizes.text(level.entry.cloudBytes)) only in the cloud" : "")
            + String(format: ", walked in %.1f s", Date().timeIntervalSince(started))
            + (summary?.isPartial == true ? " (stopped part way)" : ""))
        if let volume = summary?.volume {
            print("  Volume: \(Sizes.text(volume.used)) used, about \(Sizes.text(volume.purgeable)) purgeable, "
                + "\(Sizes.text(volume.available)) free; \(Sizes.text(summary?.systemData ?? 0)) not found by the walk (System Data)")
        }
        for child in level.children.prefix(25) {
            let marks = [child.isProtected ? "protected" : nil, child.isUnreadable ? "couldn’t look inside" : nil,
                         child.isInCloud ? "in the cloud" : nil].compactMap(\.self)
            print("  \(Sizes.text(child.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(child.name)"
                + (marks.isEmpty ? "" : "  [\(marks.joined(separator: ", "))]"))
        }
        if let unreadable = summary?.unreadable, !unreadable.isEmpty {
            print("\n  Couldn’t look inside \(unreadable.count) folders, or not all the way:")
            for folder in unreadable.prefix(20) { print("    \(folder)") }
        }
        return 0

    case "cloud" where rest.isEmpty:
        guard let reports = try await ask(.measureCloud).cloud else { throw Unreachable() }
        if json { try printJSON(reports); return 0 }
        if reports.isEmpty { print("There are no cloud folders on this Mac.") }
        for report in reports {
            print("\(report.provider.name): \(Sizes.text(report.onThisMac)) on this Mac, \(Sizes.text(report.inCloud)) only in "
                + "the cloud, \(report.items) files\(report.provider.keptSince.map { " (no longer syncing: kept \($0))" } ?? (report.provider.removesDownloads ? "" : " (Remove Download in Finder)"))")
            for file in report.largeFiles.prefix(15) {
                print("    \(Sizes.text(file.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(file.name)"
                    + (file.isPinned ? "  [kept downloaded]" : ""))
            }
        }
        return 0

    case "speed" where rest.isEmpty:
        guard let report = try await ask(.lookAtSpeed).speed else { throw Unreachable() }
        if json { try printJSON(report); return 0 }
        print("Maintenance:")
        for status in report.tasks {
            print("  \(status.task.title)\(status.suggested ? " (suggested)" : "")\(status.task.needsAdmin ? " (asks for a password)" : "")")
            for note in status.notes { print("    \(note)") }
        }
        print("\nLogin & Background Items: \(report.items.count)")
        for scope in BackgroundItem.Scope.allCases {
            let items = report.items.filter { $0.scope == scope }
            guard !items.isEmpty else { continue }
            print("  \(scope.title):")
            for item in items {
                let marks = [item.isDisabled == true ? "off" : nil, item.programExists == false ? "its program is gone" : nil,
                             item.kind == .helperTool ? "nothing starts it" : nil].compactMap(\.self)
                print("    \(item.owner?.name ?? item.label)  [\(item.label)]" + (marks.isEmpty ? "" : "  (\(marks.joined(separator: ", ")))"))
            }
        }
        if let snapshots = report.snapshots {
            print("\nTime Machine Snapshots: \(snapshots.isEmpty ? "none on this Mac" : "\(snapshots.count)")")
            for snapshot in snapshots.reversed() { print("  \(snapshot.date.formatted(date: .abbreviated, time: .shortened))") }
        } else {
            print("\nTime Machine Snapshots: tmutil couldn’t list them")
        }
        return 0

    case "activity" where rest.isEmpty:
        guard let page = try await ask(.activity).activity else { throw Unreachable() }
        if json { try printJSON(page); return 0 }
        print("Freed in all: \(Sizes.text(page.totals.freed)), this month: \(Sizes.text(page.totals.freedThisMonth)), "
            + "in \(page.totals.cleanups) clean-ups")
        for entry in page.entries {
            let when = entry.started.formatted(date: .abbreviated, time: .shortened)
            print("  \(when)  \(entry.tool.title): \(Sizes.text(entry.freed)) freed, "
                + "\(Sizes.text(entry.trashedBytes)) to the Trash\(entry.finished == nil ? " (cut short)" : "")")
        }
        return 0

    case "tools" where rest.isEmpty:
        for tool in Tool.scannable { print("\(tool.argument): \(tool.purpose)") }
        return 0

    case nil, "help", "--help", "-h":
        print(usage)
        return 0

    default:
        break
    }
    complain(usage)
    return 2
}

do {
    exit(try await run(Array(CommandLine.arguments.dropFirst())))
} catch {
    complain(error.localizedDescription)
    exit(2)
}
