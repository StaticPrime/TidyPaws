import AppKit
import PuggleLink
import TidyPawsKit

/// HealthyPaws, PuggleSoft's malware protection, as Deep Clean shows it. TidyPaws never looks for malware itself.
enum Protection: Equatable {
    /// HealthyPaws isn't on this Mac.
    case notInstalled
    /// It's on this Mac but didn't answer: it's from before it worked with TidyPaws, or it's switched off.
    case unreachable
    case answered(HealthyPawsStatus)
}

extension AppModel {
    static let healthyPawsPage = URL(string: "https://pugglesoft.com/healthypaws.html")!
    private static let consentKey = "healthyPawsConsent"

    /// This Mac's answer to working with HealthyPaws, as last kept.
    static func savedHealthyPawsConsent() -> LinkConsent {
        UserDefaults.standard.data(forKey: consentKey).flatMap { PuggleLink.decode(LinkConsent.self, from: $0) }
            ?? LinkConsent()
    }

    private func keep(_ consent: LinkConsent) {
        healthyPawsConsent = consent
        UserDefaults.standard.set(PuggleLink.encode(consent), forKey: Self.consentKey)
    }

    /// Asks HealthyPaws how it stands, and settles with it whether the two work together. Asking opens HealthyPaws
    /// Helper if it isn't running, so it's asked only when Deep Clean's cards or Settings ▸ Integrations are shown. While it's
    /// scanning, it's asked again every 10 seconds as long as Deep Clean is open.
    func lookAtProtection() {
        #if DEBUG
        guard !Snapshots.isWanted else { return }
        #endif
        guard !askingHealthyPaws else { return }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: PuggleLink.healthyPawsApp) != nil else {
            protection = .notInstalled
            return
        }
        askingHealthyPaws = true
        let mine = healthyPawsConsent
        Task {
            let client = HealthyPawsClient()
            do {
                let status = try await client.status()
                // Only a HealthyPaws that can scan for TidyPaws keeps an answer for it.
                if status.canQuickScan == true, let theirs = try? await client.consent(mine, caller: .tidyPaws) {
                    keep(healthyPawsConsent.merged(with: theirs))
                }
                protection = .answered(status)
                if status.isScanning == true { lookAgain() }
            } catch {
                protection = .unreachable
            }
            askingHealthyPaws = false
        }
    }

    private func lookAgain() {
        Task {
            try? await Task.sleep(for: .seconds(10))
            if page == .deepClean { lookAtProtection() }
        }
    }

    /// The person's own answer, which HealthyPaws is told: it turns working together on or off in both apps.
    func workWithHealthyPaws(_ on: Bool) {
        let answer = LinkConsent(isOn: on, date: Date())
        keep(answer)
        Task {
            if let theirs = try? await HealthyPawsClient().consent(answer, caller: .tidyPaws) {
                keep(healthyPawsConsent.merged(with: theirs))
            }
        }
    }

    /// Has HealthyPaws start its own Quick Scan, which it shows and tells of itself.
    func quickScanWithHealthyPaws() {
        guard !startingQuickScan else { return }
        startingQuickScan = true
        Task {
            do {
                let answer = try await HealthyPawsClient().quickScan(caller: .tidyPaws)
                if let error = answer.error { problem = error }
            } catch {
                problem = "HealthyPaws didn’t answer. Open HealthyPaws and try again."
            }
            startingQuickScan = false
            lookAtProtection()
        }
    }

    func openHealthyPaws() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: PuggleLink.healthyPawsApp) else {
            NSWorkspace.shared.open(Self.healthyPawsPage)
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    #if DEBUG
    /// For `-TPSnapshots`: shows HealthyPaws as made up.
    func show(protection: Protection?, consent: LinkConsent) {
        self.protection = protection
        healthyPawsConsent = consent
    }
    #endif
}
