import Foundation
import TidyPawsKit

/// The window's line to TidyPaws Helper. The Helper is checked by its code signature before anything it says is
/// taken, and before it's told anything: the first message on a connection only asks how things stand.
@MainActor
final class HelperConnection {
    private var connection: NSXPCConnection?
    /// Whether the Helper has answered on this connection, which checks its signature.
    private var isChecked = false
    var onSnapshot: (HelperSnapshot) -> Void = { _ in }
    /// Told when the Helper goes away.
    var onLost: () -> Void = {}

    /// Sends a request, and gives back the Helper's answer; nil if it couldn't be reached.
    func send(_ command: HelperCommand) async -> HelperReply? {
        let connection = open()
        if !isChecked, command != .watch {
            guard await exchange(.watch, on: connection) != nil else { return nil }
        }
        return await exchange(command, on: connection)
    }

    private func exchange(_ command: HelperCommand, on connection: NSXPCConnection) async -> HelperReply? {
        let data = Wire.encode(command)
        let answer: Data? = await withCheckedContinuation { continuation in
            // XPC calls one of the two, once.
            let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable _ in continuation.resume(returning: nil) }
            guard let helper = proxy as? HelperService else { return continuation.resume(returning: nil) }
            helper.perform(data) { continuation.resume(returning: $0) }
        }
        if answer != nil, connection === self.connection { isChecked = true }
        return answer.flatMap { Wire.decode(HelperReply.self, from: $0) }
    }

    private func open() -> NSXPCConnection {
        if let connection { return connection }
        let new = NSXPCConnection(machServiceName: HelperNames.machService)
        new.setCodeSigningRequirement(HelperNames.requirement(identifier: TidyIdentifiers.helper))
        new.remoteObjectInterface = NSXPCInterface(with: HelperService.self)
        new.exportedInterface = NSXPCInterface(with: HelperClient.self)
        new.exportedObject = Receiver { @Sendable [weak self] data in
            guard let snapshot = Wire.decode(HelperSnapshot.self, from: data) else { return }
            Task { @MainActor in self?.onSnapshot(snapshot) }
        }
        new.interruptionHandler = { @Sendable [weak self] in Task { @MainActor in self?.lost() } }
        new.invalidationHandler = { @Sendable [weak self] in Task { @MainActor in self?.lost() } }
        new.resume()
        connection = new
        return new
    }

    private func lost() {
        guard let old = connection else { return }
        connection = nil
        isChecked = false
        old.invalidationHandler = nil
        old.invalidate()
        onLost()
    }

    private nonisolated final class Receiver: NSObject, HelperClient {
        private let take: @Sendable (Data) -> Void

        init(_ take: @escaping @Sendable (Data) -> Void) { self.take = take }

        func changed(_ snapshot: Data) { take(snapshot) }
    }
}
