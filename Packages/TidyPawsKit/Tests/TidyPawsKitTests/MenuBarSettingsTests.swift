import Foundation
import Testing
@testable import TidyPawsKit

@Suite("The menu bar's settings")
struct MenuBarSettingsTests {
    @Test("Settings from before the menu bar's read with every alert and section on")
    func olderSettings() throws {
        let settings = try JSONDecoder().decode(TidySettings.self, from: Data(#"{"startAtLogin": false}"#.utf8))
        #expect(!settings.startAtLogin)
        #expect(settings.alerts == AlertSettings())
        #expect(MonitorAlert.Kind.allCases.allSatisfy(settings.alertIsOn))
        #expect(PanelSection.allCases.allSatisfy(settings.shows))
    }

    @Test("What's turned off and hidden survives the trip, and what a newer version knows of is passed over")
    func roundTrip() throws {
        var settings = TidySettings()
        settings.alerts = AlertSettings(lowSpaceFraction: 0.15, trashLimit: 5_000_000_000, pressureMinutes: 10)
        settings.alertsOff = [.memoryPressure, .deviceBatteryLow]
        settings.hiddenPanelSections = [.network]
        let again = try JSONDecoder().decode(TidySettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)
        #expect(!again.alertIsOn(.memoryPressure) && again.alertIsOn(.lowSpace))
        #expect(!again.shows(.network) && again.shows(.memory))

        let newer = #"{"alertsOff": ["lowSpace", "somethingNew"], "hiddenPanelSections": ["battery", "temperature"]}"#
        let read = try JSONDecoder().decode(TidySettings.self, from: Data(newer.utf8))
        #expect(read.alertsOff == [.lowSpace])
        #expect(read.hiddenPanelSections == [.battery])
    }

    @Test("Alert settings out of range, or of the wrong kind, don't keep the rest from reading")
    func badValues() throws {
        let json = #"{"ignored": ["/a"], "alerts": {"trashLimit": 5, "pressureMinutes": 999}, "alertsOff": 3}"#
        let settings = try JSONDecoder().decode(TidySettings.self, from: Data(json.utf8))
        #expect(settings.ignored == ["/a"])
        #expect(settings.alerts.trashLimit == 100_000_000)
        #expect(settings.alerts.pressureMinutes == 120)
        #expect(settings.alertsOff.isEmpty)
    }
}
