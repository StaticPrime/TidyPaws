import Foundation
import Testing
@testable import TidyPawsKit

@Suite("What needs an administrator")
struct AdminTests {
    static let now = Date()

    static func request(_ path: String, scope: Rule.Scope = .item, removal: Rule.Removal = .delete,
                        daysOld: Double? = nil) -> Remover.Request {
        Remover.Request(path: path, scope: scope, removal: removal,
                        cutoff: daysOld.map { now.addingTimeInterval(-$0 * 86400) })
    }

    @Test("The admin tool removes only what its own list names, taken the same way, and only once it's old enough")
    func allowList() {
        func allowed(_ request: Remover.Request) -> Bool { AdminAllowList.problem(with: request, now: Self.now) == nil }
        #expect(allowed(Self.request("/Library/Caches/com.example.updater", scope: .contents)))
        // Taken whole only as an app's, when it's uninstalled; Apple's never.
        #expect(allowed(Self.request("/Library/Caches/com.example.updater")))
        #expect(!allowed(Self.request("/Library/Caches/com.apple.iconservices.store")))
        #expect(!allowed(Self.request("/Library/Caches/com.apple.iconservices.store", scope: .contents)))
        #expect(!allowed(Self.request("/Library/Caches/com.example.updater", scope: .contents, removal: .trash)))
        #expect(allowed(Self.request("/private/var/log/install.log.0.gz", daysOld: 30)))
        #expect(!allowed(Self.request("/private/var/log/install.log.0.gz", daysOld: 2)))
        #expect(!allowed(Self.request("/private/var/log/install.log.0.gz")))
        #expect(!allowed(Self.request("/private/var/log/install.log", daysOld: 30)))
        #expect(!allowed(Self.request("/Library/Logs/DiagnosticReports", scope: .contents, daysOld: 30)))
        #expect(allowed(Self.request("/Library/Logs/DiagnosticReports/Paws.ips", daysOld: 31)))
        #expect(!allowed(Self.request("/private/var/db/diagnostics/x.tracev3", daysOld: 400)))
        #expect(!allowed(Self.request("/Library/Caches/../Keychains", scope: .contents)))
        #expect(!allowed(Self.request("/Users/pug/Library/Caches/x", scope: .contents)))
    }

    @Test("Every rule that needs an administrator stays inside the admin tool's list, and one that doesn't is refused")
    func rulesCovered() throws {
        let fixture = try Fixture()
        let book = try fixture.bundledRules()
        let admin = book.rules.filter(\.needsAdmin)
        #expect(!admin.isEmpty)
        for rule in admin {
            #expect(AdminAllowList.covers(rule), "\(rule.id)")
            #expect(!rule.autoSelect, "\(rule.id)")
        }
        let wider = Rule(id: "wider", tool: .systemJunk, title: "T", description: "D", paths: ["/Library/Caches/*"],
                         scope: .contents, regenerable: true, needsAdmin: true, removal: .delete)
        #expect(throws: RuleBook.Problem.self) {
            try RuleBook(rules: [wider], environment: fixture.environment, neverTouch: fixture.neverTouch)
        }
        var younger = try #require(book.rule("system-logs"))
        younger.olderThanDays = 3
        #expect(throws: RuleBook.Problem.self) {
            try RuleBook(rules: [younger], environment: fixture.environment, neverTouch: fixture.neverTouch)
        }
    }

    @Test("The admin tool refuses what isn't on its list without touching anything, and reports each")
    func work() {
        let order = AdminOrder(home: "/Users/pug", requests: [
            Self.request("/Users/pug/Documents", scope: .contents),
            Self.request("/private/var/log/system.log", daysOld: 100),
        ])
        let outcome = AdminWork.perform(order, now: Self.now)
        #expect(outcome.freed == 0)
        #expect(outcome.skipped.map(\.reason) == [AdminAllowList.refusedReason, AdminAllowList.refusedReason])
    }

    static func adminResults() -> ToolResults {
        func item(_ path: String) -> ResultItem {
            ResultItem(id: "system-caches:\(path)", path: path, name: "X", bytes: 100, files: 1,
                       modified: now.addingTimeInterval(-86400), selected: true, device: 1, inode: 1)
        }
        return ToolResults(tool: .systemJunk, groups: [
            ResultGroup(id: "system-caches", title: "T", description: "D", removal: .delete, needsAdmin: true,
                        items: [item("/Library/Caches/com.example.one"), item("/Library/Caches/com.example.two")]),
        ])
    }

    @Test("Everything that needs an administrator goes in one batch, so macOS asks for a password once")
    func oneBatch() throws {
        let fixture = try Fixture()
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false)
        let orders = Orders()
        let cleaner = RuleCleaner(scanner: scanner, remover: fixture.remover()) { order in
            orders.add(order)
            var outcome = Remover.Outcome()
            outcome.freed = 200
            outcome.removedFiles = 2
            return outcome
        }
        let results = Self.adminResults()
        let ledger = try Ledger(file: nil)
        let report = try cleaner.clean(results, chosen: results.groups[0].items.map(\.id), ledger: ledger)
        #expect(orders.all.count == 1)
        #expect(orders.all[0].home == fixture.home)
        #expect(orders.all[0].requests.map(\.path) == ["/Library/Caches/com.example.one", "/Library/Caches/com.example.two"])
        #expect(orders.all[0].requests.allSatisfy { $0.scope == .contents && $0.removal == .delete })
        #expect(report.freed == 200)
        #expect(try ledger.page().entries[0].planned == 2)

        // Without a way to ask, it's left and said so; cancelling the password leaves it too.
        let unasked = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: [results.groups[0].items[0].id], ledger: nil)
        #expect(unasked.skipped.map(\.reason) == [RuleCleaner.adminReason])
        let cancelled = try RuleCleaner(scanner: scanner, remover: fixture.remover()) { _ in
            throw AdminRefusal(cancelled: true, message: "")
        }.clean(results, chosen: results.groups[0].items.map(\.id), ledger: nil)
        #expect(cancelled.skipped.map(\.reason) == [AdminRefusal.cancelledReason, AdminRefusal.cancelledReason])
        #expect(cancelled.freed == 0)
    }
}

final class Orders: @unchecked Sendable {
    private let lock = NSLock()
    private var orders: [AdminOrder] = []
    func add(_ order: AdminOrder) { lock.withLock { orders.append(order) } }
    var all: [AdminOrder] { lock.withLock { orders } }
}
