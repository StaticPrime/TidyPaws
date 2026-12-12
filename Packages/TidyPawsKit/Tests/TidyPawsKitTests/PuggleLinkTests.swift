import Foundation
import PuggleLink
import Testing

@Suite("Asking HealthyPaws")
struct PuggleLinkTests {
    @Test("TidyPaws' app and Helper are among those HealthyPaws listens to, by their own identifiers")
    func tidyPawsMayAsk() {
        #expect(PuggleLink.healthyPawsCallers.contains(PuggleLink.tidyPawsApp))
        #expect(PuggleLink.healthyPawsCallers.contains(PuggleLink.tidyPawsHelper))
        let requirement = PuggleLink.requirement(PuggleLink.healthyPawsCallers)
        #expect(requirement.contains("identifier \"com.pugglesoft.TidyPaws\""))
        #expect(requirement.contains("identifier \"com.pugglesoft.TidyPaws.Helper\""))
        #expect(LinkCaller.tidyPaws.name == "TidyPaws")
    }

    @Test("A status from a HealthyPaws from before Quick Scans for TidyPaws still reads, saying it can't start one")
    func olderStatus() throws {
        let older = Data("""
            {"version":"1.0.3","protectionOn":true,"isReady":true,"fullDiskAccess":true}
            """.utf8)
        let status = try #require(PuggleLink.decode(HealthyPawsStatus.self, from: older))
        #expect(status.version == "1.0.3" && status.protectionOn)
        #expect(status.canQuickScan == nil && status.isScanning == nil && status.lastScan == nil && status.openThreats == nil)
    }

    @Test("A newer status, a Quick Scan request and its summary come through as sent")
    func roundTrips() throws {
        let finished = Date(timeIntervalSince1970: 1_800_000_000)
        let status = HealthyPawsStatus(version: "1.1.0", protectionOn: true, isReady: true, canQuickScan: true,
                                       isScanning: false,
                                       lastScan: LinkScanSummary(name: "Quick Scan", finished: finished, threats: 2),
                                       openThreats: 1)
        #expect(PuggleLink.decode(HealthyPawsStatus.self, from: PuggleLink.encode(status)) == status)
        let request = QuickScanRequest(caller: .tidyPaws)
        #expect(PuggleLink.decode(QuickScanRequest.self, from: PuggleLink.encode(request)) == request)
    }

    @Test("Of two answers to working together, the later one stands, in either app")
    func laterAnswerStands() {
        let early = LinkConsent(isOn: true, date: Date(timeIntervalSince1970: 100))
        let late = LinkConsent(isOn: false, date: Date(timeIntervalSince1970: 200))
        #expect(early.merged(with: late).isOn == false)
        #expect(late.merged(with: early).isOn == false)
        #expect(LinkConsent().merged(with: early).isOn == true)
    }
}
