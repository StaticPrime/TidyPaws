import Foundation
import TidyPawsKit

/// Runs tidypaws-admin through macOS's own password dialog, once for a whole batch of work. TidyPaws keeps nothing
/// running as root, and the batch reaches the admin tool as one quoted argument, never as shell words.
nonisolated enum AdminBatch {
    static let script = """
        on run argv
            do shell script (quoted form of item 1 of argv) & " " & (quoted form of item 2 of argv) ¬
                with prompt (item 3 of argv) with administrator privileges without altering line endings
        end run
        """

    /// Removes what the order asks, and forgets the receipts it names, and says how it went: a receipt that was kept
    /// is said as a skip of its property list.
    static func run(_ order: AdminOrder, tool: String, runner: CommandRunner) throws -> Remover.Outcome {
        let count = order.requests.count + order.commands.count
        let prompt = "TidyPaws wants to remove \(count == 1 ? "1 item" : "\(count) items") that macOS keeps for "
            + "everyone who uses this Mac."
        let answer = try answer(order, tool: tool, runner: runner, prompt: prompt)
        var removed = answer.removed
        for ran in answer.ran where !ran.succeeded {
            guard case let .forgetPackage(id) = ran.command else { continue }
            removed.skipped.append(Skip(path: PackageReceipts.paths(of: id)[0],
                                        reason: ran.message ?? "The receipt couldn’t be forgotten."))
        }
        return removed
    }

    /// Does everything the order asks, asking with `prompt`, which says what for.
    static func answer(_ order: AdminOrder, tool: String, runner: CommandRunner, prompt: String) throws -> AdminAnswer {
        let json = String(decoding: try JSONEncoder().encode(order), as: UTF8.self)
        // Long enough for someone to find their password, and then for the work.
        let result = runner.run(ToolCommand(program: "/usr/bin/osascript", arguments: ["-e", script, tool, json, prompt],
                                            timeout: 900 + 300 * Double(order.commands.count)))
        guard result.succeeded else {
            if result.output.contains("-128") { throw AdminRefusal(cancelled: true, message: AdminRefusal.cancelledReason) }
            let why = result.timedOut ? "it took too long" : (result.lastLine ?? "no reason was given")
            throw AdminRefusal(cancelled: false, message: "TidyPaws’ admin tool couldn’t finish: \(why).")
        }
        let answer = Data(result.output.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard let outcome = try? JSONDecoder().decode(AdminAnswer.self, from: answer) else {
            throw AdminRefusal(cancelled: false, message: "TidyPaws’ admin tool didn’t say how it went.")
        }
        return outcome
    }
}
