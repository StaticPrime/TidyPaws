import Foundation
import TidyPawsKit

/// The panel's speed test: Apple's own `networkQuality`, built into macOS, run only when the person clicks Test Speed.
/// It's the one thing the panel does online, and it talks to Apple's servers, not PuggleSoft's: nothing about the Mac is
/// sent anywhere by TidyPaws.
@Observable
@MainActor
final class SpeedTest {
    nonisolated struct Result: Sendable, Equatable {
        /// Bits a second.
        var download: Double?
        var upload: Double?
        /// Round trips a minute while the connection is busy: how quick it feels.
        var responsiveness: Double?
        var finished: Date
    }

    enum State: Equatable {
        case idle
        case running(since: Date)
        case done(Result)
        case failed(String)
    }

    private(set) var state = State.idle
    static let program = "/usr/bin/networkQuality"
    /// How long `networkQuality` may run before it's stopped: it usually takes about 20 seconds.
    static let longest: TimeInterval = 60

    var isRunning: Bool { if case .running = state { true } else { false } }
    /// Whether this Mac has the tool: macOS 12 and later do.
    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: program) }

    func run() {
        guard !isRunning else { return }
        state = .running(since: Date())
        let command = ToolCommand(program: Self.program, arguments: ["-c"], timeout: Self.longest)
        let runner = CommandRunner.system(environment: PathEnvironment.current())
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { runner.run(command) }.value
            let state: State = if let result = Self.result(from: outcome.output, at: Date()) {
                .done(result)
            } else if outcome.timedOut {
                .failed("The speed test took too long, so it was stopped.")
            } else {
                .failed("The speed test couldn’t reach Apple’s servers. Check that you’re online, then try again.")
            }
            self?.state = state
        }
    }

    #if DEBUG
    func show(_ state: State) { self.state = state }
    #endif

    /// What `networkQuality -c` printed, as JSON: its throughputs in bits a second and its responsiveness in round
    /// trips a minute. nil when it measured nothing.
    nonisolated static func result(from output: String, at date: Date) -> Result? {
        // Anything printed before the JSON, such as a warning, is passed over.
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any]
        else { return nil }
        func number(_ key: String) -> Double? {
            (object[key] as? NSNumber).map(\.doubleValue).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        }
        let result = Result(download: number("dl_throughput"), upload: number("ul_throughput"),
                            responsiveness: number("responsiveness"), finished: date)
        return result.download == nil && result.upload == nil ? nil : result
    }

    /// "245 Mbps", as speed tests write speeds.
    nonisolated static func speed(_ bitsPerSecond: Double) -> String {
        let megabits = bitsPerSecond / 1_000_000
        if megabits >= 1000 { return String(format: "%.1f Gbps", megabits / 1000) }
        if megabits >= 10 { return "\(Int(megabits.rounded())) Mbps" }
        return String(format: "%.1f Mbps", megabits)
    }
}
