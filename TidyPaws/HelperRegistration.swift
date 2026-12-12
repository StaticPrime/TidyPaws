import TidyPawsKit
import ServiceManagement

/// TidyPaws Helper's launch agent, which is how macOS opens the Helper at login and whenever the window connects.
/// It's always registered: with "Start at login" off, the Helper opened at login just quits again.
enum HelperRegistration {
    enum State: Equatable {
        case enabled
        /// Switched off in System Settings ▸ General ▸ Login Items & Extensions.
        case needsApproval
        case failed(String)
    }

    private static var service: SMAppService { .agent(plistName: HelperNames.launchAgent) }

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

    /// Takes the launch agent out of macOS, which also closes the Helper: for Help ▸ Uninstall TidyPaws….
    static func unregister() async throws {
        let service = service
        guard service.status != .notRegistered, service.status != .notFound else { return }
        try await service.unregister()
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
