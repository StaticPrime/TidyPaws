import Foundation

/// A program TidyPaws runs for a developer tool, as the person: by its full path, never through a shell, with fixed
/// arguments, a short fixed environment, nothing to read and a time limit.
public struct ToolCommand: Codable, Sendable, Equatable {
    /// The program's full path.
    public var program: String
    public var arguments: [String]
    /// Added to what every command gets: HOME, USER, LOGNAME, TMPDIR, LANG and a PATH of the system's folders.
    public var environment: [String: String]
    /// Seconds it may take before it's stopped.
    public var timeout: TimeInterval

    public init(program: String, arguments: [String], environment: [String: String] = [:], timeout: TimeInterval) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
        self.timeout = timeout
    }

    /// How people see it: the program's name and its arguments.
    public var shown: String { ([(program as NSString).lastPathComponent] + arguments).joined(separator: " ") }
}

/// How a command went.
public struct CommandOutcome: Sendable, Equatable {
    public var status: Int32
    /// What it printed, its errors included, up to 1 MB.
    public var output: String
    public var timedOut: Bool

    public init(status: Int32, output: String = "", timedOut: Bool = false) {
        self.status = status
        self.output = output
        self.timedOut = timedOut
    }

    public var succeeded: Bool { status == 0 && !timedOut }

    /// Its last line of output, which is where tools say what went wrong.
    public var lastLine: String? {
        output.split(whereSeparator: \.isNewline).last.map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}

/// Runs developer tools' commands. Tests and dry runs that mustn't start anything use `none`.
public struct CommandRunner: Sendable {
    public var run: @Sendable (ToolCommand) -> CommandOutcome

    public init(run: @escaping @Sendable (ToolCommand) -> CommandOutcome) {
        self.run = run
    }

    /// Starts nothing, and answers as if each program couldn't be found.
    public static let none = CommandRunner { _ in CommandOutcome(status: -1, output: "Not run.") }

    /// Runs each command as the person whose folders `environment` names.
    public static func system(environment: PathEnvironment, user: String = NSUserName()) -> CommandRunner {
        let base = ["HOME": environment.home, "USER": user, "LOGNAME": user, "TMPDIR": environment.temporary + "/",
                    "LANG": "en_US.UTF-8"]
        return CommandRunner { launch($0, base: base, folder: environment.home) }
    }

    static let path = "/usr/bin:/bin:/usr/sbin:/sbin"
    static let outputLimit = 1 << 20

    static func launch(_ command: ToolCommand, base: [String: String], folder: String) -> CommandOutcome {
        guard command.program.hasPrefix("/"), access(command.program, X_OK) == 0 else {
            return CommandOutcome(status: -1, output: "\(command.program) isn’t there.")
        }
        // What it prints goes to a file rather than a pipe, so nothing it leaves running can keep TidyPaws waiting.
        let output = (base["TMPDIR"] ?? NSTemporaryDirectory()) + "TidyPaws-\(UUID().uuidString).out"
        guard FileManager.default.createFile(atPath: output, contents: nil, attributes: [.posixPermissions: 0o600]),
              let writing = FileHandle(forWritingAtPath: output) else {
            return CommandOutcome(status: -1, output: "There was nowhere to keep what it printed.")
        }
        defer { unlink(output) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.program)
        process.arguments = command.arguments
        var environment = base
        environment["PATH"] = (command.program as NSString).deletingLastPathComponent + ":" + path
        environment.merge(command.environment) { _, given in given }
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writing
        process.standardError = writing
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            try? writing.close()
            return CommandOutcome(status: -1, output: error.localizedDescription)
        }
        try? writing.close()
        var timedOut = false
        if finished.wait(timeout: .now() + command.timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
        }
        let printed = (try? FileHandle(forReadingFrom: URL(fileURLWithPath: output)))
            .flatMap { handle in defer { try? handle.close() }; return try? handle.read(upToCount: outputLimit) } ?? Data()
        return CommandOutcome(status: process.terminationStatus, output: String(decoding: printed, as: UTF8.self),
                              timedOut: timedOut)
    }
}
