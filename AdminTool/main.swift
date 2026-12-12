import Foundation
import TidyPawsKit

// tidypaws-admin ORDER
//
// Does what TidyPaws asked an administrator's permission for: removes caches and logs macOS keeps for every account,
// and what an app being uninstalled keeps for everyone, stopping its launch daemons first; flushes the DNS cache or
// reindexes Spotlight; deletes Time Machine snapshots; and turns off, turns on or removes what starts for everyone. It
// runs as root, and only ever through macOS's own password dialog: TidyPaws keeps nothing running as root. ORDER is a
// batch of work as JSON. Its commands are only named, and this program works out what each runs itself. Each removal is
// checked against this program's own allow-list and the never-touch list, both compiled in, then removed as TidyPaws
// removes anything. How it went is printed as JSON.

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data("tidypaws-admin: \(message)\n".utf8))
    exit(code)
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else { fail("give one batch of work, as JSON", 64) }
guard geteuid() == 0 else { fail("this only runs with an administrator’s permission, which TidyPaws asks for", 77) }
guard let order = try? JSONDecoder().decode(AdminOrder.self, from: Data(arguments[1].utf8)) else {
    fail("the batch of work couldn’t be read", 65)
}
let outcome = AdminWork.answer(order, runner: .system(environment: .current(), user: "root"))
guard let answer = try? JSONEncoder().encode(outcome) else { fail("how it went couldn’t be written down", 70) }
FileHandle.standardOutput.write(answer)
