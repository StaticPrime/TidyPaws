import TidyPawsKit
import ServiceManagement

/// TidyPaws Helper's launch agent, which is how macOS opens the Helper at login and whenever the window connects.
/// It's always registered: with "Start at login" off, the Helper opened at login just quits again. Nothing here needs
/// the main actor, so registering again can go on away from the window.
nonisolated enum HelperRegistration {
    enum State: Equatable {
        case enabled
        /// Switched off in System Settings ▸ General ▸ Login Items & Extensions.
        case needsApproval
        case failed(String)
    }

    private static var service: SMAppService { .agent(plistName: HelperNames.launchAgent) }

    /// Whether macOS has the launch agent registered, switched on or off.
    static var isRegistered: Bool { service.status == .enabled || service.status == .requiresApproval }

    static func register() -> State {
        if service.status == .enabled { return .enabled }
        do {
            try service.register()
        } catch {
            return service.status == .requiresApproval ? .needsApproval : .failed(error.localizedDescription)
        }
        return service.status == .requiresApproval ? .needsApproval : .enabled
    }

    static func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// Takes the launch agent out of macOS, which also closes the Helper: for Help ▸ Uninstall TidyPaws…. Asked again
    /// while macOS still has it: a copy of TidyPaws run from somewhere else (Xcode's build folder, a copy replaced since)
    /// can leave a registration of its own behind.
    static func unregisterAll() throws {
        for _ in 0 ..< 3 where isRegistered {
            try service.unregister()
        }
    }

    /// Takes the launch agent out of macOS and registers it again, from this copy of TidyPaws. macOS checks the Helper
    /// against the copy that registered it, signature and all: where that was another copy (a debug build, a version
    /// before), it refuses to open this one's Helper. It waits: macOS may take a moment to let the old one go.
    static func refresh() -> State {
        do {
            try unregisterAll()
        } catch {
            return .failed(error.localizedDescription)
        }
        var state = register()
        for _ in 0 ..< 2 {
            guard case .failed = state else { break }
            Thread.sleep(forTimeInterval: 1)
            state = register()
        }
        return state
    }

    /// `TidyPaws -TPRefreshHelper YES`, which TidyPaws' installer runs for everyone logged in whose Helper is registered:
    /// registers it again from the copy just installed, then quits. Where it isn't registered, it stays that way.
    static func refreshIfAsked() -> Bool {
        guard UserDefaults.standard.bool(forKey: "TPRefreshHelper") else { return false }
        guard isRegistered else {
            print("TidyPaws Helper isn’t registered: nothing to do.")
            return true
        }
        switch refresh() {
        case .enabled: print("TidyPaws Helper is registered again.")
        case .needsApproval: print("TidyPaws Helper is registered again, and switched off in System Settings.")
        case let .failed(reason): print("Registering TidyPaws Helper again failed: \(reason)")
        }
        return true
    }

    #if DEBUG
    /// `TidyPaws -TPUnregister YES` takes the registration back and quits: a copy run from Xcode registers its Helper
    /// from the build folder.
    static func unregisterIfAsked() -> Bool {
        guard UserDefaults.standard.bool(forKey: "TPUnregister") else { return false }
        do {
            try service.unregister()
            print("TidyPaws Helper is no longer registered.")
        } catch {
            print("Unregistering failed: \(error.localizedDescription)")
        }
        return true
    }
    #endif
}
