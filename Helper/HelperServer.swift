import Foundation
import os
import TidyPawsKit

/// Listens for TidyPaws' window and the `tidypaws` command, and tells every window watching how things change. Only
/// TidyPaws' own programs, signed by the same team, get through, each by its own door: the command's only lets it look.
@MainActor
final class HelperServer {
    private let core: HelperCore
    private let appListener = NSXPCListener(machServiceName: HelperNames.machService)
    private let toolListener = NSXPCListener(machServiceName: HelperNames.toolService)
    private var doors: [Door] = []
    private var watchers: [ObjectIdentifier: NSXPCConnection] = [:]
    private var connections: Set<ObjectIdentifier> = []
    private var pushing = false
    /// Told when a window or the command comes or goes.
    var onClientsChanged: () -> Void = {}

    var clientCount: Int { connections.count }

    static let lookOnlyReason = "The tidypaws command can only look. Open TidyPaws to clean."

    init(core: HelperCore) {
        self.core = core
    }

    func start() {
        appListener.setConnectionCodeSigningRequirement(HelperNames.requirement(identifier: TidyIdentifiers.app))
        toolListener.setConnectionCodeSigningRequirement(HelperNames.requirement(identifier: TidyIdentifiers.tool))
        doors = [Door(server: self, onlyLooks: false), Door(server: self, onlyLooks: true)]
        appListener.delegate = doors[0]
        toolListener.delegate = doors[1]
        appListener.resume()
        toolListener.resume()
    }

    /// A connection through one of the doors, on XPC's own queue.
    nonisolated func accept(_ connection: NSXPCConnection, onlyLooks: Bool) {
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: HelperService.self)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClient.self)
        nonisolated(unsafe) let accepted = connection
        connection.exportedObject = Session { [weak self] command in
            guard let self else { return HelperReply(error: "TidyPaws Helper is closing.") }
            if onlyLooks, !command.onlyLooks { return HelperReply(error: Self.lookOnlyReason) }
            return await handle(command, from: accepted, id: id)
        }
        connection.invalidationHandler = { [weak self] in Task { @MainActor in self?.left(id) } }
        Task { @MainActor in
            connections.insert(id)
            onClientsChanged()
        }
        connection.resume()
    }

    private func handle(_ command: HelperCommand, from connection: NSXPCConnection, id: ObjectIdentifier) async -> HelperReply {
        connections.insert(id)
        if command == .watch { watchers[id] = connection }
        return await core.handle(command)
    }

    private func left(_ id: ObjectIdentifier) {
        watchers[id] = nil
        connections.remove(id)
        onClientsChanged()
    }

    /// Sends how things stand to every window watching, no more than ten times a second.
    func push() {
        guard !watchers.isEmpty, !pushing else { return }
        pushing = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            pushing = false
            let data = Wire.encode(core.snapshot)
            for connection in watchers.values { (connection.remoteObjectProxy as? HelperClient)?.changed(data) }
        }
    }

    /// One listener's delegate, which knows which door it is.
    private nonisolated final class Door: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
        private let server: HelperServer
        private let onlyLooks: Bool

        init(server: HelperServer, onlyLooks: Bool) {
            self.server = server
            self.onlyLooks = onlyLooks
        }

        func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            server.accept(connection, onlyLooks: onlyLooks)
            return true
        }
    }

    /// One connection's end of the line.
    private nonisolated final class Session: NSObject, HelperService, @unchecked Sendable {
        private let handle: @MainActor (HelperCommand) async -> HelperReply

        init(_ handle: @escaping @MainActor (HelperCommand) async -> HelperReply) { self.handle = handle }

        func perform(_ command: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let command = Wire.decode(HelperCommand.self, from: command) else {
                return reply(Wire.encode(HelperReply(error: "TidyPaws Helper didn’t understand that. Quit and reopen TidyPaws.")))
            }
            Task { @MainActor [handle] in reply(Wire.encode(await handle(command))) }
        }
    }
}
